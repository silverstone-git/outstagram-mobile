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
    this.brought = 0,
  });

  factory GroupMember.fromJson(Map<String, dynamic> j) => GroupMember(
    username: '${j['username'] ?? ''}',
    fullname: '${j['fullname'] ?? ''}',
    avatarUrl: j['avatar_url'] as String?,
    role: '${j['role'] ?? 'member'}',
    purple: GroupPurple.fromJson((j['purple'] as Map?)?.cast<String, dynamic>() ?? const {}),
    brought: (j['brought'] as num?)?.toInt() ?? 0,
  );

  final String username, fullname, role;
  final String? avatarUrl;
  final GroupPurple purple;

  /// G5: current members who joined via this member's invite link.
  final int brought;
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
    this.brought = 0,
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
    brought: (j['brought'] as num?)?.toInt() ?? 0,
  );

  final String slug, name, description, visibility, role;
  final String? track;
  final int memberCount, maxMembers;
  final GroupPerson creator;

  /// G5: members I brought into this group via my invite link.
  final int brought;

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
    this.meBrought = 0,
  });

  factory GroupDetail.fromJson(Map<String, dynamic> j) {
    final me = (j['me'] as Map?)?.cast<String, dynamic>() ?? const {};
    return GroupDetail(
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
      myRole: '${me['role'] ?? 'member'}',
      meBrought: (me['brought'] as num?)?.toInt() ?? 0,
    );
  }

  final String slug, name, description, visibility, myRole;
  final String? track, inviteCode;
  final int memberCount, maxMembers;

  /// G5: members I brought into this group via my invite link.
  final int meBrought;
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

/// One row of the accountability board (G3, GET /groups/{slug}/board): a member with today's status,
/// their purple streak, and whether the viewer can nudge them (or already did today).
class GroupBoardMember {
  const GroupBoardMember({
    required this.username,
    required this.fullname,
    this.avatarUrl,
    required this.role,
    required this.isMe,
    required this.muted,
    required this.purple,
    required this.nudgeable,
    required this.nudgedToday,
    this.appealableDays = const [],
  });

  factory GroupBoardMember.fromJson(Map<String, dynamic> j) => GroupBoardMember(
    username: '${j['username'] ?? ''}',
    fullname: '${j['fullname'] ?? ''}',
    avatarUrl: j['avatar_url'] as String?,
    role: '${j['role'] ?? 'member'}',
    isMe: j['is_me'] == true,
    muted: j['muted'] == true,
    purple: GroupPurple.fromJson((j['purple'] as Map?)?.cast<String, dynamic>() ?? const {}),
    nudgeable: j['nudgeable'] == true,
    nudgedToday: j['nudged_today'] == true,
    appealableDays: [for (final d in (j['appealable_days'] as List? ?? const [])) '$d'],
  );

  final String username, fullname, role;
  final String? avatarUrl;
  final bool isMe, muted, nudgeable, nudgedToday;

  /// G4: missed days the viewer can still "Ask why" about (ISO dates, newest first; empty for
  /// oneself or a muted viewer).
  final List<String> appealableDays;
  final GroupPurple purple;

  GroupBoardMember copyWith({bool? nudgedToday, List<String>? appealableDays}) => GroupBoardMember(
    username: username,
    fullname: fullname,
    avatarUrl: avatarUrl,
    role: role,
    isMe: isMe,
    muted: muted,
    purple: purple,
    nudgeable: nudgeable,
    nudgedToday: nudgedToday ?? this.nudgedToday,
    appealableDays: appealableDays ?? this.appealableDays,
  );
}

/// The group's board, already sorted by the server: the members still to do today first, then streak.
class GroupBoard {
  const GroupBoard({required this.today, required this.memberCount, required this.maxMembers, required this.members});

  factory GroupBoard.fromJson(Map<String, dynamic> j) => GroupBoard(
    today: '${j['today'] ?? ''}',
    memberCount: (j['member_count'] as num?)?.toInt() ?? 0,
    maxMembers: (j['max_members'] as num?)?.toInt() ?? 20,
    members: [
      for (final m in (j['members'] as List? ?? const []))
        GroupBoardMember.fromJson((m as Map).cast<String, dynamic>()),
    ],
  );

