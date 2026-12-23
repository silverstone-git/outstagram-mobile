import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/app/router.dart' show isSocialPath, isStudyOnlyPath;
import 'package:outstagram/core/auth/auth_controller.dart';
import 'package:outstagram/core/auth/session.dart';
import 'package:outstagram/core/auth/study_only.dart';
import 'package:outstagram/core/net/api_client.dart';
import 'package:outstagram/core/net/api_error.dart';
import 'package:outstagram/features/account/account_api.dart';
import 'package:outstagram/features/account/birth_date.dart';
import 'package:outstagram/features/exams/ask_other_ai.dart';
import 'package:outstagram/features/exams/engine/engine.dart';
import 'package:outstagram/features/exams/equation_cards.dart';
import 'package:outstagram/features/exams/exam_api.dart';
import 'package:outstagram/features/exams/exams_home_screen.dart';
import 'package:outstagram/features/exams/flashcards.dart';
import 'package:outstagram/features/exams/offline_packs.dart';
import 'package:outstagram/features/exams/tracks.dart';
import 'package:outstagram/features/onboarding/welcome_screen.dart';
import 'package:outstagram/features/tutor/tutor_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'i18n_test.dart' as h show Router, apiWith, languagesJson, result, settle;

class _Auth extends AuthController {
  _Auth({this.signedIn = true});
  final bool signedIn;
  bool signedOut = false;

  @override
  Future<Session?> build() async => signedIn
      ? Session(
          accessToken: 'a',
          refreshToken: 'r',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
          user: const AppUser(userId: 1, username: 'asha', fullname: 'Asha'),
        )
      : null;

