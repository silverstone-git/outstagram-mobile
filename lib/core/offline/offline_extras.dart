import 'package:flutter/foundation.dart';

import '../../features/exams/engine/engine.dart';
import 'figure_cache.dart';

/// What saving questions for offline use brings along: their figures ([FigureCache]) and their translations in the
/// user's exam and explanation languages ([translate], set by the signed-in shell). Packs, papers, the pop-quiz
/// stash, past attempts and a just-started exam all call [keep], so none of them needs the network later.
abstract final class OfflineExtras {
  static Future<void> Function(List<String> ids)? translate;

  static Future<void> keep(Iterable<Question> questions) async {
    final qs = questions.toList();
    if (qs.isEmpty) return;
    try {
      await FigureCache.prefetch(qs);
      await translate?.call([for (final q in qs) q.id]);
    } catch (e) {
      debugPrint('offline extras: $e');
    }
  }

  static List<Question> ofConfig(ExamConfig c) => [
    for (final s in c.sections ?? const <ExamSection>[]) ...s.questions,
    ...?c.questions,
  ];
}
