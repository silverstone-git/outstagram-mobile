import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/ui/math_text.dart';
import '../i18n/languages.dart' show LangSurface, prefsProvider;
import '../i18n/question_texts.dart';
import '../streak/streak_api.dart';
import 'engine/engine.dart';
import 'exam_api.dart';
import 'exam_figure.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// What `/exam/lesson` opens (passed as the route's `extra`).
class LessonArgs {
  const LessonArgs(this.config, this.title);

  final ExamConfig config;
  final String title;
}

enum _Phase { answer, feedback, retryIntro, done }

enum _Save { saving, saved, failed }

// Encouraging lines (fine for school tracks, not childish for PG). Getters: tr() must run in the current language.
List<String> get _right => [
  tr('Nice one!'),
  tr('Spot on!'),
  tr('You got it!'),
  tr('Brilliant!'),
  tr('Exactly right!'),
  tr('Great thinking!'),
];
List<String> get _wrong => [
  tr('Not quite, but now you know.'),
  tr("Close! Here's the idea."),
  tr("Good try. Let's see why."),
  tr('Mistakes are how it sticks. Look:'),
];

/// A Duolingo-style lesson of the learning path (web: LessonRunner.tsx): one MCQ at a time, Check → instant
/// feedback with the explanation, then the missed ones come back once ("Let's fix those"). Only the FIRST try of
/// each question is scored and saved (as a normal attempt), so the path's stars stay honest.
class LessonScreen extends ConsumerStatefulWidget {
  const LessonScreen({super.key, required this.args});

  final LessonArgs args;

  @override
  ConsumerState<LessonScreen> createState() => _LessonScreenState();
}

class _LessonScreenState extends ConsumerState<LessonScreen> {
  late final ExamConfig _config = normalizeExamConfig(widget.args.config);
  late final List<Question> _questions = prepareQuestions(_config).where((q) => q.type == QuestionType.mcq).toList();
  late List<String> _queue = [for (final q in _questions) q.id];
  late final Map<String, Question> _byId = {for (final q in _questions) q.id: q};
  final _first = <String, DraftAnswer>{};
  final _timers = <String, double>{};
  final _startedAt = DateTime.now().millisecondsSinceEpoch;
  var _qStart = DateTime.now();
  var _pos = 0;
  var _phase = _Phase.answer;
  int? _chosen;
  var _retrying = false;
  var _streak = 0;
  var _best = 0;
  var _saved = _Save.saving;
  var _savedOnce = false;

  Question? get _q => _pos < _queue.length ? _byId[_queue[_pos]] : null;
  bool get _correct => _q != null && _chosen == _q!.answerLabel;

  void _check() {
    final q = _q;
    if (q == null || _chosen == null || _phase != _Phase.answer) return;
    final ok = _chosen == q.answerLabel;
    if (!_retrying && !_first.containsKey(q.id)) {
      _timers[q.id] = DateTime.now().difference(_qStart).inMilliseconds / 1000;
      _first[q.id] = DraftAnswer(label: _chosen);
    }
    ok ? HapticFeedback.mediumImpact() : HapticFeedback.heavyImpact();
    setState(() {
      _streak = ok ? _streak + 1 : 0;
      _best = math.max(_best, _streak);
      _phase = _Phase.feedback;
    });
  }

  void _saveOnce() {
    if (_savedOnce) return;
    _savedOnce = true;
    final result = scoreExam(_config, _questions, _first, _timers, _startedAt);
    ref
        .read(examApiProvider)
        .saveAttempt(null, result, maxScore(_config, _questions))
        .then((_) {
          if (mounted) setState(() => _saved = _Save.saved);
          ref.read(streakProvider.notifier).reload();
        })
        .catchError((Object _) {
          if (mounted) setState(() => _saved = _Save.failed);
        });
  }

  void _next() {
    if (_phase == _Phase.retryIntro) {
      setState(() => _phase = _Phase.answer);
      return;
    }
    final q = _q;
    if (_phase != _Phase.feedback || q == null) return;
    final queue = _retrying && !_correct ? [..._queue, q.id] : _queue; // in the retry round, misses come back again
    _qStart = DateTime.now();
    setState(() {
      _chosen = null;
      if (_pos + 1 < queue.length) {
        _queue = queue;
        _pos++;
        _phase = _Phase.answer;
        return;
      }
      if (!_retrying) {
        _saveOnce();
        final missed = [
          for (final x in _questions)
            if (_first[x.id]?.label != x.answerLabel) x.id,
        ];
        if (missed.isNotEmpty) {
          _retrying = true;
          _queue = missed;
          _pos = 0;
          _phase = _Phase.retryIntro;
          return;
        }
      }
      _phase = _Phase.done;
    });
  }

