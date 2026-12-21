import '../exams/exam_session.dart';
import '../tutor/models.dart';
import 'streak_api.dart';
import 'streak_reminders.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// "Your exam ends soon" / "Time's up" while you're away from a running exam (backgrounded, or
/// "Save and exit"). The exam clock keeps running, like a real exam hall.
abstract final class ExamAlerts {
  static const _soonId = 7200;
  static const _upId = 7201;
  static const route = '/exams'; // the Exams tab shows "Resume" (or auto-submits when time is up)

  static Future<void> scheduleFor(ExamSession s) async {
    final r = StreakReminders.instance;
    final end = DateTime.fromMillisecondsSinceEpoch(s.startedAtMs + s.totalSeconds * 1000);
    final name = s.config.name;
    final left = s.answeredCount;
    if (s.totalSeconds > 600) {
      await r.alertAt(
        _soonId,
        end.subtract(const Duration(minutes: 5)),
        title: tr('⏳ About 5 minutes left: {name}', {'name': name}),
        body: tr('The clock kept running while you were away. You\'ve answered {left} of {p0}.', {'left': left, 'p0': s.questions.length}),
        route: route,
        exactOnly: true, // inexact alarms came up to ~20 min late in QA (2026-11-25)
      );
    }
    await r.alertAt(
      _upId,
      end,
      title: tr('⏰ Time\'s up: {name}', {'name': name}),
      body: tr('Open the app to submit it and see your score.'),
      route: route,
    );
  }

  static Future<void> cancel() async {
    await StreakReminders.instance.cancelAlert(_soonId);
    await StreakReminders.instance.cancelAlert(_upId);
  }
}

/// "Your weekly recap is ready" (docs/podcast.md P3): next Monday 09:00 local, but only when the student practised
/// in the current ISO week (the server builds the recap from the last 7 days on first open) and has reminders on.
abstract final class RecapAlerts {
  static const _id = 7220;
  static const route = '/podcast';

  /// When to tell the student, or null: Monday 09:00 after the week of [now] if any of [days] ('YYYY-MM-DD',
  /// the streak's practice days) falls in that week.
  static DateTime? nextAt(DateTime now, Set<String> days) {
    final monday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
    String key(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final practised = [for (var i = 0; i < 7; i++) key(monday.add(Duration(days: i)))].any(days.contains);
    if (!practised) return null;
    final next = monday.add(const Duration(days: 7));
    return DateTime(next.year, next.month, next.day, 9);
  }

  static Future<void> sync(StreakStatus s) async {
    final r = StreakReminders.instance;
    final at = nextAt(DateTime.now(), s.days);
    if (at == null || !await r.enabled) {
      await r.cancelAlert(_id);
      return;
    }
    await r.alertAt(
      _id,
      at,
      title: tr('🎧 Your weekly recap is ready'),
      body: tr('About 10 minutes on the questions you missed last week. Listen on the way, even offline.'),
      route: route,
    );
  }
}

/// "Your AI tutor is back" when the hourly prompt quota resets after running out.
abstract final class TutorAlerts {
  static const _id = 7210;
  static const route = '/tutor';

  static Future<void> sync(Quota q) async {
    final at = q.resetsAt;
    if (!q.isOut || at == null) {
      await StreakReminders.instance.cancelAlert(_id);
      return;
    }
    await StreakReminders.instance.alertAt(
      _id,
      at,
      title: tr('✨ Your AI tutor is back'),
      body: tr('Your AI messages for this hour are ready again. Pick up where you left off.'),
      route: route,
    );
  }
}
