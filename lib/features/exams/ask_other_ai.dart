import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n/tr.dart';
import '../../core/platform.dart';
import '../streak/streak_reminders.dart';
import 'engine/models.dart';

/// Studying without an account has no AI tutor (it would store the chat). Instead a missed question opens in the
/// student's own AI app with everything it needs: the question, their answer, the right one and our explanation
/// (user request 2026-12-23). The prompt goes from this phone to that app; we never see it.
/// ChatGPT and Grok are 13+, so this only shows from 13 ([StudyOnly.teen]). Claude is 18+: offered with a note to
/// open it with a parent (user decision 2026-12-23).
/// The same prompt and rules as the website's lib/askOtherAI.ts.
enum OtherAi {
  chatgpt('ChatGPT', 'https://chatgpt.com/', prefill: true),
  gemini('Gemini', 'https://gemini.google.com/app', prefill: false), // no prompt in the link: pasted instead
  claude('Claude', 'https://claude.ai/new', prefill: true),
  grok('Grok', 'https://grok.com/', prefill: true);

  const OtherAi(this.label, this.url, {required this.prefill});
  final String label;
  final String url;
  final bool prefill;
}

const _langNames = {
  'hi-Latn': 'Hinglish (Hindi in English letters)',
  'hi': 'Hindi',
  'ml': 'Malayalam',
  'ta': 'Tamil',
  'te': 'Telugu',
  'bn': 'Bengali',
  'es': 'Spanish',
  'fr': 'French',
  'zh-Hans': 'Chinese',
};

String otherAiPrompt(Question q, UserAnswer? a, {String lang = 'en', int? maxExplanation}) {
  final opts = q.displayOptions;
  String letter(int i) => String.fromCharCode(65 + i);
  String text(Option o) => o.figureOnly ? '(a picture)' : o.value;
  String named(Iterable<int> labels) => [
    for (final (i, o) in opts.indexed)
      if (labels.contains(o.label)) '(${letter(i)}) ${text(o)}',
  ].join('; ');
  final nat = q.type == QuestionType.nat || q.isWritten;
  final picked = {?a?.selectedOptionLabel, ...?a?.selectedOptionLabels};
  final mine = nat ? (a?.enteredAnswer ?? '') : named(picked);
  final r = q.answerRange;
  final right = nat
      ? (r != null ? (r.min == r.max ? '${r.min}' : '${r.min} to ${r.max}') : q.answerValue ?? '')
      : named({?q.answerLabel, ...?q.answerLabels});
  final why = [
    for (final l in picked)
      if (l != q.answerLabel && !(q.answerLabels ?? const []).contains(l)) ?q.feedbackFor(l),
  ].join(' ');
  var expl = q.explanation;
  if (maxExplanation != null && expl.length > maxExplanation) {
    expl = maxExplanation == 0 ? '' : '${expl.substring(0, maxExplanation)}...';
  }
  final skipped = mine.isEmpty;
  return [
    skipped
        ? "I'm a student and I couldn't answer this practice question. Explain in simple steps how to solve it."
        : q.isWritten
        ? "I'm a student. Mark my written answer to this exam question step by step against the official marking scheme below, then tell me the one thing that would win me the most marks."
        : "I'm a student and I got this practice question wrong. Explain in simple steps why my answer is wrong and why the correct answer is right.",
    'Then give me one similar question to try, and wait for my answer.',
    if (_langNames[lang] != null) 'Reply in ${_langNames[lang]}.',
    '\nTopic: ${q.topic}',
    'Question: ${q.question}',
    if (q.stemImages.isNotEmpty) '(The question has a picture. Ask me for a screenshot if you need it.)',
    if (!nat) ...['Options:', for (final (i, o) in opts.indexed) '(${letter(i)}) ${text(o)}'],
    '\nMy answer: ${skipped ? 'I skipped it' : mine}',
    if (right.isNotEmpty) 'Correct answer: $right',
    if (why.isNotEmpty) 'Common mistake behind my answer: $why',
    if (expl.isNotEmpty) '\n${q.isWritten ? 'Official marking scheme (marks for each step in bold)' : 'Explanation I was given'}: $expl',
  ].join('\n');
}

/// The link with the prompt in it; a long explanation is shortened first (very long links are refused).
Uri otherAiUrl(OtherAi ai, Question q, UserAnswer? a, {String lang = 'en'}) {
  final base = Uri.parse(ai.url);
  if (!ai.prefill) return base;
  for (final max in [null, 1500, 600, 0]) {
    final u = base.replace(
      queryParameters: {'q': otherAiPrompt(q, a, lang: lang, maxExplanation: max)},
    );
    if (u.toString().length <= 6000) return u;
  }
  return base;
}

class AskOtherAi extends StatelessWidget {
  const AskOtherAi({super.key, required this.question, required this.answer, required this.lang});

  final Question question;
  final UserAnswer? answer;
  final String lang;

  void _say(BuildContext context, String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _open(BuildContext context, OtherAi ai) async {
    // always copied too: Gemini takes no prompt from a link, and the others may open empty when signed out
    await Clipboard.setData(ClipboardData(text: otherAiPrompt(question, answer, lang: lang)));
    if (context.mounted) _say(context, tr('Question copied. If {app} opens empty, paste it there.', {'app': ai.label}));
    // Gemini opens empty, so a notification drops down over it (user request 2026-12-23); if notifications are
    // off, Android's short message instead.
    final paste = tr('Your question is copied. Press and hold the message box, then tap Paste.');
    final nudge = !ai.prefill && await StreakReminders.instance.canNudgePaste();
    if (!ai.prefill && !nudge) await showToast(paste);
    try {
      final ok = await launchUrl(otherAiUrl(ai, question, answer, lang: lang), mode: LaunchMode.externalApplication);
      if (!ok) throw Exception('not opened');
      if (nudge) {
        await Future<void>.delayed(const Duration(milliseconds: 800)); // once the other app is on screen
        await StreakReminders.instance.nudgePaste(
          title: tr('Paste it in {app}', {'app': ai.label}),
          body: paste,
          url: ai.url,
        );
      }
    } catch (_) {
      if (context.mounted) _say(context, tr("Couldn't open {app}. The question is copied.", {'app': ai.label}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      key: const Key('ask-other-ai'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('Still stuck? Ask your own AI app'),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final ai in OtherAi.values)
                OutlinedButton.icon(
                  key: Key('ask-${ai.name}'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), // side by side, not full width
                  onPressed: () => _open(context, ai),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text(ai.label),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${tr("It gets this question, your answer and the explanation. These apps have their own rules: under 18, use them with a parent's permission, and don't share personal details.")} ${tr('Claude is for adults (18+), so open it with a parent.')}',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
