import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/google_auth.dart';
import '../../core/auth/study_only.dart';
import '../../core/config/env.dart';
import '../../core/ui/feedback.dart';
import '../account/birth_date.dart';
import 'brand_mark.dart';
import 'package:outstagram/core/l10n/tr.dart';

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

enum _Busy { none, google, password }

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _form = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _password = TextEditingController();
  var _busy = _Busy.none;
  var _showPassword = false;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(_Busy kind, Future<void> Function() action) async {
    if (_busy != _Busy.none) return;
    setState(() => _busy = kind);
    try {
      await action();
      HapticFeedback.mediumImpact();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = _Busy.none);
    }
  }

  void _google() => _run(
    _Busy.google,
    () => withAge(context, ref, () => ref.read(authControllerProvider.notifier).signInWithGoogle()),
  );

  void _googleBrowser() => _run(
    _Busy.google,
    () => withAge(context, ref, () => ref.read(authControllerProvider.notifier).signInWithGoogleInBrowser()),
  );

  /// Emailed code: asked only on a phone nobody has signed in on. Registering: always.
  Future<void> _askThen(String route, {bool always = false}) async {
    final study = ref.read(studyOnlyProvider.notifier);
    final ask = always ? study.adultDob == null : await study.mustAskAge();
    if (!mounted || (ask && await askAge(context) == null)) return;
    if (mounted) await context.push(route);
  }

  void _passwordSignIn() {
    if (!_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    _run(
      _Busy.password,
      () => ref.read(authControllerProvider.notifier).signInWithPassword(_username.text, _password.text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final busy = _busy != _Busy.none;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: BrandSymbol(size: 64)),
                    const SizedBox(height: 14),
                    const Center(child: BrandMark(size: 40, showMark: false)),
                    const SizedBox(height: 10),
                    Text(
                      tr('STUDY SMARTER WITH AI'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13, letterSpacing: spacing(3)),
                    ),
                    if (Env.isStaging) ...[
                      const SizedBox(height: 8),
                      Center(
                        child: Chip(
                          label: Text(tr('staging')),
                          visualDensity: VisualDensity.compact,
                          side: BorderSide(color: cs.tertiary),
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    if (GoogleAuth.configured) ...[
                      FilledButton.icon(
                        onPressed: busy ? null : _google,
                        onLongPress: busy ? null : _googleBrowser, // escape hatch if the sheet misbehaves
                        icon: _busy == _Busy.google
                            ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4))
                            : const _GoogleG(),
                        label: Text(tr('Continue with Google')),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: busy ? null : () => _askThen('/sign-in/email'),
                        icon: const Icon(Icons.mail_outline_rounded),
                        label: Text(tr('Continue with email')),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          const Expanded(child: Divider()),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(tr('or with a password'), style: TextStyle(color: cs.onSurfaceVariant)),
                          ),
                          const Expanded(child: Divider()),
                        ],
                      ),
                      const SizedBox(height: 16),
                    ],
                    TextFormField(
                      controller: _username,
                      enabled: !busy,
                      autofillHints: const [AutofillHints.username],
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        hintText: tr('Username or email'),
                        prefixIcon: Icon(Icons.alternate_email),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty) ? tr('Enter your username or email') : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _password,
                      enabled: !busy,
                      obscureText: !_showPassword,
                      autofillHints: const [AutofillHints.password],
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _passwordSignIn(),
                      decoration: InputDecoration(
                        hintText: tr('Password'),
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          tooltip: _showPassword ? tr('Hide password') : tr('Show password'),
                          icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                          onPressed: () => setState(() => _showPassword = !_showPassword),
                        ),
                      ),
                      validator: (v) => (v == null || v.isEmpty) ? tr('Enter your password') : null,
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: busy
                            ? null
                            : () {
                                final u = _username.text.trim();
                                context.push(
                                  u.contains('@')
                                      ? '/forgot-password?email=${Uri.encodeQueryComponent(u)}'
                                      : '/forgot-password',
                                );
                              },
                        child: Text(tr('Forgot password?')),
                      ),
                    ),
                    const SizedBox(height: 4),
                    OutlinedButton(
                      onPressed: busy ? null : _passwordSignIn,
                      child: _busy == _Busy.password
                          ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4))
                          : Text(tr('Sign in')),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(tr('New here?'), style: TextStyle(color: cs.onSurfaceVariant)),
                        TextButton(
                          onPressed: busy ? null : () => _askThen('/register', always: true),
                          child: Text(tr('Create an account')),
                        ),
                      ],
                    ),
                    TextButton.icon(
                      key: const Key('under-18'),
                      onPressed: busy ? null : () => askAge(context),
                      icon: const Icon(Icons.menu_book_rounded, size: 18),
                      label: Text(tr('Under 18? Study without an account')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GoogleG extends StatelessWidget {
  const _GoogleG();

  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    alignment: Alignment.center,
    decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
    child: const Text(
      'G',
      style: TextStyle(color: Color(0xFF4285F4), fontWeight: FontWeight.w900, fontSize: 14),
    ),
  );
}
