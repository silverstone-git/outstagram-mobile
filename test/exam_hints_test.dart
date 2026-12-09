import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/exams/engine/engine.dart';

/// "Show hints during exams": the hint count rides on the draft answer (autosaved) and the result's answers
/// (server: QuestionResponse.hints_used); no hints = the same JSON as the web's engine.
void main() {
  final config = normalizeExamConfig(ExamConfig.fromJson({
    'title': 'Hints',
    'sections': [
      {
        'name': 'A',
        'questions': [
          {'id': 'q1', 'type': 'MCQ', 'question': 'q1', 'hints': ['h1', 'h2'],
           'options': [{'label': 1, 'text': 'a'}, {'label': 2, 'text': 'b'}], 'answer_label': 1},
          {'id': 'q2', 'type': 'MCQ', 'question': 'q2',
           'options': [{'label': 1, 'text': 'a'}, {'label': 2, 'text': 'b'}], 'answer_label': 2},
        ],
        'marking': {'positive': 4, 'negative': 1},
      },
    ],
  }));

  test('draft answers keep the hint count (also through clear) and round-trip', () {
    const a = DraftAnswer(label: 1, hintsUsed: 2);
    expect(DraftAnswer.fromJson(a.toJson()).hintsUsed, 2);
    expect(a.cleared().hintsUsed, 2, reason: 'clearing the response does not un-use a hint');
    expect(const DraftAnswer(label: 1).toJson().containsKey('hintsUsed'), isFalse);
  });

  test('result answers carry hintsUsed only when used, with no score penalty', () {
    final qs = prepareQuestions(config, Random(1));
    final withHints = scoreExam(config, qs, {'q1': const DraftAnswer(label: 1, hintsUsed: 2)}, const {}, 0, nowMs: 1000);
    final without = scoreExam(config, qs, {'q1': const DraftAnswer(label: 1)}, const {}, 0, nowMs: 1000);
    final a1 = withHints.answers.firstWhere((a) => a.questionId == 'q1');
    expect(a1.toJson()['hintsUsed'], 2);
    expect(UserAnswer.fromJson(a1.toJson()).hintsUsed, 2);
    expect(withHints.answers.firstWhere((a) => a.questionId == 'q2').toJson().containsKey('hintsUsed'), isFalse);
    expect(without.answers.first.toJson().containsKey('hintsUsed'), isFalse);
    expect(withHints.score, without.score);
  });
}
