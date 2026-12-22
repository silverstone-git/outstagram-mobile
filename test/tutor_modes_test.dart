import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/tutor/tutor_chat_screen.dart';

void main() {
  Widget host(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('twist sends, check turns the checking chip on', (tester) async {
    var twists = 0;
    bool? check;
    await tester.pumpWidget(
      host(TutorModeChips(checking: false, busy: false, onTwist: () => twists++, onCheck: (v) => check = v)),
    );
    await tester.tap(find.byKey(const Key('tutor-twist')));
    await tester.tap(find.byKey(const Key('tutor-check')));
    expect(twists, 1);
    expect(check, isTrue);
    expect(find.byKey(const Key('tutor-checking')), findsNothing);
  });

  testWidgets('while checking, only the checking chip shows and its x turns it off', (tester) async {
    bool? check;
    await tester.pumpWidget(
      host(TutorModeChips(checking: true, busy: false, onTwist: null, onCheck: (v) => check = v)),
    );
    expect(find.byKey(const Key('tutor-twist')), findsNothing);
    await tester.tap(find.byIcon(Icons.clear));
    expect(check, isFalse);
  });
}
