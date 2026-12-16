import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/theme.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/config/env.dart';
import '../../core/l10n/tr.dart';
import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';
import '../../core/ui/feedback.dart';
import '../compose/compose_draft.dart';
import '../compose/compose_screen.dart' show postsVersionProvider;
import '../exams/exams_home_screen.dart' show examTrackProvider;
import '../exams/tracks.dart';
import '../feed/post_list.dart';
import 'groups_api.dart';

/// Study groups, phase G1 (docs/study-groups.md): list my groups, create one, open one from an invite link.
/// Every group holds at most 20 members; a purple day is a day a member finished their scheduled exam practice.

const _trackNames = <String, String>{
  'neet_ug': 'NEET UG',
  'jee_main': 'JEE Main',
  'cuet_ug': 'CUET UG',
  'cbse_board_exam_12': 'CBSE Class 12',
  'cbse_board_exam_10': 'CBSE Class 10',
  'pg_physics': 'PG Physics',
};
String _trackLabel(String? id) => id == null ? '' : (_trackNames[id] ?? id.replaceAll('_', ' '));

String _todayLabel(GroupPurple p) {
  if (!p.hasSchedules) return tr('No exams scheduled yet');
  if (p.todayStatus == 'rest') return tr('Rest day');
  if (p.todayStatus == 'done') return tr('Purple day done');
  return tr('{n}/{m} questions today', {'n': p.todayQuestions, 'm': p.minQuestions});
}

/// The shareable invite link other people open (website page and app deep link /g/:slug).
String groupInviteLink({required String slug, String? inviter, String? code, bool private = false}) {
  final base = Env.webBase.replaceAll(RegExp(r'/+$'), '');
  final q = <String>[
    if (inviter != null && inviter.isNotEmpty) 'ref=${Uri.encodeQueryComponent(inviter)}',
    if (private && code != null && code.isNotEmpty) 'code=${Uri.encodeQueryComponent(code)}',
  ];
  return '$base/g/${Uri.encodeComponent(slug)}${q.isEmpty ? '' : '?${q.join('&')}'}';
}

Future<void> _shareInvite(BuildContext context, WidgetRef ref, GroupDetail d) async {
  final me = ref.read(authControllerProvider).value?.user.username;
  final link = groupInviteLink(
    slug: d.slug,
    inviter: me,
    code: d.isPrivate ? d.inviteCode : null,
    private: d.isPrivate,
  );
  HapticFeedback.mediumImpact();
  await SharePlus.instance.share(
    ShareParams(
      text: tr(
        'Join {name} on Outstagram — a study group of up to 20 students keeping their purple streak going together.\n{link}',
        {'name': d.name, 'link': link},
      ),
    ),
  );
}

Future<void> _shareCard(BuildContext context, WidgetRef ref, GroupDetail d) async {
  final dio = ref.read(dioProvider);
  final bytes = await dio
      .get<List<int>>(
        '/public/groups/${Uri.encodeComponent(d.slug)}/card.png',
        queryParameters: {if (d.isPrivate && (d.inviteCode ?? '').isNotEmpty) 'code': d.inviteCode},
        options: Options(responseType: ResponseType.bytes),
      )
      .then((r) => r.data ?? const <int>[]);
  if (bytes.isEmpty) throw ApiException(tr('Could not make the card'));
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/outstagram-group-${d.slug}.png');
  await file.writeAsBytes(bytes, flush: true);
  HapticFeedback.mediumImpact();
  final me = ref.read(authControllerProvider).value?.user.username;
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile(file.path, mimeType: 'image/png')],
      text: groupInviteLink(slug: d.slug, inviter: me, code: d.isPrivate ? d.inviteCode : null, private: d.isPrivate),
    ),
  );
}

bool _isDark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

/// Purple used for text/icons/pills: the deep purple is too dark on the dark surface, the bright
/// purple is too pale on white. Same idea for the pending status (orange on dark, amber on light).
Color _purpleFg(BuildContext c) => _isDark(c) ? Brand.purple : Brand.purpleDeep;
Color _pendingFg(BuildContext c) => _isDark(c) ? Brand.flameOrange : Brand.amber;

/// The shared card look of the group page: board rows, appeals, group cards.
BoxDecoration _cardBox(BuildContext c) {
  final cs = Theme.of(c).colorScheme;
  return BoxDecoration(
    color: cs.surfaceContainer,
    borderRadius: BorderRadius.circular(16),
    border: Border.all(color: cs.outlineVariant),
  );
}

Widget _avatar(String name, String? url, double radius) {
  final src = (url != null && url.isNotEmpty) ? url : 'https://api.dicebear.com/7.x/avataaars/svg?seed=$name';
  return CircleAvatar(
    radius: radius,
    backgroundColor: Brand.purple.withValues(alpha: 0.15),
    foregroundImage: NetworkImage(src),
    child: Text(name.isEmpty ? '?' : name[0].toUpperCase()),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, this.icon, this.color});
  final String text;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? cs.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: c.withValues(alpha: _isDark(context) ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 13, color: c), const SizedBox(width: 4)],
          Text(
            text,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c),
          ),
        ],
      ),
    );
  }
}

