import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/ui/math_text.dart';
import '../i18n/language_widgets.dart';
import '../i18n/languages.dart';
import '../i18n/question_texts.dart';
import 'engine/engine.dart';
import 'exam_figure.dart';
import 'exam_session.dart';
import 'exams_home_screen.dart' show compactButton;
import 'package:outstagram/core/l10n/tr.dart';

const _letters = 'ABCDEFGH';

/// Full-screen exam runner (outside the tab shell). State lives in [examSessionProvider] and is
/// autosaved, so leaving the app or a crash loses nothing.
class ExamRunnerScreen extends ConsumerStatefulWidget {
  const ExamRunnerScreen({super.key});

  @override
  ConsumerState<ExamRunnerScreen> createState() => _ExamRunnerScreenState();
}

class _ExamRunnerScreenState extends ConsumerState<ExamRunnerScreen> with WidgetsBindingObserver {
  late final PageController _pages;
  late final ExamSessionController _session = ref.read(examSessionProvider.notifier);
  Timer? _tick;
  bool _submitting = false;
  bool _warned = false;

  @override
  void initState() {
    super.initState();
    _pages = PageController(initialPage: ref.read(examSessionProvider)?.index ?? 0);
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    _session.resumed(); // back in the runner: drop "time running out" alerts
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    WidgetsBinding.instance.addPostFrameCallback((_) => _onTick());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _session.leftRunner(); // no-op once submitted/discarded
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    _pages.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    final c = ref.read(examSessionProvider.notifier);
    if (s == AppLifecycleState.paused) c.paused();
    if (s == AppLifecycleState.resumed) c.resumed();
  }

