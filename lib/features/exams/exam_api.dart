import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';
import '../../core/offline/offline_extras.dart';
import 'attempt_store.dart';
import '../streak/streak_api.dart';
import 'engine/engine.dart';
import 'offline_library.dart';
import 'offline_packs.dart';
import 'package:outstagram/core/l10n/tr.dart';

final examApiProvider = Provider<ExamApi>((ref) => ExamApi(ref.watch(apiProvider)));

/// A saved attempt (result screen, tutor question header).
final attemptProvider = FutureProvider.autoDispose.family<Attempt, String>(
  (ref, id) => ref.watch(examApiProvider).attempt(id),
);

DateTime _utc(String s) => DateTime.parse(s.endsWith('Z') || s.contains('+') ? s : '${s}Z').toLocal();

class CommunityExam {
  const CommunityExam({required this.id, required this.title, required this.uploadedAt});

  factory CommunityExam.fromJson(Map<String, dynamic> j) => CommunityExam(
    id: '${j['exam_id']}',
    title: '${j['exam_title'] ?? 'Untitled exam'}',
    uploadedAt: j['datetime_uploaded'] is String ? _utc(j['datetime_uploaded'] as String) : null,
  );

  final String id;
  final String title;
  final DateTime? uploadedAt;
}

/// A real past paper (PYQ mode). [keySource] "unofficial" means the answers come from a coaching compilation.
class ReviewStatus {
  const ReviewStatus({
    required this.tracked,
    required this.due,
    this.nextDueAt,
    this.mistakesDue = 0,
    this.equationsDue = 0,
  });

  /// [recall]: GET /me/recall?due=true (Daily Review 2.0 cards), when it answered.
  factory ReviewStatus.fromJson(
    Map<String, dynamic> j, {
    Map<String, dynamic>? recall,
    Map<String, dynamic>? equations,
  }) => ReviewStatus(
    tracked: (j['tracked'] as num?)?.toInt() ?? 0,
    due: (j['due'] as num?)?.toInt() ?? 0,
    nextDueAt: j['next_due_at'] == null ? null : DateTime.tryParse('${j['next_due_at']}Z'.replaceAll('ZZ', 'Z')),
    mistakesDue: (recall?['due'] as num?)?.toInt() ?? 0,
    equationsDue: (equations?['due'] as num?)?.toInt() ?? 0,
  );

  final int tracked;
  final int due;
  final DateTime? nextDueAt;

  /// Missed questions whose recall card is due now (the first half of the daily review).
  final int mistakesDue;

  /// Equation cards (formulas of missed questions + saved equations) due now (Flashcards -> Equations).
  final int equationsDue;
}

class MisconceptionReport {
  const MisconceptionReport({required this.days, required this.answered, required this.mistakes, required this.topics});

  factory MisconceptionReport.fromJson(Map<String, dynamic> j) => MisconceptionReport(
    days: (j['days'] as num?)?.toInt() ?? 90,
    answered: (j['answered'] as num?)?.toInt() ?? 0,
    mistakes: [
      for (final m in (j['misconceptions'] as List? ?? const []))
        if (m is Map) (id: '${m['id']}', count: (m['count'] as num?)?.toInt() ?? 0, label: '${m['label'] ?? m['id']}'),
    ],
    topics: [
      for (final t in (j['weakest_topics'] as List? ?? const []))
        if (t is Map)
          (
            topic: '${t['topic']}',
            correct: (t['correct'] as num?)?.toInt() ?? 0,
            attempted: (t['attempted'] as num?)?.toInt() ?? 0,
            accuracy: (t['accuracy'] as num?)?.toDouble() ?? 0,
          ),
    ],
  );

  final int days;
  final int answered;
  final List<({String id, int count, String label})> mistakes;
  final List<({String topic, int correct, int attempted, double accuracy})> topics;

  bool get isEmpty => mistakes.isEmpty && topics.isEmpty;
}

class PyqPaper {
  const PyqPaper({
    required this.id,
    required this.exam,
    required this.examName,
    required this.year,
    required this.title,
    required this.keySource,
    required this.nQuestions,
    required this.durationMinutes,
  });

