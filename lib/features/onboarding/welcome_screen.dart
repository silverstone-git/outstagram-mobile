import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/l10n/tr.dart';
import '../../core/ui/feedback.dart';
import '../exams/tracks.dart';
import '../i18n/language_picker.dart' show languageSuggestionsProvider;
import '../i18n/languages.dart';

/// First sign-in steps, the same as the website's: 1. language, 2. the exam you prepare for. Shown once per
/// account (synced `onboarded` preference), so an account set up on the web isn't asked again here.
/// The first-launch language picker (before sign-in) still runs; its choice is preselected here.
class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  int _step = 0;
  String? _lang;
  String? _track;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // The list is loaded once at startup and falls back to English alone when that fetch fails (QA 2026-12-14:
    // the screen offered only English). Ask again here.
    Future.microtask(() async {
      final now = await ref.read(languagesProvider.future);
      if (mounted && now.length <= 1) ref.invalidate(languagesProvider);
    });
  }

  Future<void> _save(Map<String, dynamic> patch, VoidCallback then) async {
    setState(() => _busy = true);
    try {
      await ref.read(prefsProvider.notifier).save(patch);
      then();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _nextFromLanguage() async {
    final lang = _lang ?? 'en';
    await ref.read(uiLangProvider.notifier).set(lang);
    await _save({'lang': lang}, () => setState(() => _step = 1));
  }

  Future<void> _finish() => _save({'exam_track': _track, 'onboarded': true}, () {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr("You're all set. Happy studying!"))));
    context.canPop() ? context.pop() : context.go('/exams');
  });

  /// Every step can be skipped (user decision 2026-12-14): the language stays as it is, and no exam means
  /// Exams asks again later ("What are you preparing for?").
  void _skip() => _step == 0 ? setState(() => _step = 1) : _save({'onboarded': true}, _done);

  void _done() {
    if (!mounted) return;
    context.canPop() ? context.pop() : context.go('/feed');
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(prefsProvider);
    _lang ??= '${prefs['lang'] ?? 'en'}';
    _track ??= prefs['exam_track'] as String?;
    final cs = Theme.of(context).colorScheme;

    Widget header(IconData icon, String title, String sub) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Step {n} of 2', {'n': _step + 1}),
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                ),
              ),
              TextButton(key: const Key('welcome-skip'), onPressed: _busy ? null : _skip, child: Text(tr('Skip'))),
            ],
          ),
          Icon(icon, color: cs.primary, size: 32),
          const SizedBox(height: 12),
          Text(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(sub, style: TextStyle(color: cs.onSurfaceVariant)),
        ],
      ),
    );

    final List<Widget> body;
    final Widget button;
    if (_step == 0) {
      final all = ref.watch(languagesProvider).value ?? const [english];
      final suggested = ref.watch(languageSuggestionsProvider).value ?? const <String>[];
      final first = [english, for (final c in suggested) ...all.where((l) => l.code == c && c != 'en')];
      final rest = all.where((l) => !first.any((f) => f.code == l.code));
      body = [
        header(
          Icons.translate_rounded,
          tr('Which language do you want to study in?'),
          tr('Questions, explanations and the AI tutor use it. Anything not translated yet stays in English.'),
        ),
        Expanded(
          child: RadioGroup<String>(
            groupValue: _lang,
            onChanged: (v) => setState(() => _lang = v ?? 'en'),
            child: ListView(
              key: const Key('welcome-languages'),
              children: [
                for (final l in [...first, ...rest])
                  RadioListTile<String>(
                    key: Key('welcome-lang-${l.code}'),
                    value: l.code,
                    title: Text(l.native, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: l.native == l.name ? null : Text(l.name),
                  ),
              ],
            ),
          ),
        ),
      ];
      button = FilledButton(
        key: const Key('welcome-next'),
        onPressed: _busy ? null : _nextFromLanguage,
        child: Text(tr('Next')),
      );
    } else {
      body = [
        header(
          Icons.school_rounded,
          tr('What are you preparing for?'),
          tr(
            'We pick your practice, mock tests, past papers and daily review from this. You can change it later in Exams.',
          ),
        ),
        Expanded(
          child: RadioGroup<String>(
            groupValue: _track,
            onChanged: (v) => setState(() => _track = v),
            child: ListView(
              key: const Key('welcome-tracks'),
              children: [
                for (final t in [...listedTracks.where((t) => t.school), ...listedTracks.where((t) => !t.school)])
                  RadioListTile<String>(
                    key: Key('welcome-track-${t.id}'),
                    value: t.id,
                    enabled: !t.soon,
                    title: Text(t.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(t.blurb),
                    secondary: t.soon ? Text(tr('Coming soon')) : null,
                  ),
              ],
            ),
          ),
        ),
      ];
      button = Row(
        children: [
          TextButton(onPressed: _busy ? null : () => setState(() => _step = 0), child: Text(tr('Back'))),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton(
              key: const Key('welcome-finish'),
              onPressed: _busy || _track == null ? null : _finish,
              child: Text(tr('Start studying')),
            ),
          ),
        ],
      );
    }

    return PopScope(
      canPop: false, // both steps are needed; BACK goes to the language step, not out
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step == 1) setState(() => _step = 0);
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...body,
              Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), child: button),
            ],
          ),
        ),
      ),
    );
  }
}
