import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import 'streak_api.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// Local streak reminders (no push server: everything is planned on the phone).
///
/// Each time the app learns the streak (launch, resume, finished exam) it cancels the old plan and
/// schedules a new one: on the next day the streak is at risk, a nudge at the chosen time, then
/// "ends at midnight" at 21:00 and a last call at 22:30 (Android may deliver inexact alarms up to an
/// hour late, so neither text names an exact time left). The days after that get come-back messages
/// in case the app isn't opened (by then the streak would have ended).
class StreakReminders {
  StreakReminders._();
  static final instance = StreakReminders._();

  static const route = '/streak?quiz=1';
  static AndroidNotificationChannel get _channel => AndroidNotificationChannel(
    'streak',
    tr('Streak reminders'),
    description: tr('A nudge before your daily streak ends'),
    importance: Importance.high,
  );
  static const _firstId = 7100;
  static const _maxIds = 16;
  static const _prefOn = 'streak_reminders_on';
  static const _prefAsked = 'streak_reminders_asked';
  static const _prefHour = 'streak_reminder_minutes'; // minutes after midnight

  final _plugin = FlutterLocalNotificationsPlugin();
  var _ready = false;
  void Function(String route)? _onTap;
  String? launchRoute; // set when a reminder opened the app from scratch

  Future<void> init({required void Function(String route) onTap}) async {
    _onTap = onTap;
    if (_ready || kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(android: AndroidInitializationSettings('ic_stat_streak')),
        onDidReceiveNotificationResponse: (r) => _tapped(r.payload ?? route),
      );
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(_channel);
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        final to = launch!.notificationResponse?.payload ?? route;
        if (to.startsWith('https:')) {
          _tapped(to);
        } else {
          launchRoute = to;
        }
      }
      _ready = true;
    } catch (e) {
      debugPrint('notifications unavailable: $e');
    }
  }

  // --- one-off alerts (exam time left, tutor back) ------------------------------------------------

  static AndroidNotificationChannel get _alerts => AndroidNotificationChannel(
    'alerts',
    tr('Exam and tutor alerts'),
    description: tr('Time running out in an exam you left; your AI tutor is available again'),
    importance: Importance.high,
  );

  /// One notification at [when] (ids outside the streak range, e.g. [ExamAlerts] / [TutorAlerts]).
  /// Skipped when notifications are off. Exact if Android allows it, else inexact (may come late), unless
  /// [exactOnly]: then it's skipped too (a late "5 minutes left" would arrive after the exam ended).
  Future<void> alertAt(
    int id,
    DateTime when, {
    required String title,
    required String body,
    required String route,
    bool exactOnly = false,
  }) async {
    if (!_ready || !when.isAfter(DateTime.now().add(const Duration(seconds: 30)))) return;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (!(await android?.areNotificationsEnabled() ?? false)) return;
      await android?.createNotificationChannel(_alerts);
      final exact = await android?.canScheduleExactNotifications() ?? false;
      if (exactOnly && !exact) return;
      await _plugin.zonedSchedule(
        id: id,
        scheduledDate: tz.TZDateTime.from(when, tz.local),
        title: title,
        body: body,
        payload: route,
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _alerts.id,
            _alerts.name,
            channelDescription: _alerts.description,
            importance: Importance.high,
            priority: Priority.high,
            color: Brand.flameOrange,
            styleInformation: BigTextStyleInformation(body),
          ),
        ),
      );
    } catch (e) {
      debugPrint('alert $id not scheduled: $e');
    }
  }

  static AndroidNotificationChannel get _social => AndroidNotificationChannel(
    'social',
    tr('Follow requests'),
    description: tr('Someone asked to follow you'),
    importance: Importance.high,
  );

  /// Shows a notification now (follow requests). Skipped when notifications are off; never asks.
  Future<void> showNow(int id, {required String title, required String body, required String route}) async {
    if (!_ready) return;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (!(await android?.areNotificationsEnabled() ?? false)) return;
      await android?.createNotificationChannel(_social);
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        payload: route,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _social.id,
            _social.name,
            channelDescription: _social.description,
            importance: Importance.high,
            priority: Priority.high,
            color: Brand.flameOrange,
          ),
        ),
      );
    } catch (e) {
      debugPrint('notification $id not shown: $e');
    }
  }

  /// A tap opens a screen of the app, or for the paste nudge the other AI app again.
  void _tapped(String to) {
    if (to.startsWith('https:')) {
      launchUrl(Uri.parse(to), mode: LaunchMode.externalApplication).ignore();
    } else {
      _onTap?.call(to);
    }
  }

  // --- paste nudge (lib/features/exams/ask_other_ai.dart) ------------------------------------------

  static const _pasteId = 7300;
  static const _prefPasteAsked = 'paste_nudge_asked';
  static AndroidNotificationChannel get _paste => AndroidNotificationChannel(
    'paste',
    tr('Paste reminders'),
    description: tr('Reminds you to paste your question when another AI app opens'),
    importance: Importance.high,
  );

  /// Whether the paste nudge can be a notification. Asks for the permission the first time only.
  Future<bool> canNudgePaste() async {
    if (!_ready) return false;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (await android?.areNotificationsEnabled() ?? false) return true;
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_prefPasteAsked) ?? false) return false;
      await prefs.setBool(_prefPasteAsked, true);
      return await android?.requestNotificationsPermission() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Drops down over the app that just opened; goes away by itself after a minute. A tap opens [url].
  Future<void> nudgePaste({required String title, required String body, required String url}) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: _pasteId,
        title: title,
        body: body,
        payload: url,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _paste.id,
            _paste.name,
            channelDescription: _paste.description,
            importance: Importance.high,
            priority: Priority.high,
            timeoutAfter: 60000,
            color: Brand.purple,
            styleInformation: BigTextStyleInformation(body),
          ),
        ),
      );
    } catch (e) {
      debugPrint('paste nudge not shown: $e');
    }
  }

  // --- study-timer alarms (lib/features/focus) ---------------------------------------------------

  static AndroidNotificationChannel get _focus => AndroidNotificationChannel(
    'focus_alarm',
    tr('Study timer alarms'),
    description: tr('Rings when a focus block or a break ends'),
    importance: Importance.max,
    audioAttributesUsage: AudioAttributesUsage.alarm,
  );

  /// Whether alarms ring on time (exact alarms allowed); without it Android may deliver them minutes late.
  Future<bool> canAlarmOnTime() async {
    if (!_ready) return false;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      return await android?.canScheduleExactNotifications() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the system page that allows exact alarms (Android 12+), and asks for notifications if needed.
  Future<void> askAlarmPermission() async {
    if (!_ready) return;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (!(await android?.areNotificationsEnabled() ?? true)) await android?.requestNotificationsPermission();
      await android?.requestExactAlarmsPermission();
    } catch (e) {
      debugPrint('exact alarm permission: $e');
    }
  }

  /// A ringing alarm at [when] (now if null or already past): exact when allowed, else inexact.
  Future<void> alarmAt(
    int id,
    DateTime? when, {
    required String title,
    required String body,
    required String route,
  }) async {
    if (!_ready) return;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (!(await android?.areNotificationsEnabled() ?? false)) return;
      await android?.createNotificationChannel(_focus);
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _focus.id,
          _focus.name,
          channelDescription: _focus.description,
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.alarm,
          audioAttributesUsage: AudioAttributesUsage.alarm,
          color: Brand.flameOrange,
          styleInformation: BigTextStyleInformation(body),
        ),
      );
      if (when == null || !when.isAfter(DateTime.now().add(const Duration(seconds: 2)))) {
        await _plugin.show(id: id, title: title, body: body, notificationDetails: details, payload: route);
        return;
      }
      final exact = await android?.canScheduleExactNotifications() ?? false;
      await _plugin.zonedSchedule(
        id: id,
        scheduledDate: tz.TZDateTime.from(when, tz.local),
        title: title,
        body: body,
        payload: route,
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
        notificationDetails: details,
      );
    } catch (e) {
      debugPrint('alarm $id not scheduled: $e');
    }
  }

  Future<void> cancelAlert(int id) async {
    if (!_ready) return;
    try {
      await _plugin.cancel(id: id);
    } catch (_) {}
  }

  // --- weekly (scheduled exams) ---------------------------------------------------------------

  /// Asks for the notification permission (Android 13+) without turning the streak reminders on.
  Future<bool> askPermission() async {
    if (!_ready) return false;
    try {
      return await _plugin
              .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
              ?.requestNotificationsPermission() ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// A notification every week on [weekday] (DateTime.monday..sunday) at [hour]:[minute], phone time.
  Future<void> weekly(
    int id,
    int weekday,
    int hour,
    int minute, {
    required String title,
    required String body,
    required String route,
  }) async {
    if (!_ready) return;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (!(await android?.areNotificationsEnabled() ?? false)) return;
      await android?.createNotificationChannel(_alerts);
      final now = tz.TZDateTime.now(tz.local);
      var when = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
      while (when.weekday != weekday || !when.isAfter(now)) {
        when = when.add(const Duration(days: 1));
      }
      await _plugin.zonedSchedule(
        id: id,
        scheduledDate: when,
        title: title,
        body: body,
        payload: route,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _alerts.id,
            _alerts.name,
            channelDescription: _alerts.description,
            importance: Importance.high,
            priority: Priority.high,
            color: Brand.purple,
            styleInformation: BigTextStyleInformation(body),
          ),
        ),
      );
    } catch (e) {
      debugPrint('weekly $id not scheduled: $e');
    }
  }

  Future<void> cancelIds(int first, int count) async {
    if (!_ready) return;
    for (var i = 0; i < count; i++) {
      try {
        await _plugin.cancel(id: first + i);
      } catch (_) {}
    }
  }

  // --- settings -------------------------------------------------------------------------------

  Future<bool> get enabled async => (await SharedPreferences.getInstance()).getBool(_prefOn) ?? false;
  Future<bool> get asked async => (await SharedPreferences.getInstance()).getBool(_prefAsked) ?? false;

  Future<TimeOfDay> get time async {
    final m = (await SharedPreferences.getInstance()).getInt(_prefHour) ?? 19 * 60;
    return TimeOfDay(hour: m ~/ 60, minute: m % 60);
  }

  Future<void> setTime(TimeOfDay t, StreakStatus? s) async {
    await (await SharedPreferences.getInstance()).setInt(_prefHour, t.hour * 60 + t.minute);
    if (s != null) await plan(s);
  }

  /// Asks Android for the notification permission (13+). Returns whether reminders are on.
  Future<bool> enable(StreakStatus? s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefAsked, true);
    var granted = true;
    try {
      granted =
          await _plugin
              .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
              ?.requestNotificationsPermission() ??
          true;
    } catch (_) {}
    await prefs.setBool(_prefOn, granted);
    if (granted && s != null) await plan(s);
    return granted;
  }

  Future<void> disable() async {
    await (await SharedPreferences.getInstance()).setBool(_prefOn, false);
    await cancelAll();
  }

  Future<void> cancelAll() async {
    if (!_ready) return;
    for (var i = 0; i < _maxIds; i++) {
      await _plugin.cancel(id: _firstId + i);
    }
  }

  // --- planning -----------------------------------------------------------------------------------

  Future<void>? _planning;

  /// Re-plans every reminder from [s]. Calls overlap safely (the last one wins).
  Future<void> plan(StreakStatus s) =>
      _planning = (_planning ?? Future.value()).then((_) => _plan(s)).catchError((Object e) {
        debugPrint('planning reminders failed: $e');
      });

  Future<void> _plan(StreakStatus s) async {
    if (!_ready) return;
    await cancelAll();
    if (!await enabled) return;
    final t = await time;
    final now = tz.TZDateTime.now(tz.local);
    final today = tz.TZDateTime(tz.local, now.year, now.month, now.day);
    var id = _firstId;

    Future<void> at(tz.TZDateTime when, StreakNudge n) async {
      if (!when.isAfter(now.add(const Duration(minutes: 1))) || id >= _firstId + _maxIds) return;
      await _plugin.zonedSchedule(
        id: id++,
        scheduledDate: when,
        title: n.title,
        body: n.body,
        payload: route,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channel.id,
            _channel.name,
            channelDescription: _channel.description,
            importance: Importance.high,
            priority: Priority.high,
            color: Brand.flameOrange,
            styleInformation: BigTextStyleInformation(n.body),
            category: AndroidNotificationCategory.reminder,
            actions: [AndroidNotificationAction('quiz', tr('Start 5-question quiz'), showsUserInterface: true)],
          ),
        ),
      );
    }

    tz.TZDateTime on(tz.TZDateTime day, int h, int m) => tz.TZDateTime(tz.local, day.year, day.month, day.day, h, m);

    // The day the streak is at risk: today if not done yet, else tomorrow.
    final riskDay = s.todayDone ? today.add(const Duration(days: 1)) : today;
    final n = s.current; // still alive on riskDay (it was done today or yesterday), or 0
    final main = on(riskDay, t.hour, t.minute);
    await at(main, StreakCopy.nudge(n, s));
    final evening = on(riskDay, 21, 0);
    if (evening.isAfter(main.add(const Duration(minutes: 30)))) await at(evening, StreakCopy.evening(n, s));
    final last = on(riskDay, 22, 30);
    if (n > 0 && last.isAfter(main.add(const Duration(minutes: 30)))) await at(last, StreakCopy.lastCall(n));

    // If the app isn't opened, the streak ends at riskDay's midnight: come-back messages after that.
    for (var d = 1; d <= 3; d++) {
      await at(on(riskDay.add(Duration(days: d)), t.hour, t.minute), StreakCopy.comeBack(n, s.longest, d));
    }
  }
}

