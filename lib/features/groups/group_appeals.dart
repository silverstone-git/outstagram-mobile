import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/tr.dart';
import '../streak/streak_reminders.dart';
import 'groups_api.dart';

/// Study groups G4: "Ask why" appeals about me — the group asked what happened on a missed purple
/// day, the vote on my explanation is open, or it was decided. Polled while the app is open by
/// [GroupAppealsPoller] (every minute and on resume), like follow requests and nudges. A new ask
/// becomes a local notification ("Your group asked what happened on Tue"); there is no push server.
final myAppealsProvider = AsyncNotifierProvider<GroupAppealsNotifier, List<GroupAppeal>>(GroupAppealsNotifier.new);

const _seenKey = 'group_appeals_notified_v1';
const _notificationBase = 9300; // + appeal id % 1000; outside the follow-request/nudge/streak ranges

class GroupAppealsNotifier extends AsyncNotifier<List<GroupAppeal>> {
  @override
  Future<List<GroupAppeal>> build() => _fetch();

  Future<List<GroupAppeal>> _fetch() async {
    final list = await ref.read(groupsApiProvider).myAppeals();
    unawaited(_notifyNew(list));
    return list;
  }

  /// Refetch without flashing a spinner (the old list stays up meanwhile).
  Future<void> reload() async {
    try {
      state = AsyncData(await _fetch());
    } catch (e, st) {
      if (!state.hasValue) state = AsyncError(e, st);
    }
  }

  Future<void> _notifyNew(List<GroupAppeal> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final seen = (prefs.getStringList(_seenKey) ?? const []).toSet();
      final fresh = [
        for (final a in list)
          if (a.status == 'asking' && !seen.contains('${a.id}')) a,
      ];
      final init = prefs.getBool('${_seenKey}_init') ?? false;
      await prefs.setStringList(_seenKey, [for (final a in list) '${a.id}']);
      await prefs.setBool('${_seenKey}_init', true);
      // first run on this phone: just remember what was already waiting
      if (!init || fresh.isEmpty) return;
      for (final a in fresh.take(3)) {
        await StreakReminders.instance.showNow(
          _notificationBase + a.id % 1000,
          title: tr('Your group asked what happened on {day}', {'day': a.weekday}),
          body: tr('{group} · explain within 48 hours.', {'group': a.groupName}),
          route: '/group/${a.groupSlug}',
        );
      }
    } catch (e) {
      debugPrint('appeal notification skipped: $e');
    }
  }
}

/// Polls [myAppealsProvider] once a minute while the app is in the foreground (started by the tab
/// shell, so only while signed in).
class GroupAppealsPoller {
  GroupAppealsPoller(this._reload);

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
