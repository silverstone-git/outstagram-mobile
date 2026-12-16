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
  final bodies = <String, Object?>{};

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final key = '${o.method} ${o.path}';
    calls.add(key);
    bodies[key] = o.data;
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

Map<String, dynamic> appealJson({
  int id = 5,
  String status = 'asking',
  bool mine = false,
  bool canExplain = false,
  bool canVote = false,
  String? myVote,
  String? text,
  String? reason,
  String weekday = 'Tue',
  String? deadline,
}) => {
  'id': id,
  'group_slug': 'sunday-squad',
  'group_name': 'Sunday Squad',
  'username': 'me',
  'fullname': 'Me Myself',
  'avatar_url': null,
  'day': '2026-12-15',
  'weekday': weekday,
  'text': text,
  'status': status,
  'reason': reason,
  'created_at': '2026-12-16T03:00:00Z',
  'opened_at': status == 'open' ? '2026-12-16T04:00:00Z' : null,
  'decided_at': null,
  'deadline': deadline ?? '2026-12-18T03:00:00Z',
  'asked_by': {'username': 'rani', 'fullname': 'Rani', 'avatar_url': null},
  'is_mine': mine,
  'my_vote': myVote,
  'can_explain': canExplain,
  'can_vote': canVote,
  'tally': {'yes': 1, 'no': 0, 'counted': 2, 'needed': 2, 'group_size': 3},
};

/// G4 (docs/study-groups.md §5): "Ask why" appeals, explanation, votes, reinstatement.
void main() {
  test('appeals parse status, viewer flags, tally, deadline and utc times', () {
    final a = GroupAppeal.fromJson(
      appealJson(status: 'open', mine: true, canVote: false, text: 'Fever.', myVote: 'yes'),
    );
    expect(a.id, 5);
    expect(a.groupSlug, 'sunday-squad');
    expect(a.weekday, 'Tue');
    expect(a.status, 'open');
    expect(a.isActive, isTrue);
    expect(a.text, 'Fever.');
    expect(a.myVote, 'yes');
    expect(a.tallyYes, 1);
    expect(a.tallyNeeded, 2);
    expect(a.tallyCounted, 2);
    expect(a.tallyGroupSize, 3);
    expect(a.createdAt, DateTime.utc(2026, 12, 16, 3).toLocal());
    expect(a.deadline, DateTime.utc(2026, 12, 18, 3).toLocal());
    expect(a.askedBy?.username, 'rani');
    expect(a.firstName, 'Me');
    expect(a.isMine, isTrue);
    final decided = GroupAppeal.fromJson(appealJson(status: 'denied', reason: 'limit'));
    expect(decided.isActive, isFalse);
    expect(decided.reason, 'limit');
  });

  test('board rows carry appealable_days', () {
    final m = GroupBoardMember.fromJson({
      'username': 'rani',
      'fullname': 'Rani',
      'role': 'member',
      'is_me': false,
      'muted': false,
      'purple': {'current': 2, 'today_status': 'rest'},
      'nudgeable': false,
      'nudged_today': false,
      'appealable_days': ['2026-12-15', '2026-12-14'],
    });
    expect(m.appealableDays, ['2026-12-15', '2026-12-14']);
    final cleared = m.copyWith(appealableDays: const []);
    expect(cleared.appealableDays, isEmpty);
    expect(m.appealableDays, hasLength(2), reason: 'copyWith does not mutate');
    final none = GroupBoardMember.fromJson({
      'username': 'me',
      'fullname': 'Me',
      'role': 'owner',
      'is_me': true,
      'muted': false,
      'purple': {'current': 0, 'today_status': 'rest'},
      'nudgeable': false,
      'nudged_today': false,
    });
    expect(none.appealableDays, isEmpty, reason: 'old payloads default to no askable days');
  });

  test('GroupsApi hits the G4 appeal endpoints', () async {
    final r = FakeHttp({
      'GET /groups/sunday-squad/appeals': (200, [appealJson(status: 'asking', mine: true, canExplain: true)]),
      'POST /groups/sunday-squad/appeals': (201, appealJson()),
      'POST /appeals/5/explain': (200, appealJson(status: 'open', mine: true, text: 'Fever.')),
      'POST /appeals/5/vote': (200, appealJson(status: 'open', canVote: true, myVote: 'yes')),
      'GET /me/appeals': (200, [appealJson(status: 'asking', mine: true)]),
    });
    final api = GroupsApi(Api(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = r));
    final list = await api.appeals('sunday-squad');
    expect(list.single.canExplain, isTrue);
    final asked = await api.askAppeal('sunday-squad', 'rani', '2026-12-15');
    expect(asked.status, 'asking');
    final explained = await api.explainAppeal(5, 'Fever.');
    expect(explained.status, 'open');
    final voted = await api.voteAppeal(5, 'yes');
    expect(voted.myVote, 'yes');
    expect((await api.myAppeals()).single.isMine, isTrue);
    expect(r.calls, [
      'GET /groups/sunday-squad/appeals',
      'POST /groups/sunday-squad/appeals',
      'POST /appeals/5/explain',
      'POST /appeals/5/vote',
      'GET /me/appeals',
    ]);
    expect(r.bodies['POST /groups/sunday-squad/appeals'], {'username': 'rani', 'day': '2026-12-15'});
    expect(r.bodies['POST /appeals/5/explain'], {'text': 'Fever.'});
    expect(r.bodies['POST /appeals/5/vote'], {'vote': 'yes'});
  });

  testWidgets('Activity lists the appeals about me: an ask and an open vote', (tester) async {
    final r = FakeHttp({
      'GET /follow-requests': (200, []),
      'GET /me/nudges': (200, []),
      'GET /me/appeals': (
        200,
        [
          appealJson(id: 1, status: 'asking', mine: true, canExplain: true, weekday: 'Tue'),
          appealJson(id: 2, status: 'open', mine: true, weekday: 'Mon', deadline: '2026-12-17T03:00:00Z'),
        ],
      ),
    });
    final api = Api(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = r);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: const MaterialApp(home: ActivityScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('From your study groups'), findsOneWidget);
    expect(find.text('Your group asked what happened on Tue'), findsOneWidget);
    expect(find.textContaining('explain within 48 hours'), findsOneWidget);
    expect(find.text('Voting is open on your Mon explanation'), findsOneWidget);
    expect(find.textContaining('1/2 yes so far'), findsOneWidget);
  });
}
