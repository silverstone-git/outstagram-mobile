import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/tutor/models.dart';

void main() {
  test('citations of one section are grouped, numbers kept, runs collapsed', () {
    const box = ('Principles of Quantum Mechanics', '5.2. The Particle in a Box');
    final cs = [
      for (final n in [7, 9, 13, 14, 15, 16])
        n == 7
            ? Citation(n: n, doc: 'The foundations of quantum mechanics', section: 'Example 2.1')
            : Citation(n: n, doc: box.$1, section: box.$2),
      const Citation(n: 8, doc: 'The foundations of quantum mechanics', section: 'Example 2.1'),
    ];
    final g = groupCitations(cs);
    expect(g.length, 2);
    expect(g[0], ('7, 8', 'The foundations of quantum mechanics › Example 2.1'));
    expect(g[1], ('9, 13–16', 'Principles of Quantum Mechanics › 5.2. The Particle in a Box'));
  });

  test('missing numbers fall back to the position', () {
    final g = groupCitations(const [Citation(doc: 'A'), Citation(doc: 'B'), Citation(doc: 'A')]);
    expect(g, [('1, 3', 'A'), ('2', 'B')]);
  });
}