  final String today;
  final int memberCount, maxMembers;
  final List<GroupBoardMember> members;

  GroupBoard copyWith({List<GroupBoardMember>? members}) =>
      GroupBoard(today: today, memberCount: memberCount, maxMembers: maxMembers, members: members ?? this.members);
}

/// A "we're waiting for you" nudge sent to me by a group mate (GET /me/nudges).
class GroupNudge {
  const GroupNudge({
    required this.id,
    required this.groupSlug,
    required this.groupName,
    required this.from,
    required this.at,
  });

  factory GroupNudge.fromJson(Map<String, dynamic> j) => GroupNudge(
    id: (j['id'] as num?)?.toInt() ?? 0,
    groupSlug: '${j['group_slug'] ?? ''}',
    groupName: '${j['group_name'] ?? ''}',
    from: GroupPerson.fromJson((j['from'] as Map?)?.cast<String, dynamic>()),
    at: DateTime.tryParse('${j['created_at'] ?? ''}')?.toLocal(),
  );

  final int id;
  final String groupSlug, groupName;
  final GroupPerson from;
  final DateTime? at;
}

/// G4: an "Ask why" appeal for a missed purple day: the member explains (48 h), the counted others
/// vote (48 h), enough yes votes reinstate the day as a streak freeze (`frozen`).
class GroupAppeal {
  const GroupAppeal({
    required this.id,
    required this.groupSlug,
    required this.groupName,
    required this.username,
    required this.fullname,
    this.avatarUrl,
    required this.day,
    required this.weekday,
    this.text,
    required this.status,
    this.reason,
    this.createdAt,
    this.openedAt,
    this.decidedAt,
    this.deadline,
    this.askedBy,
    required this.isMine,
    this.myVote,
    required this.canExplain,
    required this.canVote,
    required this.tallyYes,
    required this.tallyNo,
    required this.tallyCounted,
    required this.tallyNeeded,
    required this.tallyGroupSize,
  });

  factory GroupAppeal.fromJson(Map<String, dynamic> j) {
    final tally = (j['tally'] as Map?)?.cast<String, dynamic>() ?? const {};
    DateTime? at(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;
    return GroupAppeal(
      id: (j['id'] as num?)?.toInt() ?? 0,
      groupSlug: '${j['group_slug'] ?? ''}',
      groupName: '${j['group_name'] ?? ''}',
      username: '${j['username'] ?? ''}',
      fullname: '${j['fullname'] ?? ''}',
      avatarUrl: j['avatar_url'] as String?,
      day: '${j['day'] ?? ''}',
      weekday: '${j['weekday'] ?? ''}',
      text: j['text'] as String?,
      status: '${j['status'] ?? 'asking'}',
      reason: j['reason'] as String?,
      createdAt: at(j['created_at']),
      openedAt: at(j['opened_at']),
      decidedAt: at(j['decided_at']),
      deadline: at(j['deadline']),
      askedBy: j['asked_by'] == null ? null : GroupPerson.fromJson((j['asked_by'] as Map).cast<String, dynamic>()),
      isMine: j['is_mine'] == true,
      myVote: j['my_vote'] as String?,
      canExplain: j['can_explain'] == true,
      canVote: j['can_vote'] == true,
      tallyYes: (tally['yes'] as num?)?.toInt() ?? 0,
      tallyNo: (tally['no'] as num?)?.toInt() ?? 0,
      tallyCounted: (tally['counted'] as num?)?.toInt() ?? 0,
      tallyNeeded: (tally['needed'] as num?)?.toInt() ?? 1,
      tallyGroupSize: (tally['group_size'] as num?)?.toInt() ?? 0,
    );
  }

  final int id;
  final String groupSlug, groupName, username, fullname;
  final String? avatarUrl;
  final String day, weekday;
  final String? text, reason; // status: asking | open | reinstated | denied | expired
  final String status;
  final DateTime? createdAt, openedAt, decidedAt, deadline;
  final GroupPerson? askedBy;
  final bool isMine, canExplain, canVote;
  final String? myVote; // yes | no
  final int tallyYes, tallyNo, tallyCounted, tallyNeeded, tallyGroupSize;

  String get firstName {
    final n = (fullname.trim().isNotEmpty ? fullname : username).trim();
    return n.isEmpty ? username : n.split(RegExp(r'\s+')).first;
  }

  bool get isActive => status == 'asking' || status == 'open';
}

/// G5: invite-link growth for the group's owner/admins (GET /groups/{slug}/growth).
class GroupGrowthMember {
  const GroupGrowthMember({
    required this.username,
    required this.fullname,
    this.avatarUrl,
    required this.role,
    required this.brought,
    required this.opens,
    this.conversion,
  });

