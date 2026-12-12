import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../l10n/app_localizations.dart';
import 'adult_content_service.dart';
import 'catalog_service.dart';
import 'history_service.dart';
import 'live_cache.dart';
import 'm3u_parser.dart';
import 'models.dart';
import 'stalker_api.dart';
import 'xtream_api.dart';

class PlaylistConfig {
  final String id;
  final String type; // xtream | m3u | stalker
  final String name;
  final String url;
  final String username;
  final String password;
  final String expiry;

  /// MAG / Stalker portal device address (`00:1A:79:..`).
  final String mac;

  /// Category ids selected for each media kind (`live`, `movie`, `series`).
  ///
  /// A missing key means that every category of that media kind is visible.
  /// An empty list hides every category of that kind. The selection is stored
  /// per playlist so switching accounts keeps the bouquets chosen by the user.
  final Map<String, List<String>> visibleCategories;

  const PlaylistConfig({
    this.id = '',
    required this.type,
    this.name = '',
    this.url = '',
    this.username = '',
    this.password = '',
    this.expiry = '',
    this.mac = '',
    this.visibleCategories = const {},
  });

  PlaylistConfig copyWith({
    String? id,
    String? name,
    String? url,
    String? username,
    String? password,
    String? expiry,
    String? mac,
    Map<String, List<String>>? visibleCategories,
  }) => PlaylistConfig(
    id: id ?? this.id,
    type: type,
    name: name ?? this.name,
    url: url ?? this.url,
    username: username ?? this.username,
    password: password ?? this.password,
    expiry: expiry ?? this.expiry,
    mac: mac ?? this.mac,
    visibleCategories: visibleCategories ?? this.visibleCategories,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'name': name,
    'url': url,
    'username': username,
    'password': password,
    'expiry': expiry,
    'mac': mac,
    'visibleCategories': visibleCategories,
  };

  factory PlaylistConfig.fromJson(Map<String, dynamic> json) {
    final visible = <String, List<String>>{};
    final raw = json['visibleCategories'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final value = entry.value;
        if (value is List) {
          visible[entry.key.toString()] = value
              .map((category) => category.toString())
              .toList();
        }
      }
    }
    return PlaylistConfig(
      id: json['id']?.toString() ?? '',
      type: json['type']?.toString() ?? 'm3u',
      name: json['name']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      password: json['password']?.toString() ?? '',
      expiry: json['expiry']?.toString() ?? '',
      mac: json['mac']?.toString() ?? '',
      visibleCategories: visible,
    );
  }

  /// Detects an Xtream Codes link (get.php?username=..&password=.. or player_api.php).
  static PlaylistConfig? fromXtreamUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || uri.host.isEmpty) return null;
    final user = uri.queryParameters['username'] ?? '';
    final pass = uri.queryParameters['password'] ?? '';
    if (user.isEmpty || pass.isEmpty) return null;
    var path = uri.path;
    if (path.endsWith('/get.php')) {
      path = path.substring(0, path.length - '/get.php'.length);
    } else if (path.endsWith('get.php')) {
      path = path.substring(0, path.length - 'get.php'.length);
    } else if (path.endsWith('player_api.php')) {
      path = path.substring(0, path.length - 'player_api.php'.length);
    }
    if (path.endsWith('/')) path = path.substring(0, path.length - 1);
    final server =
        '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}$path';
    return PlaylistConfig(
      type: 'xtream',
      name: uri.host,
      url: server,
      username: user,
      password: pass,
    );
  }
}

class Repository {
  Repository._();

  static final Repository I = Repository._();

  /// Called after any local playlist change so the isolated web portal can be
  /// kept in sync. Wired in `main.dart` to the remote reporting service.
  static Future<void> Function()? onPlaylistsChanged;

  Future<void> _notifyPlaylistsChanged() async {
    final callback = onPlaylistsChanged;
    if (callback == null) return;
    try {
      await callback();
    } catch (_) {
      // Reporting is best effort: never break local playlist management.
    }
  }

  PlaylistConfig? config;
  XtreamApi? _api;
  StalkerApi? _stalker;

  /// One SQLite database per M3U playlist, so switching servers keeps the
  /// downloaded channels of every playlist instead of wiping the cache.
  final Map<String, Database> _dbs = {};

  bool _importing = false;

  final List<PlaylistConfig> playlists = [];
  final ValueNotifier<int> playlistsVersion = ValueNotifier(0);

  final Map<String, List<MediaItem>> _categoryCache = {};
  final Map<MediaKind, List<MediaItem>> _allCache = {};
  final Map<MediaKind, List<MediaCategory>> _categoryListCache = {};
  final Map<MediaKind, Map<String, int>> _categoryCountCache = {};

  /// Background refresh state shown on the home screen while the last active
  /// playlist is checked and its sections are prefetched.
  final ValueNotifier<bool> refreshing = ValueNotifier(false);
  final ValueNotifier<String> refreshStatus = ValueNotifier('');
  bool _quickRefreshing = false;

