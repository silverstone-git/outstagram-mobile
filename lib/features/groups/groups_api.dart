import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/api_client.dart';
import '../feed/models.dart' show Post;

/// Study groups, phase G1 (docs/study-groups.md; server: outstagram-server/src/repository/groups.py).
/// A group is public or private, holds at most 20 members, and every member can share an invite link
/// `${Env.webBase}/g/<slug>?ref=<username>` (plus `&code=<invite_code>` for private groups).

class GroupPurple {
  const GroupPurple({
    required this.current,
    required this.longest,
    required this.todayStatus,
    required this.todayQuestions,
    required this.minQuestions,
    required this.hasSchedules,
  });

  factory GroupPurple.fromJson(Map<String, dynamic> j) => GroupPurple(
    current: (j['current'] as num?)?.toInt() ?? 0,
    longest: (j['longest'] as num?)?.toInt() ?? 0,
    todayStatus: '${j['today_status'] ?? 'rest'}',
    todayQuestions: (j['today_questions'] as num?)?.toInt() ?? 0,
    minQuestions: (j['min_questions'] as num?)?.toInt() ?? 20,
    hasSchedules: j['has_schedules'] == true,
  );

  final int current, longest, todayQuestions, minQuestions;
  final String todayStatus; // done | pending | rest
  final bool hasSchedules;
}

class GroupMember {
  const GroupMember({
    required this.username,
    required this.fullname,
    this.avatarUrl,
    required this.role,
    required this.purple,
  });

  factory GroupMember.fromJson(Map<String, dynamic> j) => GroupMember(
    username: '${j['username'] ?? ''}',
    fullname: '${j['fullname'] ?? ''}',
    avatarUrl: j['avatar_url'] as String?,
    role: '${j['role'] ?? 'member'}',
    purple: GroupPurple.fromJson((j['purple'] as Map?)?.cast<String, dynamic>() ?? const {}),
  );

  final String username, fullname, role;
  final String? avatarUrl;
  final GroupPurple purple;
}

class GroupPerson {
  const GroupPerson({required this.username, required this.fullname, this.avatarUrl});

  factory GroupPerson.fromJson(Map<String, dynamic>? j) => GroupPerson(
    username: '${j?['username'] ?? ''}',
    fullname: '${j?['fullname'] ?? ''}',
    avatarUrl: j?['avatar_url'] as String?,
  );

  final String username, fullname;
  final String? avatarUrl;
}

/// A group in "my groups" (GET /groups/mine).
class GroupSummary {
  const GroupSummary({
    required this.slug,
    required this.name,
    required this.description,
    required this.visibility,
    required this.track,
    required this.memberCount,
    required this.maxMembers,
    required this.role,
    required this.creator,
  });

  factory GroupSummary.fromJson(Map<String, dynamic> j) => GroupSummary(
    slug: '${j['slug'] ?? ''}',
    name: '${j['name'] ?? ''}',
    description: '${j['description'] ?? ''}',
    visibility: '${j['visibility'] ?? 'public'}',
    track: j['track'] as String?,
    memberCount: (j['member_count'] as num?)?.toInt() ?? 0,
    maxMembers: (j['max_members'] as num?)?.toInt() ?? 20,
    role: '${j['role'] ?? 'member'}',
    creator: GroupPerson.fromJson((j['creator'] as Map?)?.cast<String, dynamic>()),
  );

  final String slug, name, description, visibility, role;
  final String? track;
  final int memberCount, maxMembers;
  final GroupPerson creator;

  bool get isPrivate => visibility == 'private';
}

/// A group as its members see it (GET /groups/{slug}, create, join).
class GroupDetail {
  const GroupDetail({
    required this.slug,
    required this.name,
    required this.description,
    required this.visibility,
    required this.track,
    required this.memberCount,
    required this.maxMembers,
    required this.inviteCode,
    required this.creator,
    required this.members,
    required this.myRole,
  });

  factory GroupDetail.fromJson(Map<String, dynamic> j) => GroupDetail(
    slug: '${j['slug'] ?? ''}',
    name: '${j['name'] ?? ''}',
    description: '${j['description'] ?? ''}',
    visibility: '${j['visibility'] ?? 'public'}',
    track: j['track'] as String?,
    memberCount: (j['member_count'] as num?)?.toInt() ?? 0,
    maxMembers: (j['max_members'] as num?)?.toInt() ?? 20,
    inviteCode: j['invite_code'] as String?,
    creator: GroupPerson.fromJson((j['creator'] as Map?)?.cast<String, dynamic>()),
    members: [
      for (final m in (j['members'] as List? ?? const [])) GroupMember.fromJson((m as Map).cast<String, dynamic>()),
    ],
    myRole: '${(j['me'] as Map?)?['role'] ?? 'member'}',
  );

