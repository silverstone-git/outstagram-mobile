import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../features/exams/engine/engine.dart';

/// Question and option images, kept for a year so saved packs, papers, past attempts and an exam that loses
/// its connection halfway still show their figures offline. [ExamFigure] reads through this cache; packs and
/// exams call [prefetch] while online.
abstract final class FigureCache {
  static final manager = CacheManager(
    Config('exam_figures', stalePeriod: const Duration(days: 365), maxNrOfCacheObjects: 6000),
  );


  /// Forge figures are SVG line art drawn in `currentColor`: asked for in a dark ink so they read on white.
  static bool isSvg(String url) => Uri.tryParse(url)?.path.toLowerCase().endsWith('.svg') ?? false;
  static String inked(String url) {
    final u = Uri.parse(url);
    return u.replace(queryParameters: {...u.queryParameters, 'color': '1f2937'}).toString();
  }

  /// The URL a figure path is fetched (and cached) under.
  static String urlFor(String path) {
    final url = resolveImagePath(path);
    return isSvg(url) ? inked(url) : url;
  }

  /// Every figure of [questions] (stems and options).
  static Set<String> urlsOf(Iterable<Question> questions) => {
    for (final q in questions) ...[
      for (final img in q.stemImages) urlFor(img),
      for (final o in q.options)
        if (o.figureUrl != null && o.figureUrl!.isNotEmpty) urlFor(o.figureUrl!),
    ],
  }..removeWhere((u) => u.isEmpty || u.startsWith('data:'));

  /// Downloads the figures not cached yet, a few at a time. Failures are skipped (the figure loads when seen).
  static Future<int> prefetch(Iterable<Question> questions) async {
    final todo = <String>[];
    for (final u in urlsOf(questions)) {
      if (await manager.getFileFromCache(u) == null) todo.add(u);
    }
    var got = 0;
    for (var i = 0; i < todo.length; i += 4) {
      await Future.wait([
        for (final u in todo.skip(i).take(4))
          manager.downloadFile(u).then((_) => got++, onError: (Object e) => debugPrint('figure prefetch $u: $e')),
      ]);
    }
    return got;
  }

  /// The cached file, downloading it if needed (throws offline when it was never cached).
  static Future<File> file(String url) => manager.getSingleFile(url);
}
