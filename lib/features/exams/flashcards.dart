import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/study_only.dart';
import '../../core/net/api_client.dart';
import '../../core/ui/bouncer.dart';
import '../../core/ui/equation_menu.dart';
import '../../core/ui/math_text.dart';
import '../i18n/languages.dart';
import '../i18n/question_texts.dart';
import 'attempt_store.dart';
import 'equation_cards.dart';
import 'engine/engine.dart';
import 'exam_figure.dart';
import 'exams_home_screen.dart' show fmtScore;
import 'offline_packs.dart' show PendingAttempts;
import 'package:outstagram/core/l10n/tr.dart';

/// Flashcards from the questions you got wrong in your saved attempts ([AttemptStore], so they work offline).
/// Spaced repetition (Leitner): "Got it" moves a card up a box and pushes it 1/3/7/14/30 days out; "Again" sends it
/// back to box 0. After the last box the card counts as learnt and stops coming back.
///
/// Daily Review 2.0 Phase 2 (docs/review-mix.md): the schedule lives on the server (`RecallCard`, GET /me/recall),
/// shared with the web and the mixed daily review. The phone's old local progress ([_key], {question id: [box, due
/// epoch ms]}) is uploaded once (POST /me/recall/import). The last server copy is cached under [_cacheKey] for offline
/// use, and grades made offline wait in [_pendingKey] until the next sync. Card content still comes from the saved
/// attempts on the phone.
///
/// Without an account ([StudyOnly]) both the results and the schedule are this phone's: nothing is sent.
class Flashcards {
  Flashcards._();
  static final instance = Flashcards._();
  static const _key = 'flashcards_v1';
  static const _cacheKey = 'recall_cache_v1';
  static const _pendingKey = 'recall_pending_v1';
  static const _importedKey = 'recall_imported_v1';
  static const gaps = [1, 3, 7, 14, 30]; // days after a "Got it" from box i
  static const perSession = 20;

