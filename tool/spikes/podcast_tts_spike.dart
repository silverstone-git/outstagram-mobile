// Podcast P0 spike (outstagram_mobile/docs/podcast.md §6). Throwaway: measures flutter_tts synthesizeToFile on
// every installed engine, writes <app docs>/report.json, then offers playback through just_audio_background.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:path_provider/path_provider.dart';

const texts = {
  // ~140 words of plain English recap prose
  'en_recap':
      'Welcome to your weekly recap. This week you answered forty two questions, and three topics gave you the most '
      'trouble. Let us start with the harmonic oscillator. Twice you took the ground state energy to be zero. '
      'Remember that a quantum oscillator can never sit perfectly still. Its lowest energy is half of h bar omega, '
      'and this is called the zero point energy. Next, image charges. In two questions you picked the option with '
      'the wrong sign. The image of a positive charge in a grounded conducting plane is negative, and it sits at '
      'the same distance behind the plane. Finally, the monatomic chain. The force on each atom depends on how far '
      'it is stretched from both neighbours, so the equation has u s plus one, plus u s minus one, minus two u s. '
      'Pause now and try to say that equation out loud. Well done for sticking with it this week.',
  'hinglish':
      'Is hafte tumne harmonic oscillator mein do baar galti ki. Ground state energy zero nahi hoti, woh half h bar '
      'omega hoti hai. Isko zero point energy kehte hain. Agli baar yaad rakhna!',
  'hindi_deva':
      'इस हफ्ते तुमने हार्मोनिक ऑसिलेटर में दो बार गलती की। ग्राउंड स्टेट ऊर्जा शून्य नहीं होती, वह आधा एच बार ओमेगा होती है।',
  'math_words':
      'E equals m c squared. The integral from zero to infinity of e to the minus x d x equals one. '
      'Psi of x equals A sine k x. Three times ten to the eight metres per second. x naught, x dot, x double dot, n hat.',
  'math_raw': r'E = mc^2, \frac{\hbar\omega}{2}, x_0, \psi(x)',
};

late Directory out;
final log = <String>[];
final report = <String, dynamic>{};

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await JustAudioBackground.init(
      androidNotificationChannelId: 'com.cyto.ttsspike.audio', androidNotificationChannelName: 'Spike playback');
  out = Directory('${(await getApplicationDocumentsDirectory()).path}/spike');
  if (out.existsSync()) out.deleteSync(recursive: true);
  out.createSync(recursive: true);
  runApp(const MaterialApp(home: Spike()));
}

({double seconds, int rate, int bits, int channels}) wavInfo(File f) {
  final b = ByteData.sublistView(f.readAsBytesSync());
  final channels = b.getUint16(22, Endian.little), rate = b.getUint32(24, Endian.little);
  final byteRate = b.getUint32(28, Endian.little), bits = b.getUint16(34, Endian.little);
  var o = 12, dataLen = 0;
  while (o + 8 <= b.lengthInBytes) {
    final id = String.fromCharCodes(b.buffer.asUint8List(b.offsetInBytes + o, 4));
    final len = b.getUint32(o + 4, Endian.little);
    if (id == 'data') { dataLen = len == 0 || len > b.lengthInBytes ? b.lengthInBytes - o - 8 : len; break; }
    o += 8 + len;
  }
  return (seconds: dataLen / byteRate, rate: rate, bits: bits, channels: channels);
}

class Spike extends StatefulWidget {
  const Spike({super.key});
  @override
  State<Spike> createState() => _SpikeState();
}

class _SpikeState extends State<Spike> {
  final tts = FlutterTts();
  final player = AudioPlayer();
  final files = <String>[];
  String status = 'running…';

  void say(String s) { debugPrint('SPIKE $s'); setState(() => log.add(s)); }

  @override
  void initState() { super.initState(); run(); }

  Future<List<Map>> voices() async {
    for (var i = 0; i < 20; i++) {
      final v = await tts.getVoices;
      if (v is List && v.isNotEmpty) return v.cast<Map>();
      await Future.delayed(const Duration(milliseconds: 500));
    }
    return [];
  }

