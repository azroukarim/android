import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'data/adult_content_service.dart';
import 'data/license_service.dart';
import 'data/player_engine.dart';
import 'data/refresh_service.dart';
import 'data/repository.dart';
import 'data/remote_playlist_service.dart';
import 'data/resume_service.dart';
import 'data/subtitle_style.dart';
import 'data/subtitles.dart';
import 'data/web_admin.dart';
import 'data/weather_service.dart';
import 'l10n/app_localizations.dart';
import 'theme.dart';
import 'ui/back_guard.dart';
import 'ui/home_screen.dart';
import 'ui/license_gate.dart';
import 'ui/live_screen.dart';
import 'ui/poster_screen.dart';
import 'ui/search_screen.dart';
import 'ui/setup_screen.dart';
import 'ui/update_dialog.dart';
import 'data/models.dart';

class _WakelockLifecycleObserver extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WakelockPlus.enable();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      WakelockPlus.disable();
    }
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  // Keep the screen on while the app is in the foreground (TV playback).
  WakelockPlus.enable();
  WidgetsBinding.instance.addObserver(_WakelockLifecycleObserver());
  await Repository.I.init();
  await LicenseService.I.loadKeyOverrides();
  Repository.onPlaylistsChanged = () async {
    RemotePlaylistService.I.scheduleReport();
  };
  await SubtitleService.I.load();
  await SubtitleStyleService.I.load();
  await ResumeService.I.load();
  await RefreshService.I.load();
  await PlayerEngineService.I.load();
  await LocaleService.I.load();
  await WeatherService.I.load();
  await AdultContentService.I.load();
  await WebAdmin.I.start();
  runApp(LicenseGate(childBuilder: () => const AppRoot()));
  // Restore the last active playlist in the background: first frame is shown
  // immediately, then its account is checked and sections are prefetched.
  unawaited(() async {
    // From now on, "En direct" shows a waiting screen until the live channels
    // are refreshed (or until the refresh is skipped/finished).
    if (Repository.I.config != null) {
      RefreshService.I.channelsReady.value = false;
    }
    try {
      await Repository.I.quickRefresh();
      // "On every app start" also refreshes the catalogue and the Nouveautés
      // bouquet. The other modes check their own timer inside runIfDue().
      await RefreshService.I.runIfDue();
    } finally {
      // Safety net: never leave the channel wait screen up for good.
      RefreshService.I.channelsReady.value = true;
    }
  }());
}

/// Rebuilds the whole app when the interface language changes so MaterialApp
/// immediately picks up the new locale.
class AppRoot extends StatefulWidget {
  const AppRoot({super.key});

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  @override
  void initState() {
    super.initState();
    // Check GitHub once the first frame is visible; a failure is silent.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(UpdatePrompter.I.checkOnStartup(MyIptvProApp.navigatorKey));
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppLocaleMode>(
      valueListenable: LocaleService.I.mode,
      builder: (context, _, _) =>
          MyIptvProApp(locale: LocaleService.I.effectiveLocale),
    );
  }
}

class MyIptvProApp extends StatelessWidget {
  final Locale locale;

  const MyIptvProApp({super.key, required this.locale});

  static final List<NavigatorObserver> _observers = [BackGuardObserver()];
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'Streamplayer',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizationsDelegate(),
        // DefaultMaterialLocalizations.delegate only supports "en". Without
        // the global delegates, MaterialLocalizations.of() returns null for
        // fr/es and showDialog() crashes (the playlist actions dialog never
        // opens, so playlists cannot be switched). The plural list also
        // includes Cupertino and Widgets delegates.
        ...GlobalMaterialLocalizations.delegates,
      ],
      // Home is always the first screen, even with no playlist configured:
      // the user reaches the servers through "Changer la liste".
      initialRoute: '/home',
      navigatorObservers: _observers,
      routes: {
        '/setup': (_) => const SetupScreen(),
        '/home': (_) => const HomeScreen(),
        '/live': (_) => const LiveScreen(),
        '/movies': (_) => const PosterScreen(kind: MediaKind.movie),
        '/series': (_) => const PosterScreen(kind: MediaKind.series),
        '/search': (_) => const SearchScreen(),
      },
    );
  }
}
