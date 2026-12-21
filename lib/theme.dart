import 'package:flutter/material.dart';

import 'ui/app_motion.dart';

/// Single source of truth for the version shown across the UI.
const String kAppVersion = '5.3.141';

const kBg = Color(0xFF070713);
const kPanel = Color(0xFF12111E);
const kPanelAlt = Color(0xFF1C1A2B);
const kAccent = Color(0xFFF5E663);
const kPurple = Color(0xFF6C5CE7);
const kDim = Color(0xFF9A98AC);
const kRed = Color(0xFFE94560);

/// Deep red gradient used by the Home menu tiles and by the Live lists, so
/// the bouquet / channel panels share exactly the same look as the buttons.
const kTileTop = Color(0xFF9E1F2B);
const kTileBottom = Color(0xFF540C15);
const kTileGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [kTileTop, kTileBottom],
);

ThemeData buildTheme() {
  final base = ThemeData(
    brightness: Brightness.dark,
    fontFamily: 'Montserrat',
    scaffoldBackgroundColor: kBg,
    colorScheme: const ColorScheme.dark(
      primary: kPurple,
      secondary: kAccent,
      surface: kPanel,
    ),
    textSelectionTheme: const TextSelectionThemeData(cursorColor: kAccent),
  );
  // Lists, settings and every label inherit this Normal default; widgets that
  // need emphasis still override it with w900. The font is not bold by default.
  final t = base.textTheme;
  return base.copyWith(
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: AppPageTransitionsBuilder(),
        TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
        TargetPlatform.iOS: AppPageTransitionsBuilder(),
        TargetPlatform.linux: AppPageTransitionsBuilder(),
        TargetPlatform.macOS: AppPageTransitionsBuilder(),
        TargetPlatform.windows: AppPageTransitionsBuilder(),
      },
    ),
    textTheme: t.copyWith(
      bodyLarge: t.bodyLarge?.copyWith(fontWeight: FontWeight.w400),
      bodyMedium: t.bodyMedium?.copyWith(fontWeight: FontWeight.w400),
      bodySmall: t.bodySmall?.copyWith(fontWeight: FontWeight.w400),
      labelLarge: t.labelLarge?.copyWith(fontWeight: FontWeight.w400),
      labelMedium: t.labelMedium?.copyWith(fontWeight: FontWeight.w400),
      labelSmall: t.labelSmall?.copyWith(fontWeight: FontWeight.w400),
    ),
  );
}

/// Dark purple gradient used as the app background.
BoxDecoration kBackgroundDecoration() {
  return const BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFF1B1030), Color(0xFF0A0A18), Color(0xFF070713)],
      stops: [0.0, 0.55, 1.0],
    ),
  );
}