  factory GroupGrowthMember.fromJson(Map<String, dynamic> j) => GroupGrowthMember(
    username: '${j['username'] ?? ''}',
    fullname: '${j['fullname'] ?? ''}',
    avatarUrl: j['avatar_url'] as String?,
    role: '${j['role'] ?? 'member'}',
    brought: (j['brought'] as num?)?.toInt() ?? 0,
    opens: (j['opens'] as num?)?.toInt() ?? 0,
    conversion: (j['conversion'] as num?)?.toDouble(),
  );

  final String username, fullname, role;
  final String? avatarUrl;
  final int brought, opens;
  final double? conversion; // 0..1, null when the link was never opened
}

class GroupGrowth {
  const GroupGrowth({
    required this.slug,
    required this.name,
    required this.totalBrought,
    required this.totalOpens,
    this.conversion,
    required this.members,
  });

  factory GroupGrowth.fromJson(Map<String, dynamic> j) => GroupGrowth(
    slug: '${j['slug'] ?? ''}',
    name: '${j['name'] ?? ''}',
    totalBrought: (j['total_brought'] as num?)?.toInt() ?? 0,
    totalOpens: (j['total_opens'] as num?)?.toInt() ?? 0,
    conversion: (j['conversion'] as num?)?.toDouble(),
    members: [
      for (final m in (j['members'] as List? ?? const []))
        GroupGrowthMember.fromJson((m as Map).cast<String, dynamic>()),
    ],
  );

  final String slug, name;
  final int totalBrought, totalOpens;
  final double? conversion;
  final List<GroupGrowthMember> members;
}

/// G5: a "best group" card on Explore (GET /explore/groups; public groups only).
class DiscoverGroup {
  const DiscoverGroup({
    required this.slug,
    required this.name,
    required this.description,
    this.track,
    required this.memberCount,
    required this.maxMembers,
    required this.combinedPurpleDays,
    required this.creator,
    required this.memberPreviews,
    this.createdAt,
  });

  factory DiscoverGroup.fromJson(Map<String, dynamic> j) => DiscoverGroup(
    slug: '${j['slug'] ?? ''}',
    name: '${j['name'] ?? ''}',
    description: '${j['description'] ?? ''}',
    track: j['track'] as String?,
    memberCount: (j['member_count'] as num?)?.toInt() ?? 0,
    maxMembers: (j['max_members'] as num?)?.toInt() ?? 20,
    combinedPurpleDays: (j['combined_purple_days'] as num?)?.toInt() ?? 0,
    creator: GroupPerson.fromJson((j['creator'] as Map?)?.cast<String, dynamic>()),
    memberPreviews: [
      for (final p in (j['member_previews'] as List? ?? const []))
        GroupPerson.fromJson((p as Map).cast<String, dynamic>()),
    ],
    createdAt: DateTime.tryParse('${j['created_at'] ?? ''}')?.toLocal(),
  );

  final String slug, name, description;
  final String? track;
  final int memberCount, maxMembers, combinedPurpleDays;
  final GroupPerson creator;
  final List<GroupPerson> memberPreviews;
  final DateTime? createdAt;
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