  Future<void> run() async {
    try {
      await tts.awaitSynthCompletion(true);
      final listed = ((await tts.getEngines) as List).cast<String>();
      report['listed_engines'] = listed;
      final engines = {...listed, 'com.samsung.SMT'}.toList();
      report['default_engine'] = await tts.getDefaultEngine;
      report['engines'] = engines;
      say('engines $engines default ${report['default_engine']}');
      final per = <String, dynamic>{};
      for (final e in engines) {
        say('engine $e: setEngine ${await tts.setEngine(e)}');
        await Future.delayed(const Duration(seconds: 2));
        final vs = await voices();
        final maxLen = await tts.getMaxSpeechInputLength;
        final langs = <String>{for (final v in vs) '${v['locale']}'};
        bool offline(Map v) => '${v['network_required']}' != '1' && '${v['network_required']}' != 'true';
        String? pick(String loc) {
          final c = vs.where((v) => '${v['locale']}'.toLowerCase().replaceAll('_', '-') == loc.toLowerCase()).toList();
          final off = c.where(offline).toList();
          return off.isNotEmpty ? '${off.first['name']}' : (c.isNotEmpty ? '${c.first['name']}' : null);
        }
        final rel = vs.where((v) => RegExp(r'^(en|hi)', caseSensitive: false).hasMatch('${v['locale']}')).toList();
        final info = <String, dynamic>{
          'max_input_length': maxLen,
          'voice_count': vs.length,
          'locales': langs.toList()..sort(),
          'en_hi_voices': [for (final v in rel) {'name': v['name'], 'locale': v['locale'], 'network_required': v['network_required'], 'quality': v['quality'], 'latency': v['latency']}],
          'runs': <Map>[],
        };
        say('$e: ${vs.length} voices, maxLen $maxLen, en/hi ${rel.length}');
        final plan = <(String, String?, List<String>)>[
          ('en-IN', pick('en-IN'), ['en_recap', 'hinglish', 'math_words', 'math_raw']),
          ('hi-IN', pick('hi-IN'), ['hinglish', 'hindi_deva']),
          ('en-US', pick('en-US'), ['en_recap']),
        ];
        for (final (loc, name, keys) in plan) {
          if (name == null) { say('$e: no $loc voice'); continue; }
          final v = vs.firstWhere((x) => '${x['name']}' == name);
          await tts.setVoice({'name': name, 'locale': '${v['locale']}'});
          await tts.setSpeechRate(0.5); // flutter_tts Android: 0.5 = engine rate 1.0
          for (final k in keys) {
            final short = e.split('.').last;
            final path = '${out.path}/${short}_${loc}_$k.wav';
            final sw = Stopwatch()..start();
            final r = await tts.synthesizeToFile(texts[k]!, path, true).timeout(const Duration(seconds: 60), onTimeout: () => 'timeout');
            sw.stop();
            final f = File(path);
            await Future.delayed(const Duration(milliseconds: 300));
            if (!f.existsSync() || f.lengthSync() < 100) {
              info['runs'].add({'locale': loc, 'voice': name, 'text': k, 'result': r, 'error': 'no file'});
              say('$short $loc $k: NO FILE (r=$r)');
              continue;
            }
            final w = wavInfo(f);
            final words = texts[k]!.split(RegExp(r'\s+')).length;
            final run = {
              'locale': loc, 'voice': name, 'network_required': v['network_required'], 'text': k, 'words': words,
              'synth_ms': sw.elapsedMilliseconds, 'audio_s': double.parse(w.seconds.toStringAsFixed(2)),
              'rtf': double.parse((sw.elapsedMilliseconds / 1000 / w.seconds).toStringAsFixed(3)),
              'wpm': double.parse((words / w.seconds * 60).toStringAsFixed(1)),
              'bytes': f.lengthSync(), 'mb_per_min': double.parse((f.lengthSync() / w.seconds * 60 / 1e6).toStringAsFixed(2)),
              'sample_rate': w.rate, 'bits': w.bits, 'channels': w.channels,
            };
            info['runs'].add(run);
            files.add(path);
            say('$short $loc $k: ${run['audio_s']}s audio in ${run['synth_ms']}ms (rtf ${run['rtf']}, ${run['wpm']} wpm, ${run['sample_rate']}Hz)');
          }
        }
        // long input: what happens just over the limit
        if (maxLen is int && maxLen > 0 && maxLen < 20000) {
          final long = List.filled((maxLen ~/ 50) + 4, 'This sentence is filler text for the limit test. ').join();
          final path = '${out.path}/${e.split('.').last}_overlimit.wav';
          final r = await tts.synthesizeToFile(long, path, true).timeout(const Duration(seconds: 20), onTimeout: () => 'timeout');
          info['over_limit'] = {'chars': long.length, 'result': r, 'file': File(path).existsSync() ? File(path).lengthSync() : 0};
        }
        per[e] = info;
      }
      report['per_engine'] = per;
      File('${out.path}/report.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(report));
      setState(() => status = 'done: ${out.path}/report.json');
      say('REPORT WRITTEN');
    } catch (e, s) {
      say('ERROR $e\n$s');
      File('${out.path}/report.json').writeAsStringSync(jsonEncode({...report, 'error': '$e'}));
    }
  }

  Future<void> playAll() async {
    final src = ConcatenatingAudioSource(children: [
      for (final (i, f) in files.indexed)
        AudioSource.file(f, tag: MediaItem(id: '$i', title: f.split('/').last, album: 'TTS spike')),
    ]);
    await player.setAudioSource(src);
    player.play();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(status, style: const TextStyle(fontSize: 13))),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          Row(children: [
            ElevatedButton(key: const Key('play-all'), onPressed: files.isEmpty ? null : playAll, child: const Text('Play all')),
            const SizedBox(width: 8),
            ElevatedButton(onPressed: player.stop, child: const Text('Stop')),
          ]),
          for (final f in files)
            ListTile(dense: true, title: Text(f.split('/').last), onTap: () async {
              await player.setAudioSource(AudioSource.file(f, tag: MediaItem(id: f, title: f.split('/').last)));
              player.play();
            }),
          const Divider(),
          for (final l in log) Text(l, style: const TextStyle(fontSize: 11)),
        ]),
      );
}