  void _onTick() {
    final s = ref.read(examSessionProvider);
    if (s == null || !mounted) return;
    final left = s.remainingSeconds();
    if (left <= 0) {
      _submit(auto: true);
      return;
    }
    if (left <= 300 && !_warned && s.totalSeconds > 600) {
      _warned = true;
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('5 minutes left'))));
    }
    setState(() {});
  }

  void _goTo(int i) {
    final s = ref.read(examSessionProvider);
    if (s == null || i < 0 || i >= s.questions.length) return;
    _pages.animateToPage(i, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  void _submit({bool auto = false}) {
    if (_submitting) return;
    _submitting = true;
    _tick?.cancel();
    final done = ref.read(examSessionProvider.notifier).submit();
    if (done == null) return;
    HapticFeedback.heavyImpact();
    if (auto && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Time\'s up. Your exam was submitted.'))));
    }
    context.pushReplacement('/exam/result', extra: done);
  }

  Future<void> _confirmSubmit(ExamSession s) async {
    final left = s.questions.length - s.answeredCount;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Submit exam?')),
        content: Text(
          [
            tr('You answered {p0} of {p1}.', {'p0': s.answeredCount, 'p1': s.questions.length}),
            if (left > 0) tr('{n} unanswered.', {'n': left}),
          ].join(' '),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Keep going'))),
          FilledButton(style: compactButton, onPressed: () => Navigator.pop(c, true), child: Text(tr('Submit'))),
        ],
      ),
    );
    if (ok == true) _submit();
  }

  Future<void> _leave() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(tr('Leave the exam?'), style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(tr('The clock keeps running while you are away, like in a real exam.')),
            ),
            ListTile(
              leading: const Icon(Icons.pause_circle_outline_rounded),
              title: Text(tr('Save and exit')),
              subtitle: Text(tr('Resume it from the Exams tab')),
              onTap: () => Navigator.pop(c, 'save'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: Theme.of(c).colorScheme.error),
              title: Text(tr('Discard'), style: TextStyle(color: Theme.of(c).colorScheme.error)),
              subtitle: Text(tr('Your answers are thrown away')),
              onTap: () => Navigator.pop(c, 'discard'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'discard') ref.read(examSessionProvider.notifier).discard();
    context.pop();
  }

  void _palette(ExamSession s) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => _Palette(
        onPick: (i) {
          Navigator.pop(c);
          _goTo(i);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(examSessionProvider);
    final cs = Theme.of(context).colorScheme;
    if (s == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(tr('No exam is running.'))),
      );
    }
    final left = s.remainingSeconds();
    final low = left < 300;
    final last = s.index == s.questions.length - 1;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(icon: const Icon(Icons.close_rounded), tooltip: tr('Leave exam'), onPressed: _leave),
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.config.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
              // The timer lives on this second line (not in the actions) so the exam name keeps its width.
              Row(
                children: [
                  Semantics(
                    label: tr('Time remaining'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: low ? cs.error.withValues(alpha: 0.18) : cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        formatTime(left),
                        style: TextStyle(
                          fontSize: 12,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          fontWeight: FontWeight.w700,
                          color: low ? cs.error : null,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      tr('{p0}/{p1} answered', {'p0': s.answeredCount, 'p1': s.questions.length}),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            LanguageButton(
              tooltip: tr('Exam language'),
              current: examLangOf(ref, s),
              onSelected: (code) {
                ref.read(examSessionProvider.notifier).setLang(code);
                offerMakeDefault(context, ref, LangSurface.exam, code, tr('Exams'));
              },
            ),
            TextButton(onPressed: () => _confirmSubmit(s), child: Text(tr('Finish'))),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(3),
            child: LinearProgressIndicator(value: s.answeredCount / s.questions.length, minHeight: 3),
          ),
        ),
        body: PageView.builder(
          controller: _pages,
          itemCount: s.questions.length,
          onPageChanged: (i) {
            HapticFeedback.selectionClick();
            ref.read(examSessionProvider.notifier).goTo(i);
          },
          itemBuilder: (_, i) => _QuestionPage(index: i, key: ValueKey(s.questions[i].id)),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: s.index == 0 ? null : () => _goTo(s.index - 1),
                    icon: const Icon(Icons.chevron_left_rounded),
                    label: Text(tr('Prev')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _palette(s),
                    icon: const Icon(Icons.grid_view_rounded, size: 18),
                    // "10/65" wrapped to two lines on a 360 dp phone: keep one line, shrink if needed
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('${s.index + 1}/${s.questions.length}', maxLines: 1, softWrap: false),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: last
                      ? FilledButton(onPressed: () => _confirmSubmit(s), child: Text(tr('Finish')))
                      : FilledButton.icon(
                          onPressed: () => _goTo(s.index + 1),
                          iconAlignment: IconAlignment.end,
                          icon: const Icon(Icons.chevron_right_rounded),
                          label: Text(tr('Next')),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QuestionPage extends ConsumerStatefulWidget {
  const _QuestionPage({super.key, required this.index});

  final int index;

  @override
  ConsumerState<_QuestionPage> createState() => _QuestionPageState();
}

class _QuestionPageState extends ConsumerState<_QuestionPage> {
  late final TextEditingController _nat;

  @override
  void initState() {
    super.initState();
    final s = ref.read(examSessionProvider)!;
    _nat = TextEditingController(text: s.answerFor(s.questions[widget.index].id).text ?? '');
  }

  @override
  void dispose() {
    _nat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(examSessionProvider);
    if (s == null) return const SizedBox.shrink();
    final c = ref.read(examSessionProvider.notifier);
    final cs = Theme.of(context).colorScheme;
    final q = s.questions[widget.index];
    final a = s.answerFor(q.id);
    final section = sectionOf(s.config, q.id);
    final isCurrent = s.index == widget.index;
    final examLang = examLangOf(ref, s);
    final lang = s.questionLangs[q.id] ?? examLang;
    // English answers without a call; a failed fetch (offline) falls back to English too.
    final hintsOn = ref.watch(examHintsProvider);
    final texts = examLang == 'en'
        ? null
        : ref.watch(questionTextsProvider(examTextsKey(s, examLang, hints: hintsOn))).value;
    final t = lang == 'en' ? null : texts?[q.id];
    final stem = t != null && t.isTranslated('question') ? t.question! : q.question;
    final shown = t != null && t.translated.isNotEmpty;
    final canSwitch = examLang != 'en' && (texts?[q.id]?.translated.isNotEmpty ?? false);

    // Inputs only act on the page that is showing (the controller edits the current question).
    void guard(VoidCallback f) {
      if (isCurrent) f();
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'Q${widget.index + 1}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                  TextSpan(
                    text: '/${s.questions.length}',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (section != null && s.config.sections!.length > 1) _Chip(section.name),
            _Chip(switch (q.type) {
              QuestionType.msq => tr('Multiple select'),
              QuestionType.nat => tr('Numerical'),
              QuestionType.written => tr('Written answer'),
              QuestionType.mcq => tr('Single choice'),
            }),
            if (section != null)
              Text(
                '+${_n(section.marking.positive)}${section.marking.negative > 0 ? ' / −${_n(section.marking.negative)}' : ''}',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
          ],
        ),
        const SizedBox(height: 4),
        // Wrap, not Row: Hinglish/Tamil labels are long, and the flag button moves to its own line instead of
        // being cut off (device QA 2026-12-09).
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (canSwitch)
              TextButton.icon(
                key: const Key('question-language'),
                onPressed: () => c.setQuestionLang(q.id, lang == 'en' ? null : 'en'),
                icon: const Icon(Icons.translate_rounded, size: 18),
                label: Text(
                  lang == 'en'
                      ? tr('Show in {lang}', {
                          'lang': languageOf(ref.watch(languagesProvider).value, examLang).nativeShort,
                        })
                      : tr('Show in English'),
                ),
              ),
            if (shown && t.aiTranslated) ...[
              const SizedBox(width: 4),
              AiTranslatedBadge(
                lang: lang,
                onShowOriginal: () => c.setQuestionLang(q.id, 'en'),
                onReport: () => showReportTranslation(context, ref, entityId: q.id, lang: lang, field: 'question'),
              ),
            ],
            TextButton.icon(
              onPressed: () => guard(() {
                HapticFeedback.lightImpact();
                c.toggleFlag();
              }),
              style: TextButton.styleFrom(foregroundColor: a.isFlagged ? cs.tertiary : cs.onSurfaceVariant),
              icon: Icon(a.isFlagged ? Icons.flag_rounded : Icons.outlined_flag_rounded, size: 20),
              label: Text(a.isFlagged ? tr('Flagged') : tr('Flag for review')),
            ),
          ],
        ),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MathText(stem, style: const TextStyle(fontSize: 16, height: 1.45)),
                for (final img in q.stemImages) ...[const SizedBox(height: 12), ExamFigure(img)],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (q.isWritten) ...[
          Text(
            tr('Your answer. You can also write it on paper; the official answer comes after you finish.'),
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('written-input'),
            controller: _nat,
            minLines: 6,
            maxLines: null,
            maxLength: 8000,
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: tr('Write your steps here'), counterText: ''),
            onChanged: (v) => guard(() => c.enterText(v)),
          ),
        ] else if (q.type == QuestionType.nat)
          TextField(
            controller: _nat,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9eE+\-.]'))],
            style: const TextStyle(fontSize: 20, fontFeatures: [FontFeature.tabularFigures()]),
            decoration: InputDecoration(labelText: tr('Your numerical answer'), hintText: tr('e.g. 0.25')),
            onChanged: (v) => guard(() => c.enterText(v)),
          )
        else ...[
          for (var i = 0; i < q.shuffledOptions.length; i++)
            _OptionTile(
              letter: i < _letters.length ? _letters[i] : '${i + 1}',
              option: q.shuffledOptions[i],
              text: t?.optionText(q.shuffledOptions[i].label),
              multi: q.type == QuestionType.msq,
              selected: q.type == QuestionType.msq
                  ? (a.labels ?? const []).contains(q.shuffledOptions[i].label)
                  : a.label == q.shuffledOptions[i].label,
              onTap: () => guard(() {
                HapticFeedback.lightImpact();
                c.pick(q.shuffledOptions[i].label);
              }),
            ),
          if (q.type == QuestionType.msq)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(tr('Select all that apply.'), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
            ),
        ],
        if (a.isAttempted)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => guard(() {
                _nat.clear();
                c.clear();
              }),
              child: Text(tr('Clear response')),
            ),
          ),
        if (hintsOn && q.hints.isNotEmpty) ...[
          const SizedBox(height: 8),
          _Hints(
            hints: t != null && t.isTranslated('hints') ? t.hints : q.hints,
            shown: a.hintsUsed,
            onNext: () => guard(() {
              HapticFeedback.lightImpact();
              c.revealHint(q.hints.length);
            }),
          ),
        ],
      ],
    );
  }
}