Widget _memberTile(BuildContext context, GroupMember m, {Widget? trailing}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        _avatar(m.username, m.avatarUrl, 18),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      m.fullname,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (m.role == 'owner') ...[
                    const SizedBox(width: 6),
                    _Pill(text: tr('Owner'), color: _purpleFg(context)),
                  ],
                ],
              ),
              Text(
                '@${m.username}',
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.auto_awesome_rounded, size: 14, color: _purpleFg(context)),
                const SizedBox(width: 3),
                Text(
                  '${m.purple.current}',
                  style: TextStyle(fontWeight: FontWeight.w800, color: _purpleFg(context)),
                ),
              ],
            ),
            Text(
              _todayLabel(m.purple),
              style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
        ?trailing,
      ],
    ),
  );
}

/// G5: one member's row in the owner/admin "Invite stats": how many they brought, link opens, conversion.
Widget _growthTile(BuildContext context, GroupGrowthMember m) {
  final cs = Theme.of(context).colorScheme;
  final opens = m.opens == 1 ? tr('1 link open') : tr('{n} link opens', {'n': m.opens});
  final pct = m.conversion == null ? '' : ' · ${(m.conversion! * 100).round()}%';
  return Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    decoration: _cardBox(context),
    child: Row(
      children: [
        _avatar(m.username, m.avatarUrl, 16),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                m.fullname,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                '@${m.username}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              m.brought == 1 ? tr('Brought 1') : tr('Brought {n}', {'n': m.brought}),
              style: TextStyle(fontWeight: FontWeight.w700, color: _purpleFg(context)),
            ),
            Text('$opens$pct', style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
          ],
        ),
      ],
    ),
  );
}

