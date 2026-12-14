import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/net/api_client.dart';
import '../../core/net/json_cache.dart';
import '../exams/engine/engine.dart';
import '../exams/exam_api.dart';
import '../exams/offline_library.dart';
import '../exams/tracks.dart';
import '../streak/streak_api.dart';
import '../streak/streak_reminders.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// Scheduled exams (`/me/schedules`, outstagram-server `src/repository/schedules.py`).
///
/// The server judges each scheduled day from that day's attempts (purple = more than 20 answered
/// questions) and posts "Delayed" for a missed day. The phone reminds the user with weekly local
/// notifications and launches the exam ([loadPlanExam]), online or from saved offline content.
class ExamPlan {
  const ExamPlan({
    required this.id,
    required this.title,
    required this.exam,
    this.exams = const [],
    this.todayExams = const [],
    required this.weekdays,
    required this.time,
    required this.offline,
    required this.postMissed,
    required this.active,
    required this.summary,
    required this.todayScheduled,
    this.todayStatus,
    this.todayQuestions = 0,
    this.nextDay,
    this.history = const [],
  });

  factory ExamPlan.fromJson(Map<String, dynamic> j) {
    final today = j['today'] is Map ? Map<String, dynamic>.from(j['today'] as Map) : null;
    return ExamPlan(
      id: (j['id'] as num).toInt(),
      title: '${j['title'] ?? ''}',
      exam: Map<String, dynamic>.from((j['exam'] as Map?) ?? const {}),
      exams: [for (final e in (j['exams'] as List?) ?? const []) Map<String, dynamic>.from(e as Map)],
      todayExams: [for (final e in (j['today_exams'] as List?) ?? const []) Map<String, dynamic>.from(e as Map)],
      weekdays: [for (final d in (j['weekdays'] as List?) ?? const []) (d as num).toInt()],
      time: '${j['time'] ?? '19:00'}',
      offline: j['offline'] == true,
      postMissed: j['post_missed'] != false,
      active: j['active'] != false,
      summary: '${j['summary'] ?? ''}',
      todayScheduled: j['today_scheduled'] == true,
      todayStatus: today?['status'] as String?,
      todayQuestions: (today?['questions'] as num?)?.toInt() ?? 0,
      nextDay: DateTime.tryParse('${j['next_day']}'),
      history: [
        for (final h in (j['history'] as List?) ?? const [])
          PlanDay(
            day: DateTime.parse('${(h as Map)['day']}'),
            status: '${h['status']}',
            questions: (h['questions'] as num?)?.toInt() ?? 0,
          ),
      ],
    );
  }

  final int id;
  final String title;
  final Map<String, dynamic> exam; // {kind, ref, title?, count?, minutes?} = the first of [exams]
  final List<Map<String, dynamic>> exams; // several per plan; `days` = subset of [weekdays] (server, 2026-12-14)
  final List<Map<String, dynamic>> todayExams;

  /// Every exam of the plan (older servers only send [exam]).
  List<Map<String, dynamic>> get allExams => exams.isNotEmpty ? exams : [if (exam.isNotEmpty) exam];

  /// Today's exams; on an older server, the one exam when today is a plan day.
  List<Map<String, dynamic>> get examsToday => exams.isNotEmpty ? todayExams : (todayScheduled ? allExams : const []);

  /// The weekdays one exam runs on (its `days`, else every plan day).
  List<int> daysOf(Map<String, dynamic> e) =>
      e['days'] is List ? [for (final d in e['days'] as List) (d as num).toInt()] : weekdays;
  final List<int> weekdays; // 0 = Monday (server); DateTime.weekday = this + 1
  final String time; // HH:MM, local
  final bool offline;
  final bool postMissed;
  final bool active;
  final String summary;
  final bool todayScheduled;
  final String? todayStatus; // purple | done (null: nothing yet today)
  final int todayQuestions;
  final DateTime? nextDay;
  final List<PlanDay> history;

  int get hour => int.parse(time.split(':')[0]);
  int get minute => int.parse(time.split(':')[1]);
}

class PlanDay {
  const PlanDay({required this.day, required this.status, required this.questions});
  final DateTime day;
  final String status; // purple | done | delayed | frozen
  final int questions;
}

class Schedules {
  const Schedules(this.plans, this.purple);
  final List<ExamPlan> plans;
  final PurpleStatus? purple;
}

final schedulesProvider = AsyncNotifierProvider<SchedulesController, Schedules?>(SchedulesController.new);

class SchedulesController extends AsyncNotifier<Schedules?> {
  Api get _api => ref.read(apiProvider);