/// Hints one at a time ("Stuck? Show a hint" → "Next hint"). Only when the Profile setting is on.
class _Hints extends StatelessWidget {
  const _Hints({required this.hints, required this.shown, required this.onNext});

  final List<String> hints;
  final int shown;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = shown.clamp(0, hints.length);
    return Card(
      key: const Key('exam-hints'),
      margin: EdgeInsets.zero,
      color: cs.secondaryContainer.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < n; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.lightbulb_rounded, size: 18, color: cs.primary),
                    const SizedBox(width: 8),
                    Expanded(child: MathText(hints[i], style: const TextStyle(fontSize: 14, height: 1.4))),
                  ],
                ),
              ),
            Row(
              children: [
                if (n < hints.length)
                  TextButton.icon(
                    key: const Key('exam-hint-next'),
                    onPressed: onNext,
                    icon: Icon(n == 0 ? Icons.lightbulb_outline_rounded : Icons.arrow_forward_rounded, size: 18),
                    label: Text(n == 0 ? tr('Stuck? Show a hint') : tr('Next hint')),
                  ),
                Expanded(
                  child: Text(
                    tr('{n} of {total} hints', {'n': n, 'total': hints.length}),
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    textAlign: TextAlign.end,
                    maxLines: 2,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _n(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : double.parse(v.toStringAsFixed(2)).toString();

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.letter,
    required this.option,
    this.text,
    required this.multi,
    required this.selected,
    required this.onTap,
  });

  final String letter;
  final Option option;
  final String? text; // the option in the question's language (null: English)
  final bool multi;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        selected: selected,
        checked: multi ? selected : null,
        inMutuallyExclusiveGroup: !multi,
        button: true,
        child: Material(
          color: selected ? cs.primary.withValues(alpha: 0.12) : cs.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: selected ? cs.primary : cs.outlineVariant, width: selected ? 1.5 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selected ? cs.primary : cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(multi ? 7 : 15),
                      ),
                      child: Text(
                        letter,
                        style: TextStyle(fontWeight: FontWeight.w800, color: selected ? cs.onPrimary : cs.onSurface),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!option.figureOnly)
                              MathText(
                                text ?? option.value,
                                style: const TextStyle(fontSize: 15, height: 1.35),
                                displayInline: true,
                              ),
                            if (option.figureUrl != null) ...[
                              if (!option.figureOnly) const SizedBox(height: 8),
                              ExamFigure(option.figureUrl!, height: 130),
                            ],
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
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(6)),
      child: Text(
        label,
        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _Palette extends ConsumerWidget {
  const _Palette({required this.onPick});

  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(examSessionProvider);
    if (s == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final multi = s.config.sections!.length > 1;
    Widget legend(Color c, String t) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 6),
        Text(t, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      ],
    );
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      maxChildSize: 0.9,
      builder: (_, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text(tr('Questions'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              legend(cs.primary, 'answered'),
              legend(cs.tertiary, 'flagged'),
              legend(cs.surfaceContainerHighest, tr('not answered')),
            ],
          ),
          for (final sec in s.config.sections!)
            Builder(
              builder: (_) {
                final ids = {for (final q in sec.questions) q.id};
                final items = [
                  for (var i = 0; i < s.questions.length; i++)
                    if (ids.contains(s.questions[i].id)) i,
                ];
                if (items.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 16),
                    if (multi)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          '${sec.name}${sec.maxAttempts != null ? ' · best ${sec.maxAttempts} count' : ''}',
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                        ),
                      ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final i in items)
                          Builder(
                            builder: (_) {
                              final a = s.answers[s.questions[i].id];
                              final bg = (a?.isFlagged ?? false)
                                  ? cs.tertiary
                                  : (a?.isAttempted ?? false)
                                  ? cs.primary
                                  : cs.surfaceContainerHighest;
                              final fg = (a?.isFlagged ?? false)
                                  ? cs.onTertiary
                                  : (a?.isAttempted ?? false)
                                  ? cs.onPrimary
                                  : cs.onSurface;
                              return Semantics(
                                button: true,
                                label: tr('Question {p0}', {'p0': i + 1}),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => onPick(i),
                                  child: Container(
                                    width: 46,
                                    height: 42,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: bg,
                                      borderRadius: BorderRadius.circular(8),
                                      border: i == s.index ? Border.all(color: cs.onSurface, width: 2) : null,
                                    ),
                                    child: Text(
                                      '${i + 1}',
                                      style: TextStyle(color: fg, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

/// The language the whole exam is shown in: what the student picked in this exam, else their exam default.
String examLangOf(WidgetRef ref, ExamSession s) =>
    s.lang ?? ref.watch(prefsProvider.notifier).langFor(LangSurface.exam);

/// Stems and options of every question of the running exam in one language (one call, cached while it's watched).
/// With [hints] (the "Show hints during exams" setting) the hints come in the same call.
QuestionTextsKey examTextsKey(ExamSession s, String lang, {bool hints = false}) => questionTextsKey(
  [for (final q in s.questions) q.id],
  lang,
  fields: hints ? const ['question', 'options', 'hints'] : const ['question', 'options'],
);
