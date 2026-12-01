import 'dart:convert';
import 'dart:isolate';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Minimal MAG / Stalker Portal (Ministra) client.
///
/// A portal is addressed by its `/c/` URL and authorised with the MAC address
/// of a MAG/STB device. The client performs the handshake, keeps the session
/// token/cookies, lists bouquets and channels, and resolves the temporary
/// stream URL with `create_link` when a channel is played.
class StalkerApi {
  StalkerApi(String portal, String mac)
    : portal = normalizePortal(portal),
      mac = normalizeMac(mac);

  final String portal;
  final String mac;

  static const _scheme = 'stalker://play/';
  static const _timeout = Duration(seconds: 25);
  static const _ua =
      'Mozilla/5.0 (QtEmbedded; U; Linux; C) AppleWebKit/533.3 '
      '(KHTML, like Gecko) MAG200 stbapp ver: 2 rev: 250 Safari/533.3';

  final Map<String, String> _cookies = {};
  String _token = '';
  Map<String, dynamic> _profile = const {};
  Future<void>? _connecting;
  bool _connected = false;

  final Map<MediaKind, List<MediaCategory>> _categories = {};
  final Map<String, List<Map<String, dynamic>>> _rawItems = {};
  final Map<String, int> _nextPage = {};
  final Map<String, String> _linkCache = {};
  final Map<String, DateTime> _linkTime = {};
  List<Map<String, dynamic>>? _liveChannels;

  // -------------------------------------------------------------------------
  // Portal / MAC helpers
  // -------------------------------------------------------------------------

  /// `host:8080` -> `http://host:8080/c/`, keeps `/stalker_portal/c/` too.
  static String normalizePortal(String input) {
    var text = input.trim();
    if (text.isEmpty) return text;
    if (!text.startsWith('http://') && !text.startsWith('https://')) {
      text = 'http://$text';
    }
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return text;
    var path = uri.path;
    while (path.endsWith('/') && path.isNotEmpty) {
      path = path.substring(0, path.length - 1);
    }
    if (!path.endsWith('/c')) path = '$path/c';
    return '${uri.scheme}://${uri.host}'
        '${uri.hasPort ? ':${uri.port}' : ''}$path/';
  }

  /// Accepts `00:1A:79:12:34:56`, `00-1a-79-12-34-56` or `001A79123456`.
  static String normalizeMac(String input) {
    final hex = input.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
    if (hex.length != 12) return input.trim().toUpperCase();
    final parts = <String>[];
    for (var i = 0; i < 12; i += 2) {
      parts.add(hex.substring(i, i + 2));
    }
    return parts.join(':');
  }

