// "Why not my answer?" (tutor coach mode, OUTSTAGRAM_TODO M5).
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/exams/engine/models.dart';
import 'package:outstagram/features/exams/exam_result_screen.dart';
import 'package:outstagram/features/tutor/tutor_chat_screen.dart';

import 'tutor_test.dart' show CannedServer, apiWith, sse;

void main() {
  final mcq = Question.fromJson({'id': 'q1', 'type': 'MCQ', 'question': 'x', 'options': [], 'answer_label': 1});
  final nat = Question.fromJson({'id': 'q2', 'type': 'NAT', 'question': 'x', 'answer_value': '3'});
  UserAnswer ans({int? label, String? text, required bool ok, QuestionType t = QuestionType.mcq}) =>
      UserAnswer(questionId: 'q', type: t, selectedOptionLabel: label, enteredAnswer: text, isCorrect: ok, timeSpent: 5);

  test('only a wrong option pick gets the coach button', () {
    expect(canCoach(mcq, ans(label: 2, ok: false)), isTrue);
    expect(canCoach(mcq, ans(label: 1, ok: true)), isFalse);
    expect(canCoach(mcq, ans(ok: false)), isFalse); // skipped
    expect(canCoach(mcq, null), isFalse);
    expect(canCoach(nat, ans(text: '4', ok: false, t: QuestionType.nat)), isFalse);
  });

  test('the coach route and the mode sent to the server', () async {
    expect(tutorPath('a 1', 'q1', coach: true), '/tutor/a%201/q1?coach=1');
    expect(tutorPath('a1', 'q1'), '/tutor/a1/q1');
    final server = CannedServer(200, [
      sse('done', {
        'message': {'role': 'assistant', 'content': 'ok', 'datetime_sent': '2026-12-22T10:00:00'},
        'quota': {'limit': 10, 'used': 1, 'remaining': 9},
      }),
    ]);
    await apiWith(server).ask('a1', 'q1', 'why?', mode: 'coach').toList();
    expect((server.last!.data as Map)['mode'], 'coach');
  });
}
