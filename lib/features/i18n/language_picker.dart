import 'dart:ui' show PlatformDispatcher;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/tr.dart';
import '../../core/net/api_client.dart';
import 'languages.dart';

const _chosenKey = 'ui_lang_chosen';

/// Languages to suggest under English: from the phone's languages and the server's guess from the network
/// country (`GET /languages/suggest`: Accept-Language + CF-IPCountry). Never fails.
final languageSuggestionsProvider = FutureProvider<List<String>>((ref) async {
  final tags = [for (final l in PlatformDispatcher.instance.locales) l.toLanguageTag()];
  try {
    final r = await ref
        .read(apiProvider)
        .dio
        .get<Map<String, dynamic>>(
          '/languages/suggest',
          options: Options(headers: {'Accept-Language': tags.join(',')}),
        );
    return [for (final c in (r.data?['suggested'] as List? ?? const [])) '$c'];
  } catch (_) {
    return const [];
  }
});

/// Shows the language picker the first time the app opens (docs/i18n.md Phase 3: English preselected, the
/// suggestions below it), then [child]. The choice applies at once and is saved to the account after sign-in.
class FirstRunLanguageGate extends ConsumerStatefulWidget {
  const FirstRunLanguageGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<FirstRunLanguageGate> createState() => _FirstRunLanguageGateState();
}

class _FirstRunLanguageGateState extends ConsumerState<FirstRunLanguageGate> {
  bool? _chosen;
  String _pick = 'en';

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((sp) {
      if (mounted) setState(() => _chosen = sp.getBool(_chosenKey) ?? false);
    });
  }

  Future<void> _continue() async {
    await ref.read(uiLangProvider.notifier).set(_pick);
    await ref.read(prefsProvider.notifier).save({'lang': _pick}).catchError((_) {}); // local until sign-in
    (await SharedPreferences.getInstance()).setBool(_chosenKey, true);
    if (mounted) setState(() => _chosen = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_chosen == null) return const Scaffold(body: SizedBox.shrink());
    if (_chosen!) return widget.child;
    final loading = ref.watch(languagesProvider).isLoading;
    final all = ref.watch(languagesProvider).value ?? const [english];
    final suggested = ref.watch(languageSuggestionsProvider).value ?? const [];
    final cs = Theme.of(context).colorScheme;
    final first = [english, for (final c in suggested) ...all.where((l) => l.code == c)];
    final rest = all.where((l) => !first.any((f) => f.code == l.code)).toList();

    Widget tile(Language l) => RadioListTile<String>(
      key: Key('pick-${l.code}'),
      value: l.code,
      title: Text(l.native, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: l.native == l.name ? null : Text(l.name),
    );

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 28, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.translate_rounded, color: cs.primary, size: 32),
                  const SizedBox(height: 12),
                  Text(tr('Choose your language'), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(
                    tr('For the app, questions, explanations and the AI tutor. You can change it any time in Account.'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Expanded(
              child: RadioGroup<String>(
                groupValue: _pick,
                onChanged: (v) => setState(() => _pick = v ?? 'en'),
                child: ListView(
                  children: [
                    for (final l in first) tile(l),
                    if (loading)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    if (rest.isNotEmpty) ...[
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                        child: Text(tr('More languages'), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
                      ),
                      for (final l in rest) tile(l),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: FilledButton(
                key: const Key('language-continue'),
                onPressed: _continue,
                child: Text(tr('Continue')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
