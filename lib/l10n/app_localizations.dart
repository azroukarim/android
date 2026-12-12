import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Language choice offered in Settings → Language.
enum AppLocaleMode { system, en, fr, es }

extension AppLocaleModeInfo on AppLocaleMode {
  String get key => switch (this) {
    AppLocaleMode.system => 'system',
    AppLocaleMode.en => 'en',
    AppLocaleMode.fr => 'fr',
    AppLocaleMode.es => 'es',
  };
}

/// Persists the chosen interface language. French stays the default so the
/// app keeps its historical look until the user explicitly picks another
/// language (or "System").
class LocaleService {
  LocaleService._();

  static final LocaleService I = LocaleService._();

  static const _prefsKey = 'app.language';

  final ValueNotifier<AppLocaleMode> mode = ValueNotifier(AppLocaleMode.fr);

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getString(_prefsKey);
      for (final candidate in AppLocaleMode.values) {
        if (candidate.key == value) {
          mode.value = candidate;
          break;
        }
      }
    } catch (_) {
      // Keep French.
    }
  }

  Future<void> save(AppLocaleMode next) async {
    mode.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, next.key);
    } catch (_) {
      // The choice still applies for the current session.
    }
  }

  /// Locale actually given to MaterialApp. "System" only follows the device
  /// when it is one of the supported languages, otherwise French is kept.
  Locale get effectiveLocale {
    if (mode.value != AppLocaleMode.system) {
      return Locale(mode.value.key);
    }
    final locales = WidgetsBinding.instance.platformDispatcher.locales;
    for (final locale in locales) {
      if (AppLocalizationsDelegate.supported.contains(locale.languageCode)) {
        return Locale(locale.languageCode);
      }
    }
    return const Locale('fr');
  }
}

/// Small string catalogue. Keys are shared by all three languages.
class AppLocalizations {
  AppLocalizations(this.locale);

  final Locale locale;

  static const supportedLocales = [Locale('en'), Locale('fr'), Locale('es')];

  late final Map<String, String> _strings = switch (locale.languageCode) {
    'fr' => _fr,
    'es' => _es,
    _ => _en,
  };

  String t(String key, [Map<String, String> params = const {}]) {
    var value = _strings[key] ?? _en[key] ?? key;
    for (final entry in params.entries) {
      value = value.replaceAll('{${entry.key}}', entry.value);
    }
    return value;
  }
}

/// Convenience accessors: S.of(context) and S.current (for non-widget code).
class S {
  S._();

  static AppLocalizations of(BuildContext context) =>
      Localizations.of<AppLocalizations>(context, AppLocalizations)!;

  static AppLocalizations get current =>
      AppLocalizations(LocaleService.I.effectiveLocale);
}

class AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const AppLocalizationsDelegate();

  static const supported = ['en', 'fr', 'es'];

  @override
  bool isSupported(Locale locale) => supported.contains(locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      AppLocalizations(locale);

  @override
  bool shouldReload(AppLocalizationsDelegate old) => false;
}

