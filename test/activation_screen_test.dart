import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/license_service.dart';
import 'package:myiptv_pro/theme.dart';
import 'package:myiptv_pro/ui/activation_screen.dart';

void main() {
  Future<void> pumpScreen(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: ActivationScreen(
          identity: const DeviceIdentity(
            model: 'SkyworthDigital 4K',
            androidId: '07a749bbabf39c7f',
          ),
          candidates: const <String>[
            '07a749bbabf39c7f',
            '07a749bbabf39c7f_YYC',
          ],
          error: 'Ce boîtier n’est pas encore autorisé.',
          onRetry: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('activation screen fits a 1080p TV without overflow', (
    tester,
  ) async {
    await pumpScreen(tester, const Size(1920, 1080));
    expect(tester.takeException(), isNull);
    expect(find.text('Cette application n’est pas gratuite.'), findsOneWidget);
    expect(find.text(kOwnerWhatsAppNumber), findsOneWidget);
    // The format-sensitive identifier is the only one shown; the older
    // hardware MACs / ANDROID_ID remain server-side fallbacks.
    expect(find.text('07a749bbabf39c7f'), findsOneWidget);
    expect(find.text('07a749bbabf39c7f_YYC'), findsNothing);
    expect(
      find.text('Identifiant du boîtier (change après formatage)'),
      findsOneWidget,
    );
    expect(find.text('Clé appareil : '), findsOneWidget);
    expect(find.text('045169'), findsOneWidget);
  });

  testWidgets('activation screen fits a phone without overflow', (
    tester,
  ) async {
    await pumpScreen(tester, const Size(400, 800));
    expect(tester.takeException(), isNull);
    expect(find.text('Cette application n’est pas gratuite.'), findsOneWidget);
  });
}
