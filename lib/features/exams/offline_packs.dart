import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/study_only.dart';
import '../../core/net/api_error.dart';
import '../../core/offline/offline_extras.dart';
import '../streak/streak_api.dart';
import 'engine/engine.dart';
import 'exam_api.dart';
import 'flashcards.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// Offline exam packs: a subject's question-bank topics saved on the phone, so quick practice, pop
/// quizzes and mocks (when all their subjects are saved) work without a connection. Attempts made
/// offline wait in [PendingAttempts] and upload later with their real finish time.
///
/// Files: `<app documents>/exam_packs/<slug>.json` = {subject, saved_at, topics: {slug: [question]}}.
const packQuestionsPerTopic = 40;

class PackInfo {
  const PackInfo({required this.subject, required this.savedAt, required this.questions, required this.bytes});

  final String subject;
  final DateTime savedAt;
  final int questions;
  final int bytes;
}

class OfflinePacks {
  OfflinePacks._();
  static final instance = OfflinePacks._();

  final _cache = <String, Map<String, List<Question>>>{}; // subject -> topic slug -> questions

  Future<Directory> _dir() async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/exam_packs');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  Future<File> _file(String subject) async => File('${(await _dir()).path}/${topicSlug(subject)}.json');

  Future<List<PackInfo>> list() async {
    final out = <PackInfo>[];
    for (final f in (await _dir()).listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        final topics = Map<String, dynamic>.from(j['topics'] as Map);
        out.add(PackInfo(
          subject: '${j['subject']}',
          savedAt: DateTime.tryParse('${j['saved_at']}')?.toLocal() ?? DateTime.now(),
          questions: topics.values.fold(0, (n, l) => n + (l as List).length),
          bytes: await f.length(),
        ));
      } catch (e) {
        debugPrint('dropping unreadable pack ${f.path}: $e');
        f.deleteSync();
      }
    }
    out.sort((a, b) => a.subject.compareTo(b.subject));
    return out;
  }

  /// Downloads every topic of [subject] ([packQuestionsPerTopic] each). [onProgress] gets 0..1.
  Future<PackInfo> download(ExamApi api, String subject, {void Function(double)? onProgress}) async {
    final topics = subjectGroups[subject] ?? const [];
    if (topics.isEmpty) throw ApiException(tr('Unknown subject {subject}', {'subject': subject}));
    final out = <String, List<Map<String, dynamic>>>{};
    var done = 0;
    for (final t in topics) {
      final slug = topicSlug(t);
      final qs = await api.sample(slug, packQuestionsPerTopic); // network errors propagate: nothing saved
      out[slug] = [for (final q in qs) q.toJson()];
      onProgress?.call(++done / topics.length);
    }
    if (out.values.every((l) => l.isEmpty)) throw ApiException(tr('No questions found for {subject}', {'subject': subject}));
    final f = await _file(subject);
    await f.writeAsString(jsonEncode({'subject': subject, 'saved_at': DateTime.now().toUtc().toIso8601String(), 'topics': out}));
    _cache.remove(subject);
    await OfflineExtras.keep([for (final l in out.values) for (final q in l) Question.fromJson(q)]);
    return (await list()).firstWhere((p) => p.subject == subject);
  }

  Future<void> remove(String subject) async {
    final f = await _file(subject);
    if (f.existsSync()) f.deleteSync();
    _cache.remove(subject);
  }

  Future<Map<String, List<Question>>?> _load(String subject) async {
    if (_cache.containsKey(subject)) return _cache[subject];
    final f = await _file(subject);
    if (!f.existsSync()) return null;
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final topics = {
        for (final e in Map<String, dynamic>.from(j['topics'] as Map).entries)
          e.key: [for (final q in e.value as List) Question.fromJson(Map<String, dynamic>.from(q as Map))],
      };
      return _cache[subject] = topics;
    } catch (e) {
      debugPrint('unreadable pack $subject: $e');
      return null;
    }
  }

  /// [count] random questions of a topic from any saved pack, or null if no pack has the topic.
  Future<List<Question>?> sampleOffline(String slug, int count, [Random? rng]) async {
    for (final subject in subjectGroups.keys) {
      if (!(subjectGroups[subject]!.map(topicSlug).contains(slug))) continue;
      final pack = await _load(subject);
      final qs = pack?[slug];
      if (qs == null) continue;
      return (List<Question>.of(qs)..shuffle(rng ?? Random())).take(count).toList();
    }
    return null;
  }

  Future<bool> has(String subject) async => (await _file(subject)).existsSync();

  /// Every saved question (for back-filling figures and translations of packs saved before those were kept).
  Future<List<Question>> allQuestions() async => [
        for (final p in await list())
          for (final l in (await _load(p.subject))?.values ?? const <List<Question>>[]) ...l,
      ];
}

/// The question sampler exams use: the server, falling back to a saved pack when the phone is offline
/// (or the server is unreachable). Other errors still surface.
TopicSampler offlineAwareSampler(ExamApi api) => (slug, count) async {
      try {
        return await api.sample(slug, count);
      } catch (e) {
        if (!ApiException.from(e).isNetwork) rethrow;
        final local = await OfflinePacks.instance.sampleOffline(slug, count);
        if (local == null) rethrow;
        return local;
      }
    };

final offlinePacksProvider = FutureProvider.autoDispose<List<PackInfo>>((ref) => OfflinePacks.instance.list());

// --- attempts finished offline -------------------------------------------------------------------------

