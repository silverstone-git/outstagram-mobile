import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ui/feedback.dart';
import '../../core/l10n/tr.dart';
import 'languages.dart';

/// Account → Languages: the main language and per-surface defaults, saved to the account (web too).
/// "Same as main" removes the surface's own default.
class LanguagesCard extends ConsumerWidget {
  const LanguagesCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(languagesProvider).value ?? const [english];
    final prefs = ref.watch(prefsProvider);
    final cs = Theme.of(context).colorScheme;

    Future<void> save(Map<String, dynamic> patch) async {
      try {
        await ref.read(prefsProvider.notifier).save(patch);
      } catch (e) {
        if (context.mounted) showError(context, e);
      }
    }

    Widget row(String title, String subtitle, String key, {required bool main}) {
      final value = prefs[key] as String?;
      return ListTile(
        title: Text(title),
        subtitle: Text(subtitle, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        trailing: SizedBox(
          width: 132,
          child: DropdownButton<String?>(
            key: Key('lang-$key'),
            isExpanded: true,
            value: main ? (value ?? 'en') : value,
            underline: const SizedBox.shrink(),
            onChanged: (v) => save({key: v}),
            // the closed button shows the short native name; the open menu has room for the full one
            selectedItemBuilder: (_) => [
              if (!main) Text(tr('Same as main'), overflow: TextOverflow.ellipsis),
              for (final l in all) Text(l.nativeShort, overflow: TextOverflow.ellipsis),
            ],
            items: [
              if (!main) DropdownMenuItem<String?>(value: null, child: Text(tr('Same as main'))),
              for (final l in all) DropdownMenuItem<String?>(value: l.code, child: Text(l.native)),
            ],
          ),
        ),
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
            child: Row(
              children: [
                Icon(Icons.translate_rounded, color: cs.primary),
                const SizedBox(width: 10),
                Text(tr('Languages'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              ],
            ),
          ),
          row(tr('Language'), tr('The app, questions, explanations and the AI tutor'), 'lang', main: true),
          const Divider(height: 1),
          row(tr('App text'), tr('Buttons, menus and messages'), 'ui_lang', main: false),
          const Divider(height: 1),
          row(tr('Exams'), tr('Questions and options while you take an exam'), 'exam_lang', main: false),
          const Divider(height: 1),
          row(tr('Explanations and hints'), tr('On the review page'), 'explain_lang', main: false),
          const Divider(height: 1),
          row(tr('AI tutor'), tr('The language the tutor answers in'), 'tutor_lang', main: false),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            child: Text(
              tr('Saved to your account, so the website uses them too. Translations are made by AI; anything not translated yet is shown in English.'),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}
