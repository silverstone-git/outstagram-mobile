import 'package:flutter/material.dart' hide Router;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/features/feed/models.dart';
import 'package:outstagram/features/social/moderation.dart';

import 'social_basics_test.dart' show Router, apiWith;

void main() {
  test('profiles carry blocked_by_you (old servers: false)', () {
    final base = {
      'username': 'bo',
      'fullname': 'Bo',
      'posts_count': 0,
      'followers_count': 0,
      'following_count': 0,
      'you_follow_them': 0,
      'they_follow_you': 0,
    };
    expect(Profile.fromJson(base).blockedByYou, isFalse);
    expect(Profile.fromJson({...base, 'blocked_by_you': true}).blockedByYou, isTrue);
  });

  test('ModerationApi hits the report and block endpoints', () async {
    final r = Router({
      'POST /posts/p1/report': (202, {'reported': true}),
      'POST /comments/9/report': (202, {'reported': true}),
      'POST /users/bo%20b/report': (202, {'reported': true}),
      'POST /users/bo/block': (200, {'blocked': true}),
      'DELETE /users/bo/block': (204, null),
      'GET /me/blocks': (200, [
        {'username': 'bo', 'fullname': 'Bo', 'avatar_url': null, 'blocked_at': '2026-12-22T10:00:00'},
      ]),
    });
    final api = ModerationApi(apiWith(r));
    await api.report(ReportKind.post, 'p1', 'spam', note: ' ');
    expect(r.bodies['POST /posts/p1/report'], {'reason': 'spam', 'note': ' '});
    await api.report(ReportKind.comment, '9', 'hate');
    expect(r.bodies['POST /comments/9/report'], {'reason': 'hate'}, reason: 'no note -> not sent');
    await api.report(ReportKind.user, 'bo b', 'impersonation');
    await api.block('bo');
    await api.unblock('bo');
    expect((await api.blocked()).single.username, 'bo');
    expect(r.calls, contains('DELETE /users/bo/block'));
  });

  test('report reasons match the server list', () {
    expect(reportReasons.keys.toSet(), {
      'spam', 'scam', 'nudity', 'sexual', 'violence', 'hate', 'harassment', 'self_harm', //
      'illegal', 'impersonation', 'personal_info', 'other',
    });
  });

  testWidgets('report sheet: send is off until a reason is picked, then posts it', (tester) async {
    final r = Router({'POST /posts/p1/report': (202, {'reported': true})});
    await tester.pumpWidget(ProviderScope(
      overrides: [apiProvider.overrideWithValue(apiWith(r))],
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showReportSheet(context, ref, ReportKind.post, 'p1', author: 'bo'),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final send = find.byKey(const Key('report-send'));
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await tester.tap(find.byKey(const Key('reason-spam')));
    await tester.pump();
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(r.calls, ['POST /posts/p1/report']);
    expect(find.text('Thanks for telling us. Our team will look at it.'), findsOneWidget);
    expect(find.text('Block @bo'), findsOneWidget);
  });

  testWidgets('blocked accounts list + unblock', (tester) async {
    final r = Router({
      'GET /me/blocks': (200, [
        {'username': 'bo', 'fullname': 'Bo'},
      ]),
      'DELETE /users/bo/block': (204, null),
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [apiProvider.overrideWithValue(apiWith(r))],
      child: const MaterialApp(home: BlockedAccountsScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('@bo'), findsOneWidget);
    await tester.tap(find.text('Unblock'));
    await tester.pumpAndSettle();
    expect(r.calls, contains('DELETE /users/bo/block'));
  });
}
