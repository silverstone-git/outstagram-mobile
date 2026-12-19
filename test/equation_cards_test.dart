import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/features/exams/equation_cards.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fake server for GET /me/recall?kind=equation and POST /me/recall/grade; `down` = offline.
class _Server implements HttpClientAdapter {
  _Server(this.cards);
  List<Map<String, dynamic>> cards;
  var down = false;
  final calls = <String>[];
  final bodies = <Object?>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (down) throw DioException.connectionError(requestOptions: o, reason: 'offline');
    calls.add('${o.method} ${o.path} ${o.queryParameters['kind'] ?? ''}'.trim());
    bodies.add(o.data);
    final json = o.path == '/me/recall' ? {'total': cards.length, 'cards': cards} : {'ok': true};
    return ResponseBody.fromString(jsonEncode(json), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> card(int id, {int box = 0, Duration dueIn = Duration.zero, String? name, String source = 'mistake'}) => {
      'id': id,
      'kind': 'equation',
      'ref': 'eq:$id',
      'box': box,
      'due_at': DateTime.now().toUtc().add(dueIn).toIso8601String().replaceAll('Z', ''), // naive UTC, like the server
      'data': {'latex': 'F = ma', 'name': name, 'when': 'net force', 'source': source},
      'latex': 'F = ma',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('deck = due, unlearnt cards; counts for the header', () async {
    final srv = _Server([
      card(1, name: "Newton's second law"),
      card(2, dueIn: const Duration(days: 2)),
      card(3, box: 5),
    ]);
    final api = Api(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = srv);
    final d = await EquationCards.instance.deck(api: api);
    expect(srv.calls, contains('GET /me/recall equation'));
    expect([for (final c in d.cards) c.id], [1]);
    expect((d.total, d.due, d.learnt), (3, 1, 1));
    expect(d.cards.single.name, "Newton's second law");
    expect(d.cards.single.when, 'net force');
  });

  test('grading offline updates the cache at once and is sent on the next sync', () async {
    final srv = _Server([card(7, name: 'x')]);
    final api = Api(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = srv);
    var d = await EquationCards.instance.deck(api: api);
    srv.down = true;
    await EquationCards.instance.grade(d.cards.single, 'good', api: api);
    d = await EquationCards.instance.deck(api: api); // offline: cached copy
    expect(d.due, 0, reason: 'good pushes it a day out');
    expect(d.total, 1);
    srv.down = false;
    await EquationCards.instance.sync(api);
    expect(srv.calls, contains('POST /me/recall/grade'));
    expect(srv.bodies.whereType<Map>().where((b) => b['card_id'] == 7 && b['grade'] == 'good'), hasLength(1));
  });

  test('graded() follows the server rules', () {
    final c = EquationCard.fromJson(card(1, box: 2))!;
    final now = DateTime(2026, 1, 1);
    expect(c.graded('good', now).box, 3);
    expect(c.graded('good', now).dueAt, now.add(const Duration(days: 7)));
    expect(c.graded('hard', now).box, 2);
    expect(c.graded('hard', now).dueAt, now.add(const Duration(days: 3)));
    expect(c.graded('again', now).box, 0);
    expect(c.graded('again', now).dueAt, now);
    expect(EquationCard.fromJson({'id': 1, 'due_at': '2026-01-01T00:00:00'}), isNull, reason: 'no LaTeX, no card');
  });

  testWidgets('Equations tab: ask by name, show the formula, grade', (t) async {
    final srv = _Server([card(1, name: 'Ohm law')]);
    final api = Api(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = srv);
    await t.pumpWidget(ProviderScope(
      overrides: [apiProvider.overrideWithValue(api)],
      child: const MaterialApp(home: Scaffold(body: EquationReview())),
    ));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pumpAndSettle();
    expect(find.text('Formula for Ohm law?'), findsOneWidget);
    expect(find.byKey(const Key('eq-good')), findsNothing);
    await t.tap(find.byKey(const Key('eq-show')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('eq-good')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pumpAndSettle();
    expect(find.textContaining('formulas revised'), findsOneWidget);
    expect(srv.bodies.whereType<Map>().any((b) => b['card_id'] == 1 && b['grade'] == 'good'), isTrue);
  });
}
