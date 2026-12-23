import '../../core/ui/bouncer.dart';
import '../i18n/languages.dart';
import '../i18n/languages_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';
import '../../core/ui/code_field.dart';
import '../../core/ui/feedback.dart';
import '../auth/email_code_screen.dart';
import 'account_api.dart';
import 'your_data.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// `/account`: email (confirmed or not), change email, change password, download / delete my data.
class AccountScreen extends ConsumerWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final me = ref.watch(meProvider);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Account'))),
      body: me.when(
        loading: () => const Bouncer(),
        error: (e, _) => Center(child: Text(ApiException.from(e).message)),
        data: (m) => m == null
            ? const SizedBox.shrink()
            : RefreshIndicator(
                onRefresh: () => ref.refresh(meProvider.future),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (m.needsVerification) ...[const VerifyEmailBanner(), const SizedBox(height: 16)],
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          ListTile(
                            leading: const Icon(Icons.mail_outline_rounded),
                            title: Text(m.email),
                            subtitle: Text(
                              m.emailVerified ? tr('Confirmed') : tr('Not confirmed yet'),
                              style: TextStyle(color: m.emailVerified ? cs.primary : cs.error),
                            ),
                            trailing: Icon(
                              m.emailVerified ? Icons.verified_rounded : Icons.error_outline_rounded,
                              color: m.emailVerified ? cs.primary : cs.error,
                            ),
                          ),
                          const Divider(height: 1),
                          ListTile(
                            leading: const Icon(Icons.edit_outlined),
                            title: Text(tr('Change email')),
                            subtitle: Text(tr('We confirm the new address with a code')),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => context.push('/account/email'),
                          ),
                          const Divider(height: 1),
                          ListTile(
                            leading: const Icon(Icons.password_rounded),
                            title: Text(tr('Change password')),
                            subtitle: Text(tr('With a code sent to your email')),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => context.push('/account/password?email=${Uri.encodeQueryComponent(m.email)}'),
                          ),
                          const Divider(height: 1),
                          ListTile(
                            key: const Key('blocked-accounts'),
                            leading: const Icon(Icons.block_rounded),
                            title: Text(tr('Blocked accounts')),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => context.push('/account/blocked'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        tr(
                          'Signed in as @{p0}. You can sign in with your username or email and password, Google (same email), or a code sent to your email.',
                          {'p0': m.username},
                        ),
                        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                      ),
                    ),
                    if (ref.watch(prefsProvider)['exam_track'] == null) ...[
                      const SizedBox(height: 20),
                      Card(
                        key: const Key('setup-banner'),
                        color: cs.primaryContainer,
                        child: ListTile(
                          leading: Icon(Icons.school_rounded, color: cs.onPrimaryContainer),
                          title: Text(
                            tr('What are you preparing for?'),
                            style: TextStyle(fontWeight: FontWeight.w700, color: cs.onPrimaryContainer),
                          ),
                          subtitle: Text(
                            tr('Pick your exam and study language so practice and mock tests fit you.'),
                            style: TextStyle(color: cs.onPrimaryContainer),
                          ),
                          trailing: Icon(Icons.chevron_right_rounded, color: cs.onPrimaryContainer),
                          onTap: () => context.push('/welcome'),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    const LanguagesCard(),
                    const SizedBox(height: 20),
                    const ExamSettingsCard(),
                    const SizedBox(height: 20),
                    const EmailNewsCard(),
                    const SizedBox(height: 20),
                    YourDataCard(username: m.username),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Account → Exams: "Show hints during exams" (synced `exam_hints`, off by default; web too).
class ExamSettingsCard extends ConsumerWidget {
  const ExamSettingsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final on = ref.watch(examHintsProvider);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        key: const Key('exam-hints-switch'),
        secondary: Icon(Icons.lightbulb_outline_rounded, color: cs.primary),
        title: Text(tr('Show hints during exams')),
        subtitle: Text(
          tr(
            'A hint button on questions that have hints. Your score stays the same; the result shows where you used hints.',
          ),
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
        value: on,
        onChanged: (v) async {
          HapticFeedback.lightImpact();
          try {
            await ref.read(prefsProvider.notifier).save({'exam_hints': v ? true : null});
          } catch (e) {
            if (context.mounted) showError(context, e);
          }
        },
      ),
    );
  }
}

/// Account → "Email me news and offers" (GET/PUT /me/email-news). Account and security emails always go.
final emailNewsProvider = FutureProvider.autoDispose<bool>((ref) async {
  final r = await ref.watch(apiProvider).get<Map<String, dynamic>>('/me/email-news');
  return r['subscribed'] != false;
});

class EmailNewsCard extends ConsumerStatefulWidget {
  const EmailNewsCard({super.key});

  @override
  ConsumerState<EmailNewsCard> createState() => _EmailNewsCardState();
}

class _EmailNewsCardState extends ConsumerState<EmailNewsCard> {
  bool? _value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final on = _value ?? ref.watch(emailNewsProvider).value;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        key: const Key('email-news-switch'),
        secondary: Icon(Icons.mail_outline_rounded, color: cs.primary),
        title: Text(tr('Email me news and offers')),
        subtitle: Text(
          tr(
            "New features and the occasional offer, a few times a month at most. Account and security emails always reach you.",
          ),
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
        value: on ?? true,
        onChanged: on == null
            ? null
            : (v) async {
                HapticFeedback.lightImpact();
                setState(() => _value = v);
                try {
                  await ref.read(apiProvider).put<Map<String, dynamic>>('/me/email-news', data: {'subscribed': v});
                } catch (e) {
                  if (mounted) {
                    setState(() => _value = !v);
                    showError(this.context, e);
                  }
                }
              },
      ),
    );
  }
}

/// Amber card: "Confirm your email to post…". Used on the profile, account screen and composer.
class VerifyEmailBanner extends ConsumerWidget {
  const VerifyEmailBanner({super.key, this.reason});

  final String? reason; // in the app's language; null: the default below

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: cs.errorContainer.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.error.withValues(alpha: 0.6)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.push('/verify-email'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(Icons.mark_email_unread_outlined, color: cs.error),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Confirm your email'), style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(
                      tr('You need it to {reason}.', {
                        'reason': reason ?? tr('post, change your profile photo and use the AI tutor'),
                      }),
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
                onPressed: () => context.push('/verify-email'),
                child: Text(tr('Confirm')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `/account/email`: new address → code → it replaces the old one (and counts as confirmed).
class ChangeEmailScreen extends ConsumerStatefulWidget {
  const ChangeEmailScreen({super.key});

  @override
  ConsumerState<ChangeEmailScreen> createState() => _ChangeEmailScreenState();
}

class _ChangeEmailScreenState extends ConsumerState<ChangeEmailScreen> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  var _sent = false;
  var _busy = false;
  var _wrong = false;
  int _length = 6;

  AccountApi get _api => ref.read(accountApiProvider);

  @override
  void initState() {
    super.initState();
    ref.read(authRepositoryProvider).emailCodeLength().then((n) {
      if (mounted) setState(() => _length = n);
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!emailRegex.hasMatch(_email.text.trim())) {
      showError(context, ApiException(tr('Enter a valid email address')));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      await _api.sendChangeCode(_email.text);
      if (mounted) setState(() => _sent = true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify(String code) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _wrong = false;
    });
    try {
      final me = await _api.changeEmail(_email.text, code);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('Your email is now {p0}', {'p0': me.email}))));
      context.pop();
    } catch (e) {
      if (!mounted) return;
      _code.clear();
      setState(() => _wrong = true);
      showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final current = ref.watch(meProvider).value?.email;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Change email'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          children: [
            if (current != null)
              Text(
                tr('Current: {current}', {'current': current}),
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            const SizedBox(height: 20),
            if (!_sent) ...[
              TextField(
                controller: _email,
                enabled: !_busy,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  hintText: tr('New email address'),
                  prefixIcon: Icon(Icons.mail_outline_rounded),
                ),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _busy ? null : _send,
                child: _busy
                    ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
                    : Text(tr('Send code to the new address')),
              ),
            ] else ...[
              Text(
                tr('Enter the {_length}-digit code we sent to {p0}.', {'_length': _length, 'p0': _email.text.trim()}),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              CodeField(length: _length, controller: _code, enabled: !_busy, error: _wrong, onCompleted: _verify),
              if (_busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => setState(() => _sent = false),
                    child: Text(tr('Use another email')),
                  ),
                  ResendButton(
                    onResend: () async {
                      try {
                        await _api.sendChangeCode(_email.text);
                      } catch (e) {
                        if (context.mounted) showError(context, e);
                        rethrow;
                      }
                    },
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