  Future<Map<String, List<int>>> _read(String key) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(key);
      if (raw == null) return {};
      return {
        for (final e in (jsonDecode(raw) as Map).entries)
          '${e.key}': [for (final v in e.value as List) (v as num).toInt()],
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(String key, Map<String, List<int>> p) async =>
      (await SharedPreferences.getInstance()).setString(key, jsonEncode(p));

  /// The schedule to use: the server's cached copy once there has been a sync, else the old local progress.
  Future<Map<String, List<int>>> _progress() async {
    if (StudyOnly.active) return _read(StudyOnly.cardsKey);
    final prefs = await SharedPreferences.getInstance();
    return prefs.containsKey(_cacheKey) ? _read(_cacheKey) : _read(_key);
  }

  Future<void> _save(Map<String, List<int>> p) async {
    if (StudyOnly.active) return _write(StudyOnly.cardsKey, p);
    final prefs = await SharedPreferences.getInstance();
    await _write(prefs.containsKey(_cacheKey) ? _cacheKey : _key, p);
  }

  /// Grades not yet sent: [[question id, grade], ...] (grade = again | good).
  Future<List<List<String>>> _pending() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_pendingKey);
      if (raw == null) return [];
      return [for (final e in jsonDecode(raw) as List) [for (final v in e as List) '$v']];
    } catch (_) {
      return [];
    }
  }

  Future<void> _savePending(List<List<String>> p) async =>
      (await SharedPreferences.getInstance()).setString(_pendingKey, jsonEncode(p));

  /// Server card -> [box, due epoch ms] (server times are naive UTC).
  static List<int>? _fromServer(Map c) {
    final due = DateTime.tryParse('${c['due_at']}Z'.replaceAll('ZZ', 'Z'));
    final box = (c['box'] as num?)?.toInt();
    if (due == null || box == null) return null;
    return [box, due.millisecondsSinceEpoch];
  }

  /// One-time import, send waiting grades, then refresh the cache from GET /me/recall. Throws when offline.
  @visibleForTesting
  Future<void> sync(Api api) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_importedKey) != true) {
      final local = await _read(_key);
      if (local.isNotEmpty) await api.post<dynamic>('/me/recall/import', data: {'cards': local});
      await prefs.setBool(_importedKey, true);
    }
    final pending = await _pending();
    while (pending.isNotEmpty) {
      final p = pending.first;
      await api.post<dynamic>('/me/recall/grade', data: {'question_id': p[0], 'grade': p[1]});
      pending.removeAt(0);
      await _savePending(pending);
    }
    final d = await api.get<Map<String, dynamic>>('/me/recall', query: {'kind': 'question', 'limit': 2000});
    final cards = <String, List<int>>{};
    for (final c in d['cards'] as List? ?? const []) {
      if (c is! Map) continue;
      final s = _fromServer(c);
      if (s != null) cards['${c['ref']}'] = s;
    }
    await _write(_cacheKey, cards);
  }

  Future<List<ExamResult>> _savedResults() async {
    final out = <ExamResult>[];
    for (final d in await AttemptStore.instance.allDetails()) {
      final r = d['result'];
      if (r is! Map) continue;
      try {
        out.add(ExamResult.fromJson(Map<String, dynamic>.from(r)));
      } catch (_) {}
    }
    return out;
  }

  /// Without an account: a question missed again comes back as a card straight away (the server does this otherwise).
  Future<void> missedAgain(ExamResult r) async {
    final p = await _read(StudyOnly.cardsKey);
    final before = p.length;
    for (final a in r.answers) {
      if (!a.isCorrect) p.remove(a.questionId);
    }
    if (p.length != before) await _write(StudyOnly.cardsKey, p);
  }

  /// Wrong (answered, not correct) questions from the saved attempts, newest first, one card per question.
  Future<List<Flashcard>> _all() async {
    final seen = <String>{};
    final out = <Flashcard>[];
    for (final result in StudyOnly.active ? await PendingAttempts.instance.results() : await _savedResults()) {
      final byId = {for (final q in result.originalQuestions) q.id: q};
      for (final a in result.answers) {
        if (!a.isAttempted || a.isCorrect) continue;
        final q = byId[a.questionId];
        if (q == null || q.id.isEmpty || q.question.trim().isEmpty || !seen.add(q.id)) continue;
        out.add(Flashcard(q, a, result.examName));
      }
    }
    return out;
  }

  /// Cards due now (never seen, or past their date), oldest mistakes last; plus counts for the header.
  /// [lang]: the explanation language; translations come from [QuestionTextStore] (fetched when online).
  Future<FlashDeck> deck({String lang = 'en', Api? api}) async {
    if (api != null && !StudyOnly.active) {
      try {
        await sync(api).timeout(const Duration(seconds: 8));
      } catch (_) {
        // offline or the server failed: use the cached schedule
      }
    }
    var all = await _all();
    if (lang != 'en' && all.isNotEmpty) {
      final ids = [for (final c in all) c.question.id];
      var texts = await QuestionTextStore.instance.get(lang, ids);
      final missing = [for (final id in ids) if (!texts.containsKey(id)) id];
      if (api != null && missing.isNotEmpty) {
        try {
          // offline requests can hang: don't hold the deck up for them
          await QuestionTextStore.instance.prefetch(api, missing, lang).timeout(const Duration(seconds: 6));
          texts = await QuestionTextStore.instance.get(lang, ids);
        } catch (_) {
          // offline: use what's saved
        }
      }
      all = [for (final c in all) Flashcard(c.question, c.answer, c.examName, text: texts[c.question.id])];
    }
    final p = await _progress();
    final now = DateTime.now().millisecondsSinceEpoch;
    final due = <Flashcard>[];
    var learnt = 0;
    for (final c in all) {
      final s = p[c.question.id];
      if (s != null && s[0] >= gaps.length) {
        learnt++;
      } else if (s == null || s[1] <= now) {
        due.add(c);
      }
    }
    return FlashDeck(due.take(perSession).toList(), total: all.length, due: due.length, learnt: learnt);
  }

  /// Updates the local schedule at once (works offline), then tells the server; a failed send is retried by [sync].
  Future<void> grade(Flashcard c, {required bool gotIt, Api? api}) async {
    final g = gotIt ? 'good' : 'again';
    var sent = false;
    if (api != null && !StudyOnly.active) {
      try {
        await api
            .post<dynamic>('/me/recall/grade', data: {'question_id': c.question.id, 'grade': g})
            .timeout(const Duration(seconds: 8));
        sent = true;
      } catch (_) {}
    }
    if (StudyOnly.active) {
      await StudyOnly.markStudied();
    } else if (!sent) {
      await _savePending([...await _pending(), [c.question.id, g]]);
    }
    final p = await _progress();
    final box = p[c.question.id]?[0] ?? 0;
    final now = DateTime.now();
    if (gotIt) {
      final next = box + 1;
      final due = next >= gaps.length ? now : now.add(Duration(days: gaps[min(box, gaps.length - 1)]));
      p[c.question.id] = [next, due.millisecondsSinceEpoch];
    } else {
      p[c.question.id] = [0, now.millisecondsSinceEpoch];
    }
    await _save(p);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    for (final k in [_key, _cacheKey, _pendingKey, _importedKey]) {
      await prefs.remove(k);
    }
  }
}

