import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/features/account/account_api.dart';
import 'package:outstagram/features/exams/engine/engine.dart';
import 'package:outstagram/features/exams/learning_path.dart';
import 'package:outstagram/features/exams/lesson_screen.dart';
import 'package:outstagram/features/exams/tracks.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Learning path (2026-12-21): GET /me/path parsing and the lesson flow (first tries scored, misses retried).
class _Http implements HttpClientAdapter {
  final posted = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final key = '${o.method} ${o.path}';
    Object? json = {'detail': 'Not Found'};
    var status = 404;
    if (key == 'POST /exam-attempts') {
      posted.add(Map<String, dynamic>.from(o.data as Map));
      status = 201;
      json = {
        'attempt_id': 'a1',
        'exam_id': null,
        'exam_title': 'Lesson',
        'score': 1,
        'max_score': 2,
        'accuracy': 50,
        'total_questions': 2,
        'total_time_seconds': 3,
        'datetime_taken': '2026-12-21T10:00:00',
      };
    }
    return ResponseBody.fromString(jsonEncode(json), status, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

ExamConfig _lesson() => ExamConfig.fromJson({
  'name': 'Lesson',
  'sections': [
    {
      'id': 'lesson',
      'name': 'Optics',
      'marking': {'positive': 1, 'negative': 0},
      'questions': [
        for (final i in [1, 2])
          {
            'id': 'q$i',
            'type': 'MCQ',
            'topic': 'Optics',
            'question': 'Question number $i?',
            'options': [
              {'label': 1, 'value': 'Right $i'},
              {'label': 2, 'value': 'Wrong $i'},
            ],
            'answer_label': 1,
            'explanation': 'Because $i.',
          },
        {'id': 'n1', 'type': 'NAT', 'topic': 'Optics', 'question': 'NAT?', 'options': [], 'answer_value': 1},
      ],
    },
  ],
  'settings': {'shuffleQuestions': false, 'shuffleOptions': false},
});

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('UPSC track: subject groups with adult copy', () {
    final t = trackById('upsc_cse');
    expect(t.id, 'upsc_cse');
    expect(t.school, isTrue);
    expect(t.kid, isFalse);
    expect(t.subjects, contains('upsc_cse_polity'));
    expect(t.subjectName('upsc_cse_art_culture'), 'Art & Culture');
    expect(trackOfGroup('upsc_cse_economy')?.id, 'upsc_cse');
    expect(trackById('neet_ug').kid, isTrue);
  });

  test('path payload parses units, lessons, checkpoints and totals', () {
    final d = LearningPathData.fromJson({
      'units': [
        {
          'group': 'neet_ug_physics',
          'title': 'Physics',
          'stars': 1,
          'max_stars': 15,
          'done': 1,
          'lessons': 5,
          'nodes': [
            {'kind': 'lesson', 'topic_id': 7, 'title': 'Optics', 'questions': 40, 'stars': 1, 'state': 'done', 'answered': 6},
            {'kind': 'checkpoint', 'topic_ids': [7, 8], 'covers': ['Optics', 'Waves'], 'state': 'upcoming'},
          ],
        },
      ],
      'next': {'group': 'neet_ug_physics', 'topic_id': 8, 'title': 'Waves'},
      'today': {'answered': 4},
      'totals': {'stars': 1, 'max_stars': 15, 'done': 1, 'lessons': 5},
    });
    expect(d.units.single.nodes.first, isA<PathLesson>());
    expect((d.units.single.nodes.first as PathLesson).stars, 1);
    expect((d.units.single.nodes.last as PathCheckpoint).topicIds, [7, 8]);
    expect(d.nextTopicId, 8);
    expect(d.answeredToday, 4);
  });

  testWidgets('lesson: MCQs only, check -> feedback, miss comes back, first tries saved', (t) async {
    final http = _Http();
    await t.pumpWidget(ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(Api(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = http)),
        meProvider.overrideWith(
          (ref) async => Me(userId: 1, username: 'a', email: 'a@x.test', emailVerified: true, prefs: const {}),
        ),
      ],
      child: MaterialApp(home: LessonScreen(args: LessonArgs(_lesson(), 'Optics'))),
    ));
    await t.pumpAndSettle();
    expect(find.text('NAT?'), findsNothing);

    // Q1 right
    await t.tap(find.text('Right 1'));
    await t.pump();
    await t.tap(find.byKey(const Key('lesson-check')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('lesson-continue')), findsOneWidget);
    await t.tap(find.byKey(const Key('lesson-continue')));
    await t.pumpAndSettle();

    // Q2 wrong: the explanation shows
    await t.tap(find.text('Wrong 2'));
    await t.pump();
    await t.tap(find.byKey(const Key('lesson-check')));
    await t.pumpAndSettle();
    expect(find.text('Because 2.', findRichText: true), findsWidgets);
    await t.tap(find.byKey(const Key('lesson-continue')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pumpAndSettle();

    // saved with the first tries; the retry round starts
    expect(http.posted, hasLength(1));
    expect(http.posted.single['total_questions'], 2);
    expect(find.text("Let's fix those"), findsOneWidget);
    await t.tap(find.text("Let's go"));
    await t.pumpAndSettle();
    expect(find.text('Question number 2?', findRichText: true), findsWidgets);
    await t.tap(find.text('Right 2'));
    await t.pump();
    await t.tap(find.byKey(const Key('lesson-check')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('lesson-continue')));
    await t.pumpAndSettle();

    expect(find.byKey(const Key('lesson-done')), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget); // the retry doesn't change the score
    expect(http.posted, hasLength(1));
  });
}
