import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/features/exams/attempt_store.dart';
import 'package:outstagram/features/exams/engine/engine.dart';
import 'package:outstagram/features/exams/exam_api.dart';
import 'package:outstagram/features/exams/flashcards.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fake server: records calls; `down` makes every request fail (offline).
class _Server implements HttpClientAdapter {
  _Server(this.cards);
  List<Map<String, dynamic>> cards;
  var down = false;
  final calls = <String>[];
  final bodies = <Object?>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (down) throw DioException.connectionError(requestOptions: o, reason: 'offline');
    calls.add('${o.method} ${o.path}');
    bodies.add(o.data);
    final json = o.path == '/me/recall' ? {'total': cards.length, 'due': 0, 'learnt': 0, 'cards': cards} : {'ok': true};
    return ResponseBody.fromString(jsonEncode(json), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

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

  test('server schedule: one-time import, offline grades queued and sent, server copy cached', () async {
    final qs = prepareQuestions(config, Random(1));
    final r = scoreExam(config, qs, {'q1': const DraftAnswer(label: 2), 'q2': const DraftAnswer(label: 2)}, {}, 0, nowMs: 1000);
    await AttemptStore.instance.putDetail('a1', {'attempt_id': 'a1', 'result': r.toJson()});
    final later = DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({'flashcards_v1': jsonEncode({'q1': [2, later]})});
    final srv = _Server([
      {'id': 1, 'kind': 'question', 'ref': 'q1', 'box': 2, 'due_at': DateTime.now().toUtc().add(const Duration(days: 3)).toIso8601String().replaceAll('Z', '')},
      {'id': 2, 'kind': 'question', 'ref': 'q2', 'box': 5, 'due_at': DateTime.now().toUtc().toIso8601String().replaceAll('Z', '')},
    ]);
    final api = Api(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = srv);

    var d = await Flashcards.instance.deck(api: api);
    expect(srv.calls, ['POST /me/recall/import', 'GET /me/recall']);
    expect((srv.bodies.first as Map)['cards'], {'q1': [2, later]});
    expect(d.learnt, 1, reason: 'q2 is learnt on the server');
    expect(d.due, 0);

    // offline: the grade is kept and sent on the next sync; the import never repeats
    srv.down = true;
    await Flashcards.instance.grade(Flashcard(qs.first, r.answers.first, 'Mock'), gotIt: false, api: api);
    d = await Flashcards.instance.deck(api: api);
    expect(d.due, 1, reason: 'Again works offline from the cache');
    srv.down = false;
    srv.calls.clear();
    srv.bodies.clear();
    srv.cards = [{'id': 1, 'kind': 'question', 'ref': qs.first.id, 'box': 0, 'due_at': DateTime.now().toUtc().toIso8601String().replaceAll('Z', '')}];
    await Flashcards.instance.deck(api: api);
    expect(srv.calls, ['POST /me/recall/grade', 'GET /me/recall']);
    expect(srv.bodies.first, {'question_id': qs.first.id, 'grade': 'again'});
  });
}
