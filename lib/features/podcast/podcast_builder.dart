// Turns a recap script into audio on the phone (docs/podcast.md §5, §5c; facts in podcast-p0.md):
// Google TTS writes one WAV per text chunk (each call with a timeout; a missing file is retried once), the bundled
// OGG music is decoded once to 24 kHz mono PCM by MainActivity (cached), and each chapter is mixed in Dart into one
// WAV, so the lock screen's previous/next jump by topic. Episodes live in <app docs>/podcasts/<id>/ with a
// manifest.json; nothing leaves the phone.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path_provider/path_provider.dart';

import 'podcast_models.dart';
import 'wav.dart';

const _platform = MethodChannel('outstagram/platform');
const _audio = MethodChannel('outstagram/audio');

/// AAC bitrate for chapters (speech + music, mono): ~0.47 MB per minute instead of ~2.8 MB of WAV.
const aacBitrate = 64000;

/// WAV -> .m4a next to it (android AudioEncoder.kt, podcast.md P3). Returns the file to keep: the .m4a when it
/// encoded and is non-empty (the WAV is then deleted), else the WAV itself. Never throws.
Future<String> compressChapter(String wav, {MethodChannel channel = _audio}) async {
  final out = wav.replaceFirst(RegExp(r'\.wav$'), '.m4a');
  if (out == wav) return wav;
  try {
    await channel
        .invokeMethod<String>('toAac', {'path': wav, 'out': out, 'bitrate': aacBitrate})
        .timeout(const Duration(seconds: 90));
    final f = File(out);
    if (f.existsSync() && f.lengthSync() > 1024) {
      File(wav).deleteSync();
      return out;
    }
  } catch (_) {}
  try {
    File(out).deleteSync();
  } catch (_) {}
  return wav;
}

/// The phone has no usable offline voice for the language (→ the .txt, podcast.md §5b).
class NoVoiceException implements Exception {
  NoVoiceException(this.locale);
  final String locale;
  @override
  String toString() => 'No offline voice for $locale';
}

