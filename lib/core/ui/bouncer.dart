import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/tr.dart';

List<String> get _lines => [
  tr('Sharpening the pencils…'),
  tr('Asking Newton for a second opinion…'),
  tr('Carrying the one…'),
  tr('Balancing the equation…'),
  tr('Finding the missing minus sign…'),
  tr('Checking the units…'),
  tr('Dropping the constant of integration… no, wait.'),
  tr('Letting x be patient…'),
];

/// A page-sized wait, the same as the website's: a ball bouncing with constant acceleration, and after a moment a
/// line to smile at. Small waits (buttons, list ends) keep the ordinary spinner. Still when animations are off.
class Bouncer extends StatefulWidget {
  const Bouncer({super.key, this.words = true});
  final bool words;

  @override
  State<Bouncer> createState() => _BouncerState();
}

class _BouncerState extends State<Bouncer> with SingleTickerProviderStateMixin {
  static const _bounce = Duration(milliseconds: 950);
  late final _c = AnimationController(vsync: this, duration: _bounce);
  final _first = math.Random().nextInt(_lines.length);
  int _count = -1; // -1: no words yet (most waits end before you could read one)

  @override
  void initState() {
    super.initState();
    _c.addListener(() {
      final ms = _c.lastElapsedDuration?.inMilliseconds ?? 0;
      final n = ms < 900 ? -1 : (ms - 900) ~/ 3200;
      if (widget.words && n != _count) setState(() => _count = n);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 0.25;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Semantics(
        label: tr('Loading…'),
        child: ExcludeSemantics(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RepaintBoundary(
                  child: CustomPaint(size: const Size(72, 76), painter: BallPainter(_c, cs.primary, cs.onSurface)),
                ),
                if (widget.words) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 24,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: Text(
                        _count < 0 ? '' : _lines[(_first + _count) % _lines.length],
                        key: ValueKey(_count),
                        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The ball at time [t] (0 and 1 = on the ground): a parabola, squashed for an instant when it lands.
class BallPainter extends CustomPainter {
  BallPainter(this.t, this.color, this.shadow) : super(repaint: t);
  final Animation<double> t;
  final Color color;
  final Color shadow;

  @override
  void paint(Canvas canvas, Size size) {
    const r = 11.0;
    final x = size.width / 2, ground = size.height - 6;
    final h = 4 * t.value * (1 - t.value); // 0 on the ground, 1 at the top
    final land = math.max(0.0, 1 - math.min(t.value, 1 - t.value) / 0.07);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(x, ground + 2), width: 30 - 16 * h, height: 5 - 2 * h),
      Paint()..color = shadow.withValues(alpha: 0.36 - 0.24 * h),
    );
    canvas
      ..save()
      ..translate(x, ground - h * (size.height - 6 - 2 * r))
      ..scale(1 + 0.22 * land, 1 - 0.24 * land);
    final ball = Rect.fromCircle(center: const Offset(0, -r), radius: r);
    canvas
      ..drawOval(ball, Paint()..color = color)
      ..drawOval(
        ball,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.3, -0.4),
            radius: 0.5,
            colors: [Color(0x88FFFFFF), Color(0x00FFFFFF)],
          ).createShader(ball),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(BallPainter old) => old.color != color || old.shadow != shadow || old.t != t;
}
