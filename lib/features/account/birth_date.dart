import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/l10n/tr.dart';
import '../../core/ui/feedback.dart';
import 'account_api.dart';

/// "When were you born?" for accounts whose age the server doesn't know. Can be put off; asked again next launch.
Future<void> showBirthDateSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => const _BirthDateSheet(),
);

class _BirthDateSheet extends ConsumerStatefulWidget {
  const _BirthDateSheet();

  @override
  ConsumerState<_BirthDateSheet> createState() => _BirthDateSheetState();
}

class _BirthDateSheetState extends ConsumerState<_BirthDateSheet> {
  DateTime? _date;
  bool _busy = false;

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

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await ref.read(accountApiProvider).setBirthDate(_date!);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          key: const Key('birth-date-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('When were you born?'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(
              tr(
                'We use it to show you the right features. Check it before you save: you can only set it once. Other people never see it.',
              ),
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Container(
              key: const Key('birth-date-note'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                tr(
                  'Under 18? Posts, groups, following and other social features will be off for now. Everything for studying works: practice, notes, the AI tutor and streaks.',
                ),
              ),
            ),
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
                    onPressed: _busy || _date == null ? null : _save,
                    child: Text(tr('Save')),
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

/// Under 18: email a parent the page that says what we store, and show their answer.
class _AskParent extends ConsumerStatefulWidget {
  const _AskParent();

  @override
  ConsumerState<_AskParent> createState() => _AskParentState();
}

class _AskParentState extends ConsumerState<_AskParent> {
  final _email = TextEditingController();
  bool _open = false, _busy = false;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_email.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      await ref.read(accountApiProvider).askParent(_email.text);
      if (!mounted) return;
      _email.clear();
      setState(() => _open = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Sent! Ask them to check their email.'))));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(parentConsentProvider).value;
    if (state == null) return const SizedBox.shrink();
    final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final approved = state.status == 'approved', waiting = state.status == 'pending';
    return Column(
      key: const Key('ask-parent'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        Text(
          approved
              ? tr('Your parent or guardian said yes.')
              : waiting
              ? tr('We sent an email to {email}. Waiting for their answer.', {'email': state.email ?? ''})
              : tr("Let a parent or guardian know that you study here. We'll email them a page that explains what we store."),
          style: muted,
        ),
        if (!approved) const SizedBox(height: 8),
        if (!approved && _open) ...[
          TextField(
            key: const Key('parent-email'),
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: InputDecoration(labelText: tr("Parent's or guardian's email")),
            onSubmitted: (_) => _busy ? null : _send(),
          ),
          const SizedBox(height: 8),
          FilledButton(key: const Key('parent-send'), onPressed: _busy ? null : _send, child: Text(tr('Send'))),
        ] else if (!approved)
          OutlinedButton(
            key: const Key('parent-open'),
            onPressed: () => setState(() => _open = true),
            child: Text(waiting ? tr('Send again') : tr('Tell a parent')),
          ),
      ],
    );
  }
}

/// On your profile while social features are off: why, and what still works.
class StudyOnlyCard extends ConsumerWidget {
  const StudyOnlyCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider).value;
    if (me == null || me.social) return const SizedBox.shrink();
    final ask = me.socialOffReason == 'age_needed';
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
                  Text(
                    ask ? tr('Tell us your date of birth') : tr('Your account is all about studying'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    ask
                        ? tr('Then we can show you the right features. Practice, notes and the AI tutor already work.')
                        : tr(
                            'Practice, notes, the AI tutor and streaks are all yours. Posts, groups and following open when you turn 18.',
                          ),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  if (!ask) const _AskParent(),
                  if (ask) ...[
                    const SizedBox(height: 8),
                    FilledButton(
                      key: const Key('study-only-add'),
                      onPressed: () => showBirthDateSheet(context),
                      child: Text(tr('Add date of birth')),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
