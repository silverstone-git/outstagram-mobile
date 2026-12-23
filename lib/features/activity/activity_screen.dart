import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui/bouncer.dart';
import '../account/account_api.dart' show socialProvider;
import '../../core/net/api_error.dart';
import '../../core/ui/avatar.dart';
import '../../core/ui/feedback.dart';
import '../feed/models.dart';
import '../feed/social_api.dart';
import '../groups/group_appeals.dart';
import '../groups/group_nudges.dart';
import '../groups/groups_api.dart';
import '../profile/profile_view.dart' show profileProvider;
import '../tutor/tutor_answers.dart';
import 'follow_requests.dart';
import 'package:outstagram/core/l10n/tr.dart';

class ActivityScreen extends ConsumerWidget {
  const ActivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final requests = ref.watch(followRequestsProvider);
    final nudges = ref.watch(groupNudgesProvider);
    final appeals = ref.watch(myAppealsProvider);
    final answers = ref.watch(tutorAnswersProvider);
    final answerList = answers.value ?? const <TutorAnswer>[];
    final reqList = requests.value ?? const <FollowRequest>[];
    final nudgeList = nudges.value ?? const <GroupNudge>[];
    // G4: active appeals first (the ask needs an explanation, an open vote is waiting on the group),
    // then recent outcomes.
    final allAppeals = appeals.value ?? const <GroupAppeal>[];
    final appealList = [...allAppeals.where((a) => a.isActive), ...allAppeals.where((a) => !a.isActive)];
    final anyValue = requests.hasValue || nudges.hasValue || appeals.hasValue || answers.hasValue;
    final loading = !anyValue && (requests.isLoading || nudges.isLoading || appeals.isLoading);
    // A failure in one list still shows the others when they loaded.
    final error = !anyValue && (requests.hasError || nudges.hasError || appeals.hasError)
        ? (requests.error ?? nudges.error ?? appeals.error)
        : null;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Activity'))),
      body: RefreshIndicator(
        onRefresh: () => Future.wait([
          ref.read(followRequestsProvider.notifier).reload(),
          ref.read(groupNudgesProvider.notifier).reload(),
          ref.read(myAppealsProvider.notifier).reload(),
          ref.read(tutorAnswersProvider.notifier).reload(),
        ]),
        child: loading
            ? const Bouncer()
            : error != null
            ? ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(40),
                    child: Center(child: Text(ApiException.from(error).message)),
                  ),
                ],
              )
            : (reqList.isEmpty && nudgeList.isEmpty && appealList.isEmpty && answerList.isEmpty)
            ? ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(32, 80, 32, 32),
                    child: Column(
                      children: [
                        Icon(Icons.notifications_none_rounded, size: 56, color: cs.primary),
                        const SizedBox(height: 12),
                        Text(tr('All quiet here'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 6),
                        Text(
                          ref.watch(socialProvider)
                              ? tr('Follow requests, study group nudges and appeals, and AI tutor answers show up here.')
                              : tr('AI tutor answers show up here.'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : ListView(
                children: [
                  if (answerList.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text(
                        tr('From your AI tutor'),
                        style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant),
                      ),
                    ),
                    for (final a in answerList) _AnswerTile(answer: a),
                  ],
                  if (nudgeList.isNotEmpty || appealList.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text(
                        tr('From your study groups'),
                        style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant),
                      ),
                    ),
                    for (final a in appealList) _AppealTile(appeal: a),
                    for (final n in nudgeList) _NudgeTile(nudge: n),
                  ],
                  if (reqList.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text(
                        tr('Follow requests'),
                        style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant),
                      ),
                    ),
                    for (final r in reqList) _RequestTile(request: r),
                  ],
                ],
              ),
      ),
    );
  }
}

/// An AI tutor answer the student hasn't read (it finished after they left the chat). Tap opens the chat.
class _AnswerTile extends ConsumerWidget {
  const _AnswerTile({required this.answer});

  final TutorAnswer answer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = answer;
    final cs = Theme.of(context).colorScheme;
    final q = a.question.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'[$*#`]'), '').trim();
    return ListTile(
      leading: CircleAvatar(
        radius: 22,
        backgroundColor: cs.primaryContainer,
        child: Icon(Icons.auto_awesome_rounded, color: cs.onPrimaryContainer),
      ),
      title: Text(tr('Your AI tutor answered'), style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(
        [if (q.isNotEmpty) q, if (a.at != null) timeAgo(a.at!)].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () {
        ref.read(tutorAnswersProvider.notifier).markRead([a.id]);
        context.push(a.route);
      },
    );
  }
}

