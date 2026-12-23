import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/l10n/tr.dart';
import '../../core/ui/bouncer.dart';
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
    setState(() => _step = 2);
  });

  void _go() => context.canPop() ? context.pop() : context.go('/exams');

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

    Widget header(String says) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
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
          Center(
            child: _Guide(at: _step == 0 ? 0 : (_track == null ? 1 : 2), says: says),
          ),
        ],
      ),
    );

    // the question scrolls with its answers, so short phones keep room for the list
    Widget intro(String title, String sub) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            sub,
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );

    if (_step == 2) return _AllSet(onGo: _go);

    final List<Widget> body;
    final Widget button;
    if (_step == 0) {
      final all = ref.watch(languagesProvider).value ?? const [english];
      final suggested = ref.watch(languageSuggestionsProvider).value ?? const <String>[];
      final first = [english, for (final c in suggested) ...all.where((l) => l.code == c && c != 'en')];
      final rest = all.where((l) => !first.any((f) => f.code == l.code));
      body = [
        header(_hello[_lang] ?? _hello['en']!),
        Expanded(
          child: RadioGroup<String>(
            groupValue: _lang,
            onChanged: (v) => setState(() => _lang = v ?? 'en'),
            child: ListView(
              key: const Key('welcome-languages'),
              children: [
                intro(
                  tr('Which language do you want to study in?'),
                  tr('Questions, explanations and the AI tutor use it. Anything not translated yet stays in English.'),
                ),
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
        header(_cheer(_track)),
        Expanded(
          child: RadioGroup<String>(
            groupValue: _track,
            onChanged: (v) => setState(() => _track = v),
            child: ListView(
              key: const Key('welcome-tracks'),
              children: [
                intro(
                  tr('What are you preparing for?'),
                  tr(
                    'We pick your practice, mock tests, past papers and daily review from this. You can change it later in Exams.',
                  ),
                ),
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

/// Hello in each language (a proper greeting, so not in the catalog).
const _hello = {
  'en': 'Hello!',
  'hi': 'नमस्ते!',
  'hi-Latn': 'Namaste!',
  'ml': 'നമസ്കാരം!',
  'ta': 'வணக்கம்!',
  'te': 'నమస్కారం!',
  'bn': 'নমস্কার!',
  'es': '¡Hola!',
  'fr': 'Bonjour !',
  'zh-Hans': '你好！',
};

/// What the ball says once an exam is picked.
String _cheer(String? track) {
  if (track == null || track.isEmpty) return tr('Nice! Now pick your goal.');
  if (track.startsWith('school_class')) return tr("Great pick! Let's make it fun.");
  if (track.startsWith('cbse')) return tr('Boards, here we come!');
  if (track == 'pg_physics') return tr('Bold choice. Bring coffee.');
  return tr("Big goal. Small steps. Let's go!");
}

/// The guide on top of each step (same as the website's): the ball hops along the path and talks.
class _Guide extends StatelessWidget {
  const _Guide({required this.at, required this.says});
  final int at;
  final String says;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final still = MediaQuery.disableAnimationsOf(context);
    return Column(
      children: [
        TweenAnimationBuilder<double>(
          key: ValueKey(says),
          tween: Tween(begin: still ? 1 : 0.8, end: 1),
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOutBack,
          builder: (_, v, child) => Transform.scale(scale: v, child: child),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
            decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(20)),
            child: Text(
              says,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 4),
        TweenAnimationBuilder<double>(
          tween: Tween(end: at.toDouble()),
          duration: Duration(milliseconds: still ? 0 : 550),
          builder: (_, v, _) => CustomPaint(size: const Size(190, 52), painter: _PathPainter(v, cs)),
        ),
      ],
    );
  }
}

class _PathPainter extends CustomPainter {
  _PathPainter(this.at, this.cs);
  final double at; // 0..2; between whole numbers the ball is in the air
  final ColorScheme cs;

  @override
  void paint(Canvas canvas, Size size) {
    const edge = 10.0;
    final gap = (size.width - 2 * edge) / 2, y = size.height - 6;
    canvas.drawLine(
      Offset(edge, y),
      Offset(size.width - edge, y),
      Paint()
        ..color = cs.outlineVariant
        ..strokeWidth = 2,
    );
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(
        Offset(edge + i * gap, y),
        4,
        Paint()..color = i <= at + 0.01 ? cs.primary : cs.onSurfaceVariant,
      );
    }
    final f = at - at.floorToDouble();
    canvas.drawCircle(Offset(edge + at * gap, y - 13 - 4 * f * (1 - f) * 22), 9, Paint()..color = cs.primary);
  }

  @override
  bool shouldRepaint(_PathPainter old) => old.at != at || old.cs != cs;
}

/// The last screen: saved, a little confetti, one button.
class _AllSet extends StatelessWidget {
  const _AllSet({required this.onGo});
  final VoidCallback onGo;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onGo();
      },
      child: Scaffold(
        body: Stack(
          children: [
            if (!MediaQuery.disableAnimationsOf(context))
              Positioned.fill(
                child: IgnorePointer(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 2600),
                    builder: (_, v, _) => CustomPaint(painter: _ConfettiPainter(v)),
                  ),
                ),
              ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Spacer(),
                    const SizedBox(height: 110, child: Bouncer(words: false)),
                    const SizedBox(height: 28),
                    Text(
                      tr("You're all set!"),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      tr("Get things wrong, find out why, get them right. That's the whole trick."),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 16, height: 1.4),
                    ),
                    const Spacer(flex: 2),
                    FilledButton(key: const Key('welcome-go'), onPressed: onGo, child: Text(tr("Let's go"))),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.t);
  final double t;
  static const _colors = [
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFF3B82F6),
    Color(0xFFEC4899),
    Color(0xFF8B5CF6),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(7); // the same bits on every frame
    for (var i = 0; i < 44; i++) {
      final x = rnd.nextDouble(),
          late = rnd.nextDouble() * 0.35,
          speed = 0.9 + rnd.nextDouble() * 0.6,
          spin = rnd.nextDouble() * 9;
      final u = (t - late) * speed;
      if (u <= 0) continue;
      canvas
        ..save()
        ..translate(x * size.width + math.sin(u * 9 + i) * 10, -20 + (0.35 * u + 1.1 * u * u) * (size.height + 40))
        ..rotate(spin + u * 8)
        ..drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-4, -6, 8, 12), const Radius.circular(2)),
          Paint()..color = _colors[i % _colors.length],
        )
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => old.t != t;
}