  factory PyqPaper.fromJson(Map<String, dynamic> j) => PyqPaper(
    id: '${j['id']}',
    exam: '${j['exam'] ?? ''}',
    examName: '${j['exam_name'] ?? j['exam'] ?? ''}',
    year: (j['year'] as num?)?.toInt() ?? 0,
    title: '${j['title'] ?? j['id']}',
    keySource: '${j['key_source'] ?? 'none'}',
    nQuestions: (j['n_questions'] as num?)?.toInt() ?? 0,
    durationMinutes: (j['duration_minutes'] as num?)?.toInt() ?? 180,
  );

  final String id;
  final String exam;
  final String examName;
  final int year;
  final String title;
  final String keySource;
  final int nQuestions;
  final int durationMinutes;
}

class AttemptSummary {
  const AttemptSummary({
    required this.id,
    required this.examId,
    required this.title,
    required this.score,
    required this.maxScore,
    required this.accuracy,
    required this.totalQuestions,
    required this.totalTimeSeconds,
    required this.takenAt,
    this.streak,
  });

  factory AttemptSummary.fromJson(Map<String, dynamic> j) => AttemptSummary(
    id: '${j['attempt_id']}',
    examId: j['exam_id'] as String?,
    title: '${j['exam_title'] ?? 'Exam'}',
    score: (j['score'] as num?)?.toDouble() ?? 0,
    maxScore: (j['max_score'] as num?)?.toDouble() ?? 0,
    accuracy: (j['accuracy'] as num?)?.toDouble() ?? 0,
    totalQuestions: (j['total_questions'] as num?)?.toInt() ?? 0,
    totalTimeSeconds: (j['total_time_seconds'] as num?)?.toInt() ?? 0,
    takenAt: _utc('${j['datetime_taken']}'),
    streak: j['streak'] is Map ? StreakStatus.fromJson(Map<String, dynamic>.from(j['streak'] as Map)) : null,
  );

  final String id;
  final String? examId;
  final String title;
  final double score;
  final double maxScore;
  final double accuracy;
  final int totalQuestions;
  final int totalTimeSeconds;
  final DateTime takenAt;

  /// Only on a fresh save: the daily streak after this attempt (null if it didn't count).
  final StreakStatus? streak;
}

class Attempt {
  const Attempt(this.summary, this.result, {this.tutorQuestions = const {}});
  final AttemptSummary summary;
  final ExamResult result;

  /// Questions the student asked the AI tutor about (server `tutor_questions`; the review shows a badge).
  final Set<String> tutorQuestions;
}

/// An admin-made exam pattern (outsie `exampreset`), built into a paper by the server.
class ServerPreset {
  const ServerPreset({required this.id, required this.name, required this.description, required this.group,
      required this.durationMinutes});

  factory ServerPreset.fromJson(Map<String, dynamic> j) => ServerPreset(
    id: '${j['preset_id']}',
    name: '${j['name'] ?? ''}',
    description: '${j['description'] ?? ''}',
    group: '${j['group'] ?? ''}',
    durationMinutes: (j['duration_minutes'] as num?)?.toInt() ?? 60,
  );

  final String id;
  final String name;
  final String description;
  final String group;
  final int durationMinutes;
}

class ExamApi {
  ExamApi(this._api);

  final Api _api;

  /// One topic from the question bank (`slug` like `hydrogen_atom`).
  Future<List<Question>> sample(String slug, int count) async => [
    for (final q in await _api.get<List<dynamic>>('/api/question_bank/sample', query: {'topic': slug, 'count': count}))
      Question.fromJson(Map<String, dynamic>.from(q as Map)),
  ];

  /// Server first; a saved offline pack when there's no connection (offline_packs.dart).
  TopicSampler get _sampler => offlineAwareSampler(this);

  Future<ExamConfig> preset(ExamPreset p) => generatePresetExam(p, _sampler);

  Future<ExamConfig> practice(String subject, {int count = 10}) => generatePracticeExam(subject, _sampler, count: count);

