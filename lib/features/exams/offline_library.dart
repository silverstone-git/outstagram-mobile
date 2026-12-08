import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/net/api_error.dart';
import '../../core/offline/offline_extras.dart';
import 'engine/engine.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// More offline content next to the PG subject packs ([OfflinePacks]):
///  * `group` – a pool of questions from a school topic group (`neet_ug_biology`), so "Practise a subject"
///    and scheduled exams work offline. Several `group_sample` calls of 100, de-duplicated.
///  * `paper` – a whole exam saved as it is (mock test, past paper, community exam), to take offline.
///
/// Files: `<app documents>/exam_packs/library/<kind>__<ref>.json` =
///   {kind, ref, title, saved_at, questions: [..]} (group) or {.., config: ExamConfig json} (paper).
const groupPoolTarget = 300;
const _groupCalls = 4;

class SavedItem {
  const SavedItem({required this.kind, required this.ref, required this.title, required this.savedAt,
      required this.questions, required this.bytes});

  final String kind; // group | paper
  final String ref; // topic group, or paper id (`pyq:<id>`, `preset:<id>`, `community:<id>`)
  final String title;
  final DateTime savedAt;
  final int questions;
  final int bytes;

  String get key => '${kind}__$ref';
}

class OfflineLibrary {
  OfflineLibrary._();
  static final instance = OfflineLibrary._();

  final _groups = <String, List<Question>>{};

  Future<Directory> _dir() async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/exam_packs/library');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  static String _safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9_.:-]'), '_').replaceAll(':', '~');

  Future<File> _file(String kind, String ref) async => File('${(await _dir()).path}/${kind}__${_safe(ref)}.json');

  Future<List<SavedItem>> list() async {
    final out = <SavedItem>[];
    for (final f in (await _dir()).listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        final n = j['kind'] == 'group'
            ? (j['questions'] as List).length
            : [for (final s in ((j['config'] as Map)['sections'] as List? ?? const [])) ...((s as Map)['questions'] as List? ?? const [])]
                .length;
        out.add(SavedItem(
          kind: '${j['kind']}',
          ref: '${j['ref']}',
          title: '${j['title']}',
          savedAt: DateTime.tryParse('${j['saved_at']}')?.toLocal() ?? DateTime.now(),
          questions: n,
          bytes: await f.length(),
        ));
      } catch (e) {
        debugPrint('dropping unreadable saved exam ${f.path}: $e');
        f.deleteSync();
      }
    }
    out.sort((a, b) => a.title.compareTo(b.title));
    return out;
  }

  /// Saves up to [groupPoolTarget] questions of a topic group. [sample] is `group_sample` (max 100 per call).
  Future<void> saveGroup(String group, String title, Future<List<Question>> Function(int count) sample,
      {void Function(double)? onProgress}) async {
    final seen = <String>{};
    final pool = <Map<String, dynamic>>[];
    for (var i = 0; i < _groupCalls && pool.length < groupPoolTarget; i++) {
      final qs = await sample(100); // network errors propagate: nothing saved
      var fresh = 0;
      for (final q in qs) {
        final id = q.id.isEmpty ? jsonEncode(q.toJson()).hashCode.toString() : q.id;
        if (seen.add(id)) {
          pool.add(q.toJson());
          fresh++;
        }
      }
      onProgress?.call((i + 1) / _groupCalls);
      if (qs.length < 100 || fresh < 10) break; // the group is small: we have (nearly) all of it
    }
    if (pool.isEmpty) throw ApiException(tr('Questions for {subject} are still being added. Check back soon!', {'subject': title}));
    await _write('group', group, title, {'questions': pool});
    _groups.remove(group);
    await OfflineExtras.keep([for (final q in pool) Question.fromJson(q)]);
  }

  Future<void> savePaper(String ref, String title, ExamConfig config) async {
    await _write('paper', ref, title, {'config': config.toJson()});
    await OfflineExtras.keep(OfflineExtras.ofConfig(config));
  }

  Future<void> _write(String kind, String ref, String title, Map<String, dynamic> body) async {
    final f = await _file(kind, ref);
    await f.writeAsString(jsonEncode(
        {'kind': kind, 'ref': ref, 'title': title, 'saved_at': DateTime.now().toUtc().toIso8601String(), ...body}));
  }

  Future<void> remove(String kind, String ref) async {
    final f = await _file(kind, ref);
    if (f.existsSync()) f.deleteSync();
    _groups.remove(ref);
  }

  Future<bool> has(String kind, String ref) async => (await _file(kind, ref)).existsSync();

  /// [count] random questions from a saved group, or null if it isn't saved.
  Future<List<Question>?> sampleGroup(String group, int count, [Random? rng]) async {
    var pool = _groups[group];
    if (pool == null) {
      final f = await _file('group', group);
      if (!f.existsSync()) return null;
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        pool = _groups[group] = [for (final q in j['questions'] as List) Question.fromJson(Map<String, dynamic>.from(q as Map))];
      } catch (_) {
        return null;
      }
    }
    return (List<Question>.of(pool)..shuffle(rng ?? Random())).take(count).toList();
  }

  /// Every saved question, groups and papers (see [OfflinePacks.allQuestions]).
  Future<List<Question>> allQuestions() async {
    final out = <Question>[];
    for (final it in await list()) {
      if (it.kind == 'group') {
        out.addAll(await sampleGroup(it.ref, 1 << 20) ?? const []);
      } else {
        final c = await paper(it.ref);
        if (c != null) out.addAll(OfflineExtras.ofConfig(c));
      }
    }
    return out;
  }

  /// A saved paper, or null.
  Future<ExamConfig?> paper(String ref) async {
    final f = await _file('paper', ref);
    if (!f.existsSync()) return null;
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return normalizeExamConfig(ExamConfig.fromJson(Map<String, dynamic>.from(j['config'] as Map)));
    } catch (_) {
      return null;
    }
  }
}

