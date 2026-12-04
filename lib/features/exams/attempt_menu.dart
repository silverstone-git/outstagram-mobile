import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:outstagram/core/l10n/tr.dart';

/// Long-pressed attempt: the row stays where it is and lifts over a blurred screen while a
/// Delete button slides out below it (the same backdrop as the equation menu). Tapping
/// anywhere else slides it back. Completes with true when Delete was pressed.
/// [within] is the list's area on screen, so the button never lands on the app bar or nav bar.
Future<bool> showAttemptMenu(
  BuildContext context, {
  required Rect rect,
  required Rect within,
  required Widget tile,
}) async {
  HapticFeedback.mediumImpact();
  final deleted = await Navigator.of(context, rootNavigator: true).push<bool>(
    _AttemptMenuRoute(rect: rect, within: within, tile: tile),
  );
  return deleted ?? false;
}

class _AttemptMenuRoute extends PopupRoute<bool> {
  _AttemptMenuRoute({required this.rect, required this.within, required this.tile});

  final Rect rect;
  final Rect within;
  final Widget tile;

  @override
  Color? get barrierColor => null; // the blurred backdrop below is the barrier

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => tr('Close');

  @override
  Duration get transitionDuration => const Duration(milliseconds: 240);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      _AttemptMenu(rect: rect, within: within, tile: tile, animation: animation);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => Stack(
    fit: StackFit.expand,
    children: [
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).pop(false),
        child: AnimatedBuilder(
          animation: animation,
          builder: (_, _) => BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 14 * animation.value, sigmaY: 14 * animation.value),
            child: ColoredBox(color: Colors.black.withValues(alpha: 0.5 * animation.value)),
          ),
        ),
      ),
      child,
    ],
  );
}

class _AttemptMenu extends StatelessWidget {
  const _AttemptMenu({required this.rect, required this.within, required this.tile, required this.animation});

  final Rect rect;
  final Rect within;
  final Widget tile;
  final Animation<double> animation;

  static const _gap = 10.0;
  static const _buttonHeight = 56.0;
  static const _edge = 8.0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final h = MediaQuery.sizeOf(context).height;
    final lift = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    final slide = CurvedAnimation(
      parent: animation,
      curve: const Interval(0.35, 1, curve: Curves.easeOutCubic),
      reverseCurve: Curves.easeInCubic,
    );
    // Below the row when it fits, above it when the row sits near the bottom edge.
    final under = within.bottom - rect.bottom - _edge >= _buttonHeight + _gap;
    return Stack(
      children: [
        Positioned.fromRect(
          rect: rect,
          child: FadeTransition(
            opacity: lift,
            child: ScaleTransition(
              scale: Tween(begin: 0.97, end: 1.0).animate(lift),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {}, // the lifted row itself stays put; tap away to close
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: cs.primary.withValues(alpha: 0.5)),
                    boxShadow: [
                      BoxShadow(color: cs.primary.withValues(alpha: 0.22), blurRadius: 28, spreadRadius: 1),
                      const BoxShadow(color: Colors.black54, blurRadius: 26, offset: Offset(0, 10)),
                    ],
                  ),
                  child: Material(type: MaterialType.transparency, child: tile),
                ),
              ),
            ),
          ),
        ),
        // No fixed height here: SizeTransition sizes the button itself, so it grows out of the row.
        Positioned(
          left: rect.left + 6,
          width: rect.width - 12,
          top: under ? rect.bottom + _gap : null,
          bottom: under ? null : h - rect.top + _gap,
          child: SizeTransition(
            sizeFactor: slide,
            alignment: under ? Alignment.topCenter : Alignment.bottomCenter,
            child: SizedBox(
              height: _buttonHeight,
              child: Material(
                color: cs.error,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    HapticFeedback.mediumImpact();
                    Navigator.of(context).pop(true);
                  },
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.delete_outline_rounded, size: 20, color: cs.onError),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              tr('Delete attempt'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: cs.onError, fontWeight: FontWeight.w800, fontSize: 15),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
