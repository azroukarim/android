import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/repository.dart';
import 'package:myiptv_pro/main.dart';

void main() {
  testWidgets('Home is the first screen even without any playlist', (
    tester,
  ) async {
    Repository.I.playlists.clear();
    Repository.I.config = null;

    await tester.pumpWidget(MyIptvProApp(locale: const Locale('fr')));
    await tester.pumpAndSettle();

    expect(find.text('En direct'), findsOneWidget);
    expect(find.text('Changer la liste'), findsOneWidget);
    // The playlist setup must stay reachable through "Changer la liste",
    // not shown as the initial screen.
    expect(find.text('MAG PORTAL'), findsNothing);
  });
}