const Map<String, String> _en = {
  // Navigation / home -------------------------------------------------------
  'nav.home': 'Home',
  'nav.live': 'Live',
  'nav.movies': 'Movies',
  'nav.series': 'Series',
  'nav.search': 'Search',
  'home.live': 'Live TV',
  'home.movies': 'Movies',
  'home.series': 'Series',
  'home.account': 'Account',
  'home.changeList': 'Change list',
  'home.settings': 'Settings',
  'home.reload': 'Reload',
  'home.quit': 'Quit',
  'home.version': 'Version : {version}',
  'home.noPlaylist': 'No active playlist',
  'home.connecting': 'Connecting...',
  'home.imported': 'Playlist imported successfully',
  'home.importFailed': 'Import failed: {error}',
  'home.refreshed': 'Playlist updated',
  'home.playlist': 'Playlist',
  'home.type': 'Type',
  'home.server': 'Server',
  'home.user': 'Username',
  'home.expiresOn': 'Expires on',
  'home.close': 'Close',
  'home.currentExpires': 'The current playlist expires {date}',
  'home.importTitle': 'Import playlist',
  'home.importHint': 'Do not close the app while downloading.',
  'home.quitTitle': 'Quit Streamplayer?',
  'home.quitBody': 'Do you want to stay in the app or close it?',
  'home.stay': 'Stay',

  // Settings ----------------------------------------------------------------
  'settings.title': 'Settings',
  'settings.subtitle': 'Streamplayer · Version {version}',
  'settings.subs': 'SUBS',
  'settings.subsDesc': 'Subtitle size, colour and background',
  'settings.player': 'PLAYER',
  'settings.playerDesc': 'Current: {engine}',
  'settings.language': 'LANGUAGE',
  'settings.languageDesc': 'Application language',
  'settings.refresh': 'REFRESH',
  'settings.refreshDesc': 'Schedule and update new content',
  'settings.resume': 'RESUME',
  'settings.resumeOn': 'On · continue where you stopped',
  'settings.resumeOff': 'Off · always start from the beginning',
  'settings.weather': 'WEATHER',
  'settings.weatherDesc': 'City and current conditions',
  'weather.title': 'Weather',
  'weather.sub': 'Choose a city to show its weather in the player',
  'weather.cityHint': 'City (e.g. Paris)',
  'weather.search': 'SEARCH',
  'weather.searching': 'Searching...',
  'weather.notFound': 'No city matches this name',
  'weather.latinHint':
      'Open-Meteo only reads Latin spelling. Try “Alger” instead of Arabic letters.',
  'weather.error': 'Unable to fetch the weather. Check the connection.',
  'weather.refresh': 'REFRESH',
  'weather.remove': 'REMOVE',
  'weather.empty': 'Type a city above to show its weather in the player.',
  'weather.humidity': 'Humidity',
  'weather.wind': 'Wind',
  'weather.updated': 'Updated {time}',
  'weather.today': 'Today',
  'weather.tomorrow': 'Tomorrow',
  'weather.week': '7-day forecast',
  'weather.source': 'Weather data: Open-Meteo',
  'refresh.title': 'Refresh',
  'refresh.sub': 'Choose when channels, movies and series are refreshed',
  'refresh.startup': 'On every app start',
  'refresh.h24': 'Every 24 hours',
  'refresh.h48': 'Every 48 hours',
  'refresh.weekly': 'Every week',
  'refresh.never': 'Never',
  'refresh.now': 'REFRESH NOW',
  'refresh.nowDesc': 'Update now and detect new items',
  'refresh.running': 'Refreshing...',
  'refresh.channels': 'Updating channels...',
  'refresh.done': 'Refresh complete',
  'refresh.failed': 'Refresh failed: {error}',
  'refresh.noPlaylist': 'No active playlist',
  'refresh.empty': 'No catalogue available',
  'refresh.last': 'Last refresh: {date}',
  'refresh.neverRun': 'Not refreshed yet',
  'refresh.note':
      'After a refresh, the New bouquet lists items added since the previous one.',
  'category.new': 'NEW',
  'category.recent': 'RECENT',
  'category.noNew': 'Nothing new. Refresh to detect additions.',
  'category.noRecent': 'Nothing played yet.',
  'player.resumeAt': 'Resuming at {time}',
  'resume.title': 'Resume playback?',
  'resume.body': 'You stopped at {time}. Continue or start again?',
  'resume.restart': 'From the beginning',
  'resume.continue': 'Continue at {time}',
  'settings.playerTitle': 'Player',
  'settings.playerSub': 'Choose the playback engine',
  'settings.engineNote':
      'The change applies the next time a movie, a series or a channel is opened.',
  'settings.exo4kNote':
      'ExoPlayer cannot decode 4K/HEVC channels on this box (sound only). Use Internal (MPV) for those channels.',
  'settings.recommended': 'RECOMMENDED',
  'settings.subsTitle': 'Subtitles',
  'settings.subsSub': 'Size, text and background',
  'settings.textSize': 'Text size',
  'settings.textColor': 'Text colour',
  'settings.background': 'Background',
  'settings.outline': 'Outline',
  'settings.reset': 'Reset',
  'settings.sample': 'Example: مرحبا بكم في Streamplayer',
  'settings.livePreview': 'Live preview on video',
  'settings.outlineWidth': 'Outline thickness',
  'settings.hint': 'OK  SELECT     ·     BACK  RETURN',
  'language.title': 'Language',
  'language.sub': 'Choose the application language',
  'language.system': 'System language',
  'language.en': 'English',
  'language.fr': 'French',
  'language.es': 'Spanish',
  'language.note': 'The change applies immediately.',

  // Live --------------------------------------------------------------------
  'live.channels': 'CHANNELS',
  'live.watch': 'Watch',
  'live.search': 'Search',
  'live.noProgramme': 'Programme not available',
  'live.noChannels': 'No channel available',
  'live.now': 'ON NOW',
  'live.next': 'Up next: {title}',

  // Player ------------------------------------------------------------------
  'player.noAudio': 'No audio track available',
  'player.off': 'Disabled',
  'player.settings': 'SETTINGS',
  'player.choose': 'CHOOSE',
  'player.apply': 'APPLY',
  'player.close': 'CLOSE',
  'player.bouquets': 'BOUQUETS',
  'player.channelList': 'CHANNELS',
  'player.audioSubs': 'AUDIO / SUBS',
  'player.subtitles': 'SUBTITLES',
  'player.allChannels': 'All channels',
  'player.noChannels': 'No channel',
  'player.fullscreen': 'FULL SCREEN',
  'player.watch': 'WATCH',
  'player.loading': 'LOADING',
  'player.playing': 'PLAYING',
  'player.paused': 'PAUSED',
  'player.info': 'INFO',
  'player.channel': 'CHANNEL',
  'player.forward': 'FORWARD',
  'player.hideControls': 'Hide controls',
  'player.showControls': 'Show controls',
  'player.exit': 'EXIT',
  'player.live': 'LIVE',
  'player.movie': 'MOVIE',
  'player.series': 'SERIES',
  'player.noProgramme': 'Programme not available',
  'player.now': 'ON NOW',
  'player.next': 'Up next: {title}',
  'player.rewind10': 'Rewind 10 s',
  'player.pause': 'Pause',
  'player.play': 'Play',
  'player.forward10': 'Forward 10 s',
  'player.screen': 'SCREEN',
  'player.previous': 'PREVIOUS',
  'player.nextEpisode': 'NEXT',
  'player.track': 'Track {number}',
  'player.subtitleTrack': 'Subtitle {number}',
  'player.autoProvider': 'Auto · {provider}',
  'player.return': 'RETURN',

  // Posters / search --------------------------------------------------------
  'poster.all': 'All ({total})',
  'poster.noEpisodes': 'No episodes',
  'poster.noItems': 'No item in this bouquet',
  'poster.episodes': 'Episodes',
  'search.title': 'Search',
  'search.hint': 'Search channels, movies or series...',
  'search.type': 'Type to search',

  // Setup -------------------------------------------------------------------
  'setup.saving': 'Saving...',
  'setup.cancel': 'Cancel',
  'setup.play': 'Play this playlist',
  'setup.modify': 'Edit',
  'setup.delete': 'Delete',
  'setup.deleteTitle': 'Delete the playlist?',
  'setup.deleteBody': 'This action is permanent.',
  'setup.bouquets': 'Bouquets',
  'setup.checking': 'Checking the server...',
  'setup.updatingChannels': 'Updating channels...',
  'setup.activationHint': 'This may take a moment.',
  'setup.checkTitle': 'Playlist unavailable',
  'setup.expired': 'Subscription expired on {date}.',
  'setup.serverDown':
      'Server unreachable. Check the address and your connection.',
  'setup.authFailed': 'Connection refused: invalid credentials or MAC address.',
  'setup.badM3u': 'The link does not contain a valid M3U playlist.',
  'setup.activationFailed': 'Cannot load this playlist: {error}',
  'setup.ok': 'OK',

  // Bouquet selection -------------------------------------------------------
  'bouquets.title': 'Bouquets',
  'bouquets.subtitle': 'Choose the bouquets shown in each screen',
  'bouquets.save': 'Save',
  'bouquets.empty': 'No bouquet',
  'bouquets.loading': 'Loading...',
  'bouquets.retry': 'Retry',
  'bouquets.error': 'Unable to load the bouquets',
  'bouquets.all': 'All',

  // Engines -----------------------------------------------------------------
  'engine.mpv': 'Internal (MPV)',
  'engine.ffmpeg': 'FFmpeg',
  'engine.exo': 'ExoPlayer',
  'engine.mpvDesc':
      'Built-in engine, compatible with all IPTV streams and subtitles.',
  'engine.ffmpegDesc':
      'FFmpeg engine (libmpv): tolerant of TS, HLS streams and exotic codecs.',
  'engine.exoDesc':
      'Android ExoPlayer engine: fast and smooth on HLS / MP4 streams.',
  // Updates -----------------------------------------------------------------
  'settings.update': 'UPDATE',
  'settings.updateDesc': 'Version {version} · check for a new release',
  'settings.adult': 'ADULT CONTENT',
  'settings.adultDesc': 'Hide or show adult channels/categories',
  'adult.title': 'Adult content',
  'adult.sub': 'Show or hide +18 channels and categories',
  'adult.show': 'Show adult content',
  'adult.hide': 'Hide adult content',
  'adult.visible': 'Visible in lists',
  'adult.hidden': 'Hidden from lists',
  'adult.note':
      'This only affects categories/channels whose names are marked as adult (+18/XXX).',
  'update.title': 'Update available',
  'update.body':
      'Streamplayer {version} is available. You are using {current}.',
  'update.notes': 'Release notes',
  'update.later': 'Later',
  'update.now': 'Update now',
  'update.checking': 'Checking for updates…',
  'update.upToDateTitle': 'Already up to date',
  'update.upToDate': 'Streamplayer is up to date (version {version}).',
  'update.checkFailedTitle': 'Check failed',
  'update.checkFailed':
      'Unable to check for updates. Check your connection and try again.',
  'update.failedTitle': 'Installation failed',
  'update.downloading': 'Downloading update…',
  'update.percent': '{percent}%',
  'update.downloadFailed':
      'Download failed. Check your connection and try again.',
  'update.checksumFailed': 'The downloaded file is invalid. Please try again.',
  'update.noFileTitle': 'Unsupported device',
  'update.noFile':
      'No update package is available for this device architecture.',
  'update.permissionTitle': 'Install permission required',
  'update.permissionBody':
      'Allow Streamplayer to install apps, then return here. The installation starts automatically.',
  'update.openSettings': 'Open settings',
  'update.close': 'Close',
  'mode.full': 'FULL',
  'mode.fit': 'FIT',
  'player.ratioTitle': 'ASPECT RATIO',
  'player.ratioAll': 'Applies to every channel and movie',
};

