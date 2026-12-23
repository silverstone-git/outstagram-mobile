import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/features/account/account_api.dart';
import 'package:outstagram/features/account/account_screen.dart';
import 'package:outstagram/features/onboarding/welcome_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'i18n_test.dart' as h show Router, apiWith, settle;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget wrap(h.Router r, Widget child) => ProviderScope(
    overrides: [
      apiProvider.overrideWithValue(h.apiWith(r)),
      meProvider.overrideWith(
        (ref) async => Me(userId: 1, username: 'asha', email: 'a@x.test', emailVerified: true, prefs: const {}),
      ),
    ],
    child: MaterialApp(home: child),
  );

  testWidgets('welcome: language, then the exam; saves lang, exam_track and onboarded', (t) async {
    final r = h.Router({
      'GET /languages': (200, {'languages': []}),
      'GET /languages/suggest': (200, {'suggested': []}),
      'PATCH /me/preferences': (200, {'prefs': {}}),
    });
    await t.pumpWidget(wrap(r, const WelcomeScreen()));
    await h.settle(t);
    expect(find.text('Which language do you want to study in?'), findsOneWidget);
    await t.tap(find.byKey(const Key('welcome-next')));
    await h.settle(t);
    expect(find.text('What are you preparing for?'), findsOneWidget);
    final neet = find.byKey(const Key('welcome-track-neet_ug'));
    await t.dragUntilVisible(neet, find.byKey(const Key('welcome-tracks')), const Offset(0, -80));
    await t.pump();
    await t.tap(neet);
    await t.pump();
    await t.tap(find.byKey(const Key('welcome-finish')));
    // the ball on the last screen never stops, so no settling
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    final sent = r.bodies['PATCH /me/preferences']!;
    expect(sent.first, {'lang': 'en'});
    expect(sent.last, {'exam_track': 'neet_ug', 'onboarded': true});
    expect(find.byKey(const Key('welcome-go')), findsOneWidget); // the "all set" screen waits for the button
  });

  testWidgets('welcome: both steps can be skipped; only onboarded is saved', (t) async {
    final r = h.Router({
      'GET /languages': (200, {'languages': []}),
      'GET /languages/suggest': (200, {'suggested': []}),
      'PATCH /me/preferences': (200, {'prefs': {}}),
    });
    await t.pumpWidget(wrap(r, const WelcomeScreen()));
    await h.settle(t);
    await t.tap(find.byKey(const Key('welcome-skip')));
    await h.settle(t);
    expect(find.text('What are you preparing for?'), findsOneWidget);
    await t.tap(find.byKey(const Key('welcome-skip')));
    await h.settle(t);
    expect(r.bodies['PATCH /me/preferences']!.single, {'onboarded': true});
  });

  testWidgets('email news switch reads and saves /me/email-news', (t) async {
    final r = h.Router({
      'GET /me/email-news': (200, {'subscribed': true}),
      'PUT /me/email-news': (200, {'subscribed': false}),
    });
    await t.pumpWidget(wrap(r, const Scaffold(body: EmailNewsCard())));
    await h.settle(t);
    await t.tap(find.byKey(const Key('email-news-switch')));
    await h.settle(t);
    expect(r.bodies['PUT /me/email-news']!.single, {'subscribed': false});
  });
}
