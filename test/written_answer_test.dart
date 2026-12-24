import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/exams/ask_other_ai.dart';
import 'package:outstagram/features/exams/engine/engine.dart';
import 'package:outstagram/features/exams/exam_result_screen.dart';
import 'package:outstagram/features/exams/written_answer.dart';
import 'package:shared_preferences/shared_preferences.dart';

final config = normalizeExamConfig(
  ExamConfig.fromJson({
    'name': 'CBSE Class 12 Physics 2025',
    'sections': [
      {
        'id': 'a',
        'name': 'Section A',
        'marking': {'positive': 1, 'negative': 0},
        'questions': [
          {
            'id': 'q1',
            'type': 'MCQ',
            'topic': 'T',
            'question': 'Pick one',
            'options': [
              {'label': 1, 'value': 'x'},
              {'label': 2, 'value': 'y'},
            ],
            'answer_label': 1,
          },
        ],
      },
      {
        'id': 'b',
        'name': 'Section B',
        'marking': {'positive': 2, 'negative': 0},
        'questions': [
          {'id': 'q17', 'type': 'SUBJECTIVE', 'topic': 'T', 'question': 'Find the emf.', 'explanation': 'E = 5 V **[2]**'},
        ],
      },
    ],
  }),
);

ExamResult finish() {
  final qs = prepareQuestions(config);
  return scoreExam(config, qs, {
    'q1': const DraftAnswer(label: 1),
    'q17': const DraftAnswer(text: 'E is 5 V'),
  }, const {}, 0, nowMs: 60000);
}

void main() {
  test('written answers stay out of the score and keep their marks', () {
    final r = finish();
    expect(maxScore(config, r.originalQuestions), 1);
    expect((r.score, r.totalQuestions, r.correctAnswers, r.incorrectAnswers, r.accuracy), (1, 1, 1, 0, 100));
    final back = ExamResult.fromJson(r.toJson());
    expect(back.originalQuestions.last.marks, 2);
    expect(back.answers.last.toJson()['type'], 'SUBJECTIVE');
    expect(back.answers.last.enteredAnswer, 'E is 5 V');
  });

  test('another AI app is asked to mark, not to explain a mistake', () {
    final r = finish();
    final p = otherAiPrompt(r.originalQuestions.last, r.answers.last);
    expect(p, contains('official marking scheme'));
    expect(p, contains('E is 5 V'));
    expect(p, isNot(contains('Options:')));
  });

  testWidgets('review: official answer, own marks, then the AI examiner', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1080, 5000);
    t.view.devicePixelRatio = 2.5;
    addTearDown(t.view.reset);
    String? sent;
    final r = finish();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          checkAnswerProvider.overrideWithValue((id, answer, photos, lang) async {
            sent = '$id: $answer';
            return AnswerCheck({
              'score': 1.5,
              'out_of': 2,
              'feedback': 'Good start.',
              'steps': [
                {'point': 'Value of E', 'marks': 2, 'got': 1.5, 'why': 'No working shown.'},
              ],
            });
          }),
        ],
        child: MaterialApp(home: ResultView(result: r, maxScore: 1, attemptId: 'att')),
      ),
    );
    await t.pump(const Duration(milliseconds: 200));
    expect(find.text('Wrong (0)'), findsOneWidget);
    expect(find.text('Skipped (0)'), findsOneWidget);
    await t.ensureVisible(find.text('Written (1)'));
    await t.pump();
    await t.tap(find.text('Written (1)'));
    await t.pump();
    expect(find.textContaining('Pick one', findRichText: true), findsNothing); // only written ones are listed
    await t.tap(find.textContaining('Find the emf', findRichText: true).first);
    await t.pump();
    expect(find.text('Official answer, with marks for each step'), findsOneWidget);
    await t.tap(find.byKey(const Key('mark-more')));
    await t.pump();
    expect(find.text('0.5 / 2'), findsOneWidget);
    await t.tap(find.byKey(const Key('ai-check')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(sent, 'q17: E is 5 V');
    expect(find.text('1.5 out of 2'), findsOneWidget);
    expect(await WrittenMarks.load('att'), {'q17': 1.5});
  });
}