const Map<String, String> _fr = {
  // Navigation / home -------------------------------------------------------
  'nav.home': 'Accueil',
  'nav.live': 'En direct',
  'nav.movies': 'Films',
  'nav.series': 'Séries',
  'nav.search': 'Recherche',
  'home.live': 'En direct',
  'home.movies': 'Films',
  'home.series': 'Séries',
  'home.account': 'Compte',
  'home.changeList': 'Changer la liste',
  'home.settings': 'Paramètres',
  'home.reload': 'Recharger',
  'home.quit': 'Quitter',
  'home.version': 'Version : {version}',
  'home.noPlaylist': 'Aucune playlist active',
  'home.connecting': 'Connexion...',
  'home.imported': 'Liste importée avec succès',
  'home.importFailed': 'Échec de l\'import : {error}',
  'home.refreshed': 'Playlist actualisée',
  'home.playlist': 'Playlist',
  'home.type': 'Type',
  'home.server': 'Serveur',
  'home.user': 'Utilisateur',
  'home.expiresOn': 'Expire le',
  'home.close': 'Fermer',
  'home.currentExpires': 'La playlist actuelle expire {date}',
  'home.importTitle': 'Import de la playlist',
  'home.importHint': 'Ne fermez pas l\'application pendant le téléchargement.',
  'home.quitTitle': 'Quitter Streamplayer ?',
  'home.quitBody': 'Voulez-vous rester dans l\'application ou la fermer ?',
  'home.stay': 'Rester',

  // Settings ----------------------------------------------------------------
  'settings.title': 'Paramètres',
  'settings.subtitle': 'Streamplayer · Version {version}',
  'settings.subs': 'SUBS',
  'settings.subsDesc': 'Taille, couleur et fond des sous-titres',
  'settings.player': 'LECTEUR',
  'settings.playerDesc': 'Actuel : {engine}',
  'settings.language': 'LANGUE',
  'settings.languageDesc': 'Langue de l\'application',
  'settings.refresh': 'ACTUALISATION',
  'settings.refreshDesc': 'Planifier la mise à jour et les nouveautés',
  'settings.resume': 'REPRISE',
  'settings.resumeOn': 'Activée · reprendre là où vous vous êtes arrêté',
  'settings.resumeOff': 'Désactivée · toujours depuis le début',
  'settings.weather': 'MÉTÉO',
  'settings.weatherDesc': 'Ville et conditions actuelles',
  'weather.title': 'Météo',
  'weather.sub': 'Choisissez une ville pour afficher sa météo dans le lecteur',
  'weather.cityHint': 'Ville (ex. Paris)',
  'weather.search': 'RECHERCHER',
  'weather.searching': 'Recherche...',
  'weather.notFound': 'Aucune ville ne correspond à ce nom',
  'weather.latinHint':
      'Open-Meteo ne lit que l’écriture latine. Essayez « Alger » au lieu des lettres arabes.',
  'weather.error': 'Impossible de récupérer la météo. Vérifiez la connexion.',
  'weather.refresh': 'ACTUALISER',
  'weather.remove': 'RETIRER',
  'weather.empty':
      'Saisissez une ville ci-dessus pour afficher sa météo dans le lecteur.',
  'weather.humidity': 'Humidité',
  'weather.wind': 'Vent',
  'weather.updated': 'Mise à jour {time}',
  'weather.today': "Aujourd'hui",
  'weather.tomorrow': 'Demain',
  'weather.week': 'Prévisions sur 7 jours',
  'weather.source': 'Données météo : Open-Meteo',
  'refresh.title': 'Actualisation',
  'refresh.sub': 'Choisir quand actualiser chaînes, films et séries',
  'refresh.startup': 'À chaque démarrage',
  'refresh.h24': 'Toutes les 24 heures',
  'refresh.h48': 'Toutes les 48 heures',
  'refresh.weekly': 'Chaque semaine',
  'refresh.never': 'Jamais',
  'refresh.now': 'ACTUALISER MAINTENANT',
  'refresh.nowDesc': 'Mettre à jour et détecter les nouveautés',
  'refresh.running': 'Actualisation en cours...',
  'refresh.channels': 'Mise à jour des chaînes...',
  'refresh.done': 'Actualisation terminée',
  'refresh.failed': 'Échec de l\'actualisation : {error}',
  'refresh.noPlaylist': 'Aucune playlist active',
  'refresh.empty': 'Aucun catalogue disponible',
  'refresh.last': 'Dernière actualisation : {date}',
  'refresh.neverRun': 'Pas encore actualisée',
  'refresh.note':
      'Après une actualisation, le bouquet Nouveautés liste les ajouts depuis la précédente.',
  'category.new': 'NOUVEAUTÉS',
  'category.recent': 'DERNIERS LUS',
  'category.noNew': 'Aucune nouveauté. Lancez une actualisation.',
  'category.noRecent': 'Rien n\'a encore été lu.',
  'player.resumeAt': 'Reprise à {time}',
  'resume.title': 'Reprendre la lecture ?',
  'resume.body': 'Vous vous êtes arrêté à {time}. Continuer ou recommencer ?',
  'resume.restart': 'Depuis le début',
  'resume.continue': 'Continuer à {time}',
  'settings.playerTitle': 'Lecteur',
  'settings.playerSub': 'Choisir le moteur de lecture',
  'settings.engineNote':
      'Le changement s\'applique à la prochaine ouverture d\'un film, d\'une série ou d\'une chaîne.',
  'settings.exo4kNote':
      'ExoPlayer ne peut pas décoder les chaînes 4K/HEVC sur cette box (son seul). Utilisez Interne (MPV) pour ces chaînes.',
  'settings.recommended': 'RECOMMANDÉ',
  'settings.subsTitle': 'Sous-titres',
  'settings.subsSub': 'Taille, texte et arrière-plan',
  'settings.textSize': 'Taille du texte',
  'settings.textColor': 'Couleur du texte',
  'settings.background': 'Arrière-plan',
  'settings.outline': 'Contour',
  'settings.reset': 'Réinitialiser',
  'settings.sample': 'Exemple : مرحبا بكم في Streamplayer',
  'settings.livePreview': 'Aperçu en direct sur la vidéo',
  'settings.outlineWidth': 'Épaisseur du contour',
  'settings.hint': 'OK  SÉLECTIONNER     ·     BACK  RETOUR',
  'language.title': 'Langue',
  'language.sub': 'Choisir la langue de l\'application',
  'language.system': 'Langue du système',
  'language.en': 'Anglais',
  'language.fr': 'Français',
  'language.es': 'Espagnol',
  'language.note': 'Le changement s\'applique immédiatement.',

  // Live --------------------------------------------------------------------
  'live.channels': 'CHAÎNES',
  'live.watch': 'Regarder',
  'live.search': 'Recherche',
  'live.noProgramme': 'Programme non disponible',
  'live.noChannels': 'Aucune chaîne disponible',
  'live.now': 'EN CE MOMENT',
  'live.next': 'À suivre : {title}',

  // Player ------------------------------------------------------------------
  'player.noAudio': 'Aucune piste audio disponible',
  'player.off': 'Désactivés',
  'player.settings': 'PARAMÈTRES',
  'player.choose': 'CHOISIR',
  'player.apply': 'APPLIQUER',
  'player.close': 'FERMER',
  'player.bouquets': 'BOUQUETS',
  'player.channelList': 'CHAÎNES',
  'player.audioSubs': 'AUDIO / SUBS',
  'player.subtitles': 'SOUS-TITRES',
  'player.allChannels': 'Toutes les chaînes',
  'player.noChannels': 'Aucune chaîne',
  'player.fullscreen': 'PLEIN ÉCRAN',
  'player.watch': 'REGARDER',
  'player.loading': 'CHARGEMENT',
  'player.playing': 'LECTURE',
  'player.paused': 'PAUSE',
  'player.info': 'INFOS',
  'player.channel': 'CHAÎNE',
  'player.forward': 'AVANCER',
  'player.hideControls': 'Masquer les commandes',
  'player.showControls': 'Afficher les commandes',
  'player.exit': 'SORTIR',
  'player.live': 'EN DIRECT',
  'player.movie': 'FILM',
  'player.series': 'SÉRIE',
  'player.noProgramme': 'Programme non disponible',
  'player.now': 'EN CE MOMENT',
  'player.next': 'À suivre : {title}',
  'player.rewind10': 'Reculer de 10 s',
  'player.pause': 'Pause',
  'player.play': 'Lecture',
  'player.forward10': 'Avancer de 10 s',
  'player.screen': 'ÉCRAN',
  'player.previous': 'PRÉCÉDENT',
  'player.nextEpisode': 'SUIVANT',
  'player.track': 'Piste {number}',
  'player.subtitleTrack': 'Sous-titre {number}',
  'player.autoProvider': 'Auto · {provider}',
  'player.return': 'RETOUR',

  // Posters / search --------------------------------------------------------
  'poster.all': 'Tous ({total})',
  'poster.noEpisodes': 'Aucun épisode',
  'poster.noItems': 'Aucun élément dans ce bouquet',
  'poster.episodes': 'Épisodes',
  'search.title': 'Recherche',
  'search.hint': 'Rechercher des chaînes, films ou séries...',
  'search.type': 'Tapez pour rechercher',

  // Setup -------------------------------------------------------------------
  'setup.saving': 'Enregistrement...',
  'setup.cancel': 'Annuler',
  'setup.play': 'Lire cette playlist',
  'setup.modify': 'Modifier',
  'setup.delete': 'Supprimer',
  'setup.deleteTitle': 'Supprimer la playlist ?',
  'setup.deleteBody': 'Cette action est définitive.',
  'setup.bouquets': 'Bouquets',
  'setup.checking': 'Vérification du serveur...',
  'setup.updatingChannels': 'Mise à jour des chaînes...',
  'setup.activationHint': 'Cela peut prendre quelques instants.',
  'setup.checkTitle': 'Playlist indisponible',
  'setup.expired': 'Abonnement expiré le {date}.',
  'setup.serverDown':
      'Serveur injoignable. Vérifiez l\'adresse et votre connexion.',
  'setup.authFailed':
      'Connexion refusée : identifiants ou adresse MAC non valides.',
  'setup.badM3u': 'Le lien ne contient pas de playlist M3U valide.',
  'setup.activationFailed': 'Impossible de charger cette playlist : {error}',
  'setup.ok': 'OK',

  // Bouquet selection -------------------------------------------------------
  'bouquets.title': 'Bouquets',
  'bouquets.subtitle': 'Choisissez les bouquets affichés dans chaque écran',
  'bouquets.save': 'Enregistrer',
  'bouquets.empty': 'Aucun bouquet',
  'bouquets.loading': 'Chargement...',
  'bouquets.retry': 'Réessayer',
  'bouquets.error': 'Impossible de charger les bouquets',
  'bouquets.all': 'Tout',

  // Engines -----------------------------------------------------------------
  'engine.mpv': 'Interne (MPV)',
  'engine.ffmpeg': 'FFmpeg',
  'engine.exo': 'ExoPlayer',
  'engine.mpvDesc':
      'Lecteur intégré, compatible avec tous les flux IPTV et les sous-titres.',
  'engine.ffmpegDesc':
      'Moteur FFmpeg (libmpv) : tolérant sur les flux TS, HLS et les codecs exotiques.',
  'engine.exoDesc':
      'Moteur Android ExoPlayer : rapide et fluide sur les flux HLS / MP4.',
  // Updates -----------------------------------------------------------------
  'settings.update': 'MISE À JOUR',
  'settings.updateDesc': 'Version {version} · vérifier les mises à jour',
  'settings.adult': 'CONTENU ADULTE',
  'settings.adultDesc': 'Masquer ou afficher les chaînes/catégories adultes',
  'adult.title': 'Contenu adulte',
  'adult.sub': 'Afficher ou masquer les chaînes et catégories +18',
  'adult.show': 'Afficher le contenu adulte',
  'adult.hide': 'Masquer le contenu adulte',
  'adult.visible': 'Visible dans les listes',
  'adult.hidden': 'Masqué des listes',
  'adult.note':
      'Cela concerne uniquement les catégories/chaînes dont le nom est marqué adulte (+18/XXX).',
  'update.title': 'Mise à jour disponible',
  'update.body':
      'Streamplayer {version} est disponible. Vous utilisez la version {current}.',
  'update.notes': 'Nouveautés',
  'update.later': 'Plus tard',
  'update.now': 'Mettre à jour',
  'update.checking': 'Recherche de mise à jour…',
  'update.upToDateTitle': 'Déjà à jour',
  'update.upToDate': 'Streamplayer est à jour (version {version}).',
  'update.checkFailedTitle': 'Vérification impossible',
  'update.checkFailed':
      'Impossible de vérifier les mises à jour. Vérifiez votre connexion et réessayez.',
  'update.failedTitle': 'Échec de l’installation',
  'update.downloading': 'Téléchargement de la mise à jour…',
  'update.percent': '{percent} %',
  'update.downloadFailed':
      'Échec du téléchargement. Vérifiez votre connexion et réessayez.',
  'update.checksumFailed':
      'Le fichier téléchargé est invalide. Veuillez réessayer.',
  'update.noFileTitle': 'Appareil non pris en charge',
  'update.noFile':
      'Aucune mise à jour n’est disponible pour l’architecture de cet appareil.',
  'update.permissionTitle': 'Autorisation requise',
  'update.permissionBody':
      'Autorisez Streamplayer à installer des applications, puis revenez ici. L’installation démarrera automatiquement.',
  'update.openSettings': 'Ouvrir les paramètres',
  'update.close': 'Fermer',
  'mode.full': 'PLEIN',
  'mode.fit': 'RÉDUIT',
  'player.ratioTitle': 'FORMAT D’IMAGE',
  'player.ratioAll': 'S’applique à toutes les chaînes et tous les films',
};

