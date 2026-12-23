import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/study_only.dart';
import '../../core/l10n/tr.dart';
import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';
import '../../core/ui/feedback.dart';
import 'account_api.dart';

/// "When were you born?" for accounts whose age the server doesn't know. Can be put off; asked again next launch.
/// Under 18, the account is deleted (after a warning) and they keep studying without one.
Future<void> showBirthDateSheet(BuildContext context) => _open(context, account: true);

/// Signed out, before anything that can create an account. Returns an adult's birth date; null when put off, or
/// under 18 (then the app has already switched to studying without an account).
Future<DateTime?> askAge(BuildContext context) => _open(context, account: false);

/// Runs a sign-in that may create an account: asks the age first when this phone hasn't been signed in before, and
/// again if the server says the account is new. False when the age wasn't given.
Future<bool> withAge(BuildContext context, WidgetRef ref, Future<void> Function() signIn) async {
  if (await ref.read(studyOnlyProvider.notifier).mustAskAge()) {
    if (!context.mounted || await askAge(context) == null) return false;
  }
  try {
    await signIn();
    return true;
  } on ApiException catch (e) {
    if (e.code != 'age_needed' || !context.mounted || await askAge(context) == null) rethrow;
    await signIn();
    return true;
  }
}

Future<DateTime?> _open(BuildContext context, {required bool account}) => showModalBottomSheet<DateTime>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _BirthDateSheet(account: account),
);

/// What under-18s get and why, in short.
class UnderAgeNote extends StatelessWidget {
  const UnderAgeNote({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const Key('birth-date-note'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Under 18?'), style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(
            tr(
              "You can study here without an account: practice, mock tests, past papers and notes, also offline. We don't ask for your name or save your answers, so the AI tutor, streaks, posts and groups are off.",
            ),
          ),
          const SizedBox(height: 8),
          Text(
            tr(
              "Why: Section 9 of India's Digital Personal Data Protection (DPDP) Act, 2023 protects the data of under-18s.",
            ),
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _BirthDateSheet extends ConsumerStatefulWidget {
  const _BirthDateSheet({required this.account});

  /// Asking a signed-in account (saves the date, or deletes the account) rather than someone signed out.
  final bool account;

  @override
  ConsumerState<_BirthDateSheet> createState() => _BirthDateSheetState();
}

class _BirthDateSheetState extends ConsumerState<_BirthDateSheet> {
  DateTime? _date;
  bool _busy = false;
  bool _under = false; // the second step, before anything is saved or deleted

  Future<void> _pick() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date ?? DateTime(now.year - 18),
      firstDate: DateTime(1920),
      lastDate: now,
      initialDatePickerMode: DatePickerMode.year,
      helpText: tr('Date of birth'),
    );
    if (d != null && mounted) setState(() => _date = d);
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _next() {
    final date = _date!;
    if (!isAdult(date)) return setState(() => _under = true); // the date stays on this phone
    _run(() async {
      if (widget.account) {
        await ref.read(accountApiProvider).setBirthDate(date);
      } else {
        ref.read(studyOnlyProvider.notifier).adultDob = date;
      }
      if (mounted) Navigator.pop(context, date);
    });
  }

  Future<void> _study() => _run(() async {
    final study = ref.read(studyOnlyProvider.notifier);
    if (widget.account) {
      final auth = ref.read(authControllerProvider.notifier);
      final name = auth.current?.user.username;
      if (name != null) await ref.read(apiProvider).post<dynamic>('/me/delete', data: {'confirm_username': name});
      if (mounted) Navigator.pop(context); // before the router leaves this screen
      await auth.signOut();
      await study.enter(_date!);
    } else {
      Navigator.pop(context);
      await study.enter(_date!);
    }
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final name = widget.account ? ref.watch(authControllerProvider).value?.user.username : null;
    const title = TextStyle(fontSize: 20, fontWeight: FontWeight.w800);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          key: const Key('birth-date-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _under
              ? [
                  Text(tr('You can study without an account'), style: title),
                  const SizedBox(height: 6),
                  Text(
                    tr("Your birth date and your results stay on this phone. We don't save them."),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  if (widget.account) ...[
                    const SizedBox(height: 12),
                    Container(
                      key: const Key('under-18-delete'),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.error.withValues(alpha: 0.08),
                        border: Border.all(color: cs.error.withValues(alpha: 0.5)),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        tr(
                          "Accounts are for people aged 18 or over, so @{name} will be deleted with everything in it: exam attempts, tutor chats, streaks and posts. This can't be undone.",
                          {'name': name ?? ''},
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('under-18-go'),
                    style: widget.account
                        ? FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError)
                        : null,
                    onPressed: _busy ? null : _study,
                    child: Text(widget.account ? tr('Delete my account and keep studying') : tr('Start studying')),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy ? null : () => setState(() => _under = false),
                    child: Text(tr('Change the date')),
                  ),
                ]
              : [
                  Text(tr('When were you born?'), style: title),
                  const SizedBox(height: 6),
                  Text(
                    tr('You need to be 18 or over to have an account. Other people never see your birth date.'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  const UnderAgeNote(),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    key: const Key('birth-date-pick'),
                    onPressed: _busy ? null : _pick,
                    icon: const Icon(Icons.cake_outlined),
                    label: Text(_date == null ? tr('Pick your date of birth') : DateFormat.yMMMd().format(_date!)),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(tr('Not now'))),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          key: const Key('birth-date-save'),
                          onPressed: _busy || _date == null ? null : _next,
                          child: Text(tr('Continue')),
                        ),
                      ),
                    ],
                  ),
                ],
        ),
      ),
    );
  }
}

/// On your profile, in place of posts and groups, while we don't know the age.
class StudyOnlyCard extends ConsumerWidget {
  const StudyOnlyCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider).value;
    if (me == null || me.social) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Card(
      key: const Key('study-only'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.menu_book_rounded, color: cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Tell us your date of birth'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(
                    tr('Then we can show you the right features. Practice, notes and the AI tutor already work.'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    key: const Key('study-only-add'),
                    onPressed: () => showBirthDateSheet(context),
                    child: Text(tr('Add date of birth')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// On `/study`: what this mode is, why, and the way out for an adult using the same phone.
class NoAccountCard extends ConsumerStatefulWidget {
  const NoAccountCard({super.key});

  @override
  ConsumerState<NoAccountCard> createState() => _NoAccountCardState();
}

class _NoAccountCardState extends ConsumerState<NoAccountCard> {
  bool _why = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      key: const Key('no-account'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.verified_user_outlined, size: 20, color: cs.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr("You're studying without an account. Your results stay on this phone."),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                TextButton(
                  key: const Key('no-account-why'),
                  onPressed: () => setState(() => _why = !_why),
                  child: Text(_why ? tr('Hide') : tr('Why?')),
                ),
              ],
            ),
            if (_why) ...[
              const Padding(padding: EdgeInsets.fromLTRB(0, 4, 8, 0), child: UnderAgeNote()),
              TextButton(
                key: const Key('no-account-sign-in'),
                onPressed: () => ref.read(studyOnlyProvider.notifier).leave(), // the router goes to sign-in
                child: Text(tr('Someone aged 18 or over? Sign in')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