class _Pending {
  const _Pending(this.examId, this.result, this.maxScore, this.takenAt, this.clientId);

  factory _Pending.fromJson(Map<String, dynamic> j) {
    final takenAt = DateTime.parse('${j['taken_at']}');
    return _Pending(
      j['exam_id'] as String?,
      ExamResult.fromJson(Map<String, dynamic>.from(j['result'] as Map)),
      (j['max_score'] as num).toDouble(),
      takenAt,
      // Saved before client ids: a stable one from the finish time, so retries still match each other.
      j['client_id'] as String? ?? _legacyId(takenAt),
    );
  }

  static String _legacyId(DateTime t) {
    final h = t.toUtc().microsecondsSinceEpoch.toRadixString(16).padLeft(32, '0');
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-4${h.substring(13, 16)}-8${h.substring(17, 20)}-${h.substring(20)}';
  }

  final String? examId;
  final ExamResult result;
  final double maxScore;
  final DateTime takenAt;
  final String clientId;

  Map<String, dynamic> toJson() => {
        'client_id': clientId,
        'exam_id': examId,
        'result': result.toJson(),
        'max_score': maxScore,
        'taken_at': takenAt.toUtc().toIso8601String(),
      };
}

/// Attempts that couldn't be saved (no connection). Uploaded on launch/resume and after the next
/// successful save; the server counts each one on the day it was taken (`taken_at`, up to 7 days).
class PendingAttempts {
  PendingAttempts._();
  static final instance = PendingAttempts._();

  /// Studying without an account keeps its results apart: they never upload and go when that mode ends.
  static String get _key => StudyOnly.active ? StudyOnly.attemptsKey : 'pending_attempts_v1';
  static const _guestKeep = 20;

  /// Bumped by every flush that uploaded something, whoever started it (launch, resume, the streak, a fresh save):
  /// the shell refreshes the history and says so.
  final uploaded = ValueNotifier<int>(0);

  Future<List<_Pending>> _read() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return [];
    try {
      return [for (final j in jsonDecode(raw) as List) _Pending.fromJson(Map<String, dynamic>.from(j as Map))];
    } catch (e) {
      debugPrint('dropping unreadable pending attempts: $e');
      return [];
    }
  }

  Future<void> _write(List<_Pending> l) async {
    final p = await SharedPreferences.getInstance();
    l.isEmpty ? await p.remove(_key) : await p.setString(_key, jsonEncode([for (final x in l) x.toJson()]));
  }

  Future<int> get count async => (await _read()).length;

  static String _idOf(_Pending p) => 'pending:${p.takenAt.microsecondsSinceEpoch}';

  /// Their results, newest first (the flashcards of studying without an account).
  Future<List<ExamResult>> results() async => [for (final p in (await _read()).reversed) p.result];

  /// Waiting attempts as history rows (newest first); their ids start with `pending:`.
  Future<List<AttemptSummary>> summaries() async => [
        for (final p in (await _read()).reversed)
          AttemptSummary(
            id: _idOf(p),
            examId: p.examId,
            title: p.result.examName,
            score: p.result.score,
            maxScore: p.maxScore,
            accuracy: p.result.accuracy,
            totalQuestions: p.result.totalQuestions,
            totalTimeSeconds: p.result.totalTimeTaken.round(),
            takenAt: p.takenAt.toLocal(),
          ),
      ];

  /// A waiting attempt by its `pending:` id, for review before it uploads.
  Future<Attempt?> find(String id) async {
    for (final s in await summaries()) {
      if (s.id != id) continue;
      final p = (await _read()).firstWhere((p) => _idOf(p) == id);
      return Attempt(s, p.result);
    }
    return null;
  }

  /// Drops a waiting attempt (deleted before it uploaded).
  Future<void> remove(String id) async => _write([for (final p in await _read()) if (_idOf(p) != id) p]);

  /// [clientId]: the id the first (failed) save used, so a save that did reach the server isn't stored twice.
  Future<void> add(String? examId, ExamResult result, double maxScore, DateTime takenAt, {String? clientId}) async {
    final all = [...await _read(), _Pending(examId, result, maxScore, takenAt, clientId ?? newAttemptClientId())];
    if (StudyOnly.active) {
      await StudyOnly.markStudied();
      await Flashcards.instance.missedAgain(result);
    }
    await _write(StudyOnly.active && all.length > _guestKeep ? all.sublist(all.length - _guestKeep) : all);
  }

  Future<void>? _flushing;

  /// Uploads what's waiting, oldest first; stops at the first network error. Returns how many went up.
  Future<int> flush(ExamApi api, {StreakController? streak}) async {
    if (StudyOnly.active) return 0;
    if (_flushing != null) {
      await _flushing;
      return 0;
    }
    var sent = 0;
    final run = () async {
      final list = await _read();
      while (list.isNotEmpty) {
        final p = list.first;
        try {
          final saved = await api.saveAttempt(p.examId, p.result, p.maxScore, takenAt: p.takenAt, clientId: p.clientId);
          if (saved.streak != null) streak?.apply(saved.streak!);
        } catch (e) {
          if (ApiException.from(e).isNetwork) break; // still offline: try later
          debugPrint('dropping a pending attempt the server refused: $e');
        }
        list.removeAt(0);
        sent++;
        await _write(list);
      }
    }();
    _flushing = run;
    try {
      await run;
    } finally {
      _flushing = null;
    }
    if (sent > 0) uploaded.value += sent;
    return sent;
  }
}
