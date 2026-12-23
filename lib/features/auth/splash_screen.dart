import 'package:flutter/material.dart';

import '../../core/ui/bouncer.dart';
import 'brand_mark.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  // Same mark, size and place as the Android 12+ system splash, so the hand-off doesn't jump; the ball bounces below it.
  Widget build(BuildContext context) => const Scaffold(
    body: Stack(
      children: [
        Center(child: BrandSymbol(size: 130)),
        Align(alignment: Alignment(0, 0.5), child: SizedBox(height: 120, child: Bouncer())),
      ],
    ),
  );
}