  @override
  Future<void> signOut() async {
    signedOut = true;
    state = const AsyncData(null);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StudyOnly.active = false;
    StudyOnly.teen = false;
  });

  const base = {'user_id': 1, 'username': 'asha', 'email': 'a@x.test', 'email_verified': true};
  Me me(Map<String, dynamic> extra) => Me.fromJson({...base, ...extra});
  final minor = me({
    'social': {'enabled': false, 'reason': 'under_18'},
  });
  final unknown = me({
    'needs_birth_date': true,
    'social': {'enabled': false, 'reason': 'age_needed'},
  });

  Widget wrap(h.Router r, Me who, Widget child) => ProviderScope(
    overrides: [apiProvider.overrideWithValue(h.apiWith(r)), meProvider.overrideWith((ref) async => who)],
    child: MaterialApp(home: child),
  );

  test('GET /me: an older server without the fields keeps everything on', () {
    expect(me({}).social, isTrue);
    expect(me({}).needsBirthDate, isFalse);
    expect(minor.social, isFalse);
    expect(minor.socialOffReason, 'under_18');
  });

  test('social links are recognised; study screens are not', () {
    for (final p in [
      '/feed',
      '/create',
      '/search',
      '/u/x',
      '/u/x/followers',
      '/p/1',
      '/groups',
      '/group/a',
      '/g/a',
      '/focus/leaderboard',
    ]) {
      expect(isSocialPath(p), isTrue, reason: p);
    }
    for (final p in [
      '/exams',
      '/profile',
      '/profile/edit',
      '/activity',
      '/focus',
      '/podcast',
      '/streak',
      '/tutor',
      '/account',
      '/exam/run',
      '/notes/g',
    ]) {
      expect(isSocialPath(p), isFalse, reason: p);
    }
  });

  Future<void> pickYear(WidgetTester t, int year) async {
    await t.tap(find.byKey(const Key('birth-date-pick')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('$year'), 200, scrollable: find.byType(Scrollable).last);
    await t.tap(find.text('$year'));
    await t.pumpAndSettle();
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('birth-date-save')));
    await t.pumpAndSettle();
  }

  test('18 on the birthday, not the day before', () {
    final dob = DateTime(2008, 12, 24);
    expect(isAdult(dob, DateTime(2026, 12, 23)), isFalse);
    expect(isAdult(dob, DateTime(2026, 12, 24)), isTrue);
  });

  testWidgets('an account with an unknown age: an adult date is sent once', (t) async {
    final r = h.Router({'PUT /me/birth-date': (200, base)});
    await t.pumpWidget(wrap(r, unknown, const Scaffold(body: StudyOnlyCard())));
    await h.settle(t);
    await t.tap(find.byKey(const Key('study-only-add')));
    await t.pumpAndSettle();
    expect(find.textContaining('Section 9'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('birth-date-save'))).onPressed, isNull);
    final year = DateTime.now().year - 19;
    await pickYear(t, year);
    expect('${(r.bodies['PUT /me/birth-date']!.single as Map)['date_of_birth']}', startsWith('$year-'));
    expect(find.byKey(const Key('birth-date-sheet')), findsNothing);
  });

  testWidgets('an account under 18: warned first, deleted, the date never sent', (t) async {
    final r = h.Router({
      'POST /me/delete': (200, {'deleted': true}),
    });
    final auth = _Auth();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWithValue(h.apiWith(r)),
          meProvider.overrideWith((ref) async => unknown),
          authControllerProvider.overrideWith(() => auth),
        ],
        child: const MaterialApp(home: Scaffold(body: StudyOnlyCard())),
      ),
    );
    await h.settle(t);
    await t.tap(find.byKey(const Key('study-only-add')));
    await t.pumpAndSettle();
    await pickYear(t, DateTime.now().year - 15);
    expect(find.byKey(const Key('under-18-delete')), findsOneWidget);
    expect(r.bodies, isEmpty);
    await t.tap(find.byKey(const Key('under-18-go')));
    await t.pumpAndSettle();
    expect(r.bodies.keys, ['POST /me/delete']);
    expect((r.bodies['POST /me/delete']!.single as Map)['confirm_username'], 'asha');
    expect(auth.signedOut, isTrue);
    expect(StudyOnly.active, isTrue);
  });

  test('the mode survives a restart, ends at 18, and leaving forgets everything', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final study = c.read(studyOnlyProvider.notifier);
    final now = DateTime.now();
    await study.enter(DateTime(now.year - 14, 1, 1));
    await study.savePrefs({'exam_track': 'neet_ug'});
    study.prefs = {};
    await study.load();
    expect(c.read(studyOnlyProvider), isTrue);
    expect(study.prefs['exam_track'], 'neet_ug');
    await PendingAttempts.instance.add(null, h.result(), 2, now);
    expect(await PendingAttempts.instance.count, 1);
    final r = h.Router({});
    expect(await PendingAttempts.instance.flush(ExamApi(h.apiWith(r))), 0);
    expect(r.bodies, isEmpty);
    await study.leave();
    expect(await PendingAttempts.instance.count, 0);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    // the 18th birthday passed while the app was closed
    SharedPreferences.setMockInitialValues({'study_only_dob': '${now.year - 19}-01-01'});
    await study.load();
    expect(c.read(studyOnlyProvider), isFalse);
  });

  test('without an account nothing is sent, content still loads', () async {
    final c = ProviderContainer(overrides: [authControllerProvider.overrideWith(() => _Auth(signedIn: false))]);
    addTearDown(c.dispose);
    await c.read(authControllerProvider.future);
    await c.read(studyOnlyProvider.notifier).enter(DateTime(DateTime.now().year - 14, 1, 1));
    final r = h.Router({
      'GET /pyq/papers': (200, []),
      'POST /i18n/questions': (200, {'questions': {}}),
    });
    c.read(dioProvider).httpClientAdapter = r;
    final api = c.read(apiProvider);
    await api.get<dynamic>('/pyq/papers');
    await api.post<dynamic>('/i18n/questions', data: {'lang': 'hi', 'ids': []});
    for (final send in [
      () => api.post<dynamic>('/exam-attempts', data: {}),
      () => api.patch<dynamic>('/me/preferences', data: {}),
      () => api.put<dynamic>('/me/birth-date', data: {}),
    ]) {
      await expectLater(send(), throwsA(isA<ApiException>()));
    }
    expect(r.bodies.keys, ['GET /pyq/papers', 'POST /i18n/questions']);
    expect(c.read(socialProvider), isFalse);
  });

  test('where that mode can go', () {
    for (final p in ['/study', '/exam/run', '/exam/result', '/exams/offline', '/focus', '/notes/g/1', '/exam/attempt/pending:5', '/exams/flashcards']) {
      expect(isStudyOnlyPath(p), isTrue, reason: p);
    }
    for (final p in ['/feed', '/exams', '/tutor', '/profile', '/streak', '/exam/attempt/5', '/focus/leaderboard']) {
      expect(isStudyOnlyPath(p), isFalse, reason: p);
    }
  });

  testWidgets('the study screen: practice, papers and the timer; nothing that needs an account', (t) async {
    SharedPreferences.setMockInitialValues({
      'study_only_dob': '${DateTime.now().year - 14}-01-01',
      'study_only_prefs': '{"exam_track":"neet_ug"}',
    });
    final r = h.Router({
      'GET /api/exam_presets': (200, []),
      'GET /languages': (200, h.languagesJson),
    });
    final c = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        apiProvider.overrideWithValue(h.apiWith(r)),
        authControllerProvider.overrideWith(() => _Auth(signedIn: false)),
      ],
    );
    addTearDown(c.dispose);
    await c.read(authControllerProvider.future);
    await c.read(studyOnlyProvider.notifier).load();
    t.view.physicalSize = const Size(1080, 6000);
    addTearDown(t.view.reset);
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: const MaterialApp(home: ExamsHomeScreen())));
    await h.settle(t);
    expect(find.byKey(const Key('no-account')), findsOneWidget);
    expect(find.byKey(const Key('no-account-revise')), findsOneWidget);
    expect(find.text('Study streak: 0'), findsOneWidget);
    expect(find.text('Biology'), findsWidgets);
    expect(find.byKey(const Key('study-timer')), findsOneWidget);
    for (final gone in ['Community exams', 'Study groups', 'Tutor library']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    expect(find.textContaining('AI tutor'), findsNothing);
    expect(r.bodies.keys.where((k) => !k.startsWith('GET ') || k.contains('/me') || k.contains('attempts')), isEmpty);
    await t.tap(find.byKey(const Key('no-account-why')));
    await t.pump();
    await t.tap(find.byKey(const Key('no-account-sign-in')));
    await h.settle(t);
    expect(StudyOnly.active, isFalse);
  });

  Question asked({String explanation = 'Force is mass times acceleration.'}) => Question({
    'id': 'q1',
    'topic': 'Laws of motion',
    'question': r'A 2 kg body speeds up at $3\,\mathrm{m/s^2}$. Find the force & unit.',
    'options': [
      {'label': 1, 'value': '6 N'},
      {'label': 2, 'value': '1.5 N', 'feedback': 'You divided instead of multiplying.'},
    ],
    'answer_label': 1,
    'explanation': explanation,
  });
  const wrong = UserAnswer(
    questionId: 'q1',
    type: QuestionType.mcq,
    selectedOptionLabel: 2,
    isCorrect: false,
    timeSpent: 5,
  );

  test('the prompt for another AI app has the question, both answers and the explanation', () {
    final p = otherAiPrompt(asked(), wrong, lang: 'hi');
    for (final part in [
      'My answer: (B) 1.5 N',
      'Correct answer: (A) 6 N',
      'You divided instead',
      'Force is mass times',
      'Reply in Hindi.',
      'Laws of motion',
    ]) {
      expect(p, contains(part));
    }
    expect(otherAiPrompt(asked(), null), contains('I skipped it'));
    final u = otherAiUrl(OtherAi.chatgpt, asked(), wrong);
    expect(u.queryParameters['q'], otherAiPrompt(asked(), wrong));
    expect(otherAiUrl(OtherAi.claude, asked(), wrong).toString(), startsWith('https://claude.ai/new?q='));
    expect(otherAiUrl(OtherAi.gemini, asked(), wrong).hasQuery, isFalse);
    final long = otherAiUrl(OtherAi.grok, asked(explanation: 'समझाना ' * 2000), wrong);
    expect(long.toString().length, lessThanOrEqualTo(6000));
    expect(long.queryParameters['q'], contains('Correct answer: (A) 6 N'));
  });

  test('other AI apps are offered from 13', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final study = c.read(studyOnlyProvider.notifier);
    final year = DateTime.now().year;
    await study.enter(DateTime(year - 12, 1, 2));
    expect(StudyOnly.active && !StudyOnly.teen, isTrue);
    await study.enter(DateTime(year - 14, 1, 2));
    expect(StudyOnly.teen, isTrue);
    await study.leave();
    expect(StudyOnly.teen, isFalse);
  });

  testWidgets('UPSC is listed as coming soon and cannot be picked', (t) async {
    expect(trackById('upsc_cse').soon, isTrue);
    final r = h.Router({
      'GET /languages': (200, {'languages': []}),
      'GET /languages/suggest': (200, {'suggested': []}),
    });
    await t.pumpWidget(wrap(r, me({}), const WelcomeScreen()));
    await h.settle(t);
    await t.tap(find.byKey(const Key('welcome-skip')));
    await h.settle(t);
    await t.scrollUntilVisible(
      find.byKey(const Key('welcome-track-upsc_cse')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Coming soon'), findsOneWidget);
    await t.tap(find.byKey(const Key('welcome-track-upsc_cse')));
    await t.pump();
    expect(t.widget<FilledButton>(find.byKey(const Key('welcome-finish'))).onPressed, isNull);
  });

  group('on this phone only', () {
    final api = h.Router({});
    setUp(() => StudyOnly.active = true);
    tearDown(() => StudyOnly.active = false);
    ExamResult missed() {
      final config = normalizeExamConfig(ExamConfig.fromJson({
        'name': 'Mock',
        'questions': [
          {'id': 'q1', 'question': r'What is $x^2$?', 'type': 'MCQ', 'options': [{'label': 1, 'value': 'a'}, {'label': 2, 'value': 'b'}], 'answer_label': 1},
        ],
      }));
      return scoreExam(config, prepareQuestions(config, Random(1)), {'q1': const DraftAnswer(label: 2)}, {}, 0, nowMs: 1000);
    }

    test('a missed question becomes a card; grades stay here; missing it again brings it back', () async {
      final client = h.apiWith(api);
      await PendingAttempts.instance.add(null, missed(), 1, DateTime.now());
      var d = await Flashcards.instance.deck(api: client);
      expect((d.total, d.due), (1, 1));
      await Flashcards.instance.grade(d.cards.first, gotIt: true, api: client);
      d = await Flashcards.instance.deck(api: client);
      expect((d.total, d.due), (1, 0));
      await PendingAttempts.instance.add(null, missed(), 1, DateTime.now());
      expect((await Flashcards.instance.deck(api: client)).due, 1);
      expect(api.bodies.keys.where((k) => k.contains('/me')), isEmpty);
    });

    test('equations: save once, revise, remove, nothing sent', () async {
      final client = h.apiWith(api), tutor = TutorApi(client);
      final f = await tutor.addFavorite(latex: 'E = mc^2', display: true);
      expect((await tutor.addFavorite(latex: 'E = mc^2', display: true)).id, f.id);
      var d = await EquationCards.instance.deck(api: client);
      expect((d.total, d.due), (1, 1));
      await EquationCards.instance.grade(d.cards.first, 'good', api: client);
      expect((await EquationCards.instance.deck(api: client)).due, 0);
      await tutor.deleteFavorite(f.id);
      expect(await tutor.favorites(), isEmpty);
      expect(api.bodies, isEmpty);
    });

    test('streak: yesterday counts until today is over, a gap ends it, leaving clears everything', () async {
      final now = DateTime(2026, 3, 1, 20);
      for (final d in [25, 27, 28]) {
        await StudyOnly.markStudied(DateTime(2026, 2, d, 9));
      }
      expect(await StudyOnly.streak(now), (days: 2, today: false));
      await StudyOnly.markStudied(now);
      expect(await StudyOnly.streak(now), (days: 3, today: true));
      expect((await StudyOnly.streak(DateTime(2026, 3, 3))).days, 0);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      await EquationCards.instance.addLocal('a');
      await c.read(studyOnlyProvider.notifier).leave();
      final p = await SharedPreferences.getInstance();
      expect(p.getKeys().where((k) => k.startsWith('study_only')), isEmpty);
    });
  });
}
