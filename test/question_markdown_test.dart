import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/core/ui/math_text.dart';
import 'package:outstagram/core/ui/question_markdown.dart';
import 'package:outstagram/features/tutor/tutor_markdown.dart';

const _explanation = r'''
*AI-written solution.*

**Idea:** use $E = \\hbar\\omega$.
Second line.

- first with $a*b*c$
- second

| slot | value |
|---|---|
| a | $|x\rangle$ |

$$x = \begin{pmatrix}1\\0\end{pmatrix}$$
and $M = \begin{pmatrix}1&0\\0&1\end{pmatrix}$ inline.
''';

void main() {
  test('markdown is found outside the maths only', () {
    expect(hasMarkdown('a **bold** word'), isTrue);
    expect(hasMarkdown('*Statement-I:* x'), isTrue);
    expect(hasMarkdown('steps\n- one'), isTrue);
    expect(hasMarkdown(r'$a*b*c$ and $x**y**z$'), isFalse);
    expect(hasMarkdown('2 * 3 * 4'), isFalse);
    expect(hasMarkdown('cost is 5 - 3'), isFalse);
  });

  test('line breaks stay, table maths loses its bars', () {
    final t = prepareMarkdown('one\ntwo\n\n| a | \$|x|\$ |\n|---|---|');
    expect(t, startsWith('one  \ntwo\n\n'));
    expect(t, contains(r'\vert x\vert '));
  });

  test('previews drop the marks', () => expect(stripMarkdown(r'**Idea:** *so* $a*b*c$'), r'Idea: so $a*b*c$'));

  testWidgets('an explanation shows formatted, with no marks or raw maths left', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: MathText(_explanation, style: TextStyle(fontSize: 14))))));
    expect(find.byType(TutorMarkdown), findsOneWidget);
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    expect(find.byType(Math), findsAtLeastNWidgets(5));
    for (final w in tester.widgetList<RichText>(find.byType(RichText))) {
      final s = w.text.toPlainText();
      expect(s, isNot(contains('**')));
      expect(s, isNot(contains(r'$')));
      expect(s, isNot(contains('---')));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('long-press on an equation still works', (tester) async {
    String? got;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MathText(r'**Idea:** $E$', onPickEquation: (l, _) => got = l))));
    await tester.longPress(find.byType(Math).first);
    expect(got, 'E');
  });

  testWidgets('plain text keeps the simple path', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: MathText(r'Find $x$.'))));
    expect(find.byType(TutorMarkdown), findsNothing);
  });
}
