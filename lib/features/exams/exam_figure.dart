import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'engine/engine.dart';

/// A question or option image (scanned diagrams, "which graph" options) on white, since most are black line art.
class ExamFigure extends StatelessWidget {
  const ExamFigure(this.path, {super.key, this.height = 240});

  final String path;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: ColoredBox(
      color: Colors.white,
      child: CachedNetworkImage(
        imageUrl: resolveImagePath(path),
        fit: BoxFit.contain,
        height: height,
        placeholder: (_, _) => SizedBox(height: height),
        errorWidget: (_, _, _) => SizedBox(
          height: 48,
          child: Center(child: Icon(Icons.broken_image_outlined, color: Colors.grey.shade600)),
        ),
      ),
    ),
  );
}