class Flashcard {
  const Flashcard(this.question, this.answer, this.examName, {this.text});
  final Question question;
  final QuestionText? text;

  String get explanation =>
      text != null && text!.isTranslated('explanation') ? text!.explanation ?? question.explanation : question.explanation;
  final UserAnswer answer;
  final String examName;
}

class FlashDeck {
  const FlashDeck(this.cards, {required this.total, required this.due, required this.learnt});
  final List<Flashcard> cards;
  final int total, due, learnt;
}

final flashDeckProvider = FutureProvider.autoDispose<FlashDeck>((ref) => Flashcards.instance.deck(
      lang: ref.read(prefsProvider.notifier).langFor(LangSurface.explain),
      api: ref.read(apiProvider),
    ));

/// `/exams/flashcards`: review your mistakes one card at a time. Two tabs: Questions (missed questions) and
/// Equations (the formulas they needed and equations you saved; `?tab=equations` opens it).
class FlashcardsScreen extends ConsumerStatefulWidget {
  const FlashcardsScreen({super.key, this.initialTab = 0});
  final int initialTab;

  @override
  ConsumerState<FlashcardsScreen> createState() => _FlashcardsScreenState();
}

class _FlashcardsScreenState extends ConsumerState<FlashcardsScreen> {
  List<Flashcard>? _queue;
  var _shown = false;
  var _done = 0;

  Future<void> _grade(bool gotIt) async {
    final q = _queue!;
    final c = q.first;
    HapticFeedback.selectionClick();
    await Flashcards.instance.grade(c, gotIt: gotIt, api: ref.read(apiProvider));
    setState(() {
      q.removeAt(0);
      if (!gotIt) q.add(c); // see it again later in this session
      if (gotIt) _done++;
      _shown = false;
    });
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    initialIndex: widget.initialTab.clamp(0, 1),
    child: Scaffold(
      appBar: AppBar(
        title: Text(tr('Mistake flashcards')),
        bottom: TabBar(tabs: [Tab(text: tr('Questions')), Tab(text: tr('Equations'))]),
      ),
      body: TabBarView(children: [_questions(context), const EquationReview()]),
    ),
  );