  /// Published admin presets (`GET /api/exam_presets`): JEE / NEET / CUET / CBSE full papers and mini mocks.
  Future<List<ServerPreset>> serverPresets() async => [
    for (final e in await _api.get<List<dynamic>>('/api/exam_presets'))
      ServerPreset.fromJson(Map<String, dynamic>.from(e as Map)),
  ];

  /// A preset's paper, sampled by the server (sections may span several subject groups).
  Future<ExamConfig> buildPreset(ServerPreset p) =>
      onlineOr(() => _buildPreset(p), () => OfflineLibrary.instance.paper('preset:${p.id}'));

  Future<ExamConfig> _buildPreset(ServerPreset p) async {
    final d = await _api.get<Map<String, dynamic>>('/api/exam_presets/${Uri.encodeComponent(p.id)}/build');
    final sections = d['sections'] as List? ?? const [];
    final n = sections.fold<int>(0, (a, s) => a + (((s as Map)['questions'] as List?)?.length ?? 0));
    if (n == 0) throw StateError(tr('Questions for this test are still being added. Try a subject practice instead.'));
    return normalizeExamConfig(ExamConfig.fromJson({
      'name': p.name,
      'sections': sections,
      'settings': {
        'timerHours': p.durationMinutes ~/ 60,
        'timerMinutes': p.durationMinutes % 60,
        'shuffleQuestions': true,
        'shuffleOptions': true,
      },
    }));
  }

  /// Quick practice from a whole topic group (`neet_ug_biology`): [count] questions, no negative marking.
  Future<ExamConfig> groupPractice(String group, String title, {int count = 10, int minutes = 15}) async {
    final qs = [
      for (final q in await onlineOr(() => groupSample(group, count), () => OfflineLibrary.instance.sampleGroup(group, count)))
        q.toJson(),
    ];
    if (qs.isEmpty) throw StateError(tr('Questions for {subject} are still being added. Check back soon!', {'subject': title}));
    return normalizeExamConfig(ExamConfig.fromJson({
      'name': tr('{subject} practice', {'subject': title}),
      'sections': [
        {
          'id': 'practice-$group',
          'name': title,
          'questions': qs,
          'marking': {'positive': 1, 'negative': 0},
        },
      ],
      'settings': {'timerMinutes': minutes, 'shuffleQuestions': true, 'shuffleOptions': true},
    }));
  }

  /// The daily streak quiz: 5 questions from the user's subject, 5 minutes, no negative marking.
  Future<ExamConfig> popQuiz(String subject) async {
    final p = await onlineOr(
      () => generatePracticeExam(subject, _sampler, count: 5),
      () async {
        final qs = await QuizStash.instance.sample(subject, 5);
        return qs == null || qs.isEmpty ? null : ExamConfig(name: subject, sections: [
          ExamSection(id: 'practice', name: subject, questions: qs, marking: const Marking(positive: 1, negative: 0)),
        ]);
      },
    );
    return ExamConfig(
      name: tr('Pop quiz · {subject}', {'subject': subject}),
      sections: p.sections,
      settings: const ExamSettings(timerMinutes: 5, shuffleQuestions: true, shuffleOptions: true),
    );
  }

  /// PYQ mode: real past papers, attemptable as set (`GET /pyq/papers`).
  Future<List<PyqPaper>> pyqPapers() async => [
    for (final e in await _api.get<List<dynamic>>('/pyq/papers'))
      PyqPaper.fromJson(Map<String, dynamic>.from(e as Map)),
  ];

  /// One past paper as an exam config with the paper's own sections and marking.
  Future<ReviewStatus> reviewStatus() async {
    final recall = _api
        .get<Map<String, dynamic>>('/me/recall', query: {'due': true, 'kind': 'question', 'limit': 1})
        .then<Map<String, dynamic>?>((v) => v)
        .catchError((Object _) => null);
    final equations = _api
        .get<Map<String, dynamic>>('/me/recall', query: {'due': true, 'kind': 'equation', 'limit': 1})
        .then<Map<String, dynamic>?>((v) => v)
        .catchError((Object _) => null);
    final st = await _api.get<Map<String, dynamic>>('/me/review/status');
    return ReviewStatus.fromJson(st, recall: await recall, equations: await equations);
  }

