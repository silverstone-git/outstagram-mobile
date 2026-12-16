import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/features/groups/groups_api.dart';

class FakeHttp implements HttpClientAdapter {
  FakeHttp(this.routes);

  final Map<String, (int, Object?)> routes;
  final calls = <String>[];
  final queries = <String, Map<String, dynamic>>{};

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final key = '${o.method} ${o.path}';
    calls.add(key);
    queries[key] = Map<String, dynamic>.from(o.queryParameters);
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

/// G5 (docs/study-groups.md): growth — brought counts, invite stats and best groups on Explore.
void main() {
  test('group payloads parse brought counts and default them for older servers', () {
    final summary = GroupSummary.fromJson({
      'slug': 'sunday-squad',
      'name': 'Sunday Squad',
      'description': '',
      'visibility': 'public',
      'track': 'neet_ug',
      'member_count': 3,
      'max_members': 20,
      'role': 'owner',
      'creator': {'username': 'me', 'fullname': 'Me', 'avatar_url': null},
      'brought': 2,
    });
    expect(summary.brought, 2);
    final old = GroupSummary.fromJson({
      'slug': 'x',
      'name': 'X',
      'description': '',
      'visibility': 'public',
      'role': 'member',
      'creator': {'username': 'a', 'fullname': 'A'},
    });
    expect(old.brought, 0);

    final detail = GroupDetail.fromJson({
      'slug': 'sunday-squad',
      'name': 'Sunday Squad',
      'description': '',
      'visibility': 'public',
      'member_count': 2,
      'max_members': 20,
      'creator': {'username': 'me', 'fullname': 'Me'},
      'members': [
        {
          'username': 'me',
          'fullname': 'Me',
          'role': 'owner',
          'brought': 1,
          'purple': {'current': 2, 'today_status': 'done'},
        },
        {
          'username': 'riya',
          'fullname': 'Riya',
          'role': 'member',
          'purple': {'current': 0, 'today_status': 'rest'},
        },
      ],
      'me': {'role': 'owner', 'joined_at': '2026-12-16T03:00:00Z', 'brought': 1},
    });
    expect(detail.meBrought, 1);
    expect(detail.members.first.brought, 1);
    expect(detail.members.last.brought, 0);
  });

  test('invite stats and discover cards parse', () {
    final g = GroupGrowth.fromJson({
      'slug': 'sunday-squad',
      'name': 'Sunday Squad',
      'total_brought': 2,
      'total_opens': 5,
      'conversion': 0.4,
      'members': [
        {'username': 'me', 'fullname': 'Me', 'role': 'owner', 'brought': 2, 'opens': 5, 'conversion': 0.4},
        {'username': 'riya', 'fullname': 'Riya', 'role': 'member', 'brought': 0, 'opens': 0, 'conversion': null},
      ],
    });
    expect(g.totalBrought, 2);
    expect(g.totalOpens, 5);
    expect(g.conversion, 0.4);
    expect(g.members.first.brought, 2);
    expect(g.members.last.conversion, isNull);

    final d = DiscoverGroup.fromJson({
      'slug': 'physics-posse-1',
      'name': 'Physics Posse',
      'description': 'Daily drills',
      'track': 'neet_ug',
      'member_count': 12,
      'max_members': 20,
      'combined_purple_days': 34,
      'creator': {'username': 'ishita', 'fullname': 'Ishita Rao', 'avatar_url': null},
      'member_previews': [
        {'username': 'ishita', 'fullname': 'Ishita Rao', 'avatar_url': null},
      ],
      'created_at': '2026-12-15T03:00:00Z',
    });
    expect(d.slug, 'physics-posse-1');
    expect(d.memberCount, 12);
    expect(d.combinedPurpleDays, 34);
    expect(d.creator.username, 'ishita');
    expect(d.memberPreviews.single.fullname, 'Ishita Rao');
    expect(d.createdAt, DateTime.utc(2026, 12, 15, 3).toLocal());
  });

  test('GroupsApi passes ref to the public page and hits growth + discover', () async {
    final r = FakeHttp({
      'GET /public/groups/sunday-squad': (
        200,
        {
          'slug': 'sunday-squad',
          'name': 'Sunday Squad',
          'visibility': 'public',
          'member_count': 1,
          'max_members': 20,
          'creator': {'username': 'me', 'fullname': 'Me'},
          'private': false,
          'invite_valid': true,
          'description': '',
          'members': [],
          'combined_purple_days': 0,
        },
      ),
      'GET /groups/sunday-squad/growth': (
        200,
        {
          'slug': 'sunday-squad',
          'name': 'Sunday Squad',
          'total_brought': 0,
          'total_opens': 0,
          'conversion': null,
          'members': [],
        },
      ),
      'GET /explore/groups': (
        200,
        [
          {
            'slug': 'physics-posse-1',
            'name': 'Physics Posse',
            'description': '',
            'member_count': 12,
            'max_members': 20,
            'combined_purple_days': 34,
            'creator': {'username': 'ishita', 'fullname': 'Ishita Rao'},
            'member_previews': [],
            'created_at': '2026-12-15T03:00:00Z',
          },
        ],
      ),
    });
    final api = GroupsApi(Api(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = r));
    await api.publicView('sunday-squad', code: 'ABC', ref: 'rani');
    expect(r.queries['GET /public/groups/sunday-squad'], {'code': 'ABC', 'ref': 'rani'});
    await api.publicView('sunday-squad');
    expect(r.queries['GET /public/groups/sunday-squad'], isEmpty);
    final growth = await api.growth('sunday-squad');
    expect(growth.members, isEmpty);
    final groups = await api.discover(limit: 3);
    expect(groups.single.name, 'Physics Posse');
    expect(r.queries['GET /explore/groups'], {'limit': 3});
    expect(r.calls, [
      'GET /public/groups/sunday-squad',
      'GET /public/groups/sunday-squad',
      'GET /groups/sunday-squad/growth',
      'GET /explore/groups',
    ]);
  });
}