/// A row of the G3 accountability board: who is still to do today's practice, their purple streak,
/// and a Nudge button for the ones the viewer can nudge (or "Nudged" once they did). G4 adds an
/// "Ask why" button for a missed purple day still inside the 48 h window.
Widget _boardTile(
  BuildContext context,
  GroupBoardMember m, {
  required bool nudging,
  VoidCallback? onNudge,
  bool asking = false,
  VoidCallback? onAskWhy,
}) {
  final cs = Theme.of(context).colorScheme;
  final p = m.purple;
  final done = p.todayStatus == 'done';
  final pending = p.todayStatus == 'pending';
  final statusColor = done ? _purpleFg(context) : (pending ? _pendingFg(context) : cs.onSurfaceVariant);
  final statusIcon = done
      ? Icons.check_circle_rounded
      : (pending
            ? Icons.hourglass_bottom_rounded
            : (p.todayStatus == 'rest' ? Icons.bedtime_rounded : Icons.event_busy_rounded));
  final actionStyle = OutlinedButton.styleFrom(
    foregroundColor: _purpleFg(context),
    side: BorderSide(color: _purpleFg(context).withValues(alpha: 0.45)),
    minimumSize: const Size(0, 32),
    padding: const EdgeInsets.symmetric(horizontal: 10),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
  );
  return Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    decoration: _cardBox(context),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _avatar(m.username, m.avatarUrl, 18),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    m.fullname,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (m.isMe) _Pill(text: tr('You'), color: _purpleFg(context)),
                  if (m.role == 'owner') _Pill(text: tr('Owner'), color: _purpleFg(context)),
                ],
              ),
              Text('@${m.username}', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              const SizedBox(height: 2),
              Row(
                children: [
                  Icon(statusIcon, size: 13, color: statusColor),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      _todayLabel(p),
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: statusColor),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.auto_awesome_rounded, size: 14, color: _purpleFg(context)),
                  const SizedBox(width: 3),
                  Text(
                    '${p.current}',
                    style: TextStyle(fontWeight: FontWeight.w800, color: _purpleFg(context)),
                  ),
                ],
              ),
            ),
            if (m.nudgedToday || m.nudgeable || m.muted || m.appealableDays.isNotEmpty) const SizedBox(height: 5),
            if (m.nudgedToday)
              _Pill(text: tr('Nudged'), icon: Icons.check_rounded, color: cs.onSurfaceVariant)
            else if (m.nudgeable)
              OutlinedButton(
                onPressed: onNudge,
                style: actionStyle,
                child: nudging
                    ? const SizedBox(height: 14, width: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.waving_hand_rounded, size: 14),
                          const SizedBox(width: 4),
                          Text(tr('Nudge'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        ],
                      ),
              )
            else if (m.muted)
              _Pill(text: tr('Muted'), icon: Icons.notifications_off_rounded, color: cs.onSurfaceVariant),
            if (m.appealableDays.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: OutlinedButton(
                  onPressed: onAskWhy,
                  style: actionStyle,
                  child: asking
                      ? const SizedBox(height: 14, width: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.help_outline_rounded, size: 14),
                            const SizedBox(width: 4),
                            Text(tr('Ask why'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          ],
                        ),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

/// G4: one "Ask why" appeal card on the group page: the ask (explain), the open vote, or the outcome.
Widget _appealCard(
  BuildContext context,
  GroupAppeal a, {
  required String hoursLeft,
  required String Function(String?) reasonText,
  required bool votingBusy,
  required String? votingKey,
  required VoidCallback onExplain,
  required void Function(String vote) onVote,
}) {
  final cs = Theme.of(context).colorScheme;
  final name = _GroupDetailScreenState._firstName(a.fullname, a.username);
  final String badge;
  final Color badgeColor;
  switch (a.status) {
    case 'asking':
      badge = tr('Waiting for explanation');
      badgeColor = _pendingFg(context);
    case 'open':
      badge = tr('Vote open');
      badgeColor = _purpleFg(context);
    case 'reinstated':
      badge = tr('Reinstated ❄️');
      badgeColor = _purpleFg(context);
    case 'denied':
      badge = tr('Not reinstated');
      badgeColor = cs.onSurfaceVariant;
    default:
      badge = tr('Expired');
      badgeColor = cs.onSurfaceVariant;
  }
  final askedBy = a.askedBy;
  final askedName = askedBy == null ? '' : (askedBy.fullname.isNotEmpty ? askedBy.fullname : '@${askedBy.username}');
  final reason = reasonText(a.reason);
  final small = TextStyle(fontSize: 12, color: cs.onSurfaceVariant, height: 1.35);

  Widget voteButton(String vote, String label, {required bool selected}) {
    final key = '${a.id}:$vote';
    final isYes = vote == 'yes';
    final child = votingKey == key
        ? const SizedBox(height: 14, width: 14, child: CircularProgressIndicator(strokeWidth: 2))
        : Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600));
    final onPressed = votingBusy ? null : () => onVote(vote);
    if (selected) {
      // yes = the app's primary accent; no = a neutral raised fill (green would read as "good")
      final style = FilledButton.styleFrom(
        backgroundColor: isYes ? null : cs.surfaceContainerHighest,
        foregroundColor: isYes ? null : cs.onSurface,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      );
      return FilledButton(onPressed: onPressed, style: style, child: child);
    }
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: isYes ? _purpleFg(context) : cs.onSurfaceVariant,
        side: BorderSide(color: isYes ? _purpleFg(context).withValues(alpha: 0.45) : cs.outline),
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      child: child,
    );
  }

  return Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(12),
    decoration: _cardBox(context),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _avatar(a.username, a.avatarUrl, 16),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          a.fullname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                      ),
                      Text(
                        ' · ${a.weekday}',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                  Text(
                    askedBy != null && !a.isMine ? tr('Asked by {name}', {'name': askedName}) : tr('Missed purple day'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            _Pill(text: badge, color: badgeColor),
          ],
        ),
        if ((a.status == 'asking' || a.status == 'open') && hoursLeft.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(hoursLeft, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          ),
        if (a.status == 'asking') ...[
          const SizedBox(height: 8),
          if (a.canExplain) ...[
            Text(
              tr('Your group asked what happened on {day}. Explain within 48 hours.', {'day': a.weekday}),
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: onExplain,
              icon: const Icon(Icons.edit_note_rounded, size: 16),
              label: Text(
                tr('Explain what happened'),
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: _purpleFg(context),
                side: BorderSide(color: _purpleFg(context).withValues(alpha: 0.45)),
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
          ] else
            Text(
              tr('{name} was asked what happened on {day}. Waiting for their explanation.', {
                'name': name,
                'day': a.weekday,
              }),
              style: small,
            ),
        ],
        if (a.status == 'open') ...[
          if ((a.text ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.only(left: 10),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: _purpleFg(context), width: 2)),
              ),
              child: Text(
                '“${a.text!.trim()}”',
                style: TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: cs.onSurfaceVariant, height: 1.35),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            tr('{yes} yes · {no} no · needs {needed} of {counted} active members', {
              'yes': a.tallyYes,
              'no': a.tallyNo,
              'needed': a.tallyNeeded,
              'counted': a.tallyCounted,
            }),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          if (a.canVote) ...[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                voteButton('yes', tr('Reinstate ❄️'), selected: a.myVote == 'yes'),
                voteButton('no', tr('Not this time'), selected: a.myVote == 'no'),
              ],
            ),
            if (a.myVote != null) ...[
              const SizedBox(height: 6),
              Text(tr('Your vote is saved. You can change it until the vote closes.'), style: small),
            ],
          ] else if (a.isMine)
            Text(tr('Your explanation is with the group. The vote closes in 48 hours.'), style: small)
          else
            Text(tr('Only members active in the last 14 days can vote.'), style: small),
        ],
        if (a.status == 'reinstated') ...[
          const SizedBox(height: 8),
          Text(
            tr("The group reinstated {name}'s {day} ❄️ — it counts as a streak freeze.", {
              'name': name,
              'day': a.weekday,
            }),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _purpleFg(context)),
          ),
        ],
        if (a.status == 'denied' || a.status == 'expired') ...[
          const SizedBox(height: 8),
          Text(
            "${tr("The group didn't reinstate {name}'s {day} this time.", {'name': name, 'day': a.weekday})}${reason.isEmpty ? '' : ' $reason'}",
            style: small,
          ),
        ],
      ],
    ),
  );
}

/// G4: the bottom sheet where the appellant writes what happened (<= 500 chars, moderated).
class _ExplainAppealSheet extends StatefulWidget {
  const _ExplainAppealSheet({required this.appeal, required this.onSubmit});

  final GroupAppeal appeal;
  final Future<GroupAppeal> Function(String text) onSubmit;