  /// Daily Review 2.0 (`mix=v2`, docs/review-mix.md): half due recall cards (missed questions, re-attempted; the
  /// saved attempt moves their schedule on the server), half opportunity questions. Cold start = Phase 5 review.
  Future<ExamConfig> reviewSession({int n = 20}) async {
    final d = await _api.get<Map<String, dynamic>>('/me/review', query: {'n': n, 'mix': 'v2'});
    final cfg = Map<String, dynamic>.from(d['config'] as Map);
    final count = [
      for (final s in (cfg['sections'] as List? ?? const [])) ...((s as Map)['questions'] as List? ?? const []),
    ].length;
    if (count == 0) throw StateError(tr('No verified questions to review yet'));
    return normalizeExamConfig(ExamConfig.fromJson(cfg));
  }

  /// Up to 100 random questions of a topic group (`neet_ug_biology`).
  Future<List<Question>> groupSample(String group, int count) async => [
    for (final q in await _api.get<List<dynamic>>('/api/question_bank/group_sample', query: {'group': group, 'count': count}))
      Question.fromJson(Map<String, dynamic>.from(q as Map)),
  ];

  Future<ExamConfig> pyqPaper(String id) =>
      onlineOr(() => _pyqPaper(id), () => OfflineLibrary.instance.paper('pyq:$id'));

  Future<ExamConfig> _pyqPaper(String id) async {
    final d = await _api.get<Map<String, dynamic>>('/pyq/papers/${Uri.encodeComponent(id)}', query: {'written': true});
    return normalizeExamConfig(ExamConfig.fromJson(Map<String, dynamic>.from(d['config'] as Map)));
  }

  Future<List<CommunityExam>> communityExams({int page = 1}) async => [
    for (final e in await _api.get<List<dynamic>>('/pariksha', query: {'page': page}))
      CommunityExam.fromJson(Map<String, dynamic>.from(e as Map)),
  ];

  /// A community exam. Newer ones carry `sections`; older ones only `exam_json_str` (a question list
  /// or a full config).
  Future<ExamConfig> communityExam(String id) =>
      onlineOr(() => _communityExam(id), () => OfflineLibrary.instance.paper('community:$id'));

  Future<ExamConfig> _communityExam(String id) async {
    final d = await _api.get<Map<String, dynamic>>('/pariksha/$id');
    final title = '${d['exam_title'] ?? 'Exam'}';
    final sections = d['sections'];
    if (sections is List && sections.isNotEmpty) {
      // Sectioned exams keep their settings (timer, shuffling) in exam_json_str.
      Object? settings;
      try {
        final j = jsonDecode('${d['exam_json_str'] ?? 'null'}');
        if (j is Map && j['settings'] is Map) settings = j['settings'];
      } catch (_) {
        // legacy free text
      }
      return normalizeExamConfig(ExamConfig.fromJson({'name': title, 'sections': sections, 'settings': ?settings}));
    }
    final parsed = jsonDecode('${d['exam_json_str'] ?? '[]'}');
    final json = parsed is List
        ? {'name': title, 'questions': parsed}
        : {'name': title, ...(parsed as Map<String, dynamic>)};
    return normalizeExamConfig(ExamConfig.fromJson(json));
  }

  /// [takenAt]: for attempts finished offline and uploaded later (the server keeps up to 7 days back).
  /// The saved attempt is kept on the phone too ([AttemptStore]), so its review opens offline later.
  /// [clientId]: made once per finished exam ([newAttemptClientId]); the server stores the attempt under it, so
  /// re-sending after a lost response returns the stored attempt instead of saving (and counting) it twice.
  Future<AttemptSummary> saveAttempt(String? examId, ExamResult result, double maxScore,
      {DateTime? takenAt, String? clientId}) async {
    final raw = await _api.post<Map<String, dynamic>>(
      '/exam-attempts',
      data: {
        'exam_id': examId,
        'exam_title': result.examName,
        'score': result.score,
        'max_score': maxScore,
        'accuracy': result.accuracy,
        'total_questions': result.totalQuestions,
        'total_time_seconds': result.totalTimeTaken.round(),
        'result': result.toJson(),
        if (takenAt != null) 'taken_at': takenAt.toUtc().toIso8601String(),
        'client_id': ?clientId,
      },
    );
    final saved = AttemptSummary.fromJson(raw);
    unawaited(AttemptStore.instance.putDetail(saved.id, {...raw..remove('streak')..remove('purple_update'), 'result': result.toJson()}));
    return saved;
  }

