import 'package:flutter/material.dart' hide Router;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/features/podcast/custom_podcast_sheet.dart';
import 'package:outstagram/features/podcast/podcast_api.dart';
import 'package:outstagram/features/podcast/podcast_models.dart';

import 'social_basics_test.dart' show Router, apiWith;

Map<String, dynamic> _pod() => {
  'id': 'pod_1',
  'kind': 'custom',
  'status': 'ready',
  'model': 'template',
  'script': {
    'title': 'Your podcast: Optics',
    'lang': 'en',
    'voice_locale': 'en-IN',
    'est_seconds': 300,
    'questions': 1,
    'segments': [
      {'kind': 'intro', 'text': 'Hi!'},
    ],
  },
};

void main() {
  test('custom() posts the config; 409 becomes RecapNotReady', () async {
    final r = Router({'POST /me/podcasts': (200, _pod())});
    final info = await PodcastApi(apiWith(r)).custom(source: 'topics', topics: ['Optics'], days: 7, minutes: 5);
    expect(info.id, 'pod_1');
    expect(info.script?.title, 'Your podcast: Optics');
    expect((r.bodies['POST /me/podcasts'] as Map)['config'], {
      'source': 'topics',
      'topics': ['Optics'],
      'days': 7,
      'minutes': 5,
    });
    final r2 = Router({
      'POST /me/podcasts': (409, {
        'detail': {'code': 'nothing_to_review', 'answered': 3, 'message': 'Nothing here'},
      }),
    });
    expect(
      () => PodcastApi(apiWith(r2)).custom(source: 'mistakes'),
      throwsA(isA<RecapNotReady>().having((e) => e.message, 'message', 'Nothing here')),
    );
  });

  test('topics() reads the picker list', () async {
    final r = Router({
      'GET /me/podcasts/topics': (200, {
        'days': 30,
        'topics': [
          {'topic': 'Optics', 'missed': 4},
        ],
      }),
    });
    final t = await PodcastApi(apiWith(r)).topics(days: 30);
    expect(t.single.topic, 'Optics');
    expect(t.single.missed, 4);
  });

  testWidgets('the sheet needs a topic when "Topics I choose" is on, then returns the podcast', (tester) async {
    final r = Router({
      'GET /me/podcasts/topics': (200, {
        'days': 30,
        'topics': [
          {'topic': 'Optics', 'missed': 2},
        ],
      }),
      'POST /me/podcasts': (200, _pod()),
    });
    PodcastInfo? got;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(apiWith(r))],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => got = await showCustomPodcastSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('custom-source-topics')));
    await tester.pumpAndSettle();
    final create = find.byKey(const Key('custom-create'));
    await tester.ensureVisible(create);
    expect(tester.widget<ButtonStyleButton>(create).onPressed, isNull);
    await tester.tap(find.byKey(const Key('custom-topic-Optics')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(got?.id, 'pod_1');
    expect(((r.bodies['POST /me/podcasts'] as Map)['config'] as Map)['topics'], ['Optics']);
  });
}