class SynthesisFailed implements Exception {
  SynthesisFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Default voices per locale (user's pick by ear, podcast.md §5c): speaker A.
const defaultVoices = {'en-IN': 'en-in-x-ena-local', 'hi-IN': 'hi-in-x-hic-local'};

// --- rendering (pure apart from the injected speak/music functions; unit-tested) -----------------------------------

typedef SpeakFn = Future<Pcm> Function(String text);
typedef MusicFn = Future<Pcm> Function(String cue);

/// One chapter's samples at [episodeRate]. `speechAt` = cue -> seconds where speech may start over it.
Future<Int16List> renderChapter(ChapterPlan plan, SpeakFn speak, MusicFn music, Map<String, double> speechAt) async {
  final parts = <Int16List>[];
  Int16List? pendingMusic;
  double pendingAt = 0;
  for (final step in plan.steps) {
    switch (step) {
      case MusicStep(:final cue, :final underNext):
        if (pendingMusic != null) parts.add(pendingMusic);
        final m = resample(await music(cue)).samples;
        if (underNext) {
          pendingMusic = m;
          pendingAt = speechAt[cue] ?? m.length / episodeRate;
        } else {
          pendingMusic = null;
          parts.add(m);
        }
      case SpeechStep(:final text):
        final s = resample(await speak(text)).samples;
        if (pendingMusic != null) {
          parts.add(mixOver(pendingMusic, s, pendingAt));
          pendingMusic = null;
        } else {
          parts.add(s);
        }
      case PauseStep(:final ms):
        if (pendingMusic != null) {
          parts.add(pendingMusic);
          pendingMusic = null;
        }
        parts.add(silence(ms));
    }
  }
  if (pendingMusic != null) parts.add(pendingMusic);
  return concat(parts);
}

// --- local episodes ------------------------------------------------------------------------------------------------

class EpisodeChapter {
  EpisodeChapter({required this.title, required this.file, required this.seconds, required this.readAlong});
  final String title;
  final String file; // absolute path
  final double seconds;
  final List<ReadItem> readAlong;

  Map<String, dynamic> toJson() => {
    'title': title,
    'file': file.split('/').last,
    'seconds': seconds,
    'read_along': [for (final r in readAlong) r.toJson()],
  };
}

class Episode {
  Episode({
    required this.id,
    required this.title,
    required this.dir,
    required this.chapters,
    required this.createdAt,
    this.weekStart,
    this.lang = 'en',
    this.voice,
  });

  final String id;
  final String title;
  final String dir;
  final List<EpisodeChapter> chapters;
  final DateTime createdAt;
  final String? weekStart;
  final String lang;
  final String? voice;

  double get seconds => chapters.fold(0.0, (a, c) => a + c.seconds);

  int get bytes {
    var n = 0;
    for (final c in chapters) {
      final f = File(c.file);
      if (f.existsSync()) n += f.lengthSync();
    }
    return n;
  }

  Map<String, dynamic> toJson() => {
    'v': 1,
    'id': id,
    'title': title,
    'week_start': weekStart,
    'lang': lang,
    'voice': voice,
    'created_at': createdAt.toIso8601String(),
    'chapters': [for (final c in chapters) c.toJson()],
  };

  static Episode? fromDir(Directory d) {
    try {
      final j = jsonDecode(File('${d.path}/manifest.json').readAsStringSync()) as Map<String, dynamic>;
      final chapters = [
        for (final c in j['chapters'] as List)
          EpisodeChapter(
            title: '${c['title']}',
            file: '${d.path}/${c['file']}',
            seconds: (c['seconds'] as num).toDouble(),
            readAlong: [for (final t in c['read_along'] as List? ?? const []) ReadItem.fromJson(t)],
          ),
      ];
      if (chapters.isEmpty || chapters.any((c) => !File(c.file).existsSync())) return null;
      return Episode(
        id: '${j['id']}',
        title: '${j['title']}',
        dir: d.path,
        chapters: chapters,
        createdAt: DateTime.tryParse('${j['created_at']}') ?? DateTime.now(),
        weekStart: j['week_start'] as String?,
        lang: '${j['lang'] ?? 'en'}',
        voice: j['voice'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

class EpisodeStore {
  static Future<Directory> root() async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/podcasts');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  /// Saved episodes, newest first (incomplete ones are skipped).
  static Future<List<Episode>> list() async {
    final r = await root();
    final eps = [for (final d in r.listSync().whereType<Directory>()) Episode.fromDir(d)].whereType<Episode>().toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return eps;
  }

  static Future<Episode?> get(String id) async => Episode.fromDir(Directory('${(await root()).path}/$id'));

  static Future<void> delete(String id) async {
    final d = Directory('${(await root()).path}/$id');
    if (d.existsSync()) d.deleteSync(recursive: true);
  }

  /// Removes every saved episode (sign-out / account change).
  static Future<void> clear() async {
    try {
      final r = await root();
      if (r.existsSync()) r.deleteSync(recursive: true);
    } catch (e) {
      debugPrint('episodes not cleared: $e');
    }
  }
}

// --- the builder -------------------------------------------------------------------------------------------------

class PodcastBuilder {
  PodcastBuilder({FlutterTts? tts}) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;
  Map<String, double>? _speechAt;

  bool _offline(Map v) => '${v['network_required']}' != '1' && '${v['network_required']}' != 'true';
  String _norm(Object? l) => '$l'.toLowerCase().replaceAll('_', '-');

  Future<List<Map>> _voices() async {
    for (var i = 0; i < 20; i++) {
      final v = await _tts.getVoices;
      if (v is List && v.isNotEmpty) return v.cast<Map>();
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return const [];
  }

  /// An offline voice of [locale]: the default pair's speaker A when installed, else the first local one by name.
  Future<Map> pickVoice(String locale) async {
    await _tts.awaitSynthCompletion(true);
    final engines = await _tts.getEngines;
    if (engines is List && engines.contains('com.google.android.tts')) {
      await _tts.setEngine('com.google.android.tts');
    }
    final vs = (await _voices()).where((v) => _norm(v['locale']) == locale.toLowerCase() && _offline(v)).toList()
      ..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'));
    if (vs.isEmpty) throw NoVoiceException(locale);
    return vs.firstWhere(
      (v) => v['name'] == defaultVoices[locale],
      orElse: () => vs.firstWhere((v) => '${v['name']}'.endsWith('-local'), orElse: () => vs.first),
    );
  }

  Future<Map<String, double>> _cues() async {
    if (_speechAt != null) return _speechAt!;
    final j = jsonDecode(await rootBundle.loadString('assets/podcast/cues.json')) as Map<String, dynamic>;
    return _speechAt = {
      for (final e in j.entries)
        e.key:
            ((e.value as Map)['speech_at_s'] as num?)?.toDouble() ?? ((e.value as Map)['duration_s'] as num).toDouble(),
    };
  }

  /// A bundled cue as 24 kHz mono PCM, decoded once by MainActivity (MediaCodec) and cached.
  Future<Pcm> music(String cue) async {
    final cache = Directory('${(await getApplicationSupportDirectory()).path}/podcast_music');
    if (!cache.existsSync()) cache.createSync(recursive: true);
    final pcm = File('${cache.path}/$cue.v1.pcm');
    if (!pcm.existsSync() || pcm.lengthSync() < 1000) {
      final src = File('${cache.path}/$cue.ogg');
      final data = await rootBundle.load('assets/podcast/$cue.ogg');
      await src.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      final tmp = File('${pcm.path}.tmp');
      await _platform.invokeMethod<int>('decodeAudio', {'src': src.path, 'dst': tmp.path, 'rate': episodeRate});
      await tmp.rename(pcm.path);
      src.deleteSync();
    }
    final bytes = await pcm.readAsBytes();
    return Pcm(Int16List.view(bytes.buffer, bytes.offsetInBytes, bytes.lengthInBytes ~/ 2), episodeRate);
  }

  Future<Pcm> _speak(String text, String tmpPath) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final f = File(tmpPath);
      if (f.existsSync()) f.deleteSync();
      // > 4000 chars hangs forever, so chunks stay under 3500 and every call has a timeout (podcast-p0.md).
      await _tts.synthesizeToFile(text, tmpPath, true).timeout(const Duration(seconds: 60), onTimeout: () => 0);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (f.existsSync() && f.lengthSync() > 100) {
        final p = readWav(await f.readAsBytes());
        f.deleteSync();
        return p;
      }
    }
    throw SynthesisFailed('The voice did not produce audio');
  }

  /// Builds the episode for [info] (its script must be present). [onProgress] gets 0..1.
  Future<Episode> build(
    PodcastInfo info, {
    void Function(double)? onProgress,
    String? introTitle,
    String? outroTitle,
  }) async {
    final script = info.script!;
    final voice = await pickVoice(script.voiceLocale);
    await _tts.setVoice({'name': '${voice['name']}', 'locale': '${voice['locale']}'});
    await _tts.setSpeechRate(0.5); // flutter_tts Android: 0.5 = the engine's normal rate
    final speechAt = await _cues();
    final plans = planChapters(script, introTitle: introTitle ?? 'Intro', outroTitle: outroTitle ?? 'Wrap-up');
    final dir = Directory('${(await EpisodeStore.root()).path}/${info.id}');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final total = plans.fold<int>(
      0,
      (a, p) => a + p.steps.whereType<SpeechStep>().fold(0, (b, s) => b + s.text.length),
    );
    var done = 0;
    onProgress?.call(0);
    final chapters = <EpisodeChapter>[];
    try {
      for (final (i, plan) in plans.indexed) {
        final samples = await renderChapter(
          plan,
          (text) async {
            final p = await _speak(text, '${dir.path}/tmp.wav');
            done += text.length;
            onProgress?.call(total == 0 ? 1 : done / total);
            return p;
          },
          music,
          speechAt,
        );
        final wav = '${dir.path}/ch_${i.toString().padLeft(2, '0')}.wav';
        await File(wav).writeAsBytes(writeWav(samples), flush: true);
        final file = Platform.isAndroid ? await compressChapter(wav) : wav;
        chapters.add(
          EpisodeChapter(
            title: plan.title,
            file: file,
            seconds: samples.length / episodeRate,
            readAlong: plan.readAlong,
          ),
        );
      }
      final ep = Episode(
        id: info.id,
        title: script.title,
        dir: dir.path,
        chapters: chapters,
        createdAt: DateTime.now(),
        weekStart: info.weekStart,
        lang: script.lang,
        voice: '${voice['name']}',
      );
      await File('${dir.path}/manifest.json').writeAsString(jsonEncode(ep.toJson()), flush: true);
      onProgress?.call(1);
      return ep;
    } catch (_) {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      rethrow;
    }
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
