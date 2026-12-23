import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/api_client.dart';
import '../../core/ui/avatar.dart';
import '../../core/ui/bouncer.dart';
import '../../core/ui/feedback.dart';
import '../compose/compose_screen.dart' show postsVersionProvider;
import '../profile/profile_view.dart' show profileProvider;
import 'package:outstagram/core/l10n/tr.dart';

/// Report + block (Play UGC rules; server: POST /posts|comments|users/.../report, /users/{u}/block).
/// Reports go to the admin review queue; a block hides both people from each other.
enum ReportKind { post, comment, user }

/// The server's REPORT_REASONS (src/repository/admin.py), in the order shown.
Map<String, String> get reportReasons => {
  'spam': tr('Spam'),
  'scam': tr('Scam or fraud'),
  'harassment': tr('Bullying or harassment'),
  'hate': tr('Hate speech'),
  'nudity': tr('Nudity'),
  'sexual': tr('Sexual content'),
  'violence': tr('Violence or threats'),
  'self_harm': tr('Self-harm'),
  'illegal': tr('Something illegal'),
  'impersonation': tr('Pretending to be someone else'),
  'personal_info': tr('Shares private information'),
  'other': tr('Something else'),
};

class ModerationApi {
  ModerationApi(this._api);
  final Api _api;

  String _u(String username) => Uri.encodeComponent(username);

  Future<void> report(ReportKind kind, String id, String reason, {String? note}) {
    final path = switch (kind) {
      ReportKind.post => '/posts/$id/report',
      ReportKind.comment => '/comments/$id/report',
      ReportKind.user => '/users/${_u(id)}/report',
    };
    return _api.post<dynamic>(path, data: {'reason': reason, if (note != null && note.isNotEmpty) 'note': note});
  }

  Future<void> block(String username) => _api.post<dynamic>('/users/${_u(username)}/block');

  Future<void> unblock(String username) => _api.delete<dynamic>('/users/${_u(username)}/block');

  Future<List<BlockedUser>> blocked() async => [
    for (final j in await _api.get<List<dynamic>>('/me/blocks')) BlockedUser.fromJson(Map<String, dynamic>.from(j as Map)),
  ];
}

class BlockedUser {
  const BlockedUser(this.username, this.fullname, this.avatar);
  final String username;
  final String fullname;
  final String? avatar;

  factory BlockedUser.fromJson(Map<String, dynamic> j) =>
      BlockedUser(j['username'] as String, (j['fullname'] as String?) ?? '', j['avatar_url'] as String?);
}

final moderationApiProvider = Provider<ModerationApi>((ref) => ModerationApi(ref.watch(apiProvider)));

final blockedUsersProvider = FutureProvider.autoDispose<List<BlockedUser>>(
  (ref) => ref.watch(moderationApiProvider).blocked(),
);

/// Asks for a reason (and an optional note) and sends the report. [author] gets a "Block them too?" offer.
Future<void> showReportSheet(BuildContext context, WidgetRef ref, ReportKind kind, String id, {String? author}) async {
  final sent = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ReportSheet(kind: kind, id: id),
  );
  if (sent != true || !context.mounted) return;
  HapticFeedback.mediumImpact();
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    persist: false,
    content: Text(tr('Thanks for telling us. Our team will look at it.')),
    action: author == null
        ? null
        : SnackBarAction(label: tr('Block @{p0}', {'p0': author}), onPressed: () => confirmBlock(context, ref, author)),
  ));
}

class _ReportSheet extends ConsumerStatefulWidget {
  const _ReportSheet({required this.kind, required this.id});
  final ReportKind kind;
  final String id;

  @override
  ConsumerState<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends ConsumerState<_ReportSheet> {
  String? _reason;
  final _note = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_reason == null) return;
    setState(() => _sending = true);
    try {
      await ref.read(moderationApiProvider).report(widget.kind, widget.id, _reason!, note: _note.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final what = switch (widget.kind) {
      ReportKind.post => tr('Report this post'),
      ReportKind.comment => tr('Report this comment'),
      ReportKind.user => tr('Report this account'),
    };
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(what, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(tr('Why? The person is not told who reported them.'), style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in reportReasons.entries)
                ChoiceChip(
                  key: Key('reason-${e.key}'),
                  label: Text(e.value),
                  selected: _reason == e.key,
                  onSelected: (_) => setState(() => _reason = e.key),
                ),
            ]),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              maxLength: 500,
              maxLines: 2,
              decoration: InputDecoration(labelText: tr('Anything else we should know? (optional)')),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('report-send'),
              onPressed: _reason == null || _sending ? null : _send,
              child: _sending
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(tr('Send report')),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Confirm, block, and refresh everything that lists posts. Returns true when blocked.
Future<bool> confirmBlock(BuildContext context, WidgetRef ref, String username) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(tr('Block @{p0}?', {'p0': username})),
      content: Text(tr(
        'You will not see each other\'s posts, comments or profiles, and any follow between you ends. They are not told.',
      )),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Cancel'))),
        TextButton(key: const Key('block-confirm'), onPressed: () => Navigator.pop(d, true), child: Text(tr('Block'))),
      ],
    ),
  );
  if (ok != true) return false;
  try {
    await ref.read(moderationApiProvider).block(username);
    HapticFeedback.mediumImpact();
    _refresh(ref, username);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(persist: false, content: Text(tr('@{p0} is blocked.', {'p0': username}))),
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

Future<void> unblockUser(BuildContext context, WidgetRef ref, String username) async {
  try {
    await ref.read(moderationApiProvider).unblock(username);
    _refresh(ref, username);
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

void _refresh(WidgetRef ref, String username) {
  ref.read(postsVersionProvider.notifier).bump();
  ref.invalidate(profileProvider(username));
  ref.invalidate(blockedUsersProvider);
}

/// Account -> Blocked accounts.
class BlockedAccountsScreen extends ConsumerWidget {
  const BlockedAccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final list = ref.watch(blockedUsersProvider);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Blocked accounts'))),
      body: list.when(
        loading: () => const Bouncer(),
        error: (e, _) => Center(child: Text('$e')),
        data: (users) => users.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    tr('You have not blocked anyone. Block someone from the ⋯ menu on their post or profile.'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
              )
            : ListView(children: [
                for (final u in users)
                  ListTile(
                    leading: Avatar(name: u.username, url: u.avatar, radius: 18),
                    title: Text('@${u.username}'),
                    subtitle: u.fullname.isEmpty ? null : Text(u.fullname),
                    trailing: OutlinedButton(
                      onPressed: () => unblockUser(context, ref, u.username),
                      child: Text(tr('Unblock')),
                    ),
                  ),
              ]),
      ),
    );
  }
}