/// A G4 appeal about me: "Your group asked what happened on Tue", the vote on my explanation, or
/// its outcome. Tap opens the group page (where the explanation / tally lives).
class _AppealTile extends StatelessWidget {
  const _AppealTile({required this.appeal});

  final GroupAppeal appeal;

  @override
  Widget build(BuildContext context) {
    final a = appeal;
    final when = a.decidedAt ?? a.createdAt;
    final String title;
    final String sub;
    switch (a.status) {
      case 'asking':
        title = tr('Your group asked what happened on {day}', {'day': a.weekday});
        sub = tr('{group} · explain within 48 hours', {'group': a.groupName});
      case 'open':
        title = tr('Voting is open on your {day} explanation', {'day': a.weekday});
        sub = tr('{group} · {yes}/{needed} yes so far', {
          'group': a.groupName,
          'yes': a.tallyYes,
          'needed': a.tallyNeeded,
        });
      case 'reinstated':
        title = tr('Your {day} was reinstated ❄️', {'day': a.weekday});
        sub = when == null ? a.groupName : tr('{group} · {when}', {'group': a.groupName, 'when': timeAgo(when)});
      default:
        title = tr('Your {day} was not reinstated this time', {'day': a.weekday});
        sub = when == null ? a.groupName : tr('{group} · {when}', {'group': a.groupName, 'when': timeAgo(when)});
    }
    return ListTile(
      leading: CircleAvatar(
        radius: 22,
        backgroundColor: Theme.of(context).colorScheme.primaryContainer,
        child: Icon(
          a.status == 'reinstated'
              ? Icons.ac_unit_rounded
              : (a.status == 'asking' ? Icons.help_outline_rounded : Icons.how_to_vote_outlined),
          color: Theme.of(context).colorScheme.onPrimaryContainer,
        ),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(sub),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => context.push('/group/${a.groupSlug}'),
    );
  }
}

/// A study-group nudge (G3): "{name} is waiting for you" in {group}. Tap opens the group's board.
class _NudgeTile extends StatelessWidget {
  const _NudgeTile({required this.nudge});

  final GroupNudge nudge;

  @override
  Widget build(BuildContext context) {
    final n = nudge;
    final name = n.from.fullname.isNotEmpty ? n.from.fullname : '@${n.from.username}';
    final at = n.at;
    return ListTile(
      leading: Avatar(name: n.from.username, url: n.from.avatarUrl, radius: 22),
      title: Text(tr('{name} is waiting for you', {'name': name}), style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(
        at == null
            ? tr('{group} · do today\'s practice and keep your purple day.', {'group': n.groupName})
            : tr('{group} · {when}', {'group': n.groupName, 'when': timeAgo(at)}),
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => context.push('/group/${n.groupSlug}'),
    );
  }
}

class _RequestTile extends ConsumerStatefulWidget {
  const _RequestTile({required this.request});

  final FollowRequest request;

  @override
  ConsumerState<_RequestTile> createState() => _RequestTileState();
}

class _RequestTileState extends ConsumerState<_RequestTile> {
  var _busy = false;

  /// null = still pending, else "Approved" / "Declined".
  String? _outcome;

  Future<void> _answer(bool approve) async {
    setState(() => _busy = true);
    try {
      final api = ref.read(socialApiProvider);
      await (approve ? api.approve(widget.request.id) : api.reject(widget.request.id));
      approve ? HapticFeedback.mediumImpact() : HapticFeedback.lightImpact();
      setState(() => _outcome = approve ? tr('Approved') : tr('Declined'));
      ref.read(followRequestsProvider.notifier).markAnswered(widget.request.id);
      if (approve) ref.invalidate(profileProvider); // your follower count went up
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    return ListTile(
      leading: Avatar(name: r.username, url: r.avatar, radius: 22),
      title: Text(r.username, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(
        r.at == null ? tr('wants to follow you') : tr('wants to follow you · {p0}', {'p0': timeAgo(r.at!)}),
      ),
      onTap: () => context.push('/u/${r.username}'),
      trailing: _outcome != null
          ? Chip(label: Text(_outcome!))
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: tr('Decline'),
                  onPressed: _busy ? null : () => _answer(false),
                  icon: const Icon(Icons.close_rounded),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                  onPressed: _busy ? null : () => _answer(true),
                  child: Text(tr('Approve')),
                ),
              ],
            ),
    );
  }
}
