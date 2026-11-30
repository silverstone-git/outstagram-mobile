import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'engine/engine.dart';

/// A question or option image (scanned diagrams, "which graph" options) on white, since most are black line art.
/// Forge figures are SVG (`/forge/fig/<id>.svg`, ink drawn in `currentColor`): those are asked for in a dark ink
/// (`?color=`) and drawn with flutter_svg; everything else is a cached raster.
class ExamFigure extends StatelessWidget {
  const ExamFigure(this.path, {super.key, this.height = 240});

  final String path;
  final double height;

  static bool isSvg(String url) => Uri.tryParse(url)?.path.toLowerCase().endsWith('.svg') ?? false;

  /// The SVG URL with a dark ink colour, so line art reads on the white figure background in either theme.
  static String inked(String url) {
    final u = Uri.parse(url);
    return u.replace(queryParameters: {...u.queryParameters, 'color': '1f2937'}).toString();
  }

  @override
  Widget build(BuildContext context) {
    final url = resolveImagePath(path);
    final broken = SizedBox(
      height: 48,
      child: Center(child: Icon(Icons.broken_image_outlined, color: Colors.grey.shade600)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: Colors.white,
        child: isSvg(url)
            ? Padding(
                padding: const EdgeInsets.all(8),
                child: SvgPicture.network(
                  inked(url),
                  height: height - 16,
                  fit: BoxFit.contain,
                  placeholderBuilder: (_) => SizedBox(height: height - 16),
                  errorBuilder: (_, _, _) => broken,
                ),
              )
            : CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.contain,
                height: height,
                placeholder: (_, _) => SizedBox(height: height),
                errorWidget: (_, _, _) => broken,
              ),
      ),
    );
  }
}
