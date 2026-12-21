import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/account/verify_gate.dart';
import '../auth/auth_controller.dart';
import '../../features/billing/paywall_sheet.dart';
import '../auth/google_auth.dart';
import '../net/api_error.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// Shows an error as a snackbar; opens the upgrade sheet for paywall errors (402/413/429 with
/// `detail.upgrade`), the confirm-email sheet for 403 email_unverified; silent for a cancelled sign-in.
void showError(BuildContext context, Object error) {
  if (error is SignInCancelled || !context.mounted) return;
  if (showPaywallFor(context, error)) return;
  if (showVerifyEmailFor(context, error)) return;
  if (error is ApiException && error.code == 'account_frozen') {
    _frozen(context, error.message);
    return;
  }
  final msg = error is ApiException ? error.message : tr('Something went wrong. Please try again.');
  debugPrint('error: $error');
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

/// 403 account_frozen (an admin froze the account, e.g. after reports): show the reason, then sign out.
bool _frozenOpen = false;

Future<void> _frozen(BuildContext context, String message) async {
  if (_frozenOpen) return;
  _frozenOpen = true;
  final auth = ProviderScope.containerOf(context, listen: false).read(authControllerProvider.notifier);
  try {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('account-frozen'),
        icon: const Icon(Icons.block_rounded),
        title: Text(tr('Your account is frozen')),
        content: Text(message),
        actions: [TextButton(onPressed: () => Navigator.of(c).pop(), child: Text(tr('OK')))],
      ),
    );
  } finally {
    _frozenOpen = false;
  }
  await auth.signOut();
}