  Widget _questions(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final deck = ref.watch(flashDeckProvider);
    return deck.when(
        loading: () => const Bouncer(),
        error: (e, _) => Center(child: Text('$e')),
        data: (d) {
          _queue ??= [...d.cards];
          final q = _queue!;
          if (d.total == 0) {
            return _Empty(
              icon: Icons.style_outlined,
              text: tr('No mistakes to practise yet. Questions you get wrong in exams turn into flashcards here.'),
            );
          }
          if (q.isEmpty) {
            return _Empty(
              icon: Icons.celebration_outlined,
              text: _done > 0
                  ? tr('Well done! {p0} cards reviewed. Come back later for the next round.', {'p0': _done})
                  : tr('Nothing due right now. Come back later for the next round.'),
              footer: tr('{p0} cards · {p1} learnt', {'p0': d.total, 'p1': d.learnt}),
            );
          }
          final c = q.first;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LinearProgressIndicator(value: _done / (_done + q.length)),
              Expanded(
                child: ListView(
                  key: ValueKey(c.question.id),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: [
                    Text(
                      '${c.examName} · ${c.question.topic}',
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 8),
                    MathText(c.question.question, style: const TextStyle(fontSize: 16, height: 1.4), onPickEquation: _pick(c, 'question')),
                    for (final img in c.question.stemImages)
                      Padding(padding: const EdgeInsets.only(top: 10), child: ExamFigure(img, height: 200)),
                    const SizedBox(height: 12),
                    if (c.question.type != QuestionType.nat)
                      for (final o in c.question.options) _OptionRow(question: c.question, option: o, answer: c.answer, shown: _shown),
                    if (_shown) ..._back(context, c),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: !_shown
                      ? FilledButton(
                          key: const Key('flash-show'),
                          onPressed: () => setState(() => _shown = true),
                          child: Text(tr('Show answer')),
                        )
                      : Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                key: const Key('flash-again'),
                                onPressed: () => _grade(false),
                                icon: const Icon(Icons.replay_rounded),
                                label: Text(tr('Again')),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: FilledButton.icon(
                                key: const Key('flash-got-it'),
                                onPressed: () => _grade(true),
                                icon: const Icon(Icons.check_rounded),
                                label: Text(tr('Got it')),
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ],
          );
        },
      );
  }

  EquationPick _pick(Flashcard c, String source) =>
      (latex, display) => showEquationMenu(context, ref, latex, display, EquationSource(source: source, questionId: c.question.id));

  List<Widget> _back(BuildContext context, Flashcard c) {
    final cs = Theme.of(context).colorScheme;
    final q = c.question;
    return [
      if (q.type == QuestionType.nat)
        Text.rich(
          TextSpan(
            style: const TextStyle(fontSize: 14),
            children: [
              TextSpan(text: tr('Answer: '), style: TextStyle(color: cs.onSurfaceVariant)),
              TextSpan(
                text: q.answerRange != null ? '${fmtScore(q.answerRange!.min)} – ${fmtScore(q.answerRange!.max)}' : q.answerValue ?? '—',
                style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700),
              ),
              TextSpan(text: tr('   Yours: '), style: TextStyle(color: cs.onSurfaceVariant)),
              TextSpan(text: (c.answer.enteredAnswer ?? '').isEmpty ? '—' : c.answer.enteredAnswer),
            ],
          ),
        ),
      if (c.explanation.trim().isNotEmpty)
        Container(
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(10)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Explanation'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: cs.onSurfaceVariant)),
              const SizedBox(height: 4),
              MathText(c.explanation, style: const TextStyle(fontSize: 14, height: 1.4), onPickEquation: _pick(c, 'explanation')),
            ],
          ),
        ),
    ];
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({required this.question, required this.option, required this.answer, required this.shown});
  final Question question;
  final Option option;
  final UserAnswer answer;
  final bool shown;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = question, o = option;
    final msq = q.type == QuestionType.msq;
    final right = shown && (msq ? (q.answerLabels ?? const []).contains(o.label) : q.answerLabel == o.label);
    final mine = shown && (msq ? (answer.selectedOptionLabels ?? const []).contains(o.label) : answer.selectedOptionLabel == o.label);
    final color = right ? cs.primary : mine ? cs.error : cs.outlineVariant;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: right ? cs.primary.withValues(alpha: 0.1) : mine ? cs.error.withValues(alpha: 0.1) : null,
        border: Border.all(color: color.withValues(alpha: 0.7)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 22,
            child: right
                ? Icon(Icons.check_rounded, size: 18, color: cs.primary)
                : mine
                ? Icon(Icons.close_rounded, size: 18, color: cs.error)
                : null,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!o.figureOnly) MathText(o.value, style: const TextStyle(fontSize: 14), displayInline: true),
                if (o.figureUrl != null) ExamFigure(o.figureUrl!, height: 110),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.text, this.footer});
  final IconData icon;
  final String text;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: cs.primary),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
            if (footer != null) ...[
              const SizedBox(height: 8),
              Text(footer!, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }
}
