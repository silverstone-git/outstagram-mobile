import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/focus/focus_api.dart';
import 'package:outstagram/features/focus/focus_timer.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const s = FocusSettings(focus: 25, short: 5, long: 15, longEvery: 4);

  test('a long break after every 4th focus block, focus after any break', () {
    expect(nextAfter(FocusKind.focus, 1, s), FocusKind.short);
    expect(nextAfter(FocusKind.focus, 3, s), FocusKind.short);
    expect(nextAfter(FocusKind.focus, 4, s), FocusKind.long);
    expect(nextAfter(FocusKind.focus, 8, s), FocusKind.long);
    expect(nextAfter(FocusKind.short, 1, s), FocusKind.focus);
    expect(nextAfter(FocusKind.custom, 1, s), FocusKind.focus);
  });

  test('worked minutes: planned minus what is left, pauses excluded', () {
    final t0 = DateTime(2026, 12, 22, 10);
    final running = FocusState(
      kind: FocusKind.focus,
      minutes: 25,
      startedAt: t0,
      endsAt: t0.add(const Duration(minutes: 25)),
    );
    expect(workedMinutes(running, t0.add(const Duration(minutes: 10))), 10);
    expect(workedMinutes(running, t0.add(const Duration(hours: 2))), 25);
    final paused = FocusState(kind: FocusKind.focus, minutes: 25, startedAt: t0, left: const Duration(minutes: 20));
    expect(workedMinutes(paused, t0.add(const Duration(hours: 1))), 5); // paused for ages: still 5 worked
    expect(paused.paused && !paused.running, isTrue);
    expect(workedMinutes(const FocusState(), t0), 0);
  });

  test('state and settings survive a round trip (the app can be killed mid-block)', () {
    final t0 = DateTime.utc(2026, 12, 22, 10);
    final st = FocusState(
      kind: FocusKind.custom,
      minutes: 60,
      startedAt: t0,
      endsAt: t0.add(const Duration(hours: 1)),
      label: 'Lunch',
      done: 3,
      next: FocusKind.long,
    );
    final back = FocusState.fromJson(st.toJson());
    expect(back.kind, FocusKind.custom);
    expect(back.label, 'Lunch');
    expect(back.endsAt, st.endsAt);
    expect(back.done, 3);
    expect(back.next, FocusKind.long);
    final set2 = FocusSettings.fromJson({'focus': 999, 'short': 0, 'long': 20, 'long_every': 3});
    expect([set2.focus, set2.short, set2.long, set2.longEvery], [120, 1, 20, 3]);
  });

  test('a finished block becomes the server record (break kinds -> break, label kept)', () {
    final t0 = DateTime.utc(2026, 12, 22, 10);
    final b = blockFor(FocusState(kind: FocusKind.custom, minutes: 60, startedAt: t0, label: 'Lunch'), 45);
    expect(b['kind'], 'break');
    expect(b['minutes'], 45);
    expect(b['label'], 'Lunch');
    expect(b['started_at'], '2026-12-22T10:00:00.000Z');
    expect((b['client_id'] as String).length, 32);
    final f = blockFor(FocusState(kind: FocusKind.focus, minutes: 25, startedAt: t0), 25);
    expect(f['kind'], 'focus');
    expect(f.containsKey('label'), isFalse);
  });

  test('stats and boards parse', () {
    final st = FocusStats.fromJson({
      'days': [
        {'day': '2026-12-21', 'focus_minutes': 50, 'break_minutes': 10, 'sessions': 2},
      ],
      'today': {'focus_minutes': 25, 'break_minutes': 5, 'sessions': 1},
      'week': {'focus_minutes': 75, 'sessions': 3},
      'streak_days': 2,
      'private': true,
    });
    expect(st.days.single.focusMinutes, 50);
    expect(st.today.sessions, 1);
    expect(st.weekMinutes, 75);
    expect(st.streakDays, 2);
    expect(st.private, isTrue);
    final b = Board.fromJson({
      'rows': [
        {'rank': 1, 'username': 'a', 'fullname': 'A', 'focus_minutes': 90, 'sessions': 3, 'is_you': false},
        {'rank': 2, 'username': 'me', 'fullname': 'Me', 'stars': 4, 'done': 2, 'is_you': true},
      ],
      'you': {'rank': 2, 'username': 'me', 'fullname': 'Me', 'stars': 4, 'done': 2, 'is_you': true},
      'private': false,
      'track': 'jee_main',
    });
    expect(b.rows.first.value, 90);
    expect(b.rows.last.value, 4);
    expect(b.rows.last.detail, 2);
    expect(b.you!.isYou, isTrue);
    expect(b.track, 'jee_main');
  });

  test('the offline queue keeps blocks until they upload', () async {
    SharedPreferences.setMockInitialValues({});
    await FocusQueue.add({'client_id': 'aaaaaaaa', 'kind': 'focus', 'minutes': 25});
    await FocusQueue.add({'client_id': 'bbbbbbbb', 'kind': 'break', 'minutes': 5});
    expect((await FocusQueue.all()).map((x) => x['client_id']), ['aaaaaaaa', 'bbbbbbbb']);
  });
}