/// Runs [online]; when the phone is offline (or the server unreachable) uses [offline] instead, if it has something.
Future<T> onlineOr<T>(Future<T> Function() online, Future<T?> Function() offline) async {
  try {
    return await online();
  } catch (e) {
    if (!ApiException.from(e).isNetwork) rethrow;
    final local = await offline();
    if (local == null) rethrow;
    return local;
  }
}

final offlineLibraryProvider = FutureProvider.autoDispose<List<SavedItem>>((ref) => OfflineLibrary.instance.list());

/// A small pool of questions for the daily pop quiz in the user's quiz subject, refreshed online every few days,
/// so the streak can be kept without a connection even when no pack is saved.
/// File: `<app documents>/exam_packs/quiz/<subject slug>.json` = {subject, saved_at, questions}.
class QuizStash {
  QuizStash._();
  static final instance = QuizStash._();
  static const size = 40;
  static const maxAge = Duration(days: 3);

  Future<File> _file(String subject) async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/exam_packs/quiz');
    if (!d.existsSync()) d.createSync(recursive: true);
    return File('${d.path}/${topicSlug(subject)}.json');
  }

  /// Fetches a fresh pool when there's none or it's older than [maxAge]. [build] samples [size] questions.
  /// Returns the new questions (null: still fresh), so the caller can save their figures and translations.
  Future<List<Question>?> refresh(String subject, Future<List<Question>> Function(int count) build) async {
    final f = await _file(subject);
    if (f.existsSync() && DateTime.now().difference(f.lastModifiedSync()) < maxAge) return null;
    final qs = await build(size);
    if (qs.isEmpty) return null;
    await f.writeAsString(jsonEncode({
      'subject': subject,
      'saved_at': DateTime.now().toUtc().toIso8601String(),
      'questions': [for (final q in qs) q.toJson()],
    }));
    await OfflineExtras.keep(qs);
    return qs;
  }

  Future<List<Question>?> sample(String subject, int count, [Random? rng]) async {
    final f = await _file(subject);
    if (!f.existsSync()) return null;
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final qs = [for (final q in j['questions'] as List) Question.fromJson(Map<String, dynamic>.from(q as Map))];
      return (qs..shuffle(rng ?? Random())).take(count).toList();
    } catch (_) {
      return null;
    }
  }
}
