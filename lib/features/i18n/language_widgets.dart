import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/api_client.dart';
import '../../core/ui/feedback.dart';
import 'languages.dart';
import 'question_texts.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// Translate icon + current language; opens a menu of the enabled languages. Used on the review page
/// (explanations, hints) and in the tutor (conversation). Plan: docs/i18n.md → Decisions.
class LanguageButton extends ConsumerWidget {
  const LanguageButton({super.key, required this.current, required this.onSelected, this.tooltip = 'Language'});

  final String current;
  final ValueChanged<String> onSelected;
  final String tooltip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(languagesProvider).value ?? const [english];
    final cur = languageOf(all, current);
    final cs = Theme.of(context).colorScheme;
    return PopupMenuButton<String>(
      key: const Key('language-button'),
      tooltip: tooltip,
      initialValue: cur.code,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final l in all)
          CheckedPopupMenuItem<String>(
            value: l.code,
            checked: l.code == cur.code,
            child: Text(l.native),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.translate_rounded, size: 20, color: cs.onSurface),
            const SizedBox(width: 4),
            Text(cur.short, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

/// After switching a language on one screen: "Explanations in Hinglish · Make this my default".
void offerMakeDefault(BuildContext context, WidgetRef ref, LangSurface surface, String code, String what) {
  final prefs = ref.read(prefsProvider.notifier);
  if (prefs.langFor(surface) == code) return;
  final l = languageOf(ref.read(languagesProvider).value, code);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(tr('{what} in {p0}', {'what': what, 'p0': l.nativeShort})),
        // A SnackBar with an action stays until dismissed by default (Flutter 3.29+); this is a hint, let it go.
        persist: false,
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: tr('Make this my default'),
          onPressed: () async {
            try {
              await prefs.save({surface.key: code});
            } catch (e) {
              if (context.mounted) showError(context, e);
            }
          },
        ),
      ),
    );
}

/// The amber "AI-translated" pill on translations of official papers. Tap → what "lost in translation" means,
/// in the reader's language, with "Show original" and "Report translation".
class AiTranslatedBadge extends ConsumerWidget {
  const AiTranslatedBadge({super.key, required this.lang, required this.onShowOriginal, this.onReport});

  final String lang;
  final VoidCallback onShowOriginal;
  final VoidCallback? onReport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = languageOf(ref.watch(languagesProvider).value, lang);
    final d = {...english.disclaimer, ...l.disclaimer};
    final amber = Colors.amber.shade700;
    return InkWell(
      key: const Key('ai-translated-badge'),
      borderRadius: BorderRadius.circular(20),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.translate_rounded, color: amber),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(d['title']!, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(d['body']!, style: const TextStyle(fontSize: 15, height: 1.45)),
                const SizedBox(height: 16),
                FilledButton.tonal(
                  onPressed: () {
                    Navigator.pop(ctx);
                    onShowOriginal();
                  },
                  child: Text(d['show_original']!),
                ),
                if (onReport != null) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      onReport!();
                    },
                    child: Text(d['report']!),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: amber.withValues(alpha: 0.15),
          border: Border.all(color: amber.withValues(alpha: 0.6)),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.translate_rounded, size: 13, color: amber),
            const SizedBox(width: 4),
            Text(d['badge']!, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: amber)),
          ],
        ),
      ),
    );
  }
}

/// "Report translation" with an optional note.
Future<void> showReportTranslation(
  BuildContext context,
  WidgetRef ref, {
  required String entityId,
  required String lang,
  String? field,
}) async {
  final note = TextEditingController();
  final l = languageOf(ref.read(languagesProvider).value, lang);
  final send = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text({...english.disclaimer, ...l.disclaimer}['report']!),
      content: TextField(
        key: const Key('report-note'),
        controller: note,
        maxLength: 500,
        maxLines: 3,
        decoration: InputDecoration(hintText: tr('What is wrong? (optional)')),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Send'))),
      ],
    ),
  );
  if (send != true || !context.mounted) return;
  try {
    await reportTranslation(ref.read(apiProvider), entityId, lang, field: field, note: note.text);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Thanks! We will check it.'))));
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}
