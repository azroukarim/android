import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('DOWN moves focus between text fields; UP moves back', (
    tester,
  ) async {
    final nodes = List.generate(3, (_) => FocusNode());
    List<FocusNode> active() => nodes;
    for (var i = 0; i < nodes.length; i++) {
      nodes[i].onKeyEvent = (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final list = active();
        final at = list.indexOf(node);
        if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
            at + 1 < list.length) {
          list[at + 1].requestFocus();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp && at > 0) {
          list[at - 1].requestFocus();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      };
    }

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            for (var i = 0; i < nodes.length; i++) ...[
              TextField(focusNode: nodes[i], key: Key('field$i')),
            ],
          ],
        ),
      ),
    ));

    nodes[0].requestFocus();
    await tester.pump();
    expect(nodes[0].hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(nodes[1].hasFocus, isTrue, reason: 'DOWN should focus field 2');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(nodes[2].hasFocus, isTrue, reason: 'DOWN should focus field 3');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(nodes[1].hasFocus, isTrue, reason: 'UP should focus field 2');
  });
}
