import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/offline/figure_cache.dart';

/// A question or option image (scanned diagrams, "which graph" options) on white, since most are black line art.
/// Forge figures are SVG (`/forge/fig/<id>.svg`, ink drawn in `currentColor`): those are asked for in a dark ink
/// (`?color=`) and drawn with flutter_svg; everything else is a raster. Both go through [FigureCache], so a figure
/// seen once (or prefetched with a pack/exam) shows offline.
class ExamFigure extends StatelessWidget {
  const ExamFigure(this.path, {super.key, this.height = 240});

  final String path;
  final double height;

  static bool isSvg(String url) => FigureCache.isSvg(url);
  static String inked(String url) => FigureCache.inked(url);

  @override
  Widget build(BuildContext context) {
    final url = FigureCache.urlFor(path);
    final broken = SizedBox(
      height: 48,
      child: Center(child: Icon(Icons.broken_image_outlined, color: Colors.grey.shade600)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: Colors.white,
        child: isSvg(url)
            ? Padding(padding: const EdgeInsets.all(8), child: _CachedSvg(url, height: height - 16, broken: broken))
            : CachedNetworkImage(
                imageUrl: url,
                cacheManager: FigureCache.manager,
                fit: BoxFit.contain,
                height: height,
                placeholder: (_, _) => SizedBox(height: height),
                errorWidget: (_, _, _) => broken,
              ),
      ),
    );
  }
}

class _CachedSvg extends StatefulWidget {
  const _CachedSvg(this.url, {required this.height, required this.broken});

  final String url;
  final double height;
  final Widget broken;

  @override
  State<_CachedSvg> createState() => _CachedSvgState();
}

class _CachedSvgState extends State<_CachedSvg> {
  late Future<File> _file = FigureCache.file(widget.url);

  @override
  void didUpdateWidget(_CachedSvg old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _file = FigureCache.file(widget.url);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<File>(
    future: _file,
    builder: (_, snap) {
      if (snap.hasError) return widget.broken;
      final f = snap.data;
      if (f == null) return SizedBox(height: widget.height);
      return SvgPicture.file(
        f,
        height: widget.height,
        fit: BoxFit.contain,
        placeholderBuilder: (_) => SizedBox(height: widget.height),
        errorBuilder: (_, _, _) => widget.broken,
      );
    },
  );
}
