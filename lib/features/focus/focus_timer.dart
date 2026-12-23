import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/study_only.dart';
import '../streak/streak_reminders.dart';
import 'focus_api.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// Study timer (Pomodoro), OUTSTAGRAM_TODO S1-S3: focus blocks with short breaks, a long break every
/// [FocusSettings.longEvery] blocks, and a "longer break" of any length (lunch, travel) with a label. Every block
/// ends with an alarm (a local notification on the alarm channel, scheduled when the block starts so it rings with
/// the app closed). The state is saved on every change, so a killed app picks up where it was.

enum FocusKind { focus, short, long, custom }

String focusKindName(FocusKind k) => switch (k) {
  FocusKind.focus => 'focus',
  FocusKind.short => 'short',
  FocusKind.long => 'long',
  FocusKind.custom => 'custom',
};

FocusKind? focusKindFrom(String? s) => switch (s) {
  'focus' => FocusKind.focus,
  'short' => FocusKind.short,
  'long' => FocusKind.long,
  'custom' => FocusKind.custom,
  _ => null,
};

class FocusSettings {
  const FocusSettings({this.focus = 25, this.short = 5, this.long = 15, this.longEvery = 4});

  factory FocusSettings.fromJson(Map<String, dynamic> j) => FocusSettings(
    focus: (j['focus'] as num?)?.toInt().clamp(5, 120) ?? 25,
    short: (j['short'] as num?)?.toInt().clamp(1, 30) ?? 5,
    long: (j['long'] as num?)?.toInt().clamp(5, 60) ?? 15,
    longEvery: (j['long_every'] as num?)?.toInt().clamp(2, 8) ?? 4,
  );

  final int focus;
  final int short;
  final int long;
  final int longEvery;

  Map<String, dynamic> toJson() => {'focus': focus, 'short': short, 'long': long, 'long_every': longEvery};

  int minutesFor(FocusKind k) => switch (k) {
    FocusKind.focus => focus,
    FocusKind.short => short,
    FocusKind.long => long,
    FocusKind.custom => long,
  };

  FocusSettings copyWith({int? focus, int? short, int? long, int? longEvery}) => FocusSettings(
    focus: focus ?? this.focus,
    short: short ?? this.short,
    long: long ?? this.long,
    longEvery: longEvery ?? this.longEvery,
  );
}

/// What runs now. Idle = [kind] null; paused = [endsAt] null with [left] set.
class FocusState {
  const FocusState({
    this.kind,
    this.minutes = 0,
    this.startedAt,
    this.endsAt,
    this.left,
    this.label,
    this.done = 0,
    this.next = FocusKind.focus,
  });

  factory FocusState.fromJson(Map<String, dynamic> j) => FocusState(
    kind: focusKindFrom(j['kind'] as String?),
    minutes: (j['minutes'] as num?)?.toInt() ?? 0,
    startedAt: DateTime.tryParse('${j['started_at']}'),
    endsAt: DateTime.tryParse('${j['ends_at']}'),
    left: j['left_ms'] is num ? Duration(milliseconds: (j['left_ms'] as num).toInt()) : null,
    label: j['label'] as String?,
    done: (j['done'] as num?)?.toInt() ?? 0,
    next: focusKindFrom(j['next'] as String?) ?? FocusKind.focus,
  );

  final FocusKind? kind;
  final int minutes; // planned length
  final DateTime? startedAt;
  final DateTime? endsAt; // null while paused
  final Duration? left; // time left while paused
  final String? label; // a longer break's label ("Lunch")
  final int done; // focus blocks finished in this cycle
  final FocusKind next; // what the Start button offers when idle

  bool get idle => kind == null;
  bool get paused => kind != null && endsAt == null;
  bool get running => kind != null && endsAt != null;

  Duration remaining(DateTime now) {
    if (kind == null) return Duration.zero;
    if (endsAt == null) return left ?? Duration.zero;
    final d = endsAt!.difference(now);
    return d.isNegative ? Duration.zero : d;
  }

  Map<String, dynamic> toJson() => {
    'kind': kind == null ? null : focusKindName(kind!),
    'minutes': minutes,
    'started_at': startedAt?.toIso8601String(),
    'ends_at': endsAt?.toIso8601String(),
    'left_ms': left?.inMilliseconds,
    'label': label,
    'done': done,
    'next': focusKindName(next),
  };
}

/// After a focus block: a long break every [FocusSettings.longEvery] blocks, else a short one. After any break: focus.
FocusKind nextAfter(FocusKind finished, int doneAfter, FocusSettings s) {
  if (finished != FocusKind.focus) return FocusKind.focus;
  return doneAfter > 0 && doneAfter % s.longEvery == 0 ? FocusKind.long : FocusKind.short;
}

/// Minutes actually spent in the block (planned minus what is left, so pauses don't count), rounded.
int workedMinutes(FocusState s, DateTime now) {
  if (s.kind == null) return 0;
  final planned = Duration(minutes: s.minutes);
  final spent = planned - s.remaining(now);
  return (spent.inSeconds / 60).round().clamp(0, s.minutes);
}

/// The server's record of a finished block (POST /me/focus).
Map<String, dynamic> blockFor(FocusState s, int minutes, {String? clientId}) => {
  'client_id': clientId ?? _id(),
  'kind': s.kind == FocusKind.focus ? 'focus' : 'break',
  'minutes': minutes,
  'started_at': (s.startedAt ?? DateTime.now()).toUtc().toIso8601String(),
  'label': ?s.label,
};

String _id() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

