import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/features/exams/engine/engine.dart';
import 'package:outstagram/features/exams/exam_api.dart';
import 'package:outstagram/features/exams/exam_figure.dart';
import 'package:outstagram/features/exams/exam_result_screen.dart';

/// An ExamApi whose HTTP calls are answered by [routes] (path -> JSON); [calls] records the paths asked for.
ExamApi fakeApi(Map<String, Object> routes, List<String> calls) {
  final dio = Dio(BaseOptions(baseUrl: 'https://outsie.test'));
  dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
    calls.add(o.path);
    final body = routes[o.path];
    if (body == null) return h.reject(DioException(requestOptions: o, message: 'no route ${o.path}'));
    h.resolve(Response(requestOptions: o, data: body, statusCode: 200));
  }));
  return ExamApi(Api(dio));
}

Attempt attempt({String? examId, int questions = 4}) {
  final qs = [
    for (var i = 0; i < questions; i++)
      {'id': 'q$i', 'type': 'MCQ', 'question': 'Q$i', 'topic': 'T', 'answer_label': 1,
       'options': [for (var l = 1; l <= 4; l++) {'label': l, 'value': 'o$l'}]},
  ];
  return Attempt(
    AttemptSummary.fromJson({'attempt_id': 'a1', 'exam_id': examId, 'exam_title': 'Set 3', 'score': 2, 'max_score': 4,
      'accuracy': 50, 'total_questions': questions, 'total_time_seconds': 95, 'datetime_taken': '2026-11-30T10:00:00'}),
    ExamResult.fromJson({'id': 'r', 'examName': 'Quantum · quick practice', 'date': 1796032000000, 'score': 2,
      'totalQuestions': questions, 'correctAnswers': 2, 'incorrectAnswers': 2, 'accuracy': 50, 'totalTimeTaken': 95,
      'timePerTopic': {}, 'accuracyPerTopic': {}, 'swot': {}, 'answers': [], 'originalQuestions': qs}),
  );
}

void main() {
  test('retake of a practice attempt re-runs the same questions with a per-question timer', () async {
    final calls = <String>[];
    final c = await retakeConfig(fakeApi({}, calls), attempt(questions: 12));
    expect(calls, isEmpty);
    expect(c.name, 'Quantum · quick practice');
    expect(c.questions!.map((q) => q.id), [for (var i = 0; i < 12; i++) 'q$i']);
    expect(c.settings!.timerMinutes, 36);
    expect(c.settings!.shuffleOptions, isTrue);
    final short = await retakeConfig(fakeApi({}, calls), attempt(questions: 2));
    expect(short.settings!.timerMinutes, 10, reason: 'at least 10 minutes');
  });

  test('retake of a community exam fetches it again (keeps its sections and marking)', () async {
    final calls = <String>[];
    final api = fakeApi({
      '/pariksha/ex1': {
        'exam_id': 'ex1', 'exam_title': 'Verified Physics Set 3', 'exam_json_str': '{"settings": {"timerMinutes": 60}}',
        'sections': [
          {'id': 's1', 'name': 'Verified', 'marking': {'positive': 2, 'negative': 0.5},
           'questions': [{'id': 'x', 'type': 'MCQ', 'question': 'X', 'topic': 'T', 'answer_label': 1,
                          'options': [for (var l = 1; l <= 4; l++) {'label': l, 'value': 'o$l'}]}]},
        ],
      },
    }, calls);
    final c = await retakeConfig(api, attempt(examId: 'ex1'));
    expect(calls, ['/pariksha/ex1']);
    expect(c.name, 'Verified Physics Set 3');
    expect(c.sections!.single.marking.positive, 2);
  });

  test('forge figures are SVG and get a dark ink colour', () {
    const u = 'https://outsie.aryan.cfd/forge/fig/abc123.svg';
    expect(ExamFigure.isSvg(u), isTrue);
    expect(ExamFigure.isSvg('https://outsiebucket.aryan.cfd/pyq/gate_2025/q10_f1.png'), isFalse);
    expect(ExamFigure.inked(u), '$u?color=1f2937');
    expect(ExamFigure.inked('$u?x=1'), contains('color=1f2937'));
  });
}
