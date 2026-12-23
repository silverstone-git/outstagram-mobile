import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/app/router.dart' show isSocialPath;
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/features/account/account_api.dart';
import 'package:outstagram/features/account/birth_date.dart';
import 'package:outstagram/features/exams/tracks.dart';
import 'package:outstagram/features/onboarding/welcome_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'i18n_test.dart' as h show Router, apiWith, settle;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const base = {'user_id': 1, 'username': 'asha', 'email': 'a@x.test', 'email_verified': true};
  Me me(Map<String, dynamic> extra) => Me.fromJson({...base, ...extra});
  final minor = me({
    'social': {'enabled': false, 'reason': 'under_18'},
  });
  final unknown = me({
    'needs_birth_date': true,
    'social': {'enabled': false, 'reason': 'age_needed'},
  });

  Widget wrap(h.Router r, Me who, Widget child) => ProviderScope(
    overrides: [apiProvider.overrideWithValue(h.apiWith(r)), meProvider.overrideWith((ref) async => who)],
    child: MaterialApp(home: child),
  );

  test('GET /me: an older server without the fields keeps everything on', () {
    expect(me({}).social, isTrue);
    expect(me({}).needsBirthDate, isFalse);
    expect(minor.social, isFalse);
    expect(minor.socialOffReason, 'under_18');
  });

  test('social links are recognised; study screens are not', () {
    for (final p in [
      '/feed',
      '/create',
      '/search',
      '/u/x',
      '/u/x/followers',
      '/p/1',
      '/groups',
      '/group/a',
      '/g/a',
      '/focus/leaderboard',
    ]) {
      expect(isSocialPath(p), isTrue, reason: p);
    }
    for (final p in [
      '/exams',
      '/profile',
      '/profile/edit',
      '/activity',
      '/focus',
      '/podcast',
      '/streak',
      '/tutor',
      '/account',
      '/exam/run',
      '/notes/g',
    ]) {
      expect(isSocialPath(p), isFalse, reason: p);
    }
  });

  testWidgets('under 18: a parent can be asked, and the wait shows', (t) async {
    final r = h.Router({
      'GET /me/parent-consent': (200, {'needed': true, 'status': 'none', 'parent_email': null}),
      'POST /me/parent-consent': (200, {'needed': true, 'status': 'pending', 'parent_email': 'p***@example.com'}),
    });
    await t.pumpWidget(wrap(r, minor, const Scaffold(body: StudyOnlyCard())));
    await h.settle(t);
    await t.tap(find.byKey(const Key('parent-open')));
    await h.settle(t);
    await t.enterText(find.byKey(const Key('parent-email')), ' parent@example.com ');
    await t.tap(find.byKey(const Key('parent-send')));
    await h.settle(t);
    expect((r.bodies['POST /me/parent-consent']!.single as Map)['parent_email'], 'parent@example.com');
    expect(find.text('Sent! Ask them to check their email.'), findsOneWidget);
    expect(find.byKey(const Key('parent-email')), findsNothing);
  });

  testWidgets('under 18: the card explains, without asking for a date', (t) async {
    await t.pumpWidget(wrap(h.Router({}), minor, const Scaffold(body: StudyOnlyCard())));
    await h.settle(t);
    expect(find.text('Your account is all about studying'), findsOneWidget);
    expect(find.byKey(const Key('study-only-add')), findsNothing);
  });

  testWidgets('age unknown: the date is picked and sent once', (t) async {
    final r = h.Router({'PUT /me/birth-date': (200, base)});
    await t.pumpWidget(wrap(r, unknown, const Scaffold(body: StudyOnlyCard())));
    await h.settle(t);
    await t.tap(find.byKey(const Key('study-only-add')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('birth-date-note')), findsOneWidget);
    FilledButton save() => t.widget<FilledButton>(find.byKey(const Key('birth-date-save')));
    expect(save().onPressed, isNull);
    await t.tap(find.byKey(const Key('birth-date-pick')));
    await t.pumpAndSettle();
    final year = DateTime.now().year - 17;
    await t.tap(find.text('$year'));
    await t.pumpAndSettle();
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('birth-date-save')));
    await t.pumpAndSettle();
    expect('${(r.bodies['PUT /me/birth-date']!.single as Map)['date_of_birth']}', startsWith('$year-'));
    expect(find.byKey(const Key('birth-date-sheet')), findsNothing);
  });

  testWidgets('UPSC is listed as coming soon and cannot be picked', (t) async {
    expect(trackById('upsc_cse').soon, isTrue);
    final r = h.Router({
      'GET /languages': (200, {'languages': []}),
      'GET /languages/suggest': (200, {'suggested': []}),
    });
    await t.pumpWidget(wrap(r, me({}), const WelcomeScreen()));
    await h.settle(t);
    await t.tap(find.byKey(const Key('welcome-skip')));
    await h.settle(t);
    await t.scrollUntilVisible(
      find.byKey(const Key('welcome-track-upsc_cse')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Coming soon'), findsOneWidget);
    await t.tap(find.byKey(const Key('welcome-track-upsc_cse')));
    await t.pump();
    expect(t.widget<FilledButton>(find.byKey(const Key('welcome-finish'))).onPressed, isNull);
  });
}