class StreakNudge {
  const StreakNudge(this.title, this.body);
  final String title;
  final String body;
}

/// Reminder texts. Loss aversion ("don't lose N days"), tiny effort ("5 questions"), progress to the
/// 250-day reward, and identity ("you show up every day"). Rotated by the streak length so they
/// don't feel canned.
abstract final class StreakCopy {
  static StreakNudge nudge(int n, StreakStatus s) {
    if (n == 0) {
      return s.lost > 1
          ? StreakNudge(
              tr('Your {p0}-day streak can be beaten 💪', {'p0': s.lost}),
              tr('Day 1 starts with one 5-question pop quiz. Your best is {p0} days. Go get it.', {'p0': s.longest}),
            )
          : StreakNudge(
              tr('Start your streak today 🔥'),
              tr(
                'One 5-question pop quiz is all it takes. 250 days in a row unlocks 60 AI messages an hour, for good.',
              ),
            );
    }
    final left = s.reward.unlocked ? 0 : (s.reward.goal - n).clamp(0, s.reward.goal);
    final options = <StreakNudge>[
      StreakNudge(
        tr('🔥 Your {n}-day streak is waiting', {'n': n}),
        tr('One 5-question pop quiz keeps it alive. About 3 minutes.'),
      ),
      StreakNudge(
        tr('Don\'t let {n} days go to waste', {'n': n}),
        tr('You\'ve shown up {n} days in a row. Today counts too: 5 quick questions.', {'n': n}),
      ),
      StreakNudge(
        tr('{n} days strong. Make it {p0} 🔥', {'n': n, 'p0': n + 1}),
        tr('Your future self is grateful. Five questions, three minutes.'),
      ),
      if (left > 0)
        StreakNudge(
          '🔥 $n → ${n + 1}?',
          tr('Only {left} days to unlock 60 AI messages an hour and 1000 saved chats.', {'left': left}),
        )
      else
        StreakNudge(
          tr('Legend status: {n} days 👑', {'n': n}),
          tr('Keep the flame you\'ve built. One quick quiz today.'),
        ),
    ];
    final next = s.nextMilestone;
    if (next != null && next - n == 1) {
      return StreakNudge(
        tr('🏆 One quiz away from {next} days', {'next': next}),
        tr('Finish today\'s pop quiz to hit your {next}-day milestone.', {'next': next}),
      );
    }
    return options[n % options.length];
  }

  static StreakNudge evening(int n, StreakStatus s) => n == 0
      ? StreakNudge(tr('Still time for day 1 ⏳'), tr('A 5-question pop quiz before midnight starts your streak.'))
      : StreakNudge(
          tr('⏳ Your {n}-day streak ends at midnight', {'n': n}),
          tr('A few hours left. One quick quiz saves it.'),
        );

  static StreakNudge lastCall(int n) => StreakNudge(
    tr('🚨 Last call: your {n}-day streak ends at midnight', {'n': n}),
    tr('Tap now, answer 5 questions, keep your flame burning.'),
  );

  static StreakNudge comeBack(int n, int longest, int daysLater) {
    if (n > 1 && daysLater == 1) {
      return StreakNudge(
        tr('Your {n}-day flame went out 😢', {'n': n}),
        tr('Streaks restart with one quiz. Beat your best of {longest} days.', {'longest': longest}),
      );
    }
    return StreakNudge(
      tr('Your study streak misses you 🔥'),
      tr('Five questions today and the flame is back. You\'ve got this.'),
    );
  }
}
