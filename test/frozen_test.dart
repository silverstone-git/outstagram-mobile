import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/net/api_error.dart';
import 'package:outstagram/core/ui/feedback.dart';

void main() {
  testWidgets('403 account_frozen shows the reason in a dialog', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showError(
                  context,
                  ApiException('Frozen after reports.', status: 403, code: 'account_frozen'),
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account-frozen')), findsOneWidget);
    expect(find.text('Frozen after reports.'), findsOneWidget);
  });
}
