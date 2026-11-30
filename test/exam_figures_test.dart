import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/exams/engine/engine.dart';

void main() {
  test('past-paper stem figures: image_path first, no duplicates, option figures excluded', () {
    final q = Question({
      'id': 'gate_2025_q5',
      'type': 'MCQ',
      'question': 'Which figure?',
      'image_path': 'https://b/pyq/f1.png',
      'figures': [
        {'url': 'https://b/pyq/f1.png', 'where': 'stem'},
        {'url': 'https://b/pyq/f2.png', 'where': 'stem'},
        {'url': 'https://b/pyq/f3.png', 'where': 'option:A'},
        {'url': 'https://b/pyq/f4.png'},
      ],
    });
    expect(q.stemImages, ['https://b/pyq/f1.png', 'https://b/pyq/f2.png', 'https://b/pyq/f4.png']);
    expect(Question({'id': 'x', 'type': 'MCQ', 'question': 'q'}).stemImages, isEmpty);
  });

  test('figure-only options hide their "(figure)" placeholder text', () {
    final opts = Question({
      'id': 'gate_2025_q10',
      'type': 'MCQ',
      'question': 'Which shape?',
      'options': [
        {'label': 1, 'value': '(figure)', 'figure_url': 'https://b/a.png'},
        {'label': 2, 'value': 'Curve with a peak', 'figure_url': 'https://b/b.png'},
        {'label': 3, 'value': '(figure)'},
      ],
    }).options;
    expect(opts.map((o) => o.figureOnly), [true, false, false]);
    expect(opts[0].figureUrl, 'https://b/a.png');
  });
}