  Future<bool> _confirmQuit() async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('Leave this lesson?')),
          content: Text(
            _retrying
                ? tr('Your score is already saved.')
                : tr("You're doing great. If you leave now, this lesson won't count."),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Leave'))),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
              onPressed: () => Navigator.pop(c, false),
              child: Text(tr('Keep going')),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    if (_questions.isEmpty) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(tr('No questions for this lesson yet.'))),
      );
    }
    if (_phase == _Phase.done) {
      return _LessonDone(
        questions: _questions,
        first: _first,
        best: _best,
        title: widget.args.title,
        saved: _saved,
        onDone: () => Navigator.of(context).pop(),
      );
    }
    final cs = Theme.of(context).colorScheme;
    final progress = _retrying ? 1.0 : _first.length / _questions.length;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmQuit() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: tr('Quit lesson'),
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () async {
                        if (await _confirmQuit() && context.mounted) Navigator.of(context).pop();
                      },
                    ),
                    Expanded(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: math.max(.04, progress)),
                        duration: const Duration(milliseconds: 400),
                        builder: (_, v, _) => ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: v,
                            minHeight: 12,
                            backgroundColor: cs.surfaceContainerHighest,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Icon(
                      Icons.local_fire_department_rounded,
                      color: _streak >= 2 ? Brand.flameOrange : cs.onSurfaceVariant,
                    ),
                    Text(
                      '$_streak',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: _streak >= 2 ? Brand.flameOrange : cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: _phase == _Phase.retryIntro ? _retryIntro(cs) : _question(cs)),
            ],
          ),
        ),
        bottomNavigationBar: _phase == _Phase.retryIntro ? null : _bottom(cs),
      ),
    );
  }

  Widget _retryIntro(ColorScheme cs) => Padding(
    padding: const EdgeInsets.all(28),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.replay_rounded, size: 56, color: cs.primary),
        const SizedBox(height: 12),
        Text(tr("Let's fix those"), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text(
          tr('The ones you missed come back once more. This round is just practice, your score is already saved.'),
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: _next, child: Text(tr("Let's go"))),
        TextButton(onPressed: () => setState(() => _phase = _Phase.done), child: Text(tr('Skip'))),
      ],
    ),
  );

  Widget _question(ColorScheme cs) {
    final q = _q!;
    final lang = ref.watch(prefsProvider.notifier).langFor(LangSurface.exam);
    final texts = lang == 'en'
        ? null
        : ref
              .watch(
                questionTextsProvider(
                  questionTextsKey(
                    [for (final x in _questions) x.id],
                    lang,
                    fields: const ['question', 'options', 'explanation'],
                  ),
                ),
              )
              .value?[q.id];
    final stem = texts?.isTranslated('question') == true && texts?.question != null ? texts!.question! : q.question;
    final show = _phase == _Phase.feedback;
    return ListView(
      key: ValueKey('lesson-q-${q.id}-$_retrying'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (_retrying)
          Align(
            alignment: Alignment.centerLeft,
            child: Chip(
              avatar: Icon(Icons.replay_rounded, size: 16, color: cs.primary),
              label: Text(tr('Second chance')),
              visualDensity: VisualDensity.compact,
            ),
          ),
        Text(
          q.topic.toUpperCase(),
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        MathText(stem, style: const TextStyle(fontSize: 17, height: 1.45)),
        for (final img in q.stemImages) ...[const SizedBox(height: 12), ExamFigure(img)],
        const SizedBox(height: 18),
        for (final (i, o) in q.displayOptions.indexed) ...[
          _OptionTile(
            letter: String.fromCharCode(65 + i),
            text: texts?.optionText(o.label) ?? o.value,
            figureUrl: o.figureUrl,
            figureOnly: o.figureOnly,
            selected: _chosen == o.label,
            reveal: show,
            isAnswer: o.label == q.answerLabel,
            onTap: show
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    setState(() => _chosen = o.label);
                  },
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _bottom(ColorScheme cs) {
    final q = _q!;
    final show = _phase == _Phase.feedback;
    final good = Brand.logoTeal;
    final bad = cs.error;
    final lang = ref.watch(prefsProvider.notifier).langFor(LangSurface.exam);
    final texts = lang == 'en'
        ? null
        : ref
              .watch(
                questionTextsProvider(
                  questionTextsKey(
                    [for (final x in _questions) x.id],
                    lang,
                    fields: const ['question', 'options', 'explanation'],
                  ),
                ),
              )
              .value?[q.id];
    final explanation = texts?.isTranslated('explanation') == true && texts?.explanation != null
        ? texts!.explanation!
        : q.explanation;
    final seed = _pos + _first.length * 7;
    final line = _correct
        ? (_streak >= 3 ? tr('{n} in a row! You\'re on fire', {'n': _streak}) : _right[seed % _right.length])
        : _wrong[seed % _wrong.length];
    return Material(
      color: cs.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: show ? (_correct ? good : bad).withValues(alpha: .6) : cs.outlineVariant,
                width: 2,
              ),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (show) ...[
                Row(
                  children: [
                    Icon(_correct ? Icons.auto_awesome_rounded : Icons.replay_rounded, color: _correct ? good : bad),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        line,
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: _correct ? good : bad),
                      ),
                    ),
                  ],
                ),
                if (explanation.isNotEmpty)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .32),
                    child: _correct
                        ? Theme(
                            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: Text(
                                tr('Why it works'),
                                style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
                              ),
                              children: [
                                SingleChildScrollView(
                                  child: MathText(explanation, style: const TextStyle(fontSize: 14, height: 1.4)),
                                ),
                              ],
                            ),
                          )
                        : Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: SingleChildScrollView(
                              child: MathText(explanation, style: const TextStyle(fontSize: 14, height: 1.4)),
                            ),
                          ),
                  ),
                const SizedBox(height: 10),
              ],
              FilledButton(
                key: Key(show ? 'lesson-continue' : 'lesson-check'),
                style: show && !_correct
                    ? FilledButton.styleFrom(backgroundColor: bad, foregroundColor: cs.onError)
                    : null,
                onPressed: show ? _next : (_chosen == null ? null : _check),
                child: Text(
                  show ? tr('Continue') : tr('Check'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.letter,
    required this.text,
    required this.figureUrl,
    required this.figureOnly,
    required this.selected,
    required this.reveal,
    required this.isAnswer,
    required this.onTap,
  });

  final String letter;
  final String text;
  final String? figureUrl;
  final bool figureOnly;
  final bool selected;
  final bool reveal;
  final bool isAnswer;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final good = Brand.logoTeal;
    final border = reveal
        ? (isAnswer
              ? good
              : selected
              ? cs.error
              : cs.outlineVariant)
        : selected
        ? cs.primary
        : cs.outlineVariant;
    final fill = reveal
        ? (isAnswer
              ? good.withValues(alpha: .10)
              : selected
              ? cs.error.withValues(alpha: .10)
              : null)
        : selected
        ? cs.primary.withValues(alpha: .10)
        : null;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      child: Opacity(
        opacity: reveal && !isAnswer && !selected ? .55 : 1,
        child: Material(
          color: fill ?? cs.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: border, width: 2),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: selected && !reveal ? cs.primary : cs.outlineVariant),
                    ),
                    child: reveal && isAnswer
                        ? Icon(Icons.check_rounded, size: 18, color: good)
                        : reveal && selected
                        ? Icon(Icons.close_rounded, size: 18, color: cs.error)
                        : Text(
                            letter,
                            style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!figureOnly)
                            MathText(text, style: const TextStyle(fontSize: 15, height: 1.35), displayInline: true),
                          if (figureUrl != null) ...[const SizedBox(height: 8), ExamFigure(figureUrl!, height: 130)],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LessonDone extends StatelessWidget {
  const _LessonDone({
    required this.questions,
    required this.first,
    required this.best,
    required this.title,
    required this.saved,
    required this.onDone,
  });

  final List<Question> questions;
  final Map<String, DraftAnswer> first;
  final int best;
  final String title;
  final _Save saved;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final right = questions.where((q) => first[q.id]?.label == q.answerLabel).length;
    final pct = (100 * right / questions.length).round();
    final xp = right * 10 + (best >= 3 ? 5 : 0) + (right == questions.length ? 10 : 0);
    final headline = pct == 100
        ? tr('Perfect lesson!')
        : pct >= 80
        ? tr('Great job!')
        : pct >= 50
        ? tr('Nice work!')
        : tr('Lesson complete!');
    final sub = pct >= 50
        ? tr('Every lesson moves your stars up.')
        : tr("Tough chapter. Doing it again is how it sticks, you'll get there.");
    return Scaffold(
      key: const Key('lesson-done'),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: .4, end: 1),
                duration: const Duration(milliseconds: 600),
                curve: Curves.elasticOut,
                builder: (_, v, child) => Transform.scale(scale: v, child: child),
                child: CircleAvatar(
                  radius: 50,
                  backgroundColor: Brand.gold.withValues(alpha: .18),
                  child: Icon(
                    pct == 100 ? Icons.emoji_events_rounded : Icons.star_rounded,
                    size: 56,
                    color: Brand.gold,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(headline, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900)),
              Text(title, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 16)),
              const SizedBox(height: 8),
              Text(
                sub,
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  _Tile(label: tr('Right'), value: '$right/${questions.length}', color: Brand.logoTeal),
                  const SizedBox(width: 8),
                  _Tile(label: tr('XP'), value: '+$xp', color: Brand.gold),
                  const SizedBox(width: 8),
                  _Tile(label: tr('Best streak'), value: '$best', color: Brand.flameOrange),
                ],
              ),
              const SizedBox(height: 16),
              Text(switch (saved) {
                _Save.saving => tr('Saving…'),
                _Save.failed => tr("Couldn't save this lesson. Check your connection."),
                _Save.saved => tr('Saved to your path'),
              }, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              const SizedBox(height: 20),
              FilledButton(onPressed: onDone, child: Text(tr('Continue'))),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.label, required this.value, required this.color});

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.outlineVariant, width: 2),
        ),
        child: Column(
          children: [
            FittedBox(
              child: Text(
                label.toUpperCase(),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: color),
            ),
          ],
        ),
      ),
    );
  }
}
