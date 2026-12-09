import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/exams/attempt_store.dart';
import 'package:outstagram/features/exams/engine/engine.dart';
import 'package:outstagram/features/exams/exam_api.dart';
import 'package:outstagram/features/exams/flashcards.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('flash');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => tmp.path,
    );
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  final config = normalizeExamConfig(ExamConfig.fromJson({
    'name': 'Mock',
    'questions': [
      {'id': 'q1', 'question': 'One?', 'type': 'MCQ', 'options': [{'label': 1, 'value': 'a'}, {'label': 2, 'value': 'b'}], 'answer_label': 1},
      {'id': 'q2', 'question': 'Two?', 'type': 'MCQ', 'options': [{'label': 1, 'value': 'a'}, {'label': 2, 'value': 'b'}], 'answer_label': 1},
      {'id': 'q3', 'question': 'Three?', 'type': 'MCQ', 'options': [{'label': 1, 'value': 'a'}, {'label': 2, 'value': 'b'}], 'answer_label': 1},
    ],
  }));

  test('wrong answers become cards; Got it schedules them out, Again keeps them due', () async {
    final qs = prepareQuestions(config, Random(1));
    // q1 right, q2 wrong, q3 skipped
    final r = scoreExam(config, qs, {'q1': const DraftAnswer(label: 1), 'q2': const DraftAnswer(label: 2)}, {}, 0, nowMs: 1000);
    await AttemptStore.instance.putDetail('a1', {'attempt_id': 'a1', 'result': r.toJson()});
    await AttemptStore.instance.putDetail('a2', {'attempt_id': 'a2', 'result': r.toJson()}); // same question again

    var d = await Flashcards.instance.deck();
    expect(d.total, 1);
    expect(d.cards.single.question.id, 'q2');

    await Flashcards.instance.grade(d.cards.single, gotIt: false);
    d = await Flashcards.instance.deck();
    expect(d.due, 1, reason: 'Again keeps it due');

    await Flashcards.instance.grade(d.cards.single, gotIt: true);
    d = await Flashcards.instance.deck();
    expect(d.due, 0, reason: 'Got it pushes it a day out');
    expect(d.total, 1);
  });

  test('client ids are v4 UUIDs and differ', () {
    final a = newAttemptClientId(), b = newAttemptClientId();
    expect(a, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(a, isNot(b));
  });
}
