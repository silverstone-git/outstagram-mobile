import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/app/theme.dart';
import 'package:outstagram/core/l10n/tr.dart';
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/features/account/account_api.dart';
import 'package:outstagram/features/exams/engine/engine.dart';
import 'package:outstagram/features/exams/exam_result_screen.dart';
import 'package:outstagram/features/exams/exam_session.dart';
import 'package:outstagram/features/i18n/languages.dart';
import 'package:outstagram/features/i18n/question_texts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records requests and answers from a route table ("METHOD /path" -> (status, json)).
class Router implements HttpClientAdapter {
  Router(this.routes);

  final Map<String, (int, Object?)> routes;
  final bodies = <String, List<Object?>>{};

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final key = '${o.method} ${o.path}';
    (bodies[key] ??= []).add(o.data);
    var (status, json) = routes[key] ?? (404, {'detail': 'Not Found'});
    if (key == 'POST /i18n/questions' && (o.data as Map)['lang'] == 'en') json = {'lang': 'en', 'questions': {}};
    return ResponseBody.fromString(
      jsonEncode(json),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Api apiWith(Router r) => Api(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = r);

const languagesJson = {
  'default': 'en',
  'languages': [
    {'code': 'en', 'name': 'English', 'native': 'English', 'disclaimer': {}},
    {
      'code': 'hi-Latn',
      'name': 'Hinglish',
      'native': 'Hinglish (Hindi in English letters)',
      'disclaimer': {
        'badge': 'AI-translated',
        'title': 'AI ne translate kiya hai',
        'body': 'Yeh text official English paper se AI ne translate kiya hai.',
        'show_original': 'Original dekho',
        'report': 'Galat translation report karo',
      },
    },
  ],
};

Router serverWith({Map<String, dynamic> prefs = const {'lang': 'hi-Latn'}}) => Router({
  'GET /languages': (200, languagesJson),
  'PATCH /me/preferences': (
    200,
    {
      'prefs': {...prefs, 'explain_lang': 'en'},
    },
  ),
  'POST /translations/report': (200, {'reported': true, 'reports': 1, 'hidden': false}),
  'POST /i18n/questions': (
    200,
    {
      'lang': 'hi-Latn',
      'questions': {
        'q1': {
          'lang': 'hi-Latn',
          'fields': {
            'explanation': r'Gravity $m$ par lagti hai.',
            'hints': ['Weight socho.'],
          },
          'translated': ['explanation', 'hints'],
          'ai_translated': false,
        },
        'p1': {
          'lang': 'hi-Latn',
          'fields': {'explanation': 'Field zero hai.'},
          'translated': ['explanation'],
          'ai_translated': true,
        },
      },
    },
  ),
});

ExamResult result() => ExamResult.fromJson({
  'id': 'r',
  'examName': 'Mechanics',
  'date': 1796032000000,
  'score': 1,
  'totalQuestions': 2,
  'correctAnswers': 1,
  'incorrectAnswers': 1,
  'accuracy': 50,
  'totalTimeTaken': 60,
  'answers': [
    {'questionId': 'q1', 'selectedOptionLabel': 1, 'isCorrect': true, 'isAttempted': true, 'timeSpent': 30},
    {'questionId': 'p1', 'selectedOptionLabel': 2, 'isCorrect': false, 'isAttempted': true, 'timeSpent': 30},
  ],
  'originalQuestions': [
    {
      'id': 'q1',
      'type': 'MCQ',
      'question': 'Which force acts on the block?',
      'options': [
        {'label': 1, 'value': 'Gravity'},
        {'label': 2, 'value': 'None'},
      ],
      'answer_label': 1,
      'explanation': r'Gravity acts on $m$.',
      'hints': ['Think of weight.'],
    },
    {
      'id': 'p1',
      'type': 'MCQ',
      'question': 'Field inside a conducting shell?',
      'options': [
        {'label': 1, 'value': 'Zero'},
        {'label': 2, 'value': 'Infinite'},
      ],
      'answer_label': 1,
      'explanation': 'The field is zero.',
    },
  ],
});

Widget app(Router r, {Map<String, dynamic> prefs = const {'lang': 'hi-Latn'}}) => ProviderScope(
  overrides: [
    apiProvider.overrideWithValue(apiWith(r)),
    meProvider.overrideWith(
      (ref) async => Me(userId: 1, username: 'asha', email: 'a@x.test', emailVerified: true, prefs: prefs),
    ),
  ],
  child: MaterialApp(home: ResultView(result: result(), maxScore: 2)),
);

Finder text(String s) => find.textContaining(s, findRichText: true);

/// Dio answers on real async: let it run, then settle the frames (twice: prefs → lookup → render).
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 3; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('QuestionText parses fields, translated set and the badge flag', () {
    final t = QuestionText.fromJson({
      'lang': 'hi-Latn',
      'fields': {
        'question': 'Q?',
        'options': ['a', r'$2$'],
        'explanation': 'E',
        'hints': ['h'],
      },
      'translated': ['explanation'],
      'ai_translated': true,
    });
    expect(t.isTranslated('explanation'), isTrue);
    expect(t.isTranslated('hints'), isFalse);
    expect(t.options, ['a', r'$2$']);
    expect(t.aiTranslated, isTrue);
    expect(questionTextsKey(['a', '', 'b'], 'hi-Latn').ids, 'a,b');
  });

  test('prefs: langFor falls back to the main language; save PATCHes and keeps the server answer', () async {
    final r = serverWith();
    final c = ProviderContainer(
      overrides: [
        apiProvider.overrideWithValue(apiWith(r)),
        meProvider.overrideWith(
          (ref) async => Me(
            userId: 1,
            username: 'a',
            email: 'a@x',
            emailVerified: true,
            prefs: {'lang': 'hi-Latn', 'tutor_lang': 'en'},
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    await c.read(meProvider.future);
    final p = c.read(prefsProvider.notifier);
    c.read(prefsProvider);
    expect(p.langFor(LangSurface.explain), 'hi-Latn');
    expect(p.langFor(LangSurface.tutor), 'en');
    await p.save({'explain_lang': 'en'});
    expect(r.bodies['PATCH /me/preferences']!.single, {'explain_lang': 'en'});
    expect(c.read(prefsProvider)['explain_lang'], 'en');
  });

  test("the server's theme is applied on sign-in", () async {
    final c = ProviderContainer(
      overrides: [
        apiProvider.overrideWithValue(apiWith(serverWith())),
        meProvider.overrideWith(
          (ref) async => Me(userId: 1, username: 'a', email: 'a@x', emailVerified: true, prefs: {'theme': 'light'}),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(themeModeProvider, (_, _) {});
    await c.read(meProvider.future);
    c.read(prefsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(c.read(themeModeProvider), ThemeMode.light);
  });

  testWidgets('review shows Hinglish explanations by default; Show original and report work', (t) async {
    final r = serverWith();
    await t.pumpWidget(app(r));
    await settle(t);
    expect(r.bodies['POST /i18n/questions']!.first, {
      'ids': ['q1', 'p1'],
      'lang': 'hi-Latn',
      'fields': ['explanation', 'hints'],
    });
    await t.tap(text('Which force acts'));
    await t.pumpAndSettle();
    expect(text('par lagti hai'), findsOneWidget);
    expect(text('Gravity acts on'), findsNothing);
    expect(find.text('Hints (1)'), findsOneWidget);
    expect(find.byKey(const Key('ai-translated-badge')), findsNothing, reason: 'our own question: no badge');

    await t.ensureVisible(find.byKey(const Key('report-explanation')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('report-explanation')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('report-note')), 'wrong word');
    await t.tap(find.text('Send'));
    await settle(t);
    expect(r.bodies['POST /translations/report']!.single, {
      'entity_id': 'q1',
      'lang': 'hi-Latn',
      'field': 'explanation',
      'note': 'wrong word',
    });

    await t.ensureVisible(find.byKey(const Key('show-original')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('show-original')));
    await t.pumpAndSettle();
    expect(text('Gravity acts on'), findsOneWidget);
  });

  testWidgets('official-paper translation: AI-translated badge with the disclaimer in Hinglish', (t) async {
    await t.pumpWidget(app(serverWith()));
    await settle(t);
    await t.tap(text('Field inside'));
    await t.pumpAndSettle();
    expect(text('Field zero hai'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('ai-translated-badge')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('ai-translated-badge')));
    await t.pumpAndSettle();
    expect(find.text('AI ne translate kiya hai'), findsOneWidget);
    await t.tap(find.text('Original dekho'));
    await t.pumpAndSettle();
    expect(text('The field is zero'), findsOneWidget);
  });

  testWidgets('switching to English on the page offers "Make this my default"', (t) async {
    final r = serverWith();
    await t.pumpWidget(app(r));
    await settle(t);
    await t.tap(find.byKey(const Key('language-button')));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'English'));
    await settle(t);
    await t.tap(text('Which force acts'));
    await t.pumpAndSettle();
    expect(text('Gravity acts on'), findsOneWidget);
    expect(find.text('Make this my default'), findsOneWidget);
    await t.tap(find.text('Make this my default'));
    await settle(t);
    expect(r.bodies['PATCH /me/preferences']!.single, {'explain_lang': 'en'});
  });

  testWidgets('English users make no translation call', (t) async {
    final r = serverWith(prefs: {'lang': 'en'});
    await t.pumpWidget(app(r, prefs: {'lang': 'en'}));
    await settle(t);
    expect(r.bodies['POST /i18n/questions'], isNull);
  });

  test('exam runner: translated options are matched to shuffled options by label', () {
    final t = QuestionText.fromJson({
      'lang': 'hi-Latn',
      'translated': ['question', 'options'],
      'option_labels': [3, 1, 2],
      'fields': {
        'question': 'Kaunsa?',
        'options': ['teen', 'ek', 'do'],
      },
    });
    expect(t.optionText(1), 'ek');
    expect(t.optionText(3), 'teen');
    expect(t.optionText(9), isNull);
    final untranslated = QuestionText.fromJson({
      'lang': 'en',
      'translated': <String>[],
      'option_labels': [1, 2],
      'fields': {
        'options': ['a', 'b'],
      },
    });
    expect(untranslated.optionText(1), isNull);
  });

  test('exam session keeps the exam language and per-question overrides across a restart', () {
    final s = ExamSession(
      config: ExamConfig.fromJson({'name': 'x', 'questions': <Object>[]}),
      examId: null,
      questions: const [],
      answers: const {},
      timers: const {},
      index: 0,
      startedAtMs: 0,
      leftApp: 0,
      lang: 'hi-Latn',
      questionLangs: const {'q1': 'en'},
    );
    final back = ExamSession.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
    expect(back.lang, 'hi-Latn');
    expect(back.questionLangs, {'q1': 'en'});
    final plain = ExamSession.fromJson(
      jsonDecode(jsonEncode(s.copyWith(lang: 'en', questionLangs: const {}).toJson())) as Map<String, dynamic>,
    );
    expect(plain.questionLangs, isEmpty);
  });

  test('tr: English is the key, placeholders are filled, unknown ones stay', () {
    expect(tr('Save'), 'Save');
    expect(tr('You answered {p0} of {p1}.', {'p0': 3, 'p1': 10}), 'You answered 3 of 10.');
    expect(tr('{n} left', {}), '{n} left');
    expect(materialLocale('hi-Latn'), const Locale('en'));
    expect(materialLocale('zh-Hans').scriptCode, 'Hans');
  });
}