  static bool isValidMac(String input) {
    final hex = input.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '');
    return hex.length == 12;
  }

  /// Drops every cached list; the next screen re-reads the portal.
  void clearCache() {
    _categories.clear();
    _rawItems.clear();
    _nextPage.clear();
    _linkCache.clear();
    _linkTime.clear();
    _liveChannels = null;
  }

  static bool isStalkerUrl(String url) => url.startsWith(_scheme);

  static String encodeLink(
    String type,
    String cmd, [
    Map<String, String> params = const {},
  ]) {
    final payload = <String, dynamic>{'t': type, 'c': cmd};
    if (params.isNotEmpty) payload['p'] = params;
    final encoded = base64Url.encode(utf8.encode(jsonEncode(payload)));
    return '$_scheme$encoded';
  }

  static Map<String, dynamic>? decodeLink(String url) {
    if (!url.startsWith(_scheme)) return null;
    try {
      final encoded = url.substring(_scheme.length);
      final decoded = utf8.decode(
        base64Url.decode(base64Url.normalize(encoded)),
      );
      final map = jsonDecode(decoded);
      if (map is Map) return Map<String, dynamic>.from(map);
    } catch (_) {}
    return null;
  }

  String get _origin {
    final uri = Uri.tryParse(portal);
    if (uri == null || uri.host.isEmpty) return '';
    return '${uri.scheme}://${uri.host}'
        '${uri.hasPort ? ':${uri.port}' : ''}';
  }

  String _typeFor(MediaKind kind) => switch (kind) {
    MediaKind.live => 'itv',
    MediaKind.movie => 'vod',
    MediaKind.series => 'series',
  };

  // -------------------------------------------------------------------------
  // Session
  // -------------------------------------------------------------------------

  Map<String, String> get _headers {
    final cookies = <String>[
      'mac=$mac',
      'stb_lang=en',
      'timezone=Europe/Paris',
    ];
    for (final entry in _cookies.entries) {
      cookies.add('${entry.key}=${entry.value}');
    }
    return {
      'User-Agent': _ua,
      'X-User-Agent': 'Model: MAG250; Link: WiFi',
      'Referer': portal,
      'Accept': '*/*',
      'Cookie': cookies.join('; '),
      if (_token.isNotEmpty) 'Authorization': 'Bearer $_token',
    };
  }

  /// Opens the session. Calls are safe to run concurrently.
  Future<void> connect() async {
    if (_connected) return;
    final running = _connecting;
    if (running != null) {
      await running;
      return;
    }
    final future = _doConnect();
    _connecting = future;
    try {
      await future;
      _connected = true;
    } finally {
      if (identical(_connecting, future)) _connecting = null;
    }
  }

  Future<void> _doConnect() async {
    _token = '';
    final handshake = await _get({
      'type': 'stb',
      'action': 'handshake',
      'token': '',
    }, retry: false);
    final handshakeJs = handshake['js'];
    if (handshakeJs is Map) {
      _token = handshakeJs['token']?.toString() ?? '';
    } else if (handshakeJs is String) {
      _token = handshakeJs;
    }

    final profile = await _get({
      'type': 'stb',
      'action': 'get_profile',
      'hd': '1',
      'ver': 'ImageDescription: 0.2.18-r23; ImageDate: 2020',
      'num_banks': '1',
      'sn': '0123456789',
      'stb_type': 'MAG250',
      'client_type': 'STB',
      'image_version': '218',
      'video_out': 'hdmi',
      'device_id': '',
      'device_id2': '',
      'signature': '',
      'auth_second_step': '0',
      'hw_version': '1.7-BD-00',
      'not_valid_token': '0',
      'metrics':
          '{"mac":"$mac","sn":"0123456789","model":"MAG250",'
          '"type":"STB","uid":"","random":""}',
      'api_signature': '263',
      'jsapi_version': '2.0',
      'prehash': '',
    }, retry: false);

    final profileJs = profile['js'];
    if (profileJs is Map) {
      _profile = Map<String, dynamic>.from(profileJs);
      if (_token.isEmpty) _token = profileJs['token']?.toString() ?? '';
      final auth = profileJs['auth'];
      if (auth == 0 || auth == '0' || auth == false) {
        throw Exception('Portal refused this MAC address');
      }
    }

    // Best effort: the main info carries the subscription end date.
    try {
      final info = await _get({
        'type': 'account_info',
        'action': 'get_main_info',
      }, retry: false);
      final infoJs = info['js'];
      if (infoJs is Map) {
        _profile = {..._profile, ...Map<String, dynamic>.from(infoJs)};
      }
    } catch (_) {
      // Some portals do not expose account info; the playlist still works.
    }
  }

  /// Subscription end date as `dd/MM/yyyy`, empty when the portal hides it.
  Future<String> accountExpiry() async {
    await connect();
    for (final key in const [
      'end_date',
      'exp_date',
      'expiration',
      'end_date_utc',
    ]) {
      final formatted = _formatDate(_profile[key]);
      if (formatted.isNotEmpty) return formatted;
    }
    return '';
  }

  Future<Map<String, dynamic>> _get(
    Map<String, String> params, {
    bool retry = true,
  }) async {
    final query = <String, String>{
      ...params,
      'JsHttpRequest': '1-xml',
      if (_token.isNotEmpty) 'token': _token,
    };
    final uri = Uri.parse(
      '${portal}portal.php',
    ).replace(queryParameters: query);
    http.Response response;
    try {
      response = await http.get(uri, headers: _headers).timeout(_timeout);
    } catch (e) {
      throw Exception('Portal unreachable: $e');
    }
    _absorbCookies(response);

    if (retry && (response.statusCode == 401 || response.statusCode == 403)) {
      await _reconnect();
      return _get(params, retry: false);
    }

    // The portal can return large JSON catalogues: decode them off the UI
    // thread so opening or refreshing a playlist does not freeze the app.
    final body = response.body;
    final data = await Isolate.run(() => _decode(body));
    if (retry) {
      final js = data['js'];
      final error = js is Map
          ? (js['error']?.toString() ?? '').toLowerCase()
          : '';
      if (error.contains('auth') ||
          error.contains('token') ||
          error.contains('expired') ||
          error.contains('access denied')) {
        await _reconnect();
        return _get(params, retry: false);
      }
    }
    return data;
  }

  Future<void> _reconnect() async {
    _connected = false;
    _token = '';
    _cookies.clear();
    _connecting = null;
    await connect();
  }

  void _absorbCookies(http.Response response) {
    final values = response.headersSplitValues['set-cookie'];
    if (values == null) return;
    for (final header in values) {
      for (final part in header.split(',')) {
        final pair = part.split(';').first.trim();
        final eq = pair.indexOf('=');
        if (eq <= 0) continue;
        final name = pair.substring(0, eq).trim();
        if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(name)) continue;
        _cookies[name] = pair.substring(eq + 1).trim();
      }
    }
  }

  static Map<String, dynamic> _decode(String body) {
    var text = body.trim();
    if (text.isEmpty) return const {};
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) text = text.substring(start, end + 1);
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      if (decoded is List) return {'js': decoded};
    } catch (_) {}
    return const {};
  }

  static List<Map<String, dynamic>> _asList(dynamic js) {
    dynamic value = js;
    if (value is Map) {
      value =
          value['data'] ??
          value['items'] ??
          value['result'] ??
          value['genres'] ??
          value['seasons'] ??
          value['episodes'];
    }
    if (value is! List) return const [];
    return [
      for (final entry in value)
        if (entry is Map) Map<String, dynamic>.from(entry),
    ];
  }

  static int _total(dynamic js) {
    if (js is Map) {
      final value = js['total_items'] ?? js['total'] ?? js['count'];
      if (value is num) return value.toInt();
      if (value is String) return int.tryParse(value) ?? 0;
    }
    return 0;
  }

  static String _text(dynamic value) {
    if (value == null) return '';
    final text = value.toString().trim();
    return text == 'null' ? '' : text;
  }

  static int _int(dynamic value) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  static double _double(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  static bool _bool(dynamic value) {
    if (value is bool) return value;
    final text = value?.toString().toLowerCase() ?? '';
    return text == '1' || text == 'true' || text == 'yes';
  }

  String _absolute(String url) {
    final text = url.trim();
    if (text.isEmpty) return '';
    if (text.startsWith('http://') || text.startsWith('https://')) return text;
    if (text.startsWith('//')) {
      final scheme = Uri.tryParse(_origin)?.scheme ?? 'http';
      return '$scheme:$text';
    }
    if (text.startsWith('/')) return '$_origin$text';
    return '$_origin/$text';
  }

  static String _formatDate(dynamic raw) {
    if (raw == null) return '';
    final text = raw.toString().trim();
    if (text.isEmpty) return '';
    if (RegExp(r'^\d+$').hasMatch(text)) {
      var seconds = int.tryParse(text) ?? 0;
      if (seconds > 100000000000) seconds ~/= 1000;
      if (seconds > 0) {
        final date = DateTime.fromMillisecondsSinceEpoch(
          seconds * 1000,
        ).toLocal();
        return _ddmmyyyy(date);
      }
    }
    final match = RegExp(
      r'(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})',
    ).firstMatch(text);
    if (match != null) {
      return '${match.group(3)!.padLeft(2, '0')}/'
          '${match.group(2)!.padLeft(2, '0')}/${match.group(1)}';
    }
    return '';
  }

  static String _ddmmyyyy(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/'
      '${date.month.toString().padLeft(2, '0')}/${date.year}';

  static DateTime? _timestamp(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) {
      var seconds = raw.toInt();
      if (seconds > 100000000000) seconds ~/= 1000;
      if (seconds <= 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(seconds * 1000).toLocal();
    }
    final text = raw.toString().trim();
    if (RegExp(r'^\d+$').hasMatch(text)) {
      return _timestamp(int.tryParse(text) ?? 0);
    }
    return DateTime.tryParse(text)?.toLocal();
  }

  // -------------------------------------------------------------------------
  // Bouquets / channels
  // -------------------------------------------------------------------------

  Future<List<MediaCategory>> categories(MediaKind kind) async {
    await connect();
    final cached = _categories[kind];
    if (cached != null) return cached;

    final response = await _get({
      'type': _typeFor(kind),
      'action': kind == MediaKind.live ? 'get_genres' : 'get_categories',
    });
    final entries = _asList(response['js']);
    final categories = <MediaCategory>[];
    for (final entry in entries) {
      final id = _text(entry['id'] ?? entry['genre_id']);
      final name = _text(entry['title'] ?? entry['name'] ?? entry['genre']);
      if (id.isEmpty || name.isEmpty) continue;
      categories.add(MediaCategory(id, name));
    }

    if (kind == MediaKind.live) {
      // get_genres has no counts. One get_all_channels call gives accurate
      // numbers and also warms the channel list used by the first bouquet.
      try {
        final channels = await _allLive();
        final counts = <String, int>{};
        for (final channel in channels) {
          final genre = _text(channel['tv_genre_id']);
          if (genre.isNotEmpty) counts[genre] = (counts[genre] ?? 0) + 1;
        }
        for (var i = 0; i < categories.length; i++) {
          final category = categories[i];
          categories[i] = MediaCategory(
            category.id,
            category.name,
            count: _isAllCategory(category.id)
                ? channels.length
                : (counts[category.id] ?? 0),
          );
        }
        if (categories.isEmpty && channels.isNotEmpty) {
          categories.add(
            MediaCategory('0', 'All channels', count: channels.length),
          );
        }
      } catch (_) {
        // Counts are only decorative.
      }
    }

    _categories[kind] = categories;
    return categories;
  }

  Future<List<MediaItem>> items(
    MediaKind kind,
    String categoryId, {
    int limit = 90,
    int offset = 0,
  }) async {
    await connect();
    final raw = await _rawFor(kind, categoryId, needed: offset + limit);
    return raw
        .skip(offset)
        .take(limit)
        .map((entry) => _toItem(kind, entry))
        .where((item) => item.url.isNotEmpty)
        .toList();
  }

  /// Every item of [kind], used by the scheduled catalogue refresh to detect
  /// additions. Live channels come from `get_all_channels`; VOD and series are
  /// read bouquet by bouquet because the portal lists them that way.
  Future<List<MediaItem>> allItems(MediaKind kind) async {
    await connect();
    final seen = <String>{};
    final result = <MediaItem>[];

    void addAll(Iterable<Map<String, dynamic>> raw) {
      for (final entry in raw) {
        final item = _toItem(kind, entry);
        if (item.url.isEmpty) continue;
        if (seen.add(item.id.isNotEmpty ? item.id : item.url)) result.add(item);
      }
    }

    if (kind == MediaKind.live) {
      try {
        addAll(await _allLive());
      } catch (_) {
        // Fall through to the bouquet-by-bouquet read.
      }
      if (result.isEmpty) {
        for (final category in await categories(kind)) {
          try {
            addAll(await _rawLive(category.id));
          } catch (_) {}
        }
      }
      return result;
    }

    for (final category in await categories(kind)) {
      try {
        addAll(await _rawFor(kind, category.id, needed: 1000000));
      } catch (_) {
        // One broken bouquet must not discard the rest of the catalogue.
      }
    }
    return result;
  }

  Future<List<Map<String, dynamic>>> _rawFor(
    MediaKind kind,
    String categoryId, {
    required int needed,
  }) async {
    if (kind == MediaKind.live) {
      return _rawLive(categoryId);
    }
    final key = '${kind.name}|$categoryId';
    final cached = _rawItems.putIfAbsent(key, () => []);
    var page = _nextPage[key] ?? 1;
    while (cached.length < needed && page <= 200) {
      final response = await _get({
        'type': _typeFor(kind),
        'action': 'get_ordered_list',
        'category': categoryId,
        'p': '$page',
        'sortby': 'added',
        'per_page': '100',
      });
      final data = _asList(response['js']);
      if (data.isEmpty) break;
      cached.addAll(data);
      _nextPage[key] = page + 1;
      final total = _total(response['js']);
      if (total > 0 && cached.length >= total) break;
      if (data.length < 10) break;
      page++;
    }
    return cached;
  }

  Future<List<Map<String, dynamic>>> _allLive() async {
    final cached = _liveChannels;
    if (cached != null) return cached;
    final response = await _get({'type': 'itv', 'action': 'get_all_channels'});
    final data = _asList(response['js']);
    final total = _total(response['js']);
    // Only cache a complete answer: some portals page get_all_channels.
    if (data.isNotEmpty && (total == 0 || data.length >= total)) {
      _liveChannels = data;
    }
    return data;
  }

  static bool _isAllCategory(String id) => id.isEmpty || id == '0' || id == '*';

  Future<List<Map<String, dynamic>>> _rawLive(String categoryId) async {
    final all = _liveChannels;
    if (all != null) {
      if (_isAllCategory(categoryId)) return all;
      return all.where((e) => _text(e['tv_genre_id']) == categoryId).toList();
    }

    if (_isAllCategory(categoryId)) {
      final data = await _allLive();
      if (data.isNotEmpty) return data;
    }

    final key = 'live|$categoryId';
    final cached = _rawItems.putIfAbsent(key, () => []);
    var page = _nextPage[key] ?? 1;
    while (page <= 100) {
      final response = await _get({
        'type': 'itv',
        'action': 'get_ordered_list',
        'genre': categoryId,
        'p': '$page',
        'per_page': '100',
      });
      final data = _asList(response['js']);
      if (data.isEmpty) break;
      cached.addAll(data);
      _nextPage[key] = page + 1;
      final total = _total(response['js']);
      if (total > 0 && cached.length >= total) break;
      if (data.length < 10) break;
      page++;
    }
    return cached;
  }

  MediaItem _toItem(MediaKind kind, Map<String, dynamic> raw) {
    final id = _text(raw['id'] ?? raw['channel_id'] ?? raw['movie_id']);
    final name = _text(raw['name'] ?? raw['title'] ?? raw['o_name']);
    final cmd = _text(raw['cmd'] ?? raw['url'] ?? raw['stream']);
    final logo = _absolute(
      _text(
        raw['logo'] ??
            raw['logo_uri'] ??
            raw['screenshot_uri'] ??
            raw['cover'] ??
            raw['poster'],
      ),
    );
    final params = <String, String>{};
    for (final key in const [
      'series',
      'season',
      'episode',
      'movie_id',
      'season_id',
    ]) {
      final value = _text(raw[key]);
      if (value.isNotEmpty) params[key] = value;
    }
    final type = switch (kind) {
      MediaKind.live => 'itv',
      MediaKind.movie => 'vod',
      MediaKind.series => 'series',
    };
    // Portals often put duration_secs/duration inside a nested info object.
    final info = raw['info'];
    final infoMap = info is Map ? info : const {};
    return MediaItem(
      id: id.isEmpty ? name : id,
      name: name.isEmpty ? id : name,
      url: cmd.isEmpty && kind != MediaKind.series
          ? ''
          : encodeLink(type, cmd, params),
      logo: logo,
      num: _int(raw['number'] ?? raw['ch_number'] ?? raw['id']),
      rating: _double(
        raw['rating_imdb'] ?? raw['rating_kinopoisk'] ?? raw['rating'],
      ),
      duration: parseMediaDuration(
        infoMap['duration_secs'] ??
            infoMap['duration'] ??
            raw['duration'] ??
            raw['duration_sec'] ??
            raw['duration_secs'] ??
            raw['time'],
      ),
      year: parseMediaYear(
        infoMap['year'] ??
            raw['year'] ??
            infoMap['releasedate'] ??
            infoMap['release_date'] ??
            raw['releasedate'],
      ),
      imdbId: parseImdbId(
        infoMap['imdb_id'] ?? raw['imdb_id'] ?? raw['imdbId'],
      ),
      tmdbId: parseTmdbId(
        infoMap['tmdb_id'] ?? raw['tmdb_id'] ?? raw['tmdbId'],
      ),
    );
  }

  Future<List<MediaItem>> search(
    MediaKind kind,
    String query, {
    int limit = 150,
  }) async {
    await connect();
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    final found = <MediaItem>[];

    // Most portals support a server-side search on get_ordered_list.
    try {
      for (var page = 1; page <= 5 && found.length < limit; page++) {
        final response = await _get({
          'type': _typeFor(kind),
          'action': 'get_ordered_list',
          'search': query.trim(),
          'p': '$page',
          'per_page': '100',
        });
        final data = _asList(response['js']);
        if (data.isEmpty) break;
        for (final raw in data) {
          final item = _toItem(kind, raw);
          if (item.name.toLowerCase().contains(needle) &&
              !found.any((e) => e.id == item.id)) {
            found.add(item);
            if (found.length >= limit) break;
          }
        }
        final total = _total(response['js']);
        if (total > 0 && page * 100 >= total) break;
        if (data.length < 10) break;
      }
    } catch (_) {
      // Fall back to the pages already loaded below.
    }
    if (found.isNotEmpty) return found;

    if (kind == MediaKind.live) {
      final all = _liveChannels;
      if (all != null) {
        for (final raw in all) {
          final item = _toItem(kind, raw);
          if (item.name.toLowerCase().contains(needle)) {
            found.add(item);
            if (found.length >= limit) break;
          }
        }
      }
      return found;
    }

    for (final entry in _rawItems.entries) {
      if (!entry.key.startsWith('${kind.name}|')) continue;
      for (final raw in entry.value) {
        final item = _toItem(kind, raw);
        if (item.name.toLowerCase().contains(needle) &&
            !found.any((e) => e.id == item.id)) {
          found.add(item);
          if (found.length >= limit) break;
        }
      }
      if (found.length >= limit) break;
    }
    return found;
  }

  // -------------------------------------------------------------------------
  // Playback
  // -------------------------------------------------------------------------

  Future<String> createLink(String stored) async {
    final cached = _linkCache[stored];
    final time = _linkTime[stored];
    if (cached != null &&
        time != null &&
        DateTime.now().difference(time) < const Duration(seconds: 90)) {
      return cached;
    }

    await connect();
    final payload = decodeLink(stored);
    if (payload == null) return stored;
    final type = _text(payload['t']).isEmpty ? 'itv' : _text(payload['t']);
    final cmd = _text(payload['c']);
    final params = <String, String>{};
    final rawParams = payload['p'];
    if (rawParams is Map) {
      for (final entry in rawParams.entries) {
        params[entry.key.toString()] = entry.value.toString();
      }
    }

    String? link;
    final attempts = <String>[
      type,
      if (type != 'vod') 'vod',
      if (type != 'itv') 'itv',
    ];
    for (final attempt in attempts) {
      try {
        final response = await _get({
          'type': attempt,
          'action': 'create_link',
          'cmd': cmd,
          'series': params['series'] ?? '',
          'forced_storage': '',
          'disable_ad': '0',
          'download': '0',
          'force_ch_link_check': '0',
          ...params,
        });
        link = _extractLink(response['js']);
      } catch (_) {
        link = null;
      }
      if (link != null && link.isNotEmpty) break;
    }

    var resolved = link == null ? '' : _cleanLink(link);
    // Some portals answer create_link for Live with `stream=` empty and only
    // the play_token filled in. The `cmd` from get_ordered_list is then the
    // working URL, so keep it instead of handing an unplayable link to mpv.
    if (type == 'itv' && _hasEmptyStream(resolved)) {
      final direct = _directUrl(cmd);
      if (direct.isNotEmpty) resolved = direct;
    }
    if (resolved.isEmpty) resolved = _directUrl(cmd);
    if (resolved.isEmpty) {
      throw Exception('The portal did not return a playable link');
    }
    _linkCache[stored] = resolved;
    _linkTime[stored] = DateTime.now();
    return resolved;
  }

  static bool _hasEmptyStream(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    if (!uri.queryParameters.containsKey('stream')) return false;
    return (uri.queryParameters['stream'] ?? '').trim().isEmpty;
  }

  static String? _extractLink(dynamic js) {
    if (js is String) return js;
    if (js is Map) {
      for (final key in const ['cmd', 'url', 'link', 'id']) {
        final value = js[key];
        if (value is String && value.trim().isNotEmpty) return value;
      }
    }
    return null;
  }

  String _cleanLink(String raw) {
    var link = raw.trim();
    link = link.replaceFirst(
      RegExp(r'^(ffmpeg|ffrt|ffprobe|ffmpeg-d)\s+', caseSensitive: false),
      '',
    );
    if (link.startsWith('/')) {
      link = '$_origin$link';
    }
    final httpIndex = link.indexOf('http');
    if (httpIndex < 0) return link;
    link = link.substring(httpIndex);
    final space = link.indexOf(' ');
    if (space > 0) link = link.substring(0, space);

    final uri = Uri.tryParse(link);
    if (uri != null && (uri.host == 'localhost' || uri.host == '127.0.0.1')) {
      link = link.replaceFirst(
        '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}',
        _origin,
      );
    }
    return link;
  }

  String _directUrl(String cmd) {
    final match = RegExp(r'https?://\S+').firstMatch(cmd);
    if (match == null) return '';
    return _cleanLink(match.group(0)!);
  }

  // -------------------------------------------------------------------------
  // EPG / series
  // -------------------------------------------------------------------------

  Future<List<EpgEntry>> shortEpg(String channelId) async {
    await connect();
    try {
      final response = await _get({
        'type': 'itv',
        'action': 'get_short_epg',
        'ch_id': channelId,
        'size': '12',
      });
      final data = _asList(response['js']);
      final entries = <EpgEntry>[];
      for (final raw in data) {
        final title = _text(raw['name'] ?? raw['title']);
        if (title.isEmpty) continue;
        final start = _timestamp(
          raw['start_timestamp'] ?? raw['start'] ?? raw['start_time'],
        );
        final end = _timestamp(
          raw['stop_timestamp'] ?? raw['end'] ?? raw['stop_time'],
        );
        final now = DateTime.now();
        entries.add(
          EpgEntry(
            title: title,
            description: _text(raw['descr'] ?? raw['description']),
            start: start,
            end: end,
            nowPlaying:
                _bool(raw['now_playing']) ||
                (start != null &&
                    end != null &&
                    now.isAfter(start) &&
                    now.isBefore(end)),
          ),
        );
      }
      return entries;
    } catch (_) {
      return const [];
    }
  }

  Future<List<MediaItem>> episodes(MediaItem item) async {
    await connect();
    final seriesId = item.id;
    if (seriesId.isEmpty) return const [];

    final result = <MediaItem>[];
    final seasons = <Map<String, dynamic>>[];

    try {
      final response = await _get({
        'type': 'series',
        'action': 'get_ordered_list',
        'movie_id': seriesId,
        'season_id': '0',
        'episode_id': '0',
        'p': '1',
        'per_page': '100',
      });
      final data = _asList(response['js']);
      for (final raw in data) {
        if (_isSeason(raw)) {
          seasons.add(raw);
        } else if (_text(raw['cmd'] ?? raw['url']).isNotEmpty) {
          result.add(_episodeItem(raw, seriesId, item));
        }
      }
    } catch (_) {
      // Some portals only return episodes once a season is selected.
    }

    for (final season in seasons.take(50)) {
      final seasonCmd = _text(season['cmd'] ?? season['url']);
      final numbers = _episodeNumbers(season);
      final seasonNumber = _seasonNumber(season);
      final seasonData = _decodeSeriesCmd(seasonCmd);
      final encodedSeason =
          seasonData != null &&
          seasonData['season_num'] != null &&
          _int(
                seasonData['episode_num'] ??
                    seasonData['episode_number'] ??
                    seasonData['episode'],
              ) ==
              0;

      // Restream-style portals (for example restream.oled-ott.net) return one
      // row per season with `series: [1, 2, ...]` and a season-level command.
      // They never return the episode rows themselves. Build those rows from
      // the array; create_link expects the episode number in `series`.
      if (encodedSeason && numbers.isNotEmpty) {
        for (final episode in numbers.take(500)) {
          result.add(
            MediaItem(
              id: '${seriesId}_${seasonNumber}_$episode',
              name: 'S${_pad(seasonNumber)}E${_pad(episode)}',
              url: encodeLink('vod', seasonCmd, {
                'series': '$episode',
                'season': '$seasonNumber',
                'episode': '$episode',
              }),
              logo: item.logo,
              num: episode,
            ),
          );
        }
        continue;
      }

      // A normal portal lists the episodes once a season is selected.
      final seasonId = _text(season['id'] ?? season['season_id']);
      if (seasonId.isEmpty) continue;
      for (var page = 1; page <= 10; page++) {
        List<Map<String, dynamic>> data;
        try {
          final response = await _get({
            'type': 'series',
            'action': 'get_ordered_list',
            'movie_id': seriesId,
            'season_id': seasonId,
            'episode_id': '0',
            'p': '$page',
            'per_page': '100',
          });
          data = _asList(response['js']);
          final total = _total(response['js']);
          for (final raw in data) {
            if (_isSeason(raw)) continue;
            if (_text(raw['cmd'] ?? raw['url']).isNotEmpty) {
              result.add(_episodeItem(raw, seriesId, item));
            }
          }
          if (data.isEmpty) break;
          if (total > 0 && page * 100 >= total) break;
          if (data.length < 10) break;
        } catch (_) {
          break;
        }
      }
    }

    // Keep the first occurrence: a few portals return both the season row and
    // the real episode rows in the same response.
    final unique = <String, MediaItem>{};
    for (final episode in result) {
      unique.putIfAbsent(episode.id, () => episode);
    }
    result
      ..clear()
      ..addAll(unique.values);

    if (result.isEmpty) {
      // A few portals expose one direct stream per series instead of seasons.
      final payload = decodeLink(item.url);
      if (payload != null && _text(payload['c']).isNotEmpty) {
        return [item];
      }
    }
    return result;
  }

  /// Season rows are not playable episodes. Some portals flag them with
  /// `is_season`, some only expose a "Season N" title, and restream portals
  /// put the season number in the base64 command.
  static bool _isSeason(Map<String, dynamic> raw) {
    final cmd = _text(raw['cmd'] ?? raw['url']);
    final decoded = _decodeSeriesCmd(cmd);
    if (decoded != null) {
      final episode =
          decoded['episode_num'] ??
          decoded['episode_number'] ??
          decoded['episode'] ??
          decoded['episode_id'];
      if (_int(episode) > 0) return false;
    }
    if (_bool(raw['is_season'])) return true;
    final name = _text(raw['name'] ?? raw['title']).toLowerCase();
    if (RegExp(
      r'^(season|saison|temporada|staffel)\b',
      caseSensitive: false,
    ).hasMatch(name)) {
      return true;
    }
    if (decoded != null &&
        (decoded['season_num'] != null || decoded['season_id'] != null)) {
      return true;
    }
    final id = _text(raw['id']);
    if (RegExp(r'^\d+:\d+$').hasMatch(id)) return true;
    return false;
  }

  /// Decodes the JSON command used by restream portals, for example
  /// `{"series_id": 69045, "season_num": 1, "type": "series"}`.
  static Map<String, dynamic>? _decodeSeriesCmd(String cmd) {
    var text = cmd.trim();
    if (text.isEmpty) return null;
    if (text.contains(' ')) text = text.split(' ').last;
    Map<String, dynamic>? parse(String input) {
      try {
        final value = jsonDecode(utf8.decode(base64.decode(input)));
        if (value is Map) return Map<String, dynamic>.from(value);
      } catch (_) {}
      try {
        final value = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(input))),
        );
        if (value is Map) return Map<String, dynamic>.from(value);
      } catch (_) {}
      return null;
    }

    return parse(text);
  }

  static List<int> _episodeNumbers(Map<String, dynamic> raw) {
    final numbers = <int>{};
    void add(dynamic value) {
      if (value is num) {
        if (value > 0) numbers.add(value.toInt());
        return;
      }
      if (value is String) {
        for (final part in value.split(RegExp(r'[^0-9]+'))) {
          final number = int.tryParse(part);
          if (number != null && number > 0) numbers.add(number);
        }
      }
    }

    final series = raw['series'] ?? raw['series_numbers'] ?? raw['episodes'];
    if (series is List) {
      for (final value in series) {
        add(value);
      }
    } else {
      add(series);
    }
    if (numbers.isEmpty) {
      final count = _int(raw['count']);
      if (count > 0 && count <= 500) {
        for (var i = 1; i <= count; i++) {
          numbers.add(i);
        }
      }
    }
    final list = numbers.toList()..sort();
    return list;
  }

  static int _seasonNumber(Map<String, dynamic> raw) {
    final decoded = _decodeSeriesCmd(_text(raw['cmd'] ?? raw['url']));
    final direct = _int(
      decoded == null
          ? null
          : decoded['season_num'] ??
                decoded['season_number'] ??
                raw['season_number'] ??
                raw['season_num'],
    );
    if (direct > 0) return direct;
    final id = _text(raw['id']);
    final idMatch = RegExp(r':(\d+)$').firstMatch(id);
    final fromId = int.tryParse(idMatch?.group(1) ?? '') ?? 0;
    if (fromId > 0 && fromId < 1000) return fromId;
    final nameMatch = RegExp(r'(\d+)').firstMatch(_text(raw['name']));
    final fromName = int.tryParse(nameMatch?.group(1) ?? '') ?? 0;
    return fromName > 0 ? fromName : 1;
  }

  static String _pad(int value) => value.toString().padLeft(2, '0');

  MediaItem _episodeItem(
    Map<String, dynamic> raw,
    String seriesId,
    MediaItem parent,
  ) {
    final name = _text(raw['name'] ?? raw['title'] ?? raw['episode']);
    final season = _text(raw['season_number'] ?? raw['season_num']);
    final episode = _text(
      raw['series_number'] ?? raw['episode_number'] ?? raw['episode_num'],
    );
    var label = name;
    if (season.isNotEmpty || episode.isNotEmpty) {
      final s = season.isEmpty ? '?' : season.padLeft(2, '0');
      final e = episode.isEmpty ? '?' : episode.padLeft(2, '0');
      label = 'S${s}E$e · ${name.isEmpty ? 'Episode' : name}';
    }
    if (label.isEmpty) label = 'Episode';
    final cmd = _text(raw['cmd'] ?? raw['url']);
    final episodeId = _text(raw['id']);
    final params = <String, String>{
      'series': episode.isNotEmpty ? episode : seriesId,
      if (season.isNotEmpty) 'season': season,
      if (episodeId.isNotEmpty) 'episode': episodeId,
      if (_text(raw['season_id']).isNotEmpty)
        'season_id': _text(raw['season_id']),
    };
    final info = raw['info'];
    final infoMap = info is Map ? info : const {};
    return MediaItem(
      id: _text(raw['id']).isEmpty
          ? '${seriesId}_${label.hashCode}'
          : _text(raw['id']),
      name: label,
      url: encodeLink('series', cmd, params),
      logo: _absolute(_text(raw['screenshot_uri'] ?? raw['logo'])).isEmpty
          ? parent.logo
          : _absolute(_text(raw['screenshot_uri'] ?? raw['logo'])),
      num: _int(raw['series_number'] ?? raw['episode_number']),
      duration: parseMediaDuration(
        infoMap['duration_secs'] ??
            infoMap['duration'] ??
            raw['duration'] ??
            raw['duration_sec'] ??
            raw['duration_secs'],
      ),
      year: parseMediaYear(infoMap['year'] ?? raw['year']),
      imdbId: parseImdbId(
        infoMap['imdb_id'] ?? raw['imdb_id'] ?? raw['imdbId'],
      ),
      tmdbId: parseTmdbId(
        infoMap['tmdb_id'] ?? raw['tmdb_id'] ?? raw['tmdbId'],
      ),
    );
  }
}
