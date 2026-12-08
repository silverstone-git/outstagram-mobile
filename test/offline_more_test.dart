import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/offline/figure_cache.dart';
import 'package:outstagram/features/exams/engine/engine.dart';
import 'package:outstagram/features/exams/offline_packs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final config = normalizeExamConfig(ExamConfig.fromJson({
    'name': 'Offline mock',
    'questions': [
      {
        'id': 'q1',
        'question': 'Pick the graph',
        'type': 'MCQ',
        'image_path': 'pyq/gate/q1.png',
        'options': [
          {'label': 1, 'value': '(figure)', 'figure_url': 'https://x.test/forge/fig/a.svg'},
          {'label': 2, 'value': 'none'},
        ],
        'answer': 1,
      },
    ],
  }));

  test('a waiting attempt shows in history, opens for review and can be dropped', () async {
    SharedPreferences.setMockInitialValues({});
    final qs = prepareQuestions(config, Random(1));
    final r = scoreExam(config, qs, {qs.first.id: const DraftAnswer(label: 1)}, {}, 0, nowMs: 60000);
    final at = DateTime.utc(2026, 12, 8, 14);
    await PendingAttempts.instance.add(null, r, 1, at);

    final rows = await PendingAttempts.instance.summaries();
    expect(rows, hasLength(1));
    expect(rows.single.id, startsWith('pending:'));
    expect(rows.single.title, 'Offline mock');
    expect(rows.single.takenAt.toUtc(), at);

    final a = await PendingAttempts.instance.find(rows.single.id);
    expect(a!.result.originalQuestions.single.id, 'q1');
    expect(await PendingAttempts.instance.find('pending:0'), isNull);

    await PendingAttempts.instance.remove(rows.single.id);
    expect(await PendingAttempts.instance.count, 0);
  });

  test('figures of a question are cached under the URLs ExamFigure asks for', () {
    final urls = FigureCache.urlsOf(prepareQuestions(config));
    expect(urls, contains(resolveImagePath('pyq/gate/q1.png')));
    expect(urls, contains('https://x.test/forge/fig/a.svg?color=1f2937')); // SVGs in dark ink
    expect(urls, hasLength(2));
  });
}
