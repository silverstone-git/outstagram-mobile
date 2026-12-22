import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';

/// Study timer (Pomodoro) on the server (outstagram-server src/repository/focus.py): finished blocks, stats and
/// the focus / learning-path leaderboards. The phone runs the timer; finished blocks queue on disk and upload
/// when the network is there ([FocusQueue]).
class FocusApi {
  FocusApi(this.api);
  final Api api;

  Future<FocusStats> log(List<Map<String, dynamic>> sessions) async {
    final j = await api.post<Map<String, dynamic>>('/me/focus', data: {'sessions': sessions});
    return FocusStats.fromJson(j['stats'] as Map<String, dynamic>);
  }

  Future<FocusStats> stats({int days = 7}) async =>
      FocusStats.fromJson(await api.get<Map<String, dynamic>>('/me/focus', query: {'days': days}));

  Future<void> delete(int id) => api.delete<dynamic>('/me/focus/$id');

  Future<Board> focusBoard(String scope) async =>
      Board.fromJson(await api.get<Map<String, dynamic>>('/leaderboard/focus', query: {'scope': scope}));

  Future<Board> pathBoard(String scope) async =>
      Board.fromJson(await api.get<Map<String, dynamic>>('/leaderboard/path', query: {'scope': scope}));
}

final focusApiProvider = Provider<FocusApi>((ref) => FocusApi(ref.watch(apiProvider)));

final focusStatsProvider = FutureProvider.autoDispose<FocusStats>((ref) => ref.watch(focusApiProvider).stats());

final focusBoardProvider = FutureProvider.autoDispose.family<Board, String>(
  (ref, scope) => ref.watch(focusApiProvider).focusBoard(scope),
);

final pathBoardProvider = FutureProvider.autoDispose.family<Board, String>(
  (ref, scope) => ref.watch(focusApiProvider).pathBoard(scope),
);

int _int(Object? v) => (v as num?)?.toInt() ?? 0;

class FocusDay {
  const FocusDay({required this.day, required this.focusMinutes, required this.breakMinutes, required this.sessions});
  factory FocusDay.fromJson(Map<String, dynamic> j) => FocusDay(
    day: DateTime.tryParse('${j['day']}') ?? DateTime(2000),
    focusMinutes: _int(j['focus_minutes']),
    breakMinutes: _int(j['break_minutes']),
    sessions: _int(j['sessions']),
  );
  final DateTime day;
  final int focusMinutes;
  final int breakMinutes;
  final int sessions;
}

class FocusStats {
  const FocusStats({
    required this.days,
    required this.today,
    required this.weekMinutes,
    required this.weekSessions,
    required this.streakDays,
    required this.private,
  });

  factory FocusStats.fromJson(Map<String, dynamic> j) {
    final t = (j['today'] as Map?)?.cast<String, dynamic>() ?? const {};
    final w = (j['week'] as Map?)?.cast<String, dynamic>() ?? const {};
    return FocusStats(
      days: [for (final d in (j['days'] as List? ?? const [])) FocusDay.fromJson((d as Map).cast<String, dynamic>())],
      today: FocusDay.fromJson({...t, 'day': DateTime.now().toIso8601String()}),
      weekMinutes: _int(w['focus_minutes']),
      weekSessions: _int(w['sessions']),
      streakDays: _int(j['streak_days']),
      private: j['private'] == true,
    );
  }

  final List<FocusDay> days;
  final FocusDay today;
  final int weekMinutes;
  final int weekSessions;
  final int streakDays;
  final bool private;
}

class BoardRow {
  const BoardRow({
    required this.rank,
    required this.username,
    required this.name,
    required this.avatarUrl,
    required this.isYou,
    required this.value,
    required this.detail,
  });

  /// [value]: focus minutes (focus board) or stars (path board); [detail]: sessions or chapters done.
  factory BoardRow.fromJson(Map<String, dynamic> j) => BoardRow(
    rank: _int(j['rank']),
    username: '${j['username'] ?? ''}',
    name: '${j['fullname'] ?? j['username'] ?? ''}',
    avatarUrl: j['avatar_url'] as String?,
    isYou: j['is_you'] == true,
    value: _int(j['focus_minutes'] ?? j['stars']),
    detail: _int(j['sessions'] ?? j['done']),
  );

  final int rank;
  final String username;
  final String name;
  final String? avatarUrl;
  final bool isYou;
  final int value;
  final int detail;
}

class Board {
  const Board({required this.rows, required this.you, required this.private, this.track, this.lessons = 0});

  factory Board.fromJson(Map<String, dynamic> j) => Board(
    rows: [for (final r in (j['rows'] as List? ?? const [])) BoardRow.fromJson((r as Map).cast<String, dynamic>())],
    you: j['you'] is Map ? BoardRow.fromJson((j['you'] as Map).cast<String, dynamic>()) : null,
    private: j['private'] == true,
    track: j['track'] as String?,
    lessons: _int(j['lessons']),
  );

  final List<BoardRow> rows;
  final BoardRow? you;
  final bool private;
  final String? track;
  final int lessons;
}

/// Finished blocks waiting to upload (offline, or the call failed). Each has a `client_id`, so re-sending is safe.
class FocusQueue {
  static const _key = 'focus_queue_v1';

  static Future<List<Map<String, dynamic>>> all() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null) return [];
    try {
      return [for (final x in jsonDecode(raw) as List) (x as Map).cast<String, dynamic>()];
    } catch (_) {
      return [];
    }
  }

  static Future<void> _save(List<Map<String, dynamic>> items) async {
    final p = await SharedPreferences.getInstance();
    // the server takes 50 per call and 30 days back; keep the newest 200
    final keep = items.length > 200 ? items.sublist(items.length - 200) : items;
    await p.setString(_key, jsonEncode(keep));
  }

  static Future<void> add(Map<String, dynamic> block) async => _save([...await all(), block]);

  /// Uploads what's queued (50 at a time). Returns the latest stats, or null if nothing went up.
  static Future<FocusStats?> flush(FocusApi api) async {
    var items = await all();
    FocusStats? last;
    while (items.isNotEmpty) {
      final batch = items.take(50).toList();
      try {
        last = await api.log(batch);
      } catch (e) {
        // a refused batch (422: too old, bad data) would block the queue forever: drop it; else retry later
        if (ApiException.from(e).status != 422) return last;
      }
      items = items.skip(batch.length).toList();
      await _save(items);
    }
    return last;
  }
}