String focusTitle(FocusKind k, String? label) => switch (k) {
  FocusKind.focus => tr('Focus'),
  FocusKind.short => tr('Short break'),
  FocusKind.long => tr('Long break'),
  FocusKind.custom => label == null || label.isEmpty ? tr('Longer break') : tr('Break: {label}', {'label': label}),
};

class FocusTimer extends Notifier<FocusState> {
  static const _stateKey = 'focus_timer_v1';
  static const _settingsKey = 'focus_settings_v1';
  static const alarmId = 7400;
  static const route = '/focus';

  FocusSettings settings = const FocusSettings();
  Timer? _tick;

  /// Called when a block finishes while the app is open (the screen shows a dialog).
  void Function(FocusKind finished, FocusKind next)? onFinished;

  @override
  FocusState build() {
    ref.onDispose(() => _tick?.cancel());
    unawaited(_restore());
    return const FocusState();
  }

  Future<void> _restore() async {
    final p = await SharedPreferences.getInstance();
    try {
      final raw = p.getString(_settingsKey);
      if (raw != null) settings = FocusSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      final st = p.getString(_stateKey);
      if (st != null) state = FocusState.fromJson(jsonDecode(st) as Map<String, dynamic>);
    } catch (_) {}
    check();
    _ticker();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_stateKey, jsonEncode(state.toJson()));
  }

  Future<void> saveSettings(FocusSettings s) async {
    settings = s;
    final p = await SharedPreferences.getInstance();
    await p.setString(_settingsKey, jsonEncode(s.toJson()));
  }

  void _ticker() {
    _tick?.cancel();
    if (!state.running) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => check());
  }

  /// Ends the block if its time is up (also on resume: the alarm already rang while the app was closed).
  void check([DateTime? now]) {
    final t = now ?? DateTime.now();
    if (!state.running || state.endsAt!.isAfter(t)) return;
    // finished just now with the app open: ring now (an inexact alarm could come minutes late); finished while
    // the app was closed: the scheduled alarm already rang
    unawaited(_finish(state.minutes, rang: true, live: t.difference(state.endsAt!) < const Duration(seconds: 5)));
  }

  Future<void> start(FocusKind kind, {int? minutes, String? label}) async {
    final m = minutes ?? settings.minutesFor(kind);
    final now = DateTime.now();
    if (state.running || state.paused) await stop();
    state = FocusState(
      kind: kind,
      minutes: m,
      startedAt: now,
      endsAt: now.add(Duration(minutes: m)),
      label: kind == FocusKind.custom ? label?.trim() : null,
      done: state.done,
      next: state.next,
    );
    HapticFeedback.mediumImpact();
    await _save();
    await _schedule();
    _ticker();
  }

  Future<void> pause() async {
    if (!state.running) return;
    final now = DateTime.now();
    state = FocusState(
      kind: state.kind,
      minutes: state.minutes,
      startedAt: state.startedAt,
      left: state.remaining(now),
      label: state.label,
      done: state.done,
      next: state.next,
    );
    _tick?.cancel();
    await StreakReminders.instance.cancelAlert(alarmId);
    await _save();
  }

  Future<void> resume() async {
    if (!state.paused) return;
    state = FocusState(
      kind: state.kind,
      minutes: state.minutes,
      startedAt: state.startedAt,
      endsAt: DateTime.now().add(state.left ?? Duration.zero),
      label: state.label,
      done: state.done,
      next: state.next,
    );
    await _save();
    await _schedule();
    _ticker();
  }

  /// Stops early: the minutes spent so far are logged (if at least one).
  Future<void> stop() async {
    if (state.idle) return;
    await _finish(workedMinutes(state, DateTime.now()), rang: false);
  }

  /// Skips the suggested next block (e.g. no break now).
  Future<void> skipNext() async {
    state = FocusState(done: state.done, next: nextAfter(state.next, state.done, settings));
    await _save();
  }

  Future<void> _finish(int minutes, {required bool rang, bool live = false}) async {
    final s = state;
    final kind = s.kind;
    if (kind == null) return;
    _tick?.cancel();
    final done = kind == FocusKind.focus && rang ? s.done + 1 : s.done;
    final next = rang ? nextAfter(kind, done, settings) : FocusKind.focus;
    state = FocusState(done: done, next: next);
    await _save();
    if (!rang || live) await StreakReminders.instance.cancelAlert(alarmId);
    if (live) await _ring(kind);
    if (minutes >= 1 && !StudyOnly.active) {
      await FocusQueue.add(blockFor(s, minutes));
      unawaited(_upload());
    }
    if (rang) {
      HapticFeedback.heavyImpact();
      onFinished?.call(kind, next);
    }
  }

  Future<void> _upload() async {
    if (StudyOnly.active) return;
    final stats = await FocusQueue.flush(ref.read(focusApiProvider));
    if (stats != null) ref.invalidate(focusStatsProvider);
  }

  /// Uploads anything left from earlier (offline) sessions.
  Future<void> sync() => _upload();

  (String, String) _texts(FocusKind k) => switch (k) {
    FocusKind.focus => (tr('Focus block done'), tr('Nice work. Time for a break.')),
    _ => (tr('Break is over'), tr('Back to it: start your next focus block.')),
  };

  Future<void> _schedule() async {
    final s = state;
    if (s.kind == null || s.endsAt == null) return;
    final (title, body) = _texts(s.kind!);
    await StreakReminders.instance.alarmAt(alarmId, s.endsAt, title: title, body: body, route: route);
  }

  Future<void> _ring(FocusKind k) async {
    final (title, body) = _texts(k);
    await StreakReminders.instance.alarmAt(alarmId, null, title: title, body: body, route: route);
  }
}

final focusTimerProvider = NotifierProvider<FocusTimer, FocusState>(FocusTimer.new);
