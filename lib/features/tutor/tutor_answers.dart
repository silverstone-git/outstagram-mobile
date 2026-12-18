import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/tr.dart';
import '../streak/streak_reminders.dart';
import 'models.dart';
import 'tutor_api.dart';
import 'tutor_chat_screen.dart' show tutorPath;

/// An AI tutor answer (GET /me/tutor-answers, the last 3 days). Answers keep being written after the student
/// leaves the chat; the ones they haven't read yet show in Activity and raise one local notification each.
class TutorAnswer {
  const TutorAnswer({
    required this.id,
    required this.attemptId,
    required this.questionId,
    required this.examTitle,
    required this.question,
    required this.preview,
    this.at,
  });

  factory TutorAnswer.fromJson(Map<String, dynamic> j) => TutorAnswer(
    id: (j['id'] as num).toInt(),
    attemptId: '${j['attempt_id']}',
    questionId: '${j['question_id']}',
    examTitle: '${j['exam_title'] ?? ''}',
    question: '${j['question'] ?? ''}',
    preview: '${j['preview'] ?? ''}',
    at: parseServerTime(j['at']),
  );

  final int id;
  final String attemptId;
  final String questionId;
  final String examTitle;
  final String question;
  final String preview;
  final DateTime? at;

  String get route => tutorPath(attemptId, questionId);
}

const _seenKey = 'tutor_answers_seen_v1'; // read: shown on screen as it streamed, or its chat was opened
const _notifiedKey = 'tutor_answers_notified_v1';
const _notificationBase = 10300; // + answer id % 1000; outside the follow-request/nudge/appeal/streak ranges

/// Which answers this phone has shown or notified about (SharedPreferences, the latest 300 ids).
abstract final class TutorAnswerMarks {
  static Future<Set<String>> _get(String key) async =>
      ((await SharedPreferences.getInstance()).getStringList(key) ?? const []).toSet();

  static Future<void> _add(String key, Iterable<int> ids) async {
    final prefs = await SharedPreferences.getInstance();
    final list = [...?prefs.getStringList(key), for (final i in ids) '$i'];
    final unique = list.toSet().toList();
    await prefs.setStringList(key, unique.length > 300 ? unique.sublist(unique.length - 300) : unique);
  }

  static Future<void> seen(Iterable<int> ids) => _add(_seenKey, ids);

  /// The answer finished while its chat was closed: tell the student now (the stream is still running in the app).
  static Future<void> notifyReady({required int id, required String route, String? question}) async {
    try {
      final done = await _get(_notifiedKey);
      if (done.contains('$id') || (await _get(_seenKey)).contains('$id')) return;
      await _add(_notifiedKey, [id]);
      await StreakReminders.instance.showNow(
        _notificationBase + id % 1000,
        title: tr('✨ Your AI tutor answered'),
        body: (question == null || question.isEmpty) ? tr('Tap to read the answer.') : _short(question),
        route: route,
      );
    } catch (e) {
      debugPrint('tutor answer notification skipped: $e');
    }
  }
}

String _short(String s) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'[$*#`]'), '').trim();
  return t.length > 90 ? '${t.substring(0, 89)}…' : t;
}

/// Unread answers (Activity). Refreshed by [TutorAnswersPoller] while the app is open, and on resume.
final tutorAnswersProvider = AsyncNotifierProvider<TutorAnswersNotifier, List<TutorAnswer>>(TutorAnswersNotifier.new);

class TutorAnswersNotifier extends AsyncNotifier<List<TutorAnswer>> {
  @override
  Future<List<TutorAnswer>> build() => _fetch();

  Future<List<TutorAnswer>> _fetch() async {
    final all = await ref.read(tutorApiProvider).recentAnswers();
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('${_seenKey}_init') ?? false)) {
      // first run on this phone (or after the update): everything already there counts as read
      await TutorAnswerMarks.seen(all.map((a) => a.id));
      await prefs.setBool('${_seenKey}_init', true);
      return const [];
    }
    final seen = await TutorAnswerMarks._get(_seenKey);
    final unread = [
      for (final a in all)
        if (!seen.contains('${a.id}')) a,
    ];
    for (final a in unread.take(3)) {
      unawaited(TutorAnswerMarks.notifyReady(id: a.id, route: a.route, question: a.question));
    }
    return unread;
  }

  Future<void> reload() async {
    try {
      state = AsyncData(await _fetch());
    } catch (e, st) {
      if (!state.hasValue) state = AsyncError(e, st);
    }
  }

  /// The student opened these answers' chat: drop them from Activity.
  Future<void> markRead(Iterable<int> ids) async {
    final s = ids.toSet();
    if (s.isEmpty) return;
    await TutorAnswerMarks.seen(s);
    final cur = state.value;
    if (cur != null && cur.any((a) => s.contains(a.id))) {
      state = AsyncData([
        for (final a in cur)
          if (!s.contains(a.id)) a,
      ]);
    }
  }
}

/// Polls [tutorAnswersProvider] once a minute while the app is in the foreground (started by the tab shell).
class TutorAnswersPoller {
  TutorAnswersPoller(this._reload);

  final Future<void> Function() _reload;
  Timer? _timer;

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _reload());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
