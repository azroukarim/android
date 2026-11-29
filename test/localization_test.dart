import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/main.dart';
import 'package:myiptv_pro/theme.dart';
import 'package:myiptv_pro/ui/tv_focus.dart';

Color underlineColor(WidgetTester tester) {
  final decoration =
      tester.widget<AnimatedContainer>(find.byType(AnimatedContainer)).decoration
          as BoxDecoration;
  return decoration.border!.bottom.color;
}

void main() {
  testWidgets('MaterialLocalizations is available in French and Spanish',
      (tester) async {
    for (final locale in [const Locale('fr'), const Locale('es')]) {
      await tester.pumpWidget(MyIptvProApp(locale: locale));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(Scaffold).first);
      expect(MaterialLocalizations.of(context), isNotNull);
    }
  });

  testWidgets('TvFocus shows the header underline only while focused',
      (tester) async {
    final node = FocusNode();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TvFocus(
            focusNode: node,
            underline: true,
            child: const Text('Header button'),
          ),
        ),
      ),
    );
    expect(underlineColor(tester), Colors.transparent);
    node.requestFocus();
    await tester.pumpAndSettle();
    expect(underlineColor(tester), kAccent);
    node.unfocus();
    await tester.pumpAndSettle();
    expect(underlineColor(tester), Colors.transparent);
  });

  testWidgets('Underlined TvFocus keeps its width inside a Row', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: const [
              TvFocus(underline: true, child: Text('A')),
              TvFocus(underline: true, child: Text('B')),
            ],
          ),
        ),
      ),
    );
    for (var i = 0; i < 2; i++) {
      expect(
        tester.getSize(find.byType(AnimatedContainer).at(i)).width,
        lessThan(100),
      );
    }
  });
}
