import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/tr.dart';
import '../streak/streak_reminders.dart';
import 'groups_api.dart';

/// Study groups G3: nudges sent to me by my group mates ("we're waiting for you"). Refreshed while the
/// app is open by [GroupNudgesPoller] (every minute and on resume), like follow requests. Each nudge
/// this phone hasn't alerted about yet becomes a local notification; there is no push server.
final groupNudgesProvider = AsyncNotifierProvider<GroupNudgesNotifier, List<GroupNudge>>(GroupNudgesNotifier.new);

const _seenKey = 'group_nudges_notified_v1';
const _notificationBase = 8300; // + nudge id % 1000; outside the follow-request/streak/exam/tutor ranges

class GroupNudgesNotifier extends AsyncNotifier<List<GroupNudge>> {
  @override
  Future<List<GroupNudge>> build() => _fetch();

  Future<List<GroupNudge>> _fetch() async {
    final list = await ref.read(groupsApiProvider).myNudges();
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

  Future<void> _notifyNew(List<GroupNudge> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final seen = (prefs.getStringList(_seenKey) ?? const []).toSet();
      final fresh = [for (final n in list) if (!seen.contains('${n.id}')) n];
      final init = prefs.getBool('${_seenKey}_init') ?? false;
      await prefs.setStringList(_seenKey, [for (final n in list) '${n.id}']);
      await prefs.setBool('${_seenKey}_init', true);
      // first run on this phone: just remember what was already waiting
      if (!init || fresh.isEmpty) return;
      for (final n in fresh.take(3)) {
        await StreakReminders.instance.showNow(
          _notificationBase + n.id % 1000,
          title: tr('{name} is waiting for you', {'name': n.from.fullname}),
          body: tr('{group}: do today\'s practice and keep your purple day.', {'group': n.groupName}),
          route: '/group/${n.groupSlug}',
        );
      }
    } catch (e) {
      debugPrint('nudge notification skipped: $e');
    }
  }
}

/// Polls [groupNudgesProvider] once a minute while the app is in the foreground (started by the tab
/// shell, so only while signed in).
class GroupNudgesPoller {
  GroupNudgesPoller(this._reload);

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