  @override
  Future<Schedules?> build() async {
    final uid = ref.watch(authControllerProvider.select((s) => s.value?.user.userId));
    if (uid == null) {
      await PlanReminders.cancelAll();
      return null;
    }
    final raw = await JsonCache.fetchOrCached(
      '/me/schedules',
      () => _api.get<Map<String, dynamic>>('/me/schedules'),
      onLate: ref.invalidateSelf,
    );
    final s = _parse(raw);
    PlanReminders.plan(s.plans);
    return s;
  }

  static Schedules _parse(Object? raw) {
    final j = Map<String, dynamic>.from(raw as Map);
    return Schedules([
      for (final p in (j['schedules'] as List?) ?? const []) ExamPlan.fromJson(Map<String, dynamic>.from(p as Map)),
    ], j['purple'] is Map ? PurpleStatus.fromJson(Map<String, dynamic>.from(j['purple'] as Map)) : null);
  }

  Future<void> reload() async {
    try {
      final raw = await _api.get<Map<String, dynamic>>('/me/schedules');
      await JsonCache.write('/me/schedules', raw);
      final s = _parse(raw);
      state = AsyncData(s);
      PlanReminders.plan(s.plans);
    } catch (_) {
      // keep what we had (offline)
    }
  }

  Future<void> create(Map<String, dynamic> body) async {
    await _api.post<Map<String, dynamic>>('/me/schedules', data: body);
    await reload();
    ref.read(streakProvider.notifier).reload();
  }

  Future<void> save(int id, Map<String, dynamic> body) async {
    await _api.put<Map<String, dynamic>>('/me/schedules/$id', data: body);
    await reload();
  }

  Future<void> remove(int id) async {
    await _api.delete<Object?>('/me/schedules/$id');
    await reload();
    ref.read(streakProvider.notifier).reload();
  }
}

/// Weekly local reminders, one per plan and weekday (ids 7300..7369). Off per plan with [setOn].
abstract final class PlanReminders {
  static const _first = 7300;
  static const _max = 70;
  static const _prefOff = 'plan_reminders_off'; // plan ids with reminders off

  static Future<Set<int>> off() async => {
    for (final s in (await SharedPreferences.getInstance()).getStringList(_prefOff) ?? const <String>[]) int.parse(s),
  };

  static Future<void> setOn(int planId, bool on, List<ExamPlan> plans) async {
    final o = await off();
    on ? o.remove(planId) : o.add(planId);
    await (await SharedPreferences.getInstance()).setStringList(_prefOff, [for (final i in o) '$i']);
    await plan(plans);
  }

  static Future<void> cancelAll() => StreakReminders.instance.cancelIds(_first, _max);

  static Future<void> plan(List<ExamPlan> plans) async {
    try {
      await cancelAll();
      final o = await off();
      var n = 0;
      for (final p in plans.where((p) => p.active && !o.contains(p.id))) {
        for (final d in p.weekdays) {
          if (n >= _max) return;
          await StreakReminders.instance.weekly(
            _first + n++,
            d + 1,
            p.hour,
            p.minute,
            title: tr('⏰ Time for {plan}', {'plan': p.title}),
            body: p.offline
                ? tr(
                    'Your scheduled exam is ready, even offline. More than 20 questions keeps your purple streak going 💜',
                  )
                : tr('Your scheduled exam is ready. More than 20 questions keeps your purple streak going 💜'),
            route: '/exams/schedules?run=${p.id}',
          );
        }
      }
    } catch (e) {
      debugPrint('plan reminders: $e');
    }
  }
}

/// What a plan launches. Every kind falls back to saved offline content when there's no connection.
Future<ExamConfig> loadPlanExam(ExamApi api, Map<String, dynamic> exam) async {
  final kind = '${exam['kind']}';
  final ref = '${exam['ref'] ?? ''}';
  final count = (exam['count'] as num?)?.toInt() ?? 25;
  final minutes = (exam['minutes'] as num?)?.toInt() ?? 30;
  final title = '${exam['title'] ?? ref}';
  switch (kind) {
    case 'group':
      final track = trackOfGroup(ref);
      return api.groupPractice(ref, track?.subjectName(ref) ?? title, count: count, minutes: minutes);
    case 'subject':
      return api.practice(ref, count: count);
    case 'preset':
      return api.preset(ExamPreset.values.firstWhere((p) => p.id == ref, orElse: () => ExamPreset.gate));
    case 'server_preset':
      return onlineOr(() async {
        final p = (await api.serverPresets()).firstWhere(
          (p) => p.id == ref,
          orElse: () =>
              throw StateError(tr('This mock test is no longer available. Edit the schedule to pick another.')),
        );
        return api.buildPreset(p);
      }, () => OfflineLibrary.instance.paper('preset:$ref'));
    case 'pyq':
      return api.pyqPaper(ref);
    case 'community':
      return api.communityExam(ref);
    case 'review':
      return api.reviewSession(n: count);
    default:
      throw StateError(tr('Unknown exam in this schedule. Edit it to pick an exam.'));
  }
}
