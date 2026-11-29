import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/ui/marquee_text.dart';

Widget _host(String text, double width) {
  return MaterialApp(
    home: Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: SizedBox(
          width: width,
          child: MarqueeText(
            text: text,
            startDelay: const Duration(milliseconds: 600),
            style: const TextStyle(fontSize: 16, color: Colors.white),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('long text rests, then scrolls to the left', (tester) async {
    await tester.pumpWidget(
      _host('Un programme tres long qui ne tient pas dans la zone', 160),
    );
    // First frame measures the text, second rebuilds with the marquee.
    await tester.pump();
    await tester.pump();

    final transformFinder = find.descendant(
      of: find.byType(MarqueeText),
      matching: find.byType(Transform),
    );
    expect(transformFinder, findsOneWidget);

    var transform = tester.widget<Transform>(transformFinder);
    expect(transform.transform.getTranslation().x, 0);

    // Still inside the initial hold: the text must not move yet.
    await tester.pump(const Duration(milliseconds: 300));
    transform = tester.widget<Transform>(transformFinder);
    expect(transform.transform.getTranslation().x, 0);

    // After the hold and a few scroll frames the text has moved left.
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pump(const Duration(milliseconds: 3000));
    transform = tester.widget<Transform>(transformFinder);
    expect(transform.transform.getTranslation().x, lessThan(0));
  });

  testWidgets('short text stays static', (tester) async {
    await tester.pumpWidget(_host('Court', 400));
    await tester.pump();
    await tester.pump();

    expect(
      find.descendant(
        of: find.byType(MarqueeText),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    expect(find.text('Court'), findsOneWidget);
  });
}
