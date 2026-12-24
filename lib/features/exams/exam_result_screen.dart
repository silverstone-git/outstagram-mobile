import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/study_only.dart';
import '../../core/ui/bouncer.dart';
import 'ask_other_ai.dart';
import '../../core/net/api_error.dart';
import '../../core/ui/equation_menu.dart';
import '../../core/ui/math_text.dart';
import 'engine/engine.dart';
import '../i18n/language_widgets.dart';
import '../i18n/languages.dart';
import '../i18n/question_texts.dart';
import '../tutor/tutor_chat_screen.dart';
import 'exam_api.dart';
import 'exam_launcher.dart';
import 'exam_session.dart';
import 'offline_packs.dart';
import 'exam_figure.dart';
import 'exams_home_screen.dart';
import 'result_card.dart';
import 'written_answer.dart';
import '../streak/streak_api.dart';
import '../streak/streak_celebration.dart';
import '../schedule/schedule_api.dart';
import '../schedule/schedule_screen.dart' show showPurpleCelebration;
import 'package:outstagram/core/l10n/tr.dart';

/// A past attempt, loaded from the server (`/exam/attempt/:id`).
class AttemptScreen extends ConsumerWidget {
  const AttemptScreen({super.key, required this.attemptId, this.focusQuestionId, this.focusLatex});

  final String attemptId;

  /// Opened from "Saved equations": open this question and pulse the equation.
  final String? focusQuestionId;
  final String? focusLatex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(attemptProvider(attemptId));
    return a.when(
      loading: () => Scaffold(
        appBar: AppBar(),
        body: const Bouncer(),
      ),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Padding(padding: const EdgeInsets.all(32), child: Text(ApiException.from(e).message)),
        ),
      ),
      data: (a) => ResultView(
        result: a.result,
        maxScore: a.summary.maxScore,
        attemptId: a.summary.id.startsWith('pending:') ? null : a.summary.id, // not on the server yet
        focusQuestionId: focusQuestionId,
        focusLatex: focusLatex,
        tutorQuestions: a.tutorQuestions,
        onRetake: () =>
            launchExam(context, ref, () => retakeConfig(ref.read(examApiProvider), a), examId: a.summary.examId),
      ),
    );
  }
}

/// Straight after submitting (`/exam/result`): saves the attempt, then shows it.
class FreshResultScreen extends ConsumerStatefulWidget {
  const FreshResultScreen({super.key, required this.finished});

  final FinishedExam finished;

  @override
  ConsumerState<FreshResultScreen> createState() => _FreshResultScreenState();
}

class _FreshResultScreenState extends ConsumerState<FreshResultScreen> {
  _Save _save = _Save.saving;
  String? _attemptId;
  var _queued = false; // already waiting in PendingAttempts
  final _clientId = newAttemptClientId(); // same id on every retry and in PendingAttempts: never saved twice

  @override
  void initState() {
    super.initState();
    _persist();
  }