  /// The learning path (GET /me/path): the track's subjects as units of chapter nodes with stars.
  Future<Map<String, dynamic>> learningPath(String track) =>
      _api.get<Map<String, dynamic>>('/me/path', query: {'track': track});

  /// One path lesson (5 MCQs of a chapter) or checkpoint (8 mixed MCQs): GET /me/path/lesson.
  Future<ExamConfig> pathLesson(List<int> topicIds) async {
    final d = await _api.get<Map<String, dynamic>>('/me/path/lesson', query: {'topics': topicIds.join(',')});
    return normalizeExamConfig(ExamConfig.fromJson(Map<String, dynamic>.from(d['config'] as Map)));
  }

  /// Phase 4: the student's repeated named mistakes and weakest topics (GET /me/misconceptions).
  Future<MisconceptionReport> myMisconceptions({int days = 90}) async =>
      MisconceptionReport.fromJson(await _api.get<Map<String, dynamic>>('/me/misconceptions', query: {'days': days}));

  /// Page 1 is kept on the phone and shown offline (with attempts still waiting to upload on top, see
  /// [attemptsWithPending]).
  Future<List<AttemptSummary>> attempts({int page = 1}) async {
    List<dynamic> raw;
    if (page == 1) {
      raw = await onlineOr(() async {
        final l = await _api.get<List<dynamic>>('/exam-attempts', query: {'page': 1});
        unawaited(AttemptStore.instance.putList(l));
        return l;
      }, AttemptStore.instance.list);
    } else {
      raw = await _api.get<List<dynamic>>('/exam-attempts', query: {'page': page});
    }
    return [for (final a in raw) AttemptSummary.fromJson(Map<String, dynamic>.from(a as Map))];
  }

  /// Saves the newest attempts' reviews (with their figures and translations) for offline use.
  /// Once per app run; only attempts not saved yet are fetched.
  static bool _synced = false;
  Future<void> keepRecentOffline(List<AttemptSummary> recent) async {
    if (_synced) return;
    _synced = true;
    try {
      final qs = <Question>[];
      for (final a in recent.where((a) => !a.id.startsWith('pending:')).take(20)) {
        if (await AttemptStore.instance.has(a.id)) continue;
        qs.addAll((await attempt(a.id)).result.originalQuestions);
      }
      await OfflineExtras.keep(qs);
    } catch (e) {
      debugPrint('keeping attempts offline: $e');
      _synced = false; // try again next time
    }
  }

  /// Removes one attempt from the history (its review chat and saved answers go with it).
  Future<void> deleteAttempt(String id) async {
    if (id.startsWith('pending:')) return PendingAttempts.instance.remove(id);
    await _api.delete<dynamic>('/exam-attempts/$id');
    await AttemptStore.instance.remove(id);
  }

  /// One attempt: from the server (and kept on the phone), else the saved copy; `pending:` ids are attempts
  /// finished offline that haven't uploaded yet.
  Future<Attempt> attempt(String id) async {
    if (id.startsWith('pending:')) {
      final p = await PendingAttempts.instance.find(id);
      if (p == null) throw ApiException(tr('This attempt has been uploaded. Find it in Your attempts.'));
      return p;
    }
    final d = await onlineOr(() async {
      final d = await _api.get<Map<String, dynamic>>('/exam-attempts/$id');
      unawaited(AttemptStore.instance.putDetail(id, d));
      return d;
    }, () => AttemptStore.instance.detail(id));
    return Attempt(
      AttemptSummary.fromJson(d),
      ExamResult.fromJson(Map<String, dynamic>.from(d['result'] as Map)),
      tutorQuestions: {for (final q in (d['tutor_questions'] as List? ?? const [])) '$q'},
    );
  }
}

/// A random v4 UUID for `client_id` on POST /exam-attempts.
String newAttemptClientId() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}