const Map<String, String> _es = {
  // Navigation / home -------------------------------------------------------
  'nav.home': 'Inicio',
  'nav.live': 'En directo',
  'nav.movies': 'Películas',
  'nav.series': 'Series',
  'nav.search': 'Buscar',
  'home.live': 'En directo',
  'home.movies': 'Películas',
  'home.series': 'Series',
  'home.account': 'Cuenta',
  'home.changeList': 'Cambiar lista',
  'home.settings': 'Ajustes',
  'home.reload': 'Recargar',
  'home.quit': 'Salir',
  'home.version': 'Versión : {version}',
  'home.noPlaylist': 'Ninguna playlist activa',
  'home.connecting': 'Conectando...',
  'home.imported': 'Lista importada correctamente',
  'home.importFailed': 'Error al importar: {error}',
  'home.refreshed': 'Lista actualizada',
  'home.playlist': 'Playlist',
  'home.type': 'Tipo',
  'home.server': 'Servidor',
  'home.user': 'Usuario',
  'home.expiresOn': 'Caduca el',
  'home.close': 'Cerrar',
  'home.currentExpires': 'La lista actual caduca {date}',
  'home.importTitle': 'Importar lista',
  'home.importHint': 'No cierres la app durante la descarga.',
  'home.quitTitle': '¿Salir de Streamplayer?',
  'home.quitBody': '¿Quieres quedarte en la app o cerrarla?',
  'home.stay': 'Quedarse',

  // Settings ----------------------------------------------------------------
  'settings.title': 'Ajustes',
  'settings.subtitle': 'Streamplayer · Versión {version}',
  'settings.subs': 'SUBS',
  'settings.subsDesc': 'Tamaño, color y fondo de los subtítulos',
  'settings.player': 'REPRODUCTOR',
  'settings.playerDesc': 'Actual: {engine}',
  'settings.language': 'IDIOMA',
  'settings.languageDesc': 'Idioma de la aplicación',
  'settings.refresh': 'ACTUALIZACIÓN',
  'settings.refreshDesc': 'Programar la actualización y las novedades',
  'settings.resume': 'REANUDAR',
  'settings.resumeOn': 'Activado · continuar donde se detuvo',
  'settings.resumeOff': 'Desactivado · empezar desde el principio',
  'settings.weather': 'TIEMPO',
  'settings.weatherDesc': 'Ciudad y condiciones actuales',
  'weather.title': 'Tiempo',
  'weather.sub': 'Elige una ciudad para mostrar su tiempo en el reproductor',
  'weather.cityHint': 'Ciudad (p. ej. París)',
  'weather.search': 'BUSCAR',
  'weather.searching': 'Buscando...',
  'weather.notFound': 'Ninguna ciudad coincide con ese nombre',
  'weather.latinHint':
      'Open-Meteo solo lee la escritura latina. Pruebe « Alger » en lugar de letras árabes.',
  'weather.error': 'No se pudo obtener el tiempo. Comprueba la conexión.',
  'weather.refresh': 'ACTUALIZAR',
  'weather.remove': 'QUITAR',
  'weather.empty':
      'Escribe una ciudad arriba para mostrar su tiempo en el reproductor.',
  'weather.humidity': 'Humedad',
  'weather.wind': 'Viento',
  'weather.updated': 'Actualizado {time}',
  'weather.today': 'Hoy',
  'weather.tomorrow': 'Mañana',
  'weather.week': 'Pronóstico a 7 días',
  'weather.source': 'Datos meteorológicos: Open-Meteo',
  'refresh.title': 'Actualización',
  'refresh.sub': 'Elige cuándo actualizar canales, películas y series',
  'refresh.startup': 'En cada inicio',
  'refresh.h24': 'Cada 24 horas',
  'refresh.h48': 'Cada 48 horas',
  'refresh.weekly': 'Cada semana',
  'refresh.never': 'Nunca',
  'refresh.now': 'ACTUALIZAR AHORA',
  'refresh.nowDesc': 'Actualizar y detectar novedades',
  'refresh.running': 'Actualizando...',
  'refresh.channels': 'Actualizando canales...',
  'refresh.done': 'Actualización completada',
  'refresh.failed': 'Error al actualizar: {error}',
  'refresh.noPlaylist': 'No hay lista activa',
  'refresh.empty': 'No hay catálogo disponible',
  'refresh.last': 'Última actualización: {date}',
  'refresh.neverRun': 'Aún no se ha actualizado',
  'refresh.note':
      'Tras actualizar, el bouquet Novedades muestra lo añadido desde la vez anterior.',
  'category.new': 'NOVEDADES',
  'category.recent': 'RECIENTES',
  'category.noNew': 'Sin novedades. Actualiza para detectarlas.',
  'category.noRecent': 'Aún no has reproducido nada.',
  'player.resumeAt': 'Reanudando en {time}',
  'resume.title': '¿Reanudar la reproducción?',
  'resume.body': 'Te detuviste en {time}. ¿Continuar o empezar de nuevo?',
  'resume.restart': 'Desde el principio',
  'resume.continue': 'Continuar en {time}',
  'settings.playerTitle': 'Reproductor',
  'settings.playerSub': 'Elegir el motor de reproducción',
  'settings.engineNote':
      'El cambio se aplicará la próxima vez que abras una película, una serie o un canal.',
  'settings.exo4kNote':
      'ExoPlayer no puede decodificar canales 4K/HEVC en esta caja (solo audio). Usa Interno (MPV) para esos canales.',
  'settings.recommended': 'RECOMENDADO',
  'settings.subsTitle': 'Subtítulos',
  'settings.subsSub': 'Tamaño, texto y fondo',
  'settings.textSize': 'Tamaño del texto',
  'settings.textColor': 'Color del texto',
  'settings.background': 'Fondo',
  'settings.outline': 'Contorno',
  'settings.reset': 'Restablecer',
  'settings.sample': 'Ejemplo: مرحبا بكم في Streamplayer',
  'settings.livePreview': 'Vista previa en el vídeo',
  'settings.outlineWidth': 'Grosor del contorno',
  'settings.hint': 'OK  SELECCIONAR     ·     BACK  VOLVER',
  'language.title': 'Idioma',
  'language.sub': 'Elige el idioma de la aplicación',
  'language.system': 'Idioma del sistema',
  'language.en': 'Inglés',
  'language.fr': 'Francés',
  'language.es': 'Español',
  'language.note': 'El cambio se aplica inmediatamente.',

  // Live --------------------------------------------------------------------
  'live.channels': 'CANALES',
  'live.watch': 'Ver',
  'live.search': 'Buscar',
  'live.noProgramme': 'Programa no disponible',
  'live.noChannels': 'Ningún canal disponible',
  'live.now': 'EN ESTE MOMENTO',
  'live.next': 'A continuación: {title}',

  // Player ------------------------------------------------------------------
  'player.noAudio': 'Ninguna pista de audio disponible',
  'player.off': 'Desactivados',
  'player.settings': 'AJUSTES',
  'player.choose': 'ELEGIR',
  'player.apply': 'APLICAR',
  'player.close': 'CERRAR',
  'player.bouquets': 'BOUQUETS',
  'player.channelList': 'CANALES',
  'player.audioSubs': 'AUDIO / SUBS',
  'player.subtitles': 'SUBTÍTULOS',
  'player.allChannels': 'Todos los canales',
  'player.noChannels': 'Ningún canal',
  'player.fullscreen': 'PANTALLA COMPLETA',
  'player.watch': 'VER',
  'player.loading': 'CARGANDO',
  'player.playing': 'REPRODUCIENDO',
  'player.paused': 'EN PAUSA',
  'player.info': 'INFO',
  'player.channel': 'CANAL',
  'player.forward': 'AVANZAR',
  'player.hideControls': 'Ocultar controles',
  'player.showControls': 'Mostrar controles',
  'player.exit': 'SALIR',
  'player.live': 'EN DIRECTO',
  'player.movie': 'PELÍCULA',
  'player.series': 'SERIE',
  'player.noProgramme': 'Programa no disponible',
  'player.now': 'EN ESTE MOMENTO',
  'player.next': 'A continuación: {title}',
  'player.rewind10': 'Retroceder 10 s',
  'player.pause': 'Pausa',
  'player.play': 'Reproducir',
  'player.forward10': 'Avanzar 10 s',
  'player.screen': 'PANTALLA',
  'player.previous': 'ANTERIOR',
  'player.nextEpisode': 'SIGUIENTE',
  'player.track': 'Pista {number}',
  'player.subtitleTrack': 'Subtítulo {number}',
  'player.autoProvider': 'Auto · {provider}',
  'player.return': 'VOLVER',

  // Posters / search --------------------------------------------------------
  'poster.all': 'Todos ({total})',
  'poster.noEpisodes': 'Sin episodios',
  'poster.noItems': 'Sin elementos en este bouquet',
  'poster.episodes': 'Episodios',
  'search.title': 'Buscar',
  'search.hint': 'Buscar canales, películas o series...',
  'search.type': 'Escribe para buscar',

  // Setup -------------------------------------------------------------------
  'setup.saving': 'Guardando...',
  'setup.cancel': 'Cancelar',
  'setup.play': 'Reproducir esta lista',
  'setup.modify': 'Editar',
  'setup.delete': 'Eliminar',
  'setup.deleteTitle': '¿Eliminar la lista?',
  'setup.deleteBody': 'Esta acción es definitiva.',
  'setup.bouquets': 'Bouquets',
  'setup.checking': 'Comprobando el servidor...',
  'setup.updatingChannels': 'Actualizando canales...',
  'setup.activationHint': 'Esto puede tardar un momento.',
  'setup.checkTitle': 'Lista no disponible',
  'setup.expired': 'Suscripción caducada el {date}.',
  'setup.serverDown':
      'Servidor inaccesible. Comprueba la dirección y tu conexión.',
  'setup.authFailed': 'Conexión rechazada: credenciales o MAC no válidas.',
  'setup.badM3u': 'El enlace no contiene una lista M3U válida.',
  'setup.activationFailed': 'No se puede cargar esta lista: {error}',
  'setup.ok': 'OK',

  // Bouquet selection -------------------------------------------------------
  'bouquets.title': 'Bouquets',
  'bouquets.subtitle': 'Elige los bouquets que se muestran en cada pantalla',
  'bouquets.save': 'Guardar',
  'bouquets.empty': 'Ningún bouquet',
  'bouquets.loading': 'Cargando...',
  'bouquets.retry': 'Reintentar',
  'bouquets.error': 'No se pudieron cargar los bouquets',
  'bouquets.all': 'Todo',

  // Engines -----------------------------------------------------------------
  'engine.mpv': 'Interno (MPV)',
  'engine.ffmpeg': 'FFmpeg',
  'engine.exo': 'ExoPlayer',
  'engine.mpvDesc':
      'Motor integrado, compatible con todos los flujos IPTV y los subtítulos.',
  'engine.ffmpegDesc':
      'Motor FFmpeg (libmpv): tolerante con flujos TS, HLS y códecs exóticos.',
  'engine.exoDesc':
      'Motor Android ExoPlayer: rápido y fluido en flujos HLS / MP4.',
  // Updates -----------------------------------------------------------------
  'settings.update': 'ACTUALIZAR',
  'settings.updateDesc': 'Versión {version} · buscar una nueva versión',
  'settings.adult': 'CONTENIDO ADULTO',
  'settings.adultDesc': 'Ocultar o mostrar canales/categorías para adultos',
  'adult.title': 'Contenido adulto',
  'adult.sub': 'Mostrar u ocultar canales y categorías +18',
  'adult.show': 'Mostrar contenido adulto',
  'adult.hide': 'Ocultar contenido adulto',
  'adult.visible': 'Visible en las listas',
  'adult.hidden': 'Oculto de las listas',
  'adult.note':
      'Esto solo afecta a categorías/canales cuyo nombre está marcado como adulto (+18/XXX).',
  'update.title': 'Actualización disponible',
  'update.body':
      'Streamplayer {version} está disponible. Estás usando la versión {current}.',
  'update.notes': 'Novedades',
  'update.later': 'Después',
  'update.now': 'Actualizar ahora',
  'update.checking': 'Buscando actualizaciones…',
  'update.upToDateTitle': 'Ya está actualizado',
  'update.upToDate': 'Streamplayer está actualizado (versión {version}).',
  'update.checkFailedTitle': 'No se pudo comprobar',
  'update.checkFailed':
      'No se pudieron comprobar las actualizaciones. Revisa tu conexión e inténtalo de nuevo.',
  'update.failedTitle': 'Error de instalación',
  'update.downloading': 'Descargando la actualización…',
  'update.percent': '{percent} %',
  'update.downloadFailed':
      'Error al descargar. Revisa tu conexión e inténtalo de nuevo.',
  'update.checksumFailed':
      'El archivo descargado no es válido. Inténtalo de nuevo.',
  'update.noFileTitle': 'Dispositivo no compatible',
  'update.noFile':
      'No hay una actualización para la arquitectura de este dispositivo.',
  'update.permissionTitle': 'Permiso de instalación',
  'update.permissionBody':
      'Permite que Streamplayer instale aplicaciones y vuelve aquí. La instalación comenzará automáticamente.',
  'update.openSettings': 'Abrir ajustes',
  'update.close': 'Cerrar',
  'mode.full': 'COMPLETO',
  'mode.fit': 'AJUSTAR',
  'player.ratioTitle': 'RELACIÓN DE ASPECTO',
  'player.ratioAll': 'Se aplica a todos los canales y películas',
};