  /// The public group page. `ref` (a member's username from the invite link) counts one invite-link
  /// open per visitor per day, for the invite stats (G5).
  Future<PublicGroup> publicView(String slug, {String? code, String? ref}) async => PublicGroup.fromJson(
    await _api.get<Map<String, dynamic>>(
      '/public/groups/${Uri.encodeComponent(slug)}',
      query: {if (code != null && code.isNotEmpty) 'code': code, if (ref != null && ref.isNotEmpty) 'ref': ref},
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

  /// G3: the accountability board (members only).
  Future<GroupBoard> board(String slug) async =>
      GroupBoard.fromJson(await _api.get<Map<String, dynamic>>('/groups/${Uri.encodeComponent(slug)}/board'));

  /// G3: nudge a member whose practice is still pending. Returns true when it was already sent today
  /// (a harmless repeat), false when this call sent it.
  Future<bool> nudge(String slug, String username) async {
    final r = await _api.post<Map<String, dynamic>>(
      '/groups/${Uri.encodeComponent(slug)}/nudge/${Uri.encodeComponent(username)}',
    );
    return r['duplicate'] == true;
  }

  /// G3: nudges sent to me in the last two days (Activity items).
  Future<List<GroupNudge>> myNudges() async {
    final raw = await _api.get<List<dynamic>>('/me/nudges');
    return [for (final x in raw) GroupNudge.fromJson((x as Map).cast<String, dynamic>())];
  }

  /// G4: the group's appeals (members only): active ones to explain / vote on, then recent outcomes.
  Future<List<GroupAppeal>> appeals(String slug) async {
    final raw = await _api.get<List<dynamic>>('/groups/${Uri.encodeComponent(slug)}/appeals');
    return [for (final x in raw) GroupAppeal.fromJson((x as Map).cast<String, dynamic>())];
  }

  /// G4: ask why about a member's missed purple day.
  Future<GroupAppeal> askAppeal(String slug, String username, String day) async => GroupAppeal.fromJson(
    await _api.post<Map<String, dynamic>>(
      '/groups/${Uri.encodeComponent(slug)}/appeals',
      data: {'username': username, 'day': day},
    ),
  );

  /// G4: the appellant explains what happened (within 48 h of being asked).
  Future<GroupAppeal> explainAppeal(int id, String text) async =>
      GroupAppeal.fromJson(await _api.post<Map<String, dynamic>>('/appeals/$id/explain', data: {'text': text}));

  /// G4: a counted other votes yes (reinstate) or no (not this time).
  Future<GroupAppeal> voteAppeal(int id, String vote) async =>
      GroupAppeal.fromJson(await _api.post<Map<String, dynamic>>('/appeals/$id/vote', data: {'vote': vote}));

  /// G4: appeals about me (asks, open votes on my explanation, recent outcomes) for Activity.
  Future<List<GroupAppeal>> myAppeals() async {
    final raw = await _api.get<List<dynamic>>('/me/appeals');
    return [for (final x in raw) GroupAppeal.fromJson((x as Map).cast<String, dynamic>())];
  }

  /// G5: invite-link growth for the group's owner/admins (brought, link opens, conversion).
  Future<GroupGrowth> growth(String slug) async =>
      GroupGrowth.fromJson(await _api.get<Map<String, dynamic>>('/groups/${Uri.encodeComponent(slug)}/growth'));

  /// G5: best public groups for Explore (public, 2+ members, ones I'm not in), best first.
  Future<List<DiscoverGroup>> discover({int limit = 6}) async {
    final raw = await _api.get<List<dynamic>>('/explore/groups', query: {'limit': limit});
    return [for (final x in raw) DiscoverGroup.fromJson((x as Map).cast<String, dynamic>())];
  }
}

final groupsApiProvider = Provider<GroupsApi>((ref) => GroupsApi(ref.read(apiProvider)));

/// The groups you are in: the Groups list and the composer's "post to" picker both read it.
final myGroupsProvider = FutureProvider.autoDispose<List<GroupSummary>>((ref) => ref.read(groupsApiProvider).mine());

/// G5: the "Best study groups" cards on the Explore tab (public groups only, not mine).
final discoverGroupsProvider = FutureProvider.autoDispose<List<DiscoverGroup>>(
  (ref) => ref.read(groupsApiProvider).discover(),
);
