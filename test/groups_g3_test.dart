import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/features/activity/activity_screen.dart';
import 'package:outstagram/features/groups/groups_api.dart';

class FakeHttp implements HttpClientAdapter {
  FakeHttp(this.routes);

  final Map<String, (int, Object?)> routes;
  final calls = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final key = '${o.method} ${o.path}';
    calls.add(key);
    final (status, json) = routes[key] ?? (404, {'detail': 'Not Found'});
    return ResponseBody.fromString(
      jsonEncode(json),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// G3 (docs/study-groups.md): the accountability board, nudges and their Activity item.
void main() {
  final boardJson = {
    'today': '2026-12-16',
    'member_count': 2,
    'max_members': 20,
    'members': [
      {
        'username': 'rani',
        'fullname': 'Rani',
        'avatar_url': null,
        'role': 'member',
        'is_me': false,
        'muted': false,
        'purple': {
          'current': 3,
          'longest': 5,
          'scheduled_today': true,
          'today_questions': 4,
          'min_questions': 21,
          'today_purple': false,
          'today_status': 'pending',
          'has_schedules': true,
        },
        'nudgeable': true,
        'nudged_today': false,
      },
      {
        'username': 'me',
        'fullname': 'Me',
        'avatar_url': null,
        'role': 'owner',
        'is_me': true,
        'muted': false,
        'purple': {
          'current': 7,
          'longest': 7,
          'scheduled_today': true,
          'today_questions': 25,
          'min_questions': 21,
          'today_purple': true,
          'today_status': 'done',
          'has_schedules': true,
        },
        'nudgeable': false,
        'nudged_today': false,
      },
    ],
  };

  test('board rows parse status, streak and nudge flags; a copy marks nudged_today', () {
    final b = GroupBoard.fromJson(boardJson);
    expect(b.memberCount, 2);
    expect(b.members.first.username, 'rani');
    expect(b.members.first.purple.todayStatus, 'pending');
    expect(b.members.first.nudgeable, isTrue);
    expect(b.members.first.nudgedToday, isFalse);
    expect(b.members.last.isMe, isTrue);
    final marked = b.copyWith(members: [
      for (final m in b.members) m.username == 'rani' ? m.copyWith(nudgedToday: true) : m,
    ]);
    expect(marked.members.first.nudgedToday, isTrue);
    expect(b.members.first.nudgedToday, isFalse, reason: 'the original board is not mutated');
  });

  test('nudges parse the sender, the group and the UTC time', () {
    final n = GroupNudge.fromJson({
      'id': 12,
      'group_slug': 'sunday-squad-a1b2c3',
      'group_name': 'Sunday Squad',
      'from': {'username': 'rani', 'fullname': 'Rani', 'avatar_url': null},
      'created_at': '2026-12-16T03:00:00Z',
    });
    expect(n.id, 12);
    expect(n.groupSlug, 'sunday-squad-a1b2c3');
    expect(n.from.fullname, 'Rani');
    expect(n.at, DateTime.utc(2026, 12, 16, 3).toLocal());
  });

  test('GroupsApi hits the board, nudge and my-nudges endpoints', () async {
    final r = FakeHttp({
      'GET /groups/sunday-squad/board': (200, boardJson),
      'POST /groups/sunday-squad/nudge/rani': (201, {'ok': true, 'duplicate': false, 'recipient': 'rani'}),
      'GET /me/nudges': (200, [
        {
          'id': 1,
          'group_slug': 'sunday-squad',
          'group_name': 'Sunday Squad',
          'from': {'username': 'rani', 'fullname': 'Rani', 'avatar_url': null},
          'created_at': '2026-12-16T03:00:00Z',
        },
      ]),
    });
    final api = GroupsApi(Api(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = r));
    final b = await api.board('sunday-squad');
    expect(b.members.first.username, 'rani');
    expect(await api.nudge('sunday-squad', 'rani'), isFalse);
    expect((await api.myNudges()).single.groupName, 'Sunday Squad');
    expect(r.calls, [
      'GET /groups/sunday-squad/board',
      'POST /groups/sunday-squad/nudge/rani',
      'GET /me/nudges',
    ]);
    r.routes['POST /groups/sunday-squad/nudge/rani'] = (201, {'ok': true, 'duplicate': true, 'recipient': 'rani'});
    expect(await api.nudge('sunday-squad', 'rani'), isTrue);
  });

  testWidgets('Activity lists a nudge from a study group', (tester) async {
    final r = FakeHttp({
      'GET /follow-requests': (200, []),
      'GET /me/nudges': (200, [
        {
          'id': 1,
          'group_slug': 'sunday-squad',
          'group_name': 'Sunday Squad',
          'from': {'username': 'rani', 'fullname': 'Rani', 'avatar_url': null},
          'created_at': '2026-12-16T03:00:00Z',
        },
      ]),
      'GET /me/appeals': (200, []),
    });
    final api = Api(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = r);
    await tester.pumpWidget(ProviderScope(
      overrides: [apiProvider.overrideWithValue(api)],
      child: const MaterialApp(home: ActivityScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('From your study groups'), findsOneWidget);
    expect(find.text('Rani is waiting for you'), findsOneWidget);
    expect(find.textContaining('Sunday Squad'), findsOneWidget);
  });
}