  final String slug, name, description, visibility, myRole;
  final String? track, inviteCode;
  final int memberCount, maxMembers;
  final GroupPerson creator;
  final List<GroupMember> members;

  bool get isPrivate => visibility == 'private';
  bool get isOwner => myRole == 'owner';
  bool get isAdmin => myRole == 'owner' || myRole == 'admin';
}

/// What the public invite page shows (GET /public/groups/{slug}?code=), no auth needed.
class PublicGroup {
  const PublicGroup({
    required this.slug,
    required this.name,
    required this.description,
    required this.visibility,
    required this.track,
    required this.memberCount,
    required this.maxMembers,
    required this.creator,
    required this.members,
    required this.inviteValid,
    required this.combinedPurpleDays,
  });

  factory PublicGroup.fromJson(Map<String, dynamic> j) => PublicGroup(
    slug: '${j['slug'] ?? ''}',
    name: '${j['name'] ?? ''}',
    description: '${j['description'] ?? ''}',
    visibility: '${j['visibility'] ?? 'public'}',
    track: j['track'] as String?,
    memberCount: (j['member_count'] as num?)?.toInt() ?? 0,
    maxMembers: (j['max_members'] as num?)?.toInt() ?? 20,
    creator: GroupPerson.fromJson((j['creator'] as Map?)?.cast<String, dynamic>()),
    members: [
      for (final m in (j['members'] as List? ?? const [])) GroupMember.fromJson((m as Map).cast<String, dynamic>()),
    ],
    inviteValid: j['invite_valid'] == true,
    combinedPurpleDays: (j['combined_purple_days'] as num?)?.toInt() ?? 0,
  );

  final String slug, name, description, visibility;
  final String? track;
  final int memberCount, maxMembers, combinedPurpleDays;
  final GroupPerson creator;
  final List<GroupMember> members;
  final bool inviteValid;

  bool get isPrivate => visibility == 'private';
}

class GroupsApi {
  GroupsApi(this._api);

  final Api _api;

  Future<List<GroupSummary>> mine() async {
    final raw = await _api.get<List<dynamic>>('/groups/mine');
    return [for (final x in raw) GroupSummary.fromJson((x as Map).cast<String, dynamic>())];
  }

  Future<GroupDetail> detail(String slug) async =>
      GroupDetail.fromJson(await _api.get<Map<String, dynamic>>('/groups/${Uri.encodeComponent(slug)}'));

  Future<PublicGroup> publicView(String slug, {String? code}) async => PublicGroup.fromJson(
    await _api.get<Map<String, dynamic>>(
      '/public/groups/${Uri.encodeComponent(slug)}',
      query: {if (code != null && code.isNotEmpty) 'code': code},
    ),
  );

  Future<List<Post>> posts(String slug, int page) async {
    final raw = await _api.get<List<dynamic>>('/groups/${Uri.encodeComponent(slug)}/posts', query: {'page': page});
    return [for (final p in raw) Post.fromJson((p as Map).cast<String, dynamic>())];
  }

  Future<GroupDetail> create({
    required String name,
    String description = '',
    String visibility = 'public',
    String? track,
  }) async => GroupDetail.fromJson(
    await _api.post<Map<String, dynamic>>(
      '/groups',
      data: {
        'name': name,
        'description': description,
        'visibility': visibility,
        if (track != null && track.isNotEmpty) 'track': track,
      },
    ),
  );

  Future<GroupDetail> join(String slug, {String? code, String? ref}) async => GroupDetail.fromJson(
    await _api.post<Map<String, dynamic>>(
      '/groups/${Uri.encodeComponent(slug)}/join',
      data: {'code': code, 'ref': ref},
    ),
  );

  Future<void> leave(String slug) async {
    await _api.post<dynamic>('/groups/${Uri.encodeComponent(slug)}/leave');
  }

  Future<GroupDetail> rotateInvite(String slug) async =>
      GroupDetail.fromJson(await _api.post<Map<String, dynamic>>('/groups/${Uri.encodeComponent(slug)}/invite/rotate'));
}

final groupsApiProvider = Provider<GroupsApi>((ref) => GroupsApi(ref.read(apiProvider)));

/// The groups you are in: the Groups list and the composer's "post to" picker both read it.
final myGroupsProvider = FutureProvider.autoDispose<List<GroupSummary>>((ref) => ref.read(groupsApiProvider).mine());