  bool get isXtream => _api != null;
  bool get isStalker => _stalker != null;
  bool get hasPlaylist => config != null;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getString('playlists');
    if (rawList != null && rawList.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawList);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is Map) {
              playlists.add(
                PlaylistConfig.fromJson(Map<String, dynamic>.from(entry)),
              );
            }
          }
        }
      } catch (_) {
        playlists.clear();
      }
    }
    final raw = prefs.getString('playlist');
    if (raw != null && raw.isNotEmpty) {
      try {
        config = PlaylistConfig.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      } catch (_) {
        config = null;
      }
    }
    // Xtream panels are commonly shared as get.php?username=...&password=...
    // M3U links. Store them as Xtream accounts: the app then loads channels
    // from the API instead of downloading a huge (and fragile) M3U file.
    PlaylistConfig asXtream(PlaylistConfig playlist) {
      if (playlist.type != 'm3u') return playlist;
      final detected = PlaylistConfig.fromXtreamUrl(playlist.url);
      if (detected == null) return playlist;
      return PlaylistConfig(
        id: playlist.id,
        type: 'xtream',
        name: playlist.name.isEmpty ? detected.name : playlist.name,
        url: detected.url,
        username: detected.username,
        password: detected.password,
        expiry: playlist.expiry,
        visibleCategories: playlist.visibleCategories,
      );
    }

    for (var i = 0; i < playlists.length; i++) {
      playlists[i] = asXtream(playlists[i]);
    }
    if (config != null) config = asXtream(config!);

    // Repair playlists saved by older versions (missing ids) and collapse
    // duplicates created by repeated imports of the same account.
    String fingerprint(PlaylistConfig c) =>
        '${c.type}|${c.url.trim()}|${c.username}|${c.password}|${c.mac}';

    if (config != null && config!.id.isEmpty) {
      config = config!.copyWith(id: _newId());
    }
    final active = config;
    if (active != null) {
      final index = playlists.indexWhere(
        (e) => e.id == active.id || fingerprint(e) == fingerprint(active),
      );
      if (index >= 0) {
        final existing = playlists[index];
        playlists[index] = existing.copyWith(
          id: active.id,
          name: existing.name.isEmpty ? active.name : existing.name,
          expiry: existing.expiry.isEmpty ? active.expiry : existing.expiry,
        );
      } else {
        playlists.add(active);
      }
    }

    final seen = <String>{};
    final unique = <PlaylistConfig>[];
    for (final playlist in playlists) {
      final item = playlist.id.isEmpty
          ? playlist.copyWith(id: _newId())
          : playlist;
      final key = fingerprint(item);
      if (seen.add(key)) {
        unique.add(item);
      } else if (active != null && item.id == active.id) {
        final index = unique.indexWhere((e) => fingerprint(e) == key);
        if (index >= 0) unique[index] = item;
      }
    }
    playlists
      ..clear()
      ..addAll(unique);
    await _persistPlaylists();
    await _migrateLegacyData();
    if (config != null) await _openSource();
    // Migrate installs made before M3U imports were tracked.
    if (config?.type == 'm3u') {
      final prefs = await SharedPreferences.getInstance();
      final marker = 'm3u_imported_${config!.id}';
      if (prefs.getString(marker) == null && await hasStoredData()) {
        await prefs.setString(marker, '1');
      }
    }
  }

  static String _newId() => DateTime.now().microsecondsSinceEpoch.toString();

  Future<void> _persistPlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'playlists',
      jsonEncode(playlists.map((e) => e.toJson()).toList()),
    );
    playlistsVersion.value++;
  }

  Future<void> _openSource() async {
    _categoryCache.clear();
    _allCache.clear();
    _categoryListCache.clear();
    _categoryCountCache.clear();
    final c = config;
    if (c == null) {
      _api = null;
      _stalker = null;
      return;
    }
    if (c.type == 'xtream') {
      _stalker = null;
      _api = XtreamApi(c.url, c.username, c.password);
    } else if (c.type == 'stalker' || c.type == 'mag') {
      _api = null;
      _stalker = StalkerApi(c.url, c.mac);
    } else {
      _api = null;
      _stalker = null;
      await _openDb();
    }
  }

  /// Renames the single database used by old versions to the per-playlist
  /// file of the active M3U playlist, keeping its downloaded channels.
  Future<void> _migrateLegacyData() async {
    final c = config;
    if (c == null || c.type != 'm3u' || c.id.isEmpty) return;
    final dir = await getDatabasesPath();
    final legacy = File(p.join(dir, 'myiptv_pro.db'));
    if (!await legacy.exists()) return;
    final targetPath = await _dbFilePath(c.id);

    Future<int> countItems(String path) async {
      final db = await openDatabase(path);
      try {
        final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM items');
        return (rows.first['c'] as num?)?.toInt() ?? 0;
      } finally {
        await db.close();
      }
    }

    try {
      // Open read-write: older databases use WAL, which cannot always be
      // opened read-only. Closing also checkpoints the WAL into the file.
      final legacyCount = await countItems(legacy.path);
      if (legacyCount == 0) return;
      if (await File(targetPath).exists()) {
        // A previous (failed) migration may have created an empty cache.
        if (await countItems(targetPath) > 0) return;
        for (final suffix in const ['', '-wal', '-shm']) {
          final stale = File('$targetPath$suffix');
          if (await stale.exists()) await stale.delete();
        }
      }
      for (final suffix in const ['', '-wal', '-shm']) {
        final from = File('${legacy.path}$suffix');
        if (await from.exists()) {
          await from.rename('$targetPath$suffix');
        }
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('m3u_imported_${c.id}', '1');
      await prefs.setInt('m3u_count_${c.id}', legacyCount);
    } catch (_) {
      // Keep the old file untouched; the M3U will simply be imported again.
    }
  }

  String _dbFileName(String id) => 'myiptv_${id.isEmpty ? 'empty' : id}.db';

  Future<String> _dbFilePath(String id) async {
    final dir = await getDatabasesPath();
    return p.join(dir, _dbFileName(id));
  }

  Future<Database> _openPlaylistDb(String id) async {
    final cached = _dbs[id];
    if (cached != null) return cached;
    final path = await _dbFilePath(id);
    final db = await openDatabase(path, version: 1, onCreate: _createSchema);
    _dbs[id] = db;
    return db;
  }

  Future<Database> _openDb() => _openPlaylistDb(config?.id ?? '');

  Future<void> _createSchema(Database db, int version) async {
    await db.execute(
      'CREATE TABLE categories ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'kind TEXT NOT NULL, '
      'name TEXT NOT NULL, '
      'UNIQUE(kind, name))',
    );
    await db.execute(
      'CREATE TABLE items ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'kind TEXT NOT NULL, '
      'category_id INTEGER NOT NULL, '
      'name TEXT NOT NULL, '
      'url TEXT NOT NULL, '
      'logo TEXT, '
      'num INTEGER DEFAULT 0, '
      'rating REAL DEFAULT 0)',
    );
    await db.execute('CREATE INDEX idx_items_cat ON items(kind, category_id)');
    await db.execute('CREATE INDEX idx_items_name ON items(name)');
  }

  /// Closes and removes the cached database of an M3U playlist.
  Future<void> _dropCache(String id) async {
    final db = _dbs.remove(id);
    if (db != null) {
      try {
        await db.close();
      } catch (_) {}
    }
    final path = await _dbFilePath(id);
    for (final suffix in const ['', '-wal', '-shm']) {
      try {
        final file = File('$path$suffix');
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  Future<void> setPlaylist(PlaylistConfig c) async {
    final cfg = c.id.isEmpty ? c.copyWith(id: _newId()) : c;
    config = cfg;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('playlist', jsonEncode(cfg.toJson()));
    final index = playlists.indexWhere((e) => e.id == cfg.id);
    if (index >= 0) {
      playlists[index] = cfg;
    } else {
      playlists.add(cfg);
    }
    await _persistPlaylists();
    await _openSource();
    await _notifyPlaylistsChanged();
  }

  /// Adds or updates a playlist (used by the TV UI and the web admin).
  Future<PlaylistConfig> savePlaylist(
    PlaylistConfig c, {
    bool activate = true,
  }) async {
    var cfg = c;
    if (cfg.id.isEmpty) {
      final match = playlists.indexWhere(
        (e) =>
            e.type == cfg.type &&
            e.url.trim() == cfg.url.trim() &&
            e.username == cfg.username &&
            e.password == cfg.password &&
            e.mac == cfg.mac,
      );
      cfg = cfg.copyWith(id: match >= 0 ? playlists[match].id : _newId());
    }
    final index = playlists.indexWhere((e) => e.id == cfg.id);
    final previous = index >= 0 ? playlists[index] : null;
    var urlChanged = false;
    var connectionChanged = false;
    if (index >= 0) {
      urlChanged = previous!.url.trim() != cfg.url.trim();
      connectionChanged =
          urlChanged ||
          previous.username != cfg.username ||
          previous.password != cfg.password ||
          previous.mac != cfg.mac;
      playlists[index] = cfg;
    } else {
      playlists.add(cfg);
    }
    if (connectionChanged) {
      // Cached channels contain links built from the old address/account.
      await LiveCache.I.delete(cfg.id);
    }
    if (urlChanged) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('m3u_imported_${cfg.id}');
      await prefs.remove('m3u_count_${cfg.id}');
      if (config?.id != cfg.id) await _dropCache(cfg.id);
    }
    await _persistPlaylists();
    if (activate) {
      await setPlaylist(cfg);
      cfg = config ?? cfg;
    }
    await _notifyPlaylistsChanged();
    return cfg;
  }

  /// Saves the visible category ids of [playlistId] without activating it.
  ///
  /// Only categories that are hidden need to be stored: an absent key means
  /// that every bouquet of that media kind stays visible.
  Future<void> saveCategoryVisibility(
    String playlistId,
    Map<String, List<String>> visibleCategories,
  ) async {
    final index = playlists.indexWhere((e) => e.id == playlistId);
    if (index < 0) return;
    final updated = playlists[index].copyWith(
      visibleCategories: visibleCategories,
    );
    playlists[index] = updated;
    if (config?.id == playlistId) {
      config = updated;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('playlist', jsonEncode(updated.toJson()));
    }
    await _persistPlaylists();
  }

  /// Fetches every bouquet of [playlist] without applying its visibility
  /// filter. Used by the bouquet editor, including for a playlist that is not
  /// the active one.
  Future<List<MediaCategory>> allCategoriesFor(
    PlaylistConfig playlist,
    MediaKind kind,
  ) async {
    if (config?.id == playlist.id && playlist.id.isNotEmpty) {
      return allCategories(kind);
    }
    if (playlist.type == 'xtream') {
      return XtreamApi(
        playlist.url,
        playlist.username,
        playlist.password,
      ).categories(kind);
    }
    if (playlist.type == 'stalker' || playlist.type == 'mag') {
      return StalkerApi(playlist.url, playlist.mac).categories(kind);
    }
    return const [];
  }

  Future<void> deletePlaylist(String id) async {
    playlists.removeWhere((e) => e.id == id);
    await _persistPlaylists();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('m3u_imported_$id');
    await prefs.remove('m3u_count_$id');
    if (config?.id == id) {
      await clearPlaylist();
    }
    await _dropCache(id);
    await LiveCache.I.delete(id);
    await _notifyPlaylistsChanged();
  }

  Future<PlaylistConfig?> activatePlaylist(String id) async {
    for (final playlist in playlists) {
      if (playlist.id == id) {
        await setPlaylist(playlist);
        return playlist;
      }
    }
    return null;
  }

  Future<void> clearPlaylist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('playlist');
    config = null;
    _api = null;
    _stalker = null;
    _categoryCache.clear();
    _allCache.clear();
    _categoryListCache.clear();
    _categoryCountCache.clear();
    playlistsVersion.value++;
    await _notifyPlaylistsChanged();
  }

  /// Drops cached API results so the next screen reads fresh data.
  Future<void> reload() async {
    _categoryCache.clear();
    _allCache.clear();
    _categoryListCache.clear();
    _categoryCountCache.clear();
    _stalker?.clearCache();
  }

  /// Quick startup refresh: reloads the last active playlist and, for Xtream,
  /// re-checks the account, updates the expiry date and prefetches the
  /// Live/Films/Series category lists so the sections open instantly.
  Future<void> quickRefresh() async {
    final c = config;
    if (c == null || _quickRefreshing) return;
    _quickRefreshing = true;
    refreshing.value = true;
    refreshStatus.value = 'Actualisation de la playlist...';
    try {
      if (c.type == 'xtream') {
        final api = _api ??= XtreamApi(c.url, c.username, c.password);
        final info = await api.serverInfo();
        final userInfo = (info['user_info'] as Map?) ?? const {};
        if ('${userInfo['auth']}' == '0') {
          refreshStatus.value = 'Connexion refusée par le serveur';
          return;
        }
        final seconds = int.tryParse(userInfo['exp_date']?.toString() ?? '');
        if (seconds != null && seconds > 0) {
          final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
          final expiry =
              '${date.day.toString().padLeft(2, '0')}/'
              '${date.month.toString().padLeft(2, '0')}/${date.year}';
          await _setExpiry(expiry);
        }
        _categoryListCache.clear();
        await Future.wait(
          MediaKind.values.map((kind) async {
            try {
              await allCategories(kind, force: true);
            } catch (_) {
              // A missing section must not block the other ones.
            }
          }),
        );
        refreshStatus.value = 'Serveur connecté';
      } else if (c.type == 'stalker' || c.type == 'mag') {
        final api = _stalker ??= StalkerApi(c.url, c.mac);
        await api.connect();
        final expiry = await api.accountExpiry();
        if (expiry.isNotEmpty) await _setExpiry(expiry);
        _categoryListCache.clear();
        try {
          await categories(MediaKind.live);
        } catch (_) {
          // The portal may only expose VOD; keep the account usable.
        }
        refreshStatus.value = 'Portail MAG connecté';
      } else {
        await _openDb();
        refreshStatus.value = await hasStoredData()
            ? 'Liste chargée'
            : 'Liste vide : réimportez la playlist';
      }
    } catch (_) {
      refreshStatus.value = 'Serveur injoignable : cache local utilisé';
    } finally {
      refreshing.value = false;
      _quickRefreshing = false;
    }
  }

  Future<void> _setExpiry(String expiry) async {
    final c = config;
    if (c == null || c.expiry == expiry) return;
    final updated = c.copyWith(expiry: expiry);
    config = updated;
    final index = playlists.indexWhere((e) => e.id == c.id);
    if (index >= 0) {
      playlists[index] = playlists[index].copyWith(expiry: expiry);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('playlist', jsonEncode(updated.toJson()));
    await _persistPlaylists();
  }

  /// True when the local database of the active playlist holds channels.
  Future<bool> hasStoredData() async {
    final db = await _openDb();
    final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM items');
    return ((rows.first['c'] as num?) ?? 0) > 0;
  }

  /// True when playlist [id] was completely downloaded and saved.
  Future<bool> isM3uImported(String id) async {
    if (id.isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('m3u_imported_$id') == null) return false;
    return File(await _dbFilePath(id)).exists();
  }

  /// Number of items stored by the last successful import of playlist [id].
  Future<int> m3uCount(String id) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('m3u_count_$id') ?? 0;
  }

  /// Counts used by the web manager to diagnose missing channels.
  Future<Map<String, dynamic>> stats() async {
    final c = config;
    final result = <String, dynamic>{
      'active': c?.id ?? '',
      'type': c?.type ?? '',
      'name': c?.name ?? '',
      'url': c?.url ?? '',
      'imported': c == null ? false : await isM3uImported(c.id),
      'playlists': playlists.length,
    };

    // Diagnostic: list the app database folder and probe the legacy file.
    try {
      final dir = await getDatabasesPath();
      final files = <String, int>{};
      await for (final entry in Directory(dir).list()) {
        if (entry is File) files[p.basename(entry.path)] = await entry.length();
      }
      result['dbFiles'] = files;
      final legacy = File(p.join(dir, 'myiptv_pro.db'));
      if (await legacy.exists()) {
        final db = await openDatabase(legacy.path);
        try {
          final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM items');
          result['legacyItems'] = (rows.first['c'] as num?)?.toInt() ?? 0;
        } finally {
          await db.close();
        }
      }
    } catch (e) {
      result['dbError'] = '$e';
    }
    if (c == null) return result;
    if (c.type == 'm3u') {
      final db = await _openDb();
      Future<int> count(String sql) async {
        final rows = await db.rawQuery(sql);
        return ((rows.first.values.first as num?) ?? 0).toInt();
      }

      result['database'] = await _dbFilePath(c.id);
      final file = File(await _dbFilePath(c.id));
      result['databaseBytes'] = await file.exists() ? await file.length() : 0;
      result['items'] = await count('SELECT COUNT(*) FROM items');
      result['live'] = await count(
        "SELECT COUNT(*) FROM items WHERE kind='live'",
      );
      result['movie'] = await count(
        "SELECT COUNT(*) FROM items WHERE kind='movie'",
      );
      result['series'] = await count(
        "SELECT COUNT(*) FROM items WHERE kind='series'",
      );
      result['categories'] = await count('SELECT COUNT(*) FROM categories');
      result['liveGroups'] = await count(
        "SELECT COUNT(*) FROM categories WHERE kind='live'",
      );
      result['movieGroups'] = await count(
        "SELECT COUNT(*) FROM categories WHERE kind='movie'",
      );
      result['seriesGroups'] = await count(
        "SELECT COUNT(*) FROM categories WHERE kind='series'",
      );
      result['orphans'] = await count(
        'SELECT COUNT(*) FROM items WHERE category_id = 0',
      );
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // M3U import
  // ---------------------------------------------------------------------------

  Future<void> importM3u(
    String url, {
    required void Function(double progress, String status) onProgress,
    String? playlistId,
  }) async {
    if (_importing) {
      throw Exception('Another playlist is already downloading');
    }
    _importing = true;
    final importedId = playlistId ?? config?.id ?? '';
    File? file;

    try {
      final db = await _openPlaylistDb(importedId);
      final tmpDir = await getTemporaryDirectory();
      file = File(p.join(tmpDir.path, 'download.m3u'));

      await _downloadM3u(url, file, onProgress: onProgress);

      onProgress(0.47, 'Analyse de la liste...');
      final result = await parseM3uFile(file.path, tmpDir.path);
      if (result.total == 0) {
        throw Exception('No channel found in this playlist');
      }

      onProgress(0.55, 'Enregistrement de ${result.total} éléments...');
      await _storeParsed(
        db,
        result,
        onProgress: (v) {
          onProgress(0.55 + v * 0.45, 'Enregistrement...');
        },
      );
      if (importedId.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('m3u_imported_$importedId', '1');
        await prefs.setInt('m3u_count_$importedId', result.total);
      }
      onProgress(1.0, 'Terminé');
    } finally {
      _importing = false;
      if (file != null && await file.exists()) {
        await file.delete();
      }
    }
  }

  /// Downloads [url] to [file]. Providers often cut long playlist transfers;
  /// retry from the beginning (they ignore HTTP Range) with a player
  /// user-agent, which is what their panels expect.
  Future<void> _downloadM3u(
    String url,
    File file, {
    required void Function(double progress, String status) onProgress,
  }) async {
    Object? lastError;
    for (var attempt = 1; attempt <= 3; attempt++) {
      final client = http.Client();
      IOSink? sink;
      try {
        onProgress(
          0.01,
          attempt == 1 ? 'Connexion...' : 'Nouvelle tentative ($attempt/3)...',
        );
        final request = http.Request('GET', Uri.parse(url.trim()));
        request.headers['User-Agent'] = 'VLC/3.0.20 LibVLC/3.0.20';
        request.headers['Accept'] = '*/*';
        final response = await client
            .send(request)
            .timeout(const Duration(seconds: 40));
        if (response.statusCode >= 400) {
          throw Exception('HTTP ${response.statusCode}');
        }

        final total = response.contentLength ?? 0;
        sink = file.openWrite();
        var received = 0;
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 45),
        )) {
          sink.add(chunk);
          received += chunk.length;
          final ratio = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
          onProgress(0.02 + ratio * 0.43, 'Téléchargement de la liste...');
        }
        await sink.flush();
        await sink.close();
        sink = null;
        if (total > 0 && received < total) {
          throw Exception('Téléchargement incomplet ($received/$total octets)');
        }
        return;
      } catch (e) {
        lastError = e;
        try {
          await sink?.close();
        } catch (_) {}
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        if (attempt == 3) rethrow;
        await Future<void>.delayed(const Duration(seconds: 2));
      } finally {
        client.close();
      }
    }
    throw lastError ?? Exception('Téléchargement impossible');
  }

  Future<void> _storeParsed(
    Database db,
    M3uParseResult result, {
    required void Function(double progress) onProgress,
  }) async {
    final categoryRows = <Map<String, Object?>>[];
    final categoryKeys = <String>[];
    for (final line in File(result.categoriesPath).readAsLinesSync()) {
      final parts = line.split('\t');
      if (parts.length < 2) continue;
      categoryRows.add({'kind': parts[0], 'name': parts[1]});
      categoryKeys.add('${parts[0]}|${parts[1]}');
    }

    final buffer = <String>[];
    var processed = 0;

    // The whole replacement runs in one transaction: if the import is
    // interrupted, SQLite rolls back and the previous cache stays usable.
    await db.transaction((txn) async {
      await txn.delete('items');
      await txn.delete('categories');

      final catIds = <String, int>{};
      for (var i = 0; i < categoryRows.length; i++) {
        catIds[categoryKeys[i]] = await txn.insert(
          'categories',
          categoryRows[i],
        );
      }

      Future<void> flush() async {
        if (buffer.isEmpty) return;
        final batch = txn.batch();
        for (final line in buffer) {
          final parts = line.split('\t');
          if (parts.length < 6) continue;
          batch.insert('items', {
            'kind': parts[0],
            'category_id': catIds['${parts[0]}|${parts[1]}'] ?? 0,
            'num': int.tryParse(parts[2]) ?? 0,
            'name': parts[3],
            'logo': parts[4],
            'url': parts[5],
            'rating': 0.0,
          });
        }
        buffer.clear();
        await batch.commit(noResult: true);
        onProgress(
          result.total == 0 ? 1 : (processed / result.total).clamp(0.0, 1.0),
        );
      }

      await for (final line
          in File(result.itemsPath)
              .openRead()
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())) {
        buffer.add(line);
        processed++;
        if (buffer.length >= 800) {
          await flush();
        }
      }
      await flush();
    });
    onProgress(1);
  }

  // ---------------------------------------------------------------------------
  // Queries
  // ---------------------------------------------------------------------------

  /// Bouquets of [kind] after applying the selection saved for the active
  /// playlist. Only Xtream and MAG playlists are filtered; M3U keeps showing
  /// every group.
  Future<List<MediaCategory>> categories(MediaKind kind) async {
    final list = await allCategories(kind);
    final c = config;
    if (c == null) return list;
    await CatalogService.I.ensureLoaded(c.id);
    await HistoryService.I.ensureLoaded(c.id);

    // The two smart bouquets are always visible and never hidden by the
    // playlist's category selection.
    final smart = <MediaCategory>[
      MediaCategory(
        kNewCategoryId,
        S.current.t('category.new'),
        count: _filterAdultItems(CatalogService.I.newItems(kind)).length,
      ),
      MediaCategory(
        kRecentCategoryId,
        S.current.t('category.recent'),
        count: _filterAdultItems(HistoryService.I.recentItems(kind)).length,
      ),
    ];

    final selected = c.visibleCategories[kind.key];
    final visible = selected == null
        ? list
        : list.where((category) => selected.contains(category.id)).toList();
    final filtered = _filterAdultCategories(visible);
    return [...smart, ...filtered];
  }

  List<MediaCategory> _filterAdultCategories(List<MediaCategory> list) {
    if (AdultContentService.I.showAdult.value) return list;
    return list
        .where((c) => !AdultContentService.I.isAdultName(c.name))
        .toList();
  }

  /// Hides individual items whose name is marked adult. Paginated provider
  /// lists are intentionally left untouched here (filtering after pagination
  /// would break the offset); their adult bouquets are already hidden above.
  List<MediaItem> _filterAdultItems(List<MediaItem> list) {
    if (AdultContentService.I.showAdult.value) return list;
    return list
        .where((item) => !AdultContentService.I.isAdultName(item.name))
        .toList();
  }

  /// Unfiltered bouquets of [kind] for the active playlist.
  ///
  /// Xtream bouquets are read from the on-disk cache first so the Live screen
  /// opens instantly. Pass [force] to refresh them from the provider (used by
  /// the background account refresh).
  Future<List<MediaCategory>> allCategories(
    MediaKind kind, {
    bool force = false,
  }) async {
    final api = _api;
    if (api != null) {
      final playlistId = config?.id ?? '';
      if (!force) {
        final cached = _categoryListCache[kind];
        if (cached != null) return _filterAdultCategories(cached);
        final disk = await LiveCache.I.loadCategories(playlistId, kind);
        if (disk != null && disk.isNotEmpty) {
          _categoryListCache[kind] = disk;
          return _filterAdultCategories(disk);
        }
      }
      final list = await api.categories(kind);
      _categoryListCache[kind] = list;
      unawaited(LiveCache.I.saveCategories(playlistId, kind, list));
      return _filterAdultCategories(list);
    }
    final stalker = _stalker;
    if (stalker != null) {
      final cached = _categoryListCache[kind];
      if (cached != null) return _filterAdultCategories(cached);
      final list = await stalker.categories(kind);
      _categoryListCache[kind] = list;
      return _filterAdultCategories(list);
    }
    final db = await _openDb();
    final rows = await db.rawQuery(
      'SELECT c.id AS id, c.name AS name, COUNT(i.id) AS cnt '
      'FROM categories c LEFT JOIN items i ON i.category_id = c.id '
      'WHERE c.kind = ? GROUP BY c.id ORDER BY MIN(i.id) ASC, c.name COLLATE NOCASE',
      [kind.key],
    );
    final list = rows
        .map(
          (r) => MediaCategory(
            r['id'].toString(),
            r['name']?.toString() ?? '',
            count: (r['cnt'] as num?)?.toInt() ?? 0,
          ),
        )
        .toList();
    return _filterAdultCategories(list);
  }

  /// Number of items per category, used to show counts next to bouquets.
  /// Xtream category lists omit the count, so it is computed once from the
  /// full stream list and cached until the playlist is reloaded.
  Future<Map<String, int>> categoryCounts(MediaKind kind) async {
    final cached = _categoryCountCache[kind];
    if (cached != null) return cached;
    Map<String, int> counts;
    final api = _api;
    if (api != null) {
      final playlistId = config?.id ?? '';
      if (kind == MediaKind.live) {
        final disk = await LiveCache.I.counts(playlistId);
        if (disk != null && disk.isNotEmpty) {
          _categoryCountCache[kind] = disk;
          return disk;
        }
      }
      counts = await api.categoryCounts(kind);
    } else {
      final stalker = _stalker;
      if (stalker != null) {
        final list = await stalker.categories(kind);
        counts = {for (final c in list) c.id: c.count};
      } else {
        final db = await _openDb();
        final rows = await db.rawQuery(
          'SELECT category_id AS id, COUNT(*) AS cnt FROM items '
          'WHERE kind = ? GROUP BY category_id',
          [kind.key],
        );
        counts = {
          for (final r in rows)
            r['id'].toString(): (r['cnt'] as num?)?.toInt() ?? 0,
        };
      }
    }
    _categoryCountCache[kind] = counts;
    return counts;
  }

  Future<List<MediaItem>> items(
    MediaKind kind,
    String categoryId, {
    int limit = 90,
    int offset = 0,
  }) async {
    if (isVirtualCategory(categoryId)) {
      final id = config?.id ?? '';
      await CatalogService.I.ensureLoaded(id);
      await HistoryService.I.ensureLoaded(id);
      final source = categoryId == kNewCategoryId
          ? CatalogService.I.newItems(kind)
          : HistoryService.I.recentItems(kind);
      return _filterAdultItems(source).skip(offset).take(limit).toList();
    }
    final api = _api;
    if (api != null) {
      final playlistId = config?.id ?? '';
      final key = '${kind.key}|$categoryId';
      var list = _categoryCache[key];
      if (list == null) {
        if (kind == MediaKind.live) {
          final disk = await LiveCache.I.loadCategoryItems(
            playlistId,
            categoryId,
          );
          if (disk != null && disk.isNotEmpty) {
            _categoryCache[key] = disk;
            return disk.skip(offset).take(limit).toList();
          }
        }
        list = await api.items(kind, categoryId);
        if (kind == MediaKind.live) {
          // Some panels ignore `category_id` and return the whole live list.
          // Keep the matching bouquet when the response carries that id;
          // otherwise fall back to the full response.
          final scoped = list
              .where((e) => e.categoryId.isEmpty || e.categoryId == categoryId)
              .toList();
          if (scoped.isNotEmpty) list = scoped;
        }
        _categoryCache[key] = list;
        if (kind == MediaKind.live) {
          unawaited(
            LiveCache.I.saveCategoryItems(playlistId, categoryId, list),
          );
        }
      }
      return list.skip(offset).take(limit).toList();
    }
    final stalker = _stalker;
    if (stalker != null) {
      return stalker.items(kind, categoryId, limit: limit, offset: offset);
    }
    final db = await _openDb();
    final rows = await db.query(
      'items',
      where: 'kind = ? AND category_id = ?',
      whereArgs: [kind.key, int.tryParse(categoryId) ?? 0],
      orderBy: 'num ASC',
      limit: limit,
      offset: offset,
    );
    return rows.map(_rowToItem).toList();
  }

  /// Complete catalogue of [kind] for the scheduled refresh. Unlike
  /// [items], this ignores bouquet visibility and pagination.
  Future<List<MediaItem>> fullCatalog(MediaKind kind) async {
    final api = _api;
    if (api != null) {
      final playlistId = config?.id ?? '';
      final items = await api.allItems(kind);
      if (kind == MediaKind.live && playlistId.isNotEmpty) {
        // Awaited so a completed refresh is guaranteed to survive an app
        // close. This runs in the background and never blocks the UI.
        await LiveCache.I.saveAllItems(playlistId, items);
      }
      return items;
    }
    final stalker = _stalker;
    if (stalker != null) return stalker.allItems(kind);
    final db = await _openDb();
    final rows = await db.query(
      'items',
      where: 'kind = ?',
      whereArgs: [kind.key],
      orderBy: 'num ASC',
    );
    return rows.map(_rowToItem).toList();
  }

  Future<List<MediaItem>> search(
    MediaKind kind,
    String query, {
    int limit = 150,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return [];
    final api = _api;
    if (api != null) {
      final playlistId = config?.id ?? '';
      var all = _allCache[kind];
      if (all == null) {
        if (kind == MediaKind.live) {
          final disk = await LiveCache.I.searchItems(
            playlistId,
            q,
            limit: limit,
          );
          if (disk != null) return _filterAdultItems(disk);
        }
        all = await api.allItems(kind);
        _allCache[kind] = all;
        if (kind == MediaKind.live) {
          unawaited(LiveCache.I.saveAllItems(playlistId, all));
        }
      }
      final lower = q.toLowerCase();
      final matches = all
          .where((e) => e.name.toLowerCase().contains(lower))
          .toList();
      return _filterAdultItems(matches).take(limit).toList();
    }
    final stalker = _stalker;
    if (stalker != null) {
      return _filterAdultItems(await stalker.search(kind, q, limit: limit));
    }
    final db = await _openDb();
    final rows = await db.query(
      'items',
      where: 'kind = ? AND name LIKE ?',
      whereArgs: [kind.key, '%$q%'],
      orderBy: 'name COLLATE NOCASE',
      limit: limit,
    );
    return _filterAdultItems(rows.map(_rowToItem).toList());
  }

  Future<List<MediaItem>> episodes(MediaItem item) async {
    final stalker = _stalker;
    if (stalker != null) return stalker.episodes(item);
    final api = _api;
    if (api == null) return const [];
    return api.seriesEpisodes(int.tryParse(item.id) ?? 0);
  }

  /// Short EPG (now/next) for a live channel. Empty for M3U playlists.
  Future<List<EpgEntry>> epg(MediaItem item) async {
    final stalker = _stalker;
    if (stalker != null) return stalker.shortEpg(item.id);
    final api = _api;
    if (api == null) return const [];
    return api.shortEpg(item.id);
  }

  /// MAG portal channels keep the portal command in [MediaItem.url] and need
  /// a fresh `create_link` call to become a playable HTTP stream.
  Future<String> resolveStream(MediaItem item) async {
    final stalker = _stalker;
    if (stalker != null && StalkerApi.isStalkerUrl(item.url)) {
      return stalker.createLink(item.url);
    }
    return item.url;
  }

  MediaItem _rowToItem(Map<String, Object?> row) {
    return MediaItem(
      id: row['id'].toString(),
      name: row['name']?.toString() ?? '',
      url: row['url']?.toString() ?? '',
      logo: row['logo']?.toString() ?? '',
      num: (row['num'] as num?)?.toInt() ?? 0,
      rating: (row['rating'] as num?)?.toDouble() ?? 0,
    );
  }
}