  @override
  State<_ExplainAppealSheet> createState() => _ExplainAppealSheetState();
}

class _ExplainAppealSheetState extends State<_ExplainAppealSheet> {
  final _c = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _c.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final next = await widget.onSubmit(text);
      if (mounted) Navigator.pop(context, next);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('What happened on {day}?', {'day': widget.appeal.weekday}),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),
          const SizedBox(height: 4),
          Text(
            tr('Your group will see this together with the vote. Keep it short and honest.'),
            style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _c,
            maxLength: 500,
            minLines: 3,
            maxLines: 5,
            enabled: !_busy,
            autofocus: true,
            decoration: InputDecoration(
              hintText: tr('What happened? Keep it short and honest.'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _send,
              child: _busy
                  ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(tr('Send explanation')),
            ),
          ),
        ],
      ),
    );
  }
}

/// `/groups`: the signed-in user's study groups, with create and join-by-link.
class GroupsScreen extends ConsumerWidget {
  const GroupsScreen({super.key});

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final made = await showModalBottomSheet<GroupDetail>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _CreateGroupSheet(),
    );
    if (made != null) {
      ref.invalidate(myGroupsProvider);
      if (context.mounted) context.push('/group/${made.slug}');
    }
  }

  Future<void> _joinByLink(BuildContext context) async {
    final ctrl = TextEditingController();
    final link = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Join with an invite link')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: tr('Paste the link a friend shared'),
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text.trim()), child: Text(tr('Open'))),
        ],
      ),
    );
    if (link == null || link.isEmpty || !context.mounted) return;
    final uri = Uri.tryParse(link);
    final seg = uri == null ? <String>[] : uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final gi = seg.indexOf('g');
    final slug = gi >= 0 && gi + 1 < seg.length ? seg[gi + 1] : (seg.isNotEmpty ? seg.last : '');
    if (slug.isEmpty) {
      showError(context, ApiException(tr('That does not look like a group invite link')));
      return;
    }
    final q = uri?.queryParameters ?? const <String, String>{};
    final extra = <String, String>{
      if ((q['code'] ?? '').isNotEmpty) 'code': q['code']!,
      if ((q['ref'] ?? '').isNotEmpty) 'ref': q['ref']!,
    };
    context.push(
      Uri(path: '/g/${Uri.encodeComponent(slug)}', queryParameters: extra.isEmpty ? null : extra).toString(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mine = ref.watch(myGroupsProvider);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Study groups')),
        actions: [
          IconButton(
            tooltip: tr('Join with an invite link'),
            icon: const Icon(Icons.link_rounded),
            onPressed: () => _joinByLink(context),
          ),
          IconButton(
            tooltip: tr('Create a group'),
            icon: const Icon(Icons.group_add_rounded),
            onPressed: () => _create(context, ref),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _create(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('New group')),
      ),
      body: mine.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(ApiException.from(e).message, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: () => ref.invalidate(myGroupsProvider), child: Text(tr('Try again'))),
              ],
            ),
          ),
        ),
        data: (groups) => RefreshIndicator(
          onRefresh: () async => ref.refresh(myGroupsProvider.future),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  gradient: const LinearGradient(
                    colors: [Brand.purpleDeep, Brand.purple],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.diversity_3_rounded, color: Colors.white, size: 38),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr('Up to 20 friends, one purple streak'),
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            tr(
                              'Study groups are for school and entrance-exam tracks. Everyone sees the roster and each member\'s purple days (days they finish their scheduled exam practice).',
                            ),
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 12.5, height: 1.35),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (groups.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 36),
                  child: Column(
                    children: [
                      Icon(Icons.groups_rounded, size: 56, color: cs.onSurfaceVariant.withValues(alpha: 0.5)),
                      const SizedBox(height: 12),
                      Text(tr('No groups yet'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                      const SizedBox(height: 4),
                      Text(
                        tr('Create one, or join a friend\'s group with the link they shared.'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          FilledButton.icon(
                            onPressed: () => _create(context, ref),
                            icon: const Icon(Icons.group_add_rounded),
                            label: Text(tr('Create a group')),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _joinByLink(context),
                            icon: const Icon(Icons.link_rounded),
                            label: Text(tr('Join with an invite link')),
                          ),
                        ],
                      ),
                    ],
                  ),
                )
              else ...[
                Text(tr('Your groups'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 6),
                for (final g in groups)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      leading: CircleAvatar(
                        backgroundColor: Brand.purple.withValues(alpha: 0.15),
                        child: Icon(g.isPrivate ? Icons.lock_rounded : Icons.groups_rounded, color: _purpleFg(context)),
                      ),
                      title: Text(
                        g.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _Pill(
                              text: tr('{n}/{m} members', {'n': g.memberCount, 'm': g.maxMembers}),
                              icon: Icons.people_alt_rounded,
                            ),
                            _Pill(
                              text: g.isPrivate ? tr('Private') : tr('Public'),
                              icon: g.isPrivate ? Icons.lock_rounded : Icons.public_rounded,
                            ),
                            if (g.track != null && g.track!.isNotEmpty) _Pill(text: _trackLabel(g.track)),
                          ],
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () async {
                        await context.push('/group/${g.slug}');
                        ref.invalidate(myGroupsProvider);
                      },
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CreateGroupSheet extends ConsumerStatefulWidget {
  const _CreateGroupSheet();
  @override
  ConsumerState<_CreateGroupSheet> createState() => _CreateGroupSheetState();
}

class _CreateGroupSheetState extends ConsumerState<_CreateGroupSheet> {
  final _name = TextEditingController();
  final _desc = TextEditingController();
  String _visibility = 'public';
  String? _track;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _track = ref.read(examTrackProvider).id;
  }

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    if (name.length < 2) {
      setState(() => _error = tr('Give your group a name (at least 2 characters)'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final d = await ref
          .read(groupsApiProvider)
          .create(name: name, description: _desc.text.trim(), visibility: _visibility, track: _track);
      if (mounted) Navigator.pop(context, d);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 4, 18, MediaQuery.viewInsetsOf(context).bottom + 18),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Create a study group'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            const SizedBox(height: 4),
            Text(
              tr('Your account needs a confirmed email to create a group.'),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _name,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: tr('Group name'), border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _desc,
              maxLength: 300,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: tr('Description (optional)'),
                hintText: tr('What will you practise together?'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tr('Who can see it'),
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'public', icon: const Icon(Icons.public_rounded), label: Text(tr('Public'))),
                ButtonSegment(value: 'private', icon: const Icon(Icons.lock_rounded), label: Text(tr('Private'))),
              ],
              selected: {_visibility},
              onSelectionChanged: (s) => setState(() => _visibility = s.first),
            ),
            const SizedBox(height: 6),
            Text(
              _visibility == 'public'
                  ? tr('Anyone with the link sees the group and can join.')
                  : tr('Only people with the invite code can see the group and join.'),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _track,
              decoration: InputDecoration(labelText: tr('Track'), border: const OutlineInputBorder()),
              items: [for (final t in examTracks) DropdownMenuItem(value: t.id, child: Text(_trackLabel(t.id)))],
              onChanged: (v) => setState(() => _track = v),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: cs.error, fontSize: 13)),
            ],
            const SizedBox(height: 14),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: _busy
                    ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(tr('Create group')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `/group/<slug>`: a group I'm in — roster with purple streaks, invite share, card share, leave, rotate code.
class GroupDetailScreen extends ConsumerStatefulWidget {
  const GroupDetailScreen({super.key, required this.slug});
  final String slug;

  @override
  ConsumerState<GroupDetailScreen> createState() => _GroupDetailScreenState();
}

class _GroupDetailScreenState extends ConsumerState<GroupDetailScreen> {
  GroupDetail? _detail;
  GroupBoard? _board;
  List<GroupAppeal>? _appeals;
  GroupGrowth? _growth;
  String? _error;
  bool _loading = true;
  String? _busy;
  String? _nudging;
  String? _asking;
  String? _voting;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _detail == null;
      _error = null;
    });
    try {
      final api = ref.read(groupsApiProvider);
      final d = await api.detail(widget.slug);
      GroupBoard? b;
      try {
        b = await api.board(widget.slug);
      } catch (_) {
        // The group page still works without the board (roster from the detail shows instead).
      }
      List<GroupAppeal>? ap;
      try {
        ap = await api.appeals(widget.slug);
      } catch (_) {
        // ... and without the appeals section.
      }
      GroupGrowth? gr;
      if (d.isAdmin) {
        try {
          gr = await api.growth(widget.slug); // G5: invite stats for the owner/admins only
        } catch (_) {
          // ... and without the invite stats.
        }
      }
      if (mounted) {
        setState(() {
          _detail = d;
          _board = b;
          _appeals = ap ?? _appeals;
          _growth = gr;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadAppeals() async {
    try {
      final l = await ref.read(groupsApiProvider).appeals(widget.slug);
      if (mounted) setState(() => _appeals = l);
    } catch (_) {
      // keep what we have
    }
  }

  Future<void> _reloadBoard() async {
    try {
      final b = await ref.read(groupsApiProvider).board(widget.slug);
      if (mounted) setState(() => _board = b);
    } catch (_) {
      // keep what we have
    }
  }

  static String _firstName(String fullname, String username) {
    final n = (fullname.trim().isNotEmpty ? fullname : username).trim();
    return n.isEmpty ? username : n.split(RegExp(r'\s+')).first;
  }

  String _hoursLeft(DateTime? deadline) {
    if (deadline == null) return '';
    final d = deadline.difference(DateTime.now());
    if (d.isNegative) return '';
    final h = (d.inMinutes / 60).ceil().clamp(1, 999);
    return tr('{n}h left', {'n': h});
  }

  String _appealReason(String? reason) {
    switch (reason) {
      case 'limit':
        return tr('The 3 reinstatements a week limit was already used for that week.');
      case 'no_active':
        return tr('No other member was active in the last 14 days to vote.');
      case 'threshold':
        return tr('Not enough yes votes.');
      case 'timeout':
        return tr('The 48-hour vote window ended without enough yes votes.');
      case 'no_explanation':
        return tr('No explanation came within 48 hours.');
      case 'left':
        return tr('The member left the group.');
      default:
        return '';
    }
  }

  String _growthSummary(GroupGrowth g) =>
      tr('{brought} joined from links · {opens} link opens · {conversion} conversion', {
        'brought': g.totalBrought,
        'opens': g.totalOpens,
        'conversion': g.conversion == null ? '—' : '${(g.conversion! * 100).round()}%',
      });

  /// G4: ask a member why they missed a purple day (their newest appealable day).
  Future<void> _askWhy(GroupBoardMember m) async {
    if (_asking != null || m.appealableDays.isEmpty) return;
    setState(() => _asking = m.username);
    try {
      await ref.read(groupsApiProvider).askAppeal(widget.slug, m.username, m.appealableDays.first);
      HapticFeedback.lightImpact();
      if (!mounted) return;
      setState(() {
        final b = _board;
        if (b != null) {
          _board = b.copyWith(
            members: [for (final x in b.members) x.username == m.username ? x.copyWith(appealableDays: const []) : x],
          );
        }
      });
      await _loadAppeals();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Asked {name} what happened', {'name': _firstName(m.fullname, m.username)}))),
        );
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _asking = null);
    }
  }

  void _applyAppeal(GroupAppeal next) {
    setState(() {
      final list = _appeals == null ? <GroupAppeal>[] : [..._appeals!];
      final i = list.indexWhere((x) => x.id == next.id);
      if (i >= 0) {
        list[i] = next;
      } else {
        list.insert(0, next);
      }
      _appeals = list;
    });
    if (!next.isActive) _reloadBoard(); // a reinstated day changes the streak on the board
  }

  Future<void> _explainAppeal(GroupAppeal a) async {
    final next = await showModalBottomSheet<GroupAppeal>(
      context: context,
      isScrollControlled: true,
      builder: (c) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom),
        child: _ExplainAppealSheet(
          appeal: a,
          onSubmit: (text) => ref.read(groupsApiProvider).explainAppeal(a.id, text),
        ),
      ),
    );
    if (next == null || !mounted) return;
    _applyAppeal(next);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          next.status == 'denied' && next.reason == 'no_active'
              ? tr('Explanation sent. No other member is active to vote.')
              : tr('Explanation sent to the group'),
        ),
      ),
    );
  }

  Future<void> _voteAppeal(GroupAppeal a, String vote) async {
    if (_voting != null) return;
    setState(() => _voting = '${a.id}:$vote');
    try {
      final next = await ref.read(groupsApiProvider).voteAppeal(a.id, vote);
      HapticFeedback.lightImpact();
      if (!mounted) return;
      _applyAppeal(next);
      final name = _firstName(a.fullname, a.username);
      final msg = next.status == 'reinstated'
          ? tr("The group reinstated {name}'s {day} ❄️", {'name': name, 'day': a.weekday})
          : (next.status == 'denied' || next.status == 'expired')
          ? tr("The group didn't reinstate {name}'s {day} this time", {'name': name, 'day': a.weekday})
          : tr('Vote saved');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _voting = null);
    }
  }

  Future<void> _nudge(GroupBoardMember m) async {
    if (_nudging != null) return;
    setState(() => _nudging = m.username);
    try {
      final duplicate = await ref.read(groupsApiProvider).nudge(widget.slug, m.username);
      HapticFeedback.lightImpact();
      if (!mounted) return;
      setState(() {
        final b = _board;
        if (b != null) {
          _board = b.copyWith(
            members: [for (final x in b.members) x.username == m.username ? x.copyWith(nudgedToday: true) : x],
          );
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            duplicate
                ? tr('You already nudged {name} today', {'name': m.fullname})
                : tr('Nudge sent to {name}', {'name': m.fullname}),
          ),
        ),
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _nudging = null);
    }
  }

  Future<void> _run(String key, Future<void> Function() job) async {
    if (_busy != null) return;
    setState(() => _busy = key);
    try {
      await job();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _leave() async {
    final d = _detail;
    if (d == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Leave {name}?', {'name': d.name})),
        content: Text(
          d.members.length <= 1
              ? tr('You are the last member, so the group will be deleted.')
              : d.isOwner
              ? tr('You are the owner. The earliest remaining member becomes the owner.')
              : tr('You can rejoin later if someone shares the invite link with you.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Leave group'))),
        ],
      ),
    );
    if (ok != true) return;
    await _run('leave', () async {
      await ref.read(groupsApiProvider).leave(d.slug);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('You left the group'))));
        context.pop();
      }
    });
  }

  Future<void> _rotate() async {
    final d = _detail;
    if (d == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Create a new invite code?')),
        content: Text(
          tr('The old link and code stop working immediately. Share the new invite link with the people you want in.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('New code'))),
        ],
      ),
    );
    if (ok != true) return;
    await _run('rotate', () async {
      final fresh = await ref.read(groupsApiProvider).rotateInvite(d.slug);
      if (mounted) {
        setState(() => _detail = fresh);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('New invite code created'))));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    final cs = Theme.of(context).colorScheme;
    if (_loading && d == null) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('Study group'))),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (d == null) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('Study group'))),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.group_off_rounded, size: 52),
                const SizedBox(height: 10),
                Text(
                  tr('Could not open this group'),
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                ),
                const SizedBox(height: 4),
                Text(
                  _error ?? tr('You are not a member of this group.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 14),
                OutlinedButton(onPressed: _load, child: Text(tr('Try again'))),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz),
            onSelected: (v) {
              if (v == 'leave') _leave();
            },
            itemBuilder: (_) => [PopupMenuItem(value: 'leave', child: Text(tr('Leave group')))],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          ref.read(composeDraftProvider.notifier).set(ComposeDraft(groupSlug: d.slug, groupName: d.name));
          // `/create` is a shell tab, so `go` (like the other composer entry points), not `push`: pushing a
          // branch route on top of this page left a blank shell with no page in it, and the draft was lost.
          context.go('/create');
        },
        icon: const Icon(Icons.edit_rounded),
        label: Text(tr('Post')),
      ),
      body: PostList(
        key: ValueKey('group-${d.slug}-${ref.watch(postsVersionProvider)}'),
        pageSize: 20,
        loader: (page) => ref.read(groupsApiProvider).posts(d.slug, page),
        onRefresh: _load,
        empty: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
          child: Text(
            tr('No posts yet. Be the first: share today\'s plan, a doubt or a win.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
        ),
        header: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _Pill(
                    text: d.isPrivate ? tr('Private') : tr('Public'),
                    icon: d.isPrivate ? Icons.lock_rounded : Icons.public_rounded,
                    color: _purpleFg(context),
                  ),
                  _Pill(
                    text: tr('{n}/{m} members', {'n': d.memberCount, 'm': d.maxMembers}),
                    icon: Icons.people_alt_rounded,
                  ),
                  if (d.track != null && d.track!.isNotEmpty) _Pill(text: _trackLabel(d.track)),
                  if (d.isOwner) _Pill(text: tr('Owner'), color: _purpleFg(context)),
                  if (d.meBrought > 0)
                    _Pill(
                      text: d.meBrought == 1
                          ? tr('You brought 1 friend')
                          : tr('You brought {n} friends', {'n': d.meBrought}),
                      icon: Icons.person_add_alt_1_rounded,
                      color: _purpleFg(context),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (d.description.isNotEmpty) ...[
                Text(d.description, style: const TextStyle(fontSize: 14.5, height: 1.45)),
                const SizedBox(height: 14),
              ],
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _shareInvite(context, ref, d),
                      icon: const Icon(Icons.share_rounded),
                      label: Text(tr('Share invite')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy == 'card' ? null : () => _run('card', () => _shareCard(context, ref, d)),
                      icon: _busy == 'card'
                          ? const SizedBox(height: 14, width: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.image_rounded),
                      label: Text(tr('Story card')),
                    ),
                  ),
                ],
              ),
              if (d.isPrivate && d.inviteCode != null && d.inviteCode!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.vpn_key_rounded, size: 16, color: cs.onSurfaceVariant),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr('Invite code: {code}', {'code': d.inviteCode!}),
                          style: const TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.4),
                        ),
                      ),
                      IconButton(
                        tooltip: tr('Copy invite link'),
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        onPressed: () async {
                          final me = ref.read(authControllerProvider).value?.user.username;
                          await Clipboard.setData(
                            ClipboardData(
                              text: groupInviteLink(slug: d.slug, inviter: me, code: d.inviteCode, private: true),
                            ),
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(
                              context,
                            ).showSnackBar(SnackBar(content: Text(tr('Invite link copied'))));
                          }
                        },
                      ),
                      if (d.isAdmin)
                        IconButton(
                          tooltip: tr('Create a new invite code'),
                          icon: const Icon(Icons.autorenew_rounded, size: 18),
                          onPressed: _busy == 'rotate' ? null : _rotate,
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Text(tr('Today\'s board'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 2),
              Text(
                tr('Purple days are days members finish their scheduled exam practice.'),
                style: TextStyle(fontSize: 12, height: 1.35, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 2),
              Text(
                tr('Nudge a friend who still has today\'s practice pending.'),
                style: TextStyle(fontSize: 12, height: 1.35, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              if (_board != null)
                for (final m in _board!.members)
                  _boardTile(
                    context,
                    m,
                    nudging: _nudging == m.username,
                    onNudge: _nudging == null && m.nudgeable && !m.nudgedToday ? () => _nudge(m) : null,
                    asking: _asking == m.username,
                    onAskWhy: _asking == null && m.appealableDays.isNotEmpty ? () => _askWhy(m) : null,
                  )
              else
                for (final m in d.members) _memberTile(context, m),
              if (_appeals != null && _appeals!.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(tr('Appeals'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 2),
                Text(
                  tr('A missed purple day: the member explains, the group votes. At most 3 reinstated days a week.'),
                  style: TextStyle(fontSize: 12, height: 1.35, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                for (final a in _appeals!)
                  _appealCard(
                    context,
                    a,
                    hoursLeft: _hoursLeft(a.deadline),
                    reasonText: _appealReason,
                    votingBusy: _voting != null,
                    votingKey: _voting,
                    onExplain: () => _explainAppeal(a),
                    onVote: (v) => _voteAppeal(a, v),
                  ),
              ],
              if (_growth != null && d.isAdmin) ...[
                const SizedBox(height: 18),
                Text(tr('Invite stats'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 2),
                Text(
                  tr("Link opens from each member's invite link, and how many joined."),
                  style: TextStyle(fontSize: 12, height: 1.35, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                Text(_growthSummary(_growth!), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                for (final m in _growth!.members) _growthTile(context, m),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Text(tr('Group posts'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  const Spacer(),
                  Text(tr('Members only'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                ],
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Divider(height: 1, color: cs.outlineVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `/g/<slug>?code=…&ref=…`: a study-group invite opened in the app (App Link). Shows the group as the
/// public page does and lets a signed-in visitor join with one tap.
class GroupInviteScreen extends ConsumerStatefulWidget {
  const GroupInviteScreen({super.key, required this.slug, this.code, this.inviter});
  final String slug;
  final String? code;
  final String? inviter;

  @override
  ConsumerState<GroupInviteScreen> createState() => _GroupInviteScreenState();
}

class _GroupInviteScreenState extends ConsumerState<GroupInviteScreen> {
  PublicGroup? _pub;
  GroupDetail? _mine;
  String? _error;
  bool _loading = true;
  bool _joining = false;
  bool _checkedMine = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final api = ref.read(groupsApiProvider);
    try {
      final pub = await api.publicView(widget.slug, code: widget.code, ref: widget.inviter);
      GroupDetail? mine;
      try {
        mine = await api.detail(widget.slug);
      } catch (_) {
        mine = null; // 403: not a member yet
      }
      if (mounted) {
        setState(() {
          _pub = pub;
          _mine = mine;
          _checkedMine = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _join() async {
    setState(() => _joining = true);
    try {
      final d = await ref.read(groupsApiProvider).join(widget.slug, code: widget.code, ref: widget.inviter);
      if (!mounted) return;
      setState(() => _mine = d);
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('You joined {name}!', {'name': d.name}))));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final g = _pub;
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('Study group'))),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (g == null) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('Study group'))),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.group_off_rounded, size: 52),
                const SizedBox(height: 10),
                Text(tr('Group not found'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 4),
                Text(
                  _error ??
                      tr('This study group does not exist or was deleted. Ask your friend for a fresh invite link.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _load, child: Text(tr('Try again'))),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final joined = _mine != null;
    final members = _mine?.members ?? g.members;
    final full = g.memberCount >= g.maxMembers;
    return Scaffold(
      appBar: AppBar(title: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _Pill(text: tr('Study group'), icon: Icons.diversity_3_rounded, color: _purpleFg(context)),
                _Pill(
                  text: g.isPrivate ? tr('Private') : tr('Public'),
                  icon: g.isPrivate ? Icons.lock_rounded : Icons.public_rounded,
                ),
                if (g.track != null && g.track!.isNotEmpty) _Pill(text: _trackLabel(g.track)),
              ],
            ),
            const SizedBox(height: 12),
            Text(g.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 24, height: 1.15)),
            const SizedBox(height: 8),
            Row(
              children: [
                _avatar(g.creator.username, g.creator.avatarUrl, 13),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('Created by {name} @{username}', {'name': g.creator.fullname, 'username': g.creator.username}),
                    style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (g.description.isNotEmpty) ...[
              Text(g.description, style: const TextStyle(fontSize: 14.5, height: 1.45)),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: cs.outlineVariant),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Members'), style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
                        const SizedBox(height: 2),
                        Text(
                          '${g.memberCount} / ${g.maxMembers}',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
                        ),
                      ],
                    ),
                  ),
                ),
                if (!g.isPrivate) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        border: Border.all(color: cs.outlineVariant),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr('Purple days together'),
                            style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${g.combinedPurpleDays}',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20, color: _purpleFg(context)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            if (joined)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Brand.purple.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Brand.purple.withValues(alpha: 0.35)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.check_circle_rounded, color: _purpleFg(context)),
                        const SizedBox(width: 8),
                        Text(
                          tr("You're in!"),
                          style: TextStyle(fontWeight: FontWeight.w800, color: _purpleFg(context)),
                        ),
                      ],
                    ),
                    if (_mine != null && _mine!.meBrought > 0) ...[
                      const SizedBox(height: 4),
                      Text(
                        _mine!.meBrought == 1
                            ? tr('You brought 1 friend')
                            : tr('You brought {n} friends', {'n': _mine!.meBrought}),
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _purpleFg(context)),
                      ),
                    ],
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: () => context.pushReplacement('/group/${g.slug}'),
                      icon: const Icon(Icons.groups_rounded),
                      label: Text(tr('Open group')),
                    ),
                  ],
                ),
              )
            else if (g.isPrivate && !g.inviteValid)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  border: Border.all(color: cs.outlineVariant),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.lock_rounded, size: 18),
                        const SizedBox(width: 6),
                        Text(tr('This group is private'), style: const TextStyle(fontWeight: FontWeight.w700)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('Ask a member for an invite link to see the group and join.'),
                      style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              )
            else
              FilledButton.icon(
                onPressed: _joining || full ? null : _join,
                icon: _joining
                    ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.person_add_alt_1_rounded),
                label: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(full ? tr('This group is full') : tr('Join group')),
                ),
              ),
            if (members.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(tr('Members'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 2),
              Text(
                tr('Purple days are days members finish their scheduled exam practice.'),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 6),
              for (final m in members) _memberTile(context, m),
            ],
            if (!_checkedMine) const SizedBox.shrink(),
          ],
        ),
      ),
    );
  }
}