  Future<void> _persist() async {
    final f = widget.finished;
    if (StudyOnly.active) {
      // no account: the result stays on this phone
      _save = _Save.local;
      await PendingAttempts.instance.add(f.examId, f.result, f.maxScore, DateTime.now(), clientId: _clientId);
      if (mounted) ref.invalidate(attemptsProvider);
      return;
    }
    setState(() => _save = _Save.saving);
    try {
      final saved = await ref.read(examApiProvider).saveAttempt(f.examId, f.result, f.maxScore, clientId: _clientId);
      if (mounted) {
        setState(() {
          _save = _Save.saved;
          _attemptId = saved.id;
        });
      }
      ref.invalidate(attemptsProvider);
      // The home screen's `await push` returns when /exam/run is replaced, before this save lands.
      ref.invalidate(misconceptionsProvider);
      ref.invalidate(reviewStatusProvider);
      PendingAttempts.instance.flush(ref.read(examApiProvider), streak: ref.read(streakProvider.notifier));
      final streak = saved.streak;
      if (streak != null) {
        ref.read(streakProvider.notifier).apply(streak);
        if (streak.extended && mounted) {
          await Future<void>.delayed(const Duration(milliseconds: 450)); // let the score land first
          if (mounted) await showStreakCelebration(context, streak);
        }
        final purple = streak.purpleUpdate;
        if (purple != null) {
          ref.read(schedulesProvider.notifier).reload();
          if (purple.reached && mounted) await showPurpleCelebration(context, purple);
        }
      }
    } catch (e) {
      debugPrint('save attempt failed: $e');
      if (ApiException.from(e).isNetwork) {
        // Offline: keep it on the phone; it uploads later and counts for the day it was taken.
        if (!_queued) {
          _queued = true;
          await PendingAttempts.instance.add(f.examId, f.result, f.maxScore, DateTime.now(), clientId: _clientId);
          ref.invalidate(attemptsProvider); // shows up in "Your attempts" as waiting to upload
        }
        if (mounted) setState(() => _save = _Save.queued);
        return;
      }
      if (mounted) setState(() => _save = _Save.failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.finished;
    final cs = Theme.of(context).colorScheme;
    return ResultView(
      result: f.result,
      maxScore: f.maxScore,
      attemptId: _attemptId,
      leftApp: f.leftApp,
      banner: switch (_save) {
        _Save.saving => _Banner(icon: Icons.cloud_upload_outlined, text: tr('Saving to your attempts…')),
        _Save.saved => null,
        _Save.local => _Banner(icon: Icons.phone_android_rounded, text: tr('Saved on this phone only.')),
        _Save.queued => _Banner(
          icon: Icons.cloud_off_rounded,
          text: tr(
            'You\'re offline. This attempt is saved on your phone and uploads (and counts for your streak) when you\'re back online.',
          ),
        ),
        _Save.failed => _Banner(
          icon: Icons.cloud_off_rounded,
          text: tr('Couldn\'t save this attempt. The review below still works.'),
          color: cs.error,
          action: TextButton(onPressed: _persist, child: Text(tr('Retry'))),
        ),
      },
      onRetake: () {
        ref.read(examSessionProvider.notifier).start(f.config, examId: f.examId);
        context.pushReplacement('/exam/run');
      },
    );
  }
}

/// The exam to retake from a saved attempt: a community exam (or verified set) is fetched again so it keeps its
/// sections and marking; anything else (practice, past papers, reviews) re-runs the same questions.
Future<ExamConfig> retakeConfig(ExamApi api, Attempt a) async {
  final id = a.summary.examId;
  if (id != null && id.isNotEmpty) return api.communityExam(id);
  final qs = a.result.originalQuestions;
  if (qs.isEmpty) throw StateError(tr('This attempt has no questions to retake'));
  return ExamConfig(
    name: a.result.examName,
    questions: qs,
    // the original timer isn't stored with the attempt: 3 minutes a question, as quick practice uses
    settings: ExamSettings(timerMinutes: (qs.length * 3).clamp(10, 180), shuffleOptions: true),
  );
}

enum _Save { saving, saved, failed, queued, local }

enum _Filter { all, wrong, skipped, written, flagged }

class ResultView extends ConsumerStatefulWidget {
  const ResultView({
    super.key,
    required this.result,
    required this.maxScore,
    this.attemptId,
    this.leftApp = 0,
    this.banner,
    this.onRetake,
    this.focusQuestionId,
    this.focusLatex,
    this.tutorQuestions = const {},
  });

  /// Questions the student asked the tutor about (badge on the card).
  final Set<String> tutorQuestions;

  final String? focusQuestionId;
  final String? focusLatex;

  final ExamResult result;
  final double maxScore;

  /// The saved attempt; the AI tutor needs it (null while saving or if saving failed).
  final String? attemptId;
  final int leftApp;
  final Widget? banner;
  final VoidCallback? onRetake;

  @override
  ConsumerState<ResultView> createState() => _ResultViewState();
}

class _ResultViewState extends ConsumerState<ResultView> {
  _Filter _filter = _Filter.all;
  final _open = <String>{};

  /// Resumable review (user 2026-12-21): questions opened so far, kept per attempt on the phone, so a review
  /// left halfway picks up where it stopped ("Continue review").
  final _seen = <String>{};
  final _asked = <String>{};
  final _cardKeys = <String, GlobalKey>{};
  String get _seenKey => 'review_seen_v1:${widget.attemptId ?? widget.result.examName}';

  void _toggle(String id) {
    setState(() {
      if (_open.contains(id)) {
        _open.remove(id);
      } else {
        _open.add(id);
        if (_seen.add(id)) SharedPreferences.getInstance().then((p) => p.setStringList(_seenKey, _seen.toList()));
      }
    });
  }

  /// Opens and scrolls to the next mistake (wrong or skipped) not reviewed yet.
  void _continueReview(List<Question> todo) {
    if (todo.isEmpty) return;
    final q = todo.first;
    setState(() => _filter = _Filter.all);
    if (!_open.contains(q.id)) _toggle(q.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _cardKeys[q.id]?.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 400), alignment: .05);
    });
  }

  /// Marks for the written answers, given by the student or the AI examiner.
  final _marks = <String, double>{};
  String get _marksKey => widget.attemptId ?? widget.result.id;

  void _mark(String id, double m) {
    setState(() => _marks[id] = m);
    WrittenMarks.save(_marksKey, _marks);
  }

  /// Explanations/hints language picked on this page (null: the user's default for explanations).
  String? _lang;

  /// Questions switched back to the English original ("Show original" on a translation).
  final _original = <String>{};

  @override
  void initState() {
    super.initState();
    if (widget.focusQuestionId != null) _open.add(widget.focusQuestionId!);
    if (widget.result.originalQuestions.any((q) => q.isWritten)) {
      // under the result's own id when marked before the attempt was saved
      Future.wait([WrittenMarks.load(widget.result.id), WrittenMarks.load(_marksKey)]).then((l) {
        if (mounted) setState(() => l.forEach(_marks.addAll));
      });
    }
    SharedPreferences.getInstance().then((p) {
      final saved = p.getStringList(_seenKey);
      if (saved != null && mounted) setState(() => _seen.addAll(saved));
    });
  }

  /// Long-press an equation in the review: the equation menu (save remembers the question).
  void _equation(Question q, String source, String latex, bool display) => showEquationMenu(
    context,
    ref,
    latex,
    display,
    EquationSource(
      source: source,
      attemptId: widget.attemptId,
      questionId: q.id,
      context: q.question.length > 300 ? q.question.substring(0, 300) : q.question,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final cs = Theme.of(context).colorScheme;
    final byId = {for (final a in r.answers) a.questionId: a};
    final scored = autoScored(r.originalQuestions);
    final written = r.originalQuestions.where((q) => q.isWritten).toList();
    final skipped = scored.where((q) => !(byId[q.id]?.isAttempted ?? false)).length;
    final wrong = scored.length - r.correctAnswers - skipped;
    final topics = r.accuracyPerTopic.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    ref.watch(prefsProvider);
    final lang = _lang ?? ref.read(prefsProvider.notifier).langFor(LangSurface.explain);
    final texts =
        ref.watch(questionTextsProvider(questionTextsKey(r.originalQuestions.map((q) => q.id), lang))).value ??
        const <String, QuestionText>{};
    final pct = widget.maxScore > 0 ? (r.score / widget.maxScore).clamp(0.0, 1.0) : r.accuracy / 100;
    final mistakes = [
      for (final q in scored)
        if (!(byId[q.id]?.isCorrect ?? false)) q,
    ];
    final todo = mistakes.where((q) => !_seen.contains(q.id)).toList();
    final items =
        [
          for (var i = 0; i < r.originalQuestions.length; i++)
            (i, r.originalQuestions[i], byId[r.originalQuestions[i].id]),
        ].where((e) {
          final a = e.$3;
          return switch (_filter) {
            _Filter.all => true,
            _Filter.written => e.$2.isWritten,
            _Filter.wrong || _Filter.skipped when e.$2.isWritten => false,
            _Filter.wrong => (a?.isAttempted ?? false) && !a!.isCorrect,
            _Filter.skipped => !(a?.isAttempted ?? false),
            _Filter.flagged => a?.isFlagged ?? false,
          };
        }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(r.examName, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          LanguageButton(
            current: lang,
            tooltip: tr('Language of explanations and hints'),
            onSelected: (code) {
              setState(() {
                _lang = code;
                _original.clear();
              });
              offerMakeDefault(context, ref, LangSurface.explain, code, tr('Explanations and hints'));
            },
          ),
          if (widget.onRetake != null)
            IconButton(
              key: const Key('retake'),
              tooltip: tr('Retake this exam'),
              icon: const Icon(Icons.replay_rounded),
              onPressed: widget.onRetake,
            ),
          IconButton(
            tooltip: tr('Share result card'),
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: () => showResultCardSheet(context, r, widget.maxScore),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        // scrollCacheExtent replaces this; switch with the material_ui migration (docs/TODO.md §9)
        // ignore: deprecated_member_use
        cacheExtent: widget.focusLatex != null ? 100000 : null, // build the focused question so it can scroll to itself
        children: [
          ?widget.banner,
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('SCORE'), style: TextStyle(fontSize: 12, letterSpacing: 1.2, color: cs.onSurfaceVariant)),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: fmtScore(r.score),
                          style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w900),
                        ),
                        TextSpan(
                          text: ' / ${fmtScore(widget.maxScore)}',
                          style: TextStyle(fontSize: 18, color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: pct.toDouble(), minHeight: 8),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      _Stat(
                        icon: Icons.check_rounded,
                        color: cs.primary,
                        label: tr('Correct'),
                        value: '${r.correctAnswers}',
                      ),
                      _Stat(icon: Icons.close_rounded, color: cs.error, label: tr('Wrong'), value: '$wrong'),
                      _Stat(
                        icon: Icons.remove_rounded,
                        color: cs.onSurfaceVariant,
                        label: tr('Skipped'),
                        value: '$skipped',
                      ),
                      _Stat(
                        icon: Icons.timer_outlined,
                        color: cs.tertiary,
                        label: tr('Time'),
                        value: formatTime(r.totalTimeTaken),
                      ),
                    ],
                  ),
                  if (written.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    InkWell(
                      key: const Key('written-total'),
                      onTap: () => setState(() => _filter = _Filter.written),
                      child: Text(
                        '${tr('Written answers ({n} of {total} marked)', {'n': written.where((q) => _marks[q.id] != null).length, 'total': written.length})}: '
                        '${fmtScore(written.fold(0.0, (s, q) => s + (_marks[q.id] ?? 0)))} / ${fmtScore(written.fold(0.0, (s, q) => s + q.marks))}',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                  if (widget.leftApp > 0) ...[
                    const SizedBox(height: 12),
                    Text(
                      tr('You left the app {p0}× during this exam.', {'p0': widget.leftApp}),
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (topics.length > 1) ...[
            _H(tr('By topic'), hint: tr('weakest first')),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    for (final t in topics)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    t.key,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ),
                                Text(
                                  '${(t.value * 100).round()}%',
                                  style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                value: t.value,
                                minHeight: 5,
                                color: t.value < 0.5
                                    ? cs.error
                                    : t.value < 0.8
                                    ? cs.tertiary
                                    : cs.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (r.swot.strengths.isNotEmpty) ...[
            _H(tr('Analysis')),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                title: Text(tr('Strengths, weaknesses, opportunities, threats'), style: TextStyle(fontSize: 14)),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (title, list, color) in [
                    (tr('Strengths'), r.swot.strengths, cs.primary),
                    (tr('Weaknesses'), r.swot.weaknesses, cs.error),
                    (tr('Opportunities'), r.swot.opportunities, cs.tertiary),
                    (tr('Threats'), r.swot.threats, cs.onSurfaceVariant),
                  ]) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 4),
                      child: Text(
                        title,
                        style: TextStyle(fontWeight: FontWeight.w800, color: color, fontSize: 13),
                      ),
                    ),
                    for (final line in list) Text('• $line', style: const TextStyle(fontSize: 13, height: 1.4)),
                  ],
                ],
              ),
            ),
          ],
          _H(
            tr('Review'),
            trailing: widget.onRetake == null
                ? null
                : TextButton.icon(
                    onPressed: widget.onRetake,
                    icon: const Icon(Icons.replay_rounded, size: 18),
                    label: Text(tr('Retake')),
                  ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (f, label) in [
                  (_Filter.all, tr('All')),
                  (_Filter.wrong, tr('Wrong ({wrong})', {'wrong': wrong})),
                  (_Filter.skipped, tr('Skipped ({skipped})', {'skipped': skipped})),
                  if (written.isNotEmpty) (_Filter.written, tr('Written ({n})', {'n': written.length})),
                  (_Filter.flagged, tr('Flagged')),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(label),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (mistakes.isNotEmpty)
            _ReviewProgress(
              done: mistakes.length - todo.length,
              total: mistakes.length,
              onContinue: () => _continueReview(todo),
            ),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(tr('Nothing here.'), style: TextStyle(color: cs.onSurfaceVariant)),
              ),
            ),
          for (final (i, q, a) in items)
            _ReviewCard(
              key: _cardKeys.putIfAbsent(q.id, GlobalKey.new),
              number: i + 1,
              reviewed: _seen.contains(q.id),
              askedTutor: widget.tutorQuestions.contains(q.id) || _asked.contains(q.id),
              question: q,
              answer: a,
              open: _open.contains(q.id),
              onAskTutor: widget.attemptId == null
                  ? null
                  : () {
                      setState(() => _asked.add(q.id));
                      context.push(
                        tutorPath(widget.attemptId!, q.id),
                        extra: TutorQuestion(text: q.question, topic: q.topic, examTitle: r.examName),
                      );
                    },
              onCoach: widget.attemptId == null || !canCoach(q, a)
                  ? null
                  : () {
                      setState(() => _asked.add(q.id));
                      context.push(
                        tutorPath(widget.attemptId!, q.id, coach: true),
                        extra: TutorQuestion(text: q.question, topic: q.topic, examTitle: r.examName),
                      );
                    },
              onToggle: () => _toggle(q.id),
              mark: _marks[q.id],
              onMark: (m) => _mark(q.id, m),
              onPick: (source, latex, display) => _equation(q, source, latex, display),
              highlight: q.id == widget.focusQuestionId ? widget.focusLatex : null,
              lang: lang,
              text: _original.contains(q.id) ? null : texts[q.id],
              onShowOriginal: () => setState(() => _original.add(q.id)),
              onReport: StudyOnly.active
                  ? null
                  : (field) => showReportTranslation(context, ref, entityId: q.id, lang: lang, field: field),
            ),
        ],
      ),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({
    super.key,
    required this.number,
    this.reviewed = false,
    this.askedTutor = false,
    required this.question,
    required this.answer,
    required this.open,
    required this.onToggle,
    this.mark,
    this.onMark,
    this.onAskTutor,
    this.onCoach,
    this.onPick,
    this.highlight,
    this.lang = 'en',
    this.text,
    this.onShowOriginal,
    this.onReport,
  });

  /// The question's explanation/hints in the chosen language (null: English as stored).
  final QuestionText? text;
  final String lang;
  final VoidCallback? onShowOriginal;
  final void Function(String field)? onReport;

  /// (source: question | option | explanation, latex, display)
  final void Function(String source, String latex, bool display)? onPick;
  final String? highlight;
  final int number;
  final bool reviewed;
  final bool askedTutor;
  final Question question;
  final UserAnswer? answer;
  final bool open;
  final VoidCallback onToggle;

  /// Written questions: the marks given so far, and how to change them.
  final double? mark;
  final ValueChanged<double>? onMark;
  final VoidCallback? onAskTutor;
  final VoidCallback? onCoach;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = question, a = answer;
    final attempted = a?.isAttempted ?? false;
    final t = text;
    final hints = t != null && t.isTranslated('hints') ? t.hints : q.hints;
    final explanation = t != null && t.isTranslated('explanation') ? t.explanation ?? q.explanation : q.explanation;
    final translated = t != null && (t.isTranslated('hints') || t.isTranslated('explanation'));
    Widget? marker(String field) => t == null || !t.isTranslated(field)
        ? null
        : t.aiTranslated
        ? AiTranslatedBadge(
            lang: t.lang,
            onShowOriginal: onShowOriginal ?? () {},
            onReport: onReport == null ? null : () => onReport!(field),
          )
        : onReport == null
        ? null
        : IconButton(
            key: Key('report-$field'),
            tooltip: tr('Report translation'),
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            icon: Icon(Icons.outlined_flag_rounded, color: cs.onSurfaceVariant),
            onPressed: () => onReport!(field),
          );
    final (badgeBg, badgeFg) = !attempted || q.isWritten
        ? (cs.surfaceContainerHighest, cs.onSurfaceVariant)
        : a!.isCorrect
        ? (cs.primary.withValues(alpha: 0.2), cs.primary)
        : (cs.error.withValues(alpha: 0.2), cs.error);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: badgeBg, shape: BoxShape.circle),
                    child: Text(
                      '$number',
                      style: TextStyle(color: badgeFg, fontWeight: FontWeight.w800, fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: MathText(
                        q.question,
                        maxLines: open ? null : 2,
                        style: const TextStyle(fontSize: 14),
                        onPickEquation: open && onPick != null ? (l, d) => onPick!('question', l, d) : null,
                        highlight: open ? highlight : null,
                      ),
                    ),
                  ),
                  if (askedTutor)
                    Tooltip(
                      message: tr('You asked the AI tutor about this one'),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 4, top: 2),
                        child: Icon(
                          Icons.smart_toy_outlined,
                          key: const Key('tutor-used'),
                          size: 18,
                          color: cs.primary,
                        ),
                      ),
                    ),
                  if (reviewed && !open)
                    Tooltip(
                      message: tr('Reviewed'),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 4, top: 2),
                        child: Icon(Icons.done_all_rounded, size: 18, color: cs.onSurfaceVariant),
                      ),
                    ),
                  if (a?.isFlagged ?? false) Icon(Icons.flag_rounded, size: 18, color: cs.tertiary),
                  if ((a?.hintsUsed ?? 0) > 0)
                    Tooltip(
                      message: tr('Used {n} hints', {'n': a!.hintsUsed}),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.lightbulb_rounded, size: 16, color: cs.primary),
                          Text('${a.hintsUsed}', style: TextStyle(fontSize: 12, color: cs.primary)),
                        ],
                      ),
                    ),
                  Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: cs.onSurfaceVariant),
                ],
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final img in q.stemImages)
                    Padding(padding: const EdgeInsets.only(bottom: 10), child: ExamFigure(img, height: 200)),
                  if (q.isWritten)
                    WrittenAnswer(question: q, answer: a, mark: mark, onMark: onMark ?? (_) {}, lang: lang)
                  else if (q.type == QuestionType.nat)
                    Text.rich(
                      TextSpan(
                        style: const TextStyle(fontSize: 13),
                        children: [
                          TextSpan(
                            text: tr('Answer: '),
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          TextSpan(
                            text: q.answerRange != null
                                ? '${fmtScore(q.answerRange!.min)} – ${fmtScore(q.answerRange!.max)}'
                                : q.answerValue ?? '—',
                            style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700),
                          ),
                          TextSpan(
                            text: tr('   Yours: '),
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          TextSpan(text: (a?.enteredAnswer ?? '').isEmpty ? '—' : a!.enteredAnswer),
                        ],
                      ),
                    )
                  else
                    for (final o in q.displayOptions)
                      Builder(
                        builder: (_) {
                          final right = q.isRightOption(o.label);
                          final mine = q.type == QuestionType.msq
                              ? (a?.selectedOptionLabels ?? const []).contains(o.label)
                              : a?.selectedOptionLabel == o.label;
                          final border = right
                              ? cs.primary
                              : mine
                              ? cs.error
                              : cs.outlineVariant;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: right
                                  ? cs.primary.withValues(alpha: 0.1)
                                  : mine
                                  ? cs.error.withValues(alpha: 0.1)
                                  : null,
                              border: Border.all(color: border.withValues(alpha: 0.7)),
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
                                      if (!o.figureOnly)
                                        MathText(
                                          o.value,
                                          style: const TextStyle(fontSize: 14),
                                          displayInline: true,
                                          onPickEquation: onPick == null ? null : (l, d) => onPick!('option', l, d),
                                          highlight: highlight,
                                        ),
                                      if (o.figureUrl != null) ...[
                                        if (!o.figureOnly) const SizedBox(height: 6),
                                        ExamFigure(o.figureUrl!, height: 110),
                                      ],
                                    ],
                                  ),
                                ),
                                if (mine)
                                  Text(
                                    tr('YOURS'),
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: cs.onSurfaceVariant,
                                      letterSpacing: spacing(0.8),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                  for (final o in q.displayOptions)
                    if ((q.type == QuestionType.msq
                            ? (a?.selectedOptionLabels ?? const []).contains(o.label)
                            : a?.selectedOptionLabel == o.label) &&
                        !q.isRightOption(o.label) &&
                        (o.feedback ?? q.feedbackFor(o.label)) != null)
                      Container(
                        key: const Key('misconception-feedback'),
                        margin: const EdgeInsets.only(top: 4, bottom: 4),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: cs.error.withValues(alpha: 0.06),
                          border: Border.all(color: cs.error.withValues(alpha: 0.4)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr('Why your answer is off'),
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: cs.error),
                            ),
                            const SizedBox(height: 4),
                            MathText(
                              (o.feedback ?? q.feedbackFor(o.label))!,
                              style: const TextStyle(fontSize: 14, height: 1.4),
                            ),
                          ],
                        ),
                      ),
                  if (hints.isNotEmpty)
                    Theme(
                      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                      child: ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Row(
                          children: [
                            Text(
                              tr('Hints ({p0})', {'p0': hints.length}),
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
                            ),
                            const SizedBox(width: 8),
                            ?marker('hints'),
                            if ((a?.hintsUsed ?? 0) > 0) ...[
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  tr('{n} used in the exam', {'n': a!.hintsUsed}),
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: cs.primary),
                                ),
                              ),
                            ],
                          ],
                        ),
                        children: [
                          for (var i = 0; i < hints.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${i + 1}. ', style: TextStyle(color: cs.onSurfaceVariant)),
                                  Expanded(child: MathText(hints[i], style: const TextStyle(fontSize: 14))),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (explanation.trim().isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  q.isWritten ? tr('Official answer, with marks for each step') : tr('Explanation'),
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: cs.onSurfaceVariant),
                                ),
                              ),
                              ?marker('explanation'),
                            ],
                          ),
                          const SizedBox(height: 4),
                          MathText(
                            explanation,
                            style: const TextStyle(fontSize: 14, height: 1.4),
                            onPickEquation: onPick == null ? null : (l, d) => onPick!('explanation', l, d),
                            highlight: highlight,
                          ),
                        ],
                      ),
                    ),
                  if (translated && !t.aiTranslated)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        key: const Key('show-original'),
                        onPressed: onShowOriginal,
                        child: Text(tr('Show original (English)')),
                      ),
                    ),
                  if (StudyOnly.teen && !(a?.isCorrect ?? false)) AskOtherAi(question: q, answer: a, lang: lang),
                  if (onAskTutor != null || onCoach != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (onCoach != null)
                            OutlinedButton.icon(
                              key: const Key('why-not-mine'),
                              onPressed: onCoach,
                              icon: const Icon(Icons.science_outlined, size: 18),
                              label: Text(tr('Why not my answer?')),
                            ),
                          if (onAskTutor != null)
                            OutlinedButton.icon(
                              onPressed: onAskTutor,
                              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                              label: Text(tr('Ask the AI tutor')),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// "Why not my answer?" (tutor coach mode) needs a wrong pick of an option (MCQ / MSQ), not a skip or a number.
bool canCoach(Question q, UserAnswer? a) =>
    a != null && a.isAttempted && !a.isCorrect && q.type != QuestionType.nat && !q.isWritten;

/// "3 of 7 mistakes reviewed" with a Continue button; a cheer when every mistake has been looked at.
class _ReviewProgress extends StatelessWidget {
  const _ReviewProgress({required this.done, required this.total, required this.onContinue});

  final int done;
  final int total;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final all = done >= total;
    return Card(
      key: const Key('review-progress'),
      margin: const EdgeInsets.only(bottom: 10),
      color: all ? cs.primary.withValues(alpha: .08) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 40,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: total == 0 ? 1 : done / total,
                    strokeWidth: 4,
                    backgroundColor: cs.surfaceContainerHighest,
                  ),
                  Icon(all ? Icons.celebration_rounded : Icons.school_rounded, size: 18, color: cs.primary),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    all
                        ? tr('All reviewed. Brilliant!')
                        : done == 0
                        ? tr('{n} to learn from', {'n': total})
                        : tr('{p0} of {p1} reviewed', {'p0': done, 'p1': total}),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    all && StudyOnly.active
                        ? tr('Try a new set on the same subject to make them stick.')
                        : all
                        ? tr('They will come back in your daily review, so they stick.')
                        : done == 0
                        ? tr('Each one you open is a mark you can win back.')
                        : tr('Nice progress. Pick up where you stopped.'),
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (!all)
              TextButton(
                key: const Key('continue-review'),
                onPressed: onContinue,
                child: Text(done == 0 ? tr('Start') : tr('Continue')),
              ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.icon, required this.color, required this.label, required this.value});

  final IconData icon;
  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 4),
              // Labels get long in some languages; shrink them rather than cut them off.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(label, maxLines: 1, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          ),
        ],
      ),
    );
  }
}

class _H extends StatelessWidget {
  const _H(this.title, {this.hint, this.trailing});

  final String title;
  final String? hint;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 8),
      child: Row(
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          if (hint != null) Text('  ($hint)', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.text, this.color, this.action});

  final IconData icon;
  final String text;
  final Color? color;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? cs.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(icon, size: 18, color: c),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13, color: c)),
          ),
          ?action,
        ],
      ),
    );
  }
}
