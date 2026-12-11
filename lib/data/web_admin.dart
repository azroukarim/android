import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../theme.dart';
import 'license_service.dart';
import 'repository.dart';
import 'stalker_api.dart';
import 'subtitles.dart';
import 'xtream_api.dart';

/// Tiny LAN web server used to add / edit / delete playlists from a phone.
///
/// The Change-Playlist screen shows a QR code with [address]; opening it in a
/// browser on the same network serves a small management page.
class WebAdmin {
  WebAdmin._();

  static final WebAdmin I = WebAdmin._();

  static const int port = 8089;

  HttpServer? _server;
  String _ip = '';

  /// e.g. http://192.168.0.8:8089 (empty when the server is not running).
  String get address =>
      (_server == null || _ip.isEmpty) ? '' : 'http://$_ip:$port';

  Future<void> start() async {
    if (_server != null) return;
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final candidates = <String>[];
      for (final interface in interfaces) {
        final name = interface.name.toLowerCase();
        // Virtual adapters (Docker/WSL/VPN/VMware) are not reachable from the
        // phone that scans the QR code, so they must not win.
        if (name.startsWith('docker') ||
            name.startsWith('veth') ||
            name.startsWith('br-') ||
            name.startsWith('vmnet') ||
            name.startsWith('wsl') ||
            name.contains('virtual')) {
          continue;
        }
        for (final address in interface.addresses) {
          final ip = address.address;
          if (ip.startsWith('169.254.')) continue;
          candidates.add(ip);
        }
      }
      // Prefer a classic home LAN address; WSA and some routers use 172.16/12,
      // which stays a valid fallback instead of being discarded.
      int rank(String ip) {
        if (ip.startsWith('192.168.')) return 0;
        if (ip.startsWith('10.')) return 1;
        if (ip.startsWith('172.')) {
          final parts = ip.split('.');
          final second = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 0;
          if (second >= 16 && second <= 31) return 2;
        }
        return 3;
      }

      candidates.sort((a, b) => rank(a).compareTo(rank(b)));
      _ip = candidates.isEmpty ? '' : candidates.first;
      final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
      _server = server;
      server.listen(_handle, onError: (_) {});
    } catch (_) {
      _server = null;
    }
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (request.method == 'GET' && (path == '/' || path == '/index.html')) {
        await _html(request.response);
        return;
      }
      if (request.method == 'GET' && path == '/subtitles') {
        await _subtitlesHtml(request.response);
        return;
      }
      if (request.method == 'GET' && path == '/api/subtitles') {
        await _json(request.response, {
          'ok': true,
          'settings': _publicSubtitleSettings(
            SubtitleService.I.settings.value,
          ),
        });
        return;
      }
      if (request.method == 'GET' && path == '/api/list') {
        final items = <Map<String, dynamic>>[];
        for (final playlist in Repository.I.playlists) {
          final map = _toMap(playlist);
          if (playlist.type == 'm3u') {
            map['ready'] = await Repository.I.isM3uImported(playlist.id);
            map['count'] = await Repository.I.m3uCount(playlist.id);
          } else {
            map['ready'] = true;
          }
          items.add(map);
        }
        await _json(request.response, {
          'ok': true,
          'active': Repository.I.config?.id ?? '',
          'items': items,
        });
        return;
      }
      if (request.method == 'GET' && path == '/api/stats') {
        await _json(request.response, await Repository.I.stats());
        return;
      }
      if (request.method == 'GET' && path == '/api/identity') {
        await _json(request.response, await _identity());
        return;
      }
      final body = await utf8.decoder.bind(request).join();
      final data = body.isEmpty ? <String, dynamic>{} : jsonDecode(body);
      final map = data is Map
          ? Map<String, dynamic>.from(data)
          : <String, dynamic>{};

      if (request.method == 'POST' && path == '/api/save') {
        final result = await _save(map);
        await _json(request.response, result);
        return;
      }
      if (request.method == 'POST' && path == '/api/delete') {
        final id = map['id']?.toString() ?? '';
        await Repository.I.deletePlaylist(id);
        await _json(request.response, {'ok': true});
        return;
      }
      if (request.method == 'POST' && path == '/api/activate') {
        final id = map['id']?.toString() ?? '';
        PlaylistConfig? target;
        for (final playlist in Repository.I.playlists) {
          if (playlist.id == id) target = playlist;
        }
        if (target == null) {
          await _json(request.response, {
            'ok': false,
            'error': 'Playlist not found',
          });
          return;
        }
        if (target.type == 'm3u' && !await Repository.I.isM3uImported(id)) {
          await _json(request.response, {
            'ok': false,
            'error':
                'This M3U list is not downloaded yet. Open Change Playlist on the TV and select it once.',
          });
          return;
        }
        await Repository.I.activatePlaylist(id);
        await _json(request.response, {'ok': true});
        return;
      }
      if (request.method == 'POST' && path == '/api/subtitles') {
        final current = SubtitleService.I.settings.value;
        final clear = map['clear_credentials'] == true;
        String keep(String incoming, String currentValue) {
          final value = incoming.trim();
          return value.isEmpty ? currentValue : value;
        }

        final base = current.copyWith(
          autoDownload: map['auto'] is bool ? map['auto'] as bool : null,
          languages: (map['languages']?.toString().trim().isNotEmpty ?? false)
              ? map['languages'].toString().trim()
              : null,
        );
        final settings = clear
            ? base.copyWith(
                openSubtitlesKey: '',
                openSubtitlesUser: '',
                openSubtitlesPass: '',
                subdlKey: '',
              )
            : base.copyWith(
                openSubtitlesKey: keep(
                  map['opensubtitles_key']?.toString() ?? '',
                  current.openSubtitlesKey,
                ),
                openSubtitlesUser: keep(
                  map['opensubtitles_user']?.toString() ?? '',
                  current.openSubtitlesUser,
                ),
                openSubtitlesPass:
                    (map['opensubtitles_pass']?.toString() ?? '').isEmpty
                    ? current.openSubtitlesPass
                    : map['opensubtitles_pass'].toString(),
                subdlKey: keep(
                  map['subdl_key']?.toString() ?? '',
                  current.subdlKey,
                ),
              );
        await SubtitleService.I.save(settings);
        await _json(request.response, {
          'ok': true,
          'settings': _publicSubtitleSettings(settings),
        });
        return;
      }
      if (request.method == 'POST' && path == '/api/subtitles/test') {
        final title = map['title']?.toString() ?? '';
        final result = await SubtitleService.I.testDownload(
          title,
          year: int.tryParse(map['year']?.toString() ?? ''),
          durationSeconds: int.tryParse(map['duration']?.toString() ?? ''),
        );
        await _json(request.response, result);
        return;
      }
      if (request.method == 'POST' && path == '/api/test') {
        await _json(request.response, await _testProvider(map));
        return;
      }
      if (request.method == 'POST' && path == '/api/reimport') {
        final c = Repository.I.config;
        if (c == null || c.type != 'm3u') {
          await _json(request.response, {
            'ok': false,
            'error': 'The active playlist is not an M3U list',
          });
          return;
        }
        await _json(request.response, await _downloadM3u(c));
        return;
      }
      if (request.method == 'POST' && path == '/api/import') {
        final id = map['id']?.toString() ?? '';
        PlaylistConfig? target;
        for (final playlist in Repository.I.playlists) {
          if (playlist.id == id) target = playlist;
        }
        if (target == null) {
          await _json(request.response, {
            'ok': false,
            'error': 'Playlist not found',
          });
          return;
        }
        if (target.type != 'm3u') {
          await _json(request.response, {
            'ok': false,
            'error': 'Only M3U links can be downloaded here',
          });
          return;
        }
        // Download from the TV/box itself. A phone browser cannot reach most
        // provider URLs directly, and the previous workflow required the user
        // to walk back to the TV to load the list.
        await _json(request.response, await _downloadM3u(target));
        return;
      }

      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    } catch (e) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'ok': false, 'error': '$e'}));
        await request.response.close();
      } catch (_) {}
    }
  }

  Map<String, dynamic> _toMap(PlaylistConfig playlist) => {
    'id': playlist.id,
    'type': playlist.type,
    'name': playlist.name,
    'url': playlist.url,
    'username': playlist.username,
    'password': playlist.password,
    'expiry': playlist.expiry,
    'mac': playlist.mac,
  };

  Future<Map<String, dynamic>> _save(Map<String, dynamic> body) async {
    final type = (body['type']?.toString() ?? 'm3u').toLowerCase();
    final id = body['id']?.toString() ?? '';
    PlaylistConfig? existing;
    for (final playlist in Repository.I.playlists) {
      if (playlist.id == id) existing = playlist;
    }
    var name = (body['name']?.toString() ?? '').trim();

    if (type == 'xtream') {
      var server = (body['url']?.toString() ?? '').trim();
      final username = (body['username']?.toString() ?? '').trim();
      final password = body['password']?.toString() ?? '';
      if (server.isEmpty || username.isEmpty || password.isEmpty) {
        return {
          'ok': false,
          'error': 'Server, username and password are required',
        };
      }
      if (!server.startsWith('http://') && !server.startsWith('https://')) {
        server = 'http://$server';
      }
      while (server.endsWith('/')) {
        server = server.substring(0, server.length - 1);
      }
      if (name.isEmpty) name = Uri.tryParse(server)?.host ?? 'Xtream';
      final unchanged =
          existing != null &&
          existing.type == 'xtream' &&
          existing.url == server &&
          existing.username == username &&
          existing.password == password;
      var expiry = (body['expiry']?.toString() ?? '').trim();
      if (expiry.isEmpty) {
        expiry = unchanged ? existing.expiry : '';
      }
      final config = PlaylistConfig(
        id: id,
        type: 'xtream',
        name: name,
        url: server,
        username: username,
        password: password,
        expiry: expiry,
        visibleCategories: existing?.visibleCategories ?? const {},
      );
      final wasActive = Repository.I.config?.id == config.id;
      final saved = await Repository.I.savePlaylist(config, activate: wasActive);
      return {
        'ok': true,
        'id': saved.id,
        'message': wasActive
            ? 'Saved.'
            : 'Saved. Select it on the TV to activate the Xtream account.',
      };
    }

    if (type == 'stalker' || type == 'mag') {
      final portal = StalkerApi.normalizePortal(body['url']?.toString() ?? '');
      final mac = StalkerApi.normalizeMac(body['mac']?.toString() ?? '');
      if (portal.isEmpty) {
        return {'ok': false, 'error': 'Portal URL is required'};
      }
      if (!StalkerApi.isValidMac(mac)) {
        return {'ok': false, 'error': 'A valid MAC address is required'};
      }
      if (name.isEmpty) name = Uri.tryParse(portal)?.host ?? 'MAG portal';
      final unchanged =
          existing != null &&
          (existing.type == 'stalker' || existing.type == 'mag') &&
          existing.url == portal &&
          existing.mac == mac;
      var expiry = (body['expiry']?.toString() ?? '').trim();
      if (expiry.isEmpty) {
        expiry = unchanged ? existing.expiry : '';
      }
      final config = PlaylistConfig(
        id: id,
        type: 'stalker',
        name: name,
        url: portal,
        mac: mac,
        expiry: expiry,
        visibleCategories: existing?.visibleCategories ?? const {},
      );
      final wasActive = Repository.I.config?.id == config.id;
      final saved = await Repository.I.savePlaylist(config, activate: wasActive);
      return {
        'ok': true,
        'id': saved.id,
        'message': wasActive
            ? 'Saved.'
            : 'Saved. Select it on the TV to connect to the MAG portal.',
      };
    }

    var url = (body['url']?.toString() ?? '').trim();
    if (url.isEmpty) return {'ok': false, 'error': 'M3U link is required'};
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'http://$url';
    }
    // Xtream panels are commonly shared as get.php?username=..&password=..
    // links. Detect them here and store an Xtream account directly, so the
    // panel and the TV both use the fast API without any extra conversion.
    final detected = PlaylistConfig.fromXtreamUrl(url);
    if (detected != null) {
      if (name.isEmpty) name = detected.name;
      final config = PlaylistConfig(
        id: id,
        type: 'xtream',
        name: name,
        url: detected.url,
        username: detected.username,
        password: detected.password,
        expiry: existing?.expiry ?? '',
        visibleCategories: existing?.visibleCategories ?? const {},
      );
      final wasActive = Repository.I.config?.id == config.id;
      final saved = await Repository.I.savePlaylist(
        config,
        activate: wasActive,
      );
      return {
        'ok': true,
        'id': saved.id,
        'converted': true,
        'message': wasActive
            ? 'Saved as an Xtream account.'
            : 'Saved as an Xtream account. Select it on the TV to activate it.',
      };
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (name.isEmpty) name = Uri.tryParse(url)?.host ?? 'Playlist';

    final config = PlaylistConfig(
      id: id,
      type: 'm3u',
      name: name,
      url: url,
      username: '',
      password: '',
      expiry: '',
    );
    final wasActive = Repository.I.config?.id == config.id;
    // M3U lists are downloaded on the TV (the import takes a while and shows
    // progress there), so a new M3U is saved without being activated.
    final saved = await Repository.I.savePlaylist(config, activate: wasActive);
    return {
      'ok': true,
      'id': saved.id,
      'message': wasActive
          ? 'Saved. Tap "Reload list" to refresh this M3U list.'
          : 'Saved. Tap "Load now" to download this M3U list on the device.',
    };
  }

  Future<Map<String, dynamic>> _testProvider(Map<String, dynamic> body) async {
    final type = (body['type']?.toString() ?? 'm3u').toLowerCase();
    try {
      if (type == 'xtream') {
        var server = (body['url']?.toString() ?? '').trim();
        final username = (body['username']?.toString() ?? '').trim();
        final password = body['password']?.toString() ?? '';
        if (server.isEmpty || username.isEmpty || password.isEmpty) {
          return {
            'ok': false,
            'connected': false,
            'expired': false,
            'expiry': '',
            'status': 'not_connected',
            'error': 'Server, username and password are required',
          };
        }
        if (!server.startsWith('http://') && !server.startsWith('https://')) {
          server = 'http://$server';
        }
        while (server.endsWith('/')) {
          server = server.substring(0, server.length - 1);
        }
        final info = await XtreamApi(server, username, password).serverInfo();
        final userInfo = (info['user_info'] as Map?) ?? const {};
        final auth = userInfo['auth'];
        final connected = auth == 1 || auth == '1';
        final expiry = _epochToDdMmYyyy(userInfo['exp_date']);
        final expired = connected && expiry.isNotEmpty && _isExpiredDdMmYyyy(expiry);
        if (!connected) {
          return {
            'ok': false,
            'connected': false,
            'expired': false,
            'expiry': expiry,
            'status': 'not_connected',
            'error': 'Authentication failed',
          };
        }
        if (expired) {
          return {
            'ok': false,
            'connected': true,
            'expired': true,
            'expiry': expiry,
            'status': 'expired',
            'error': 'Connected but the subscription is expired',
          };
        }
        final saveBody = Map<String, dynamic>.from(body)
          ..['url'] = server
          ..['expiry'] = expiry;
        final saved = await _save(saveBody);
        return {
          'ok': true,
          'connected': true,
          'expired': false,
          'expiry': expiry,
          'status': 'connected',
          'id': saved['id'],
          'message': expiry.isEmpty
              ? 'Connected. Saved to playlist.'
              : 'Connected. Expires $expiry. Saved to playlist.',
        };
      }

      if (type == 'stalker' || type == 'mag') {
        final portal = StalkerApi.normalizePortal(body['url']?.toString() ?? '');
        final mac = StalkerApi.normalizeMac(body['mac']?.toString() ?? '');
        if (portal.isEmpty) {
          return {
            'ok': false,
            'connected': false,
            'expired': false,
            'expiry': '',
            'status': 'not_connected',
            'error': 'Portal URL is required',
          };
        }
        if (!StalkerApi.isValidMac(mac)) {
          return {
            'ok': false,
            'connected': false,
            'expired': false,
            'expiry': '',
            'status': 'not_connected',
            'error': 'A valid MAC address is required',
          };
        }
        final api = StalkerApi(portal, mac);
        await api.connect();
        final expiry = await api.accountExpiry();
        final expired = expiry.isNotEmpty && _isExpiredDdMmYyyy(expiry);
        if (expired) {
          return {
            'ok': false,
            'connected': true,
            'expired': true,
            'expiry': expiry,
            'status': 'expired',
            'error': 'Connected but the subscription is expired',
          };
        }
        final saveBody = Map<String, dynamic>.from(body)
          ..['url'] = portal
          ..['mac'] = mac
          ..['expiry'] = expiry;
        final saved = await _save(saveBody);
        return {
          'ok': true,
          'connected': true,
          'expired': false,
          'expiry': expiry,
          'status': 'connected',
          'id': saved['id'],
          'message': expiry.isEmpty
              ? 'Connected. Saved to playlist.'
              : 'Connected. Expires $expiry. Saved to playlist.',
        };
      }

      var url = (body['url']?.toString() ?? '').trim();
      if (url.isEmpty) {
        return {
          'ok': false,
          'connected': false,
          'expired': false,
          'expiry': '',
          'status': 'not_connected',
          'error': 'M3U link is required',
        };
      }
      final detected = PlaylistConfig.fromXtreamUrl(url);
      if (detected != null) {
        return _testProvider({
          'type': 'xtream',
          'name': body['name'],
          'url': detected.url,
          'username': detected.username,
          'password': detected.password,
        });
      }
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        url = 'http://$url';
      }
      while (url.endsWith('/')) {
        url = url.substring(0, url.length - 1);
      }
      final response = await http
          .get(
            Uri.parse(url),
            headers: const {
              'User-Agent': 'VLC/3.0.20 LibVLC/3.0.20',
              'Accept': '*/*',
            },
          )
          .timeout(const Duration(seconds: 15));
      final bodyText = response.body;
      final connected =
          response.statusCode < 400 && bodyText.contains('#EXTINF');
      if (!connected) {
        return {
          'ok': false,
          'connected': false,
          'expired': false,
          'expiry': '',
          'status': 'not_connected',
          'error': response.statusCode >= 400
              ? 'HTTP ${response.statusCode}'
              : 'The link does not contain a valid M3U playlist',
        };
      }
      final saved = await _save({'type': 'm3u', 'name': body['name'], 'url': url});
      return {
        'ok': true,
        'connected': true,
        'expired': false,
        'expiry': '',
        'status': 'connected',
        'id': saved['id'],
        'message': 'Connected. Saved to playlist.',
      };
    } catch (e) {
      return {
        'ok': false,
        'connected': false,
        'expired': false,
        'expiry': '',
        'status': 'not_connected',
        'error': '$e',
      };
    }
  }

  String _epochToDdMmYyyy(dynamic value) {
    final seconds = int.tryParse(value?.toString() ?? '');
    if (seconds == null || seconds <= 0) return '';
    final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  bool _isExpiredDdMmYyyy(String expiry) {
    final parts = expiry.split('/');
    if (parts.length != 3) return false;
    final day = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final year = int.tryParse(parts[2]);
    if (day == null || month == null || year == null) return false;
    try {
      final date = DateTime(year, month, day);
      final today = DateTime.now();
      final todayStart = DateTime(today.year, today.month, today.day);
      return date.isBefore(todayStart);
    } catch (_) {
      return false;
    }
  }

  /// Downloads an M3U list on the device running Streamplayer and reports a
  /// readable error to the browser when the provider is unreachable.
  Future<Map<String, dynamic>> _downloadM3u(PlaylistConfig c) async {
    try {
      await Repository.I.importM3u(
        c.url,
        playlistId: c.id,
        onProgress: (_, __) {},
      );
      await Repository.I.reload();
      final count = await Repository.I.m3uCount(c.id);
      return {'ok': true, 'message': 'Loaded $count items.', 'count': count};
    } catch (e) {
      return {'ok': false, 'error': '$e'};
    }
  }

  /// Identity shown next to the LAN address, so the administrator can copy it
  /// into the remote panel and push Xtream / MAG servers to this exact box.
  Future<Map<String, dynamic>> _identity() async {
    try {
      final device = await LicenseService.I.identity();
      final candidates = LicenseService.I.candidates(device);
      return <String, dynamic>{
        'ok': true,
        'address': address,
        'fingerprint': candidates.isEmpty ? '' : candidates.first,
        'deviceKey': LicenseService.I.deviceKey(device) ?? '',
        'model': device.model,
      };
    } catch (_) {
      return <String, dynamic>{
        'ok': false,
        'address': address,
        'fingerprint': '',
        'deviceKey': '',
        'model': '',
      };
    }
  }

  Future<void> _json(HttpResponse response, Map<String, dynamic> data) async {
    response.headers.contentType = ContentType.json;
    response.headers.set('Cache-Control', 'no-store');
    response.write(jsonEncode(data));
    await response.close();
  }

  /// Subtitle settings exposed to the LAN page. Secrets (API keys and the
  /// OpenSubtitles password) never leave the box; the page only learns whether
  /// a value is already saved so it can show a "leave blank to keep" hint.
  static Map<String, dynamic> _publicSubtitleSettings(
    SubtitleSettings settings,
  ) {
    return {
      'auto': settings.autoDownload,
      'languages': settings.languages,
      'opensubtitles_user_set': settings.openSubtitlesUser.isNotEmpty,
      'opensubtitles_key_set': settings.openSubtitlesKey.isNotEmpty,
      'opensubtitles_pass_set': settings.openSubtitlesPass.isNotEmpty,
      'subdl_key_set': settings.subdlKey.isNotEmpty,
    };
  }

  Future<void> _html(HttpResponse response) async {
    response.headers.contentType = ContentType.html;
    final identity = await _identity();
    final encoded = jsonEncode(identity).replaceAll('<', r'\u003c');
    response.write(
      _page
          .replaceFirst(
            '/*__IDENTITY__*/',
            'const DEVICE_INFO = $encoded;',
          )
          .replaceAll('__APP_VERSION__', kAppVersion),
    );
    await response.close();
  }

  Future<void> _subtitlesHtml(HttpResponse response) async {
    response.headers.contentType = ContentType.html;
    response.write(
      _subtitlesPage.replaceAll('__APP_VERSION__', kAppVersion),
    );
    await response.close();
  }

  static const String _page = r'''<!doctype html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Streamplayer - Playlists</title>
<style>
    :root { color-scheme: dark; }
    * { box-sizing: border-box; }
    [hidden] { display: none !important; }
    html, body { height: 100%; }
    body { margin: 0; min-height: 100vh; display: flex; flex-direction: column;
           font-family: "Montserrat", system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
           background:
             radial-gradient(1100px 760px at 8% 18%, #2b3199 0%, rgba(43,49,153,0) 58%),
             radial-gradient(1000px 720px at 96% 12%, #cf6a3c 0%, rgba(207,106,60,0) 58%),
             radial-gradient(900px 700px at 50% 28%, #6a2a8a 0%, rgba(106,42,138,0) 62%),
             linear-gradient(150deg, #1a1440 0%, #2a1650 30%, #5a1b3a 65%, #8a3324 100%);
           background-attachment: fixed;
           color: #ffffff; }

    /* ---------- header ---------- */
    .site-header { position: sticky; top: 0; z-index: 20;
                   width: min(1200px, calc(100% - 24px)); margin: 12px auto 0;
                   display: flex; align-items: center; justify-content: space-between; gap: 16px; flex-wrap: wrap;
                   padding: 11px 16px; border-radius: 16px;
                   background: linear-gradient(135deg, #9e1f2b 0%, #7a1420 48%, #540c15 100%);
                   border: 1px solid rgba(89,224,255,.30); backdrop-filter: blur(14px);
                   box-shadow: 0 18px 42px rgba(0,0,0,.42), inset 0 1px 0 rgba(255,255,255,.20); }
    .header-inner { display: flex; align-items: center; justify-content: space-between; gap: 14px; flex-wrap: wrap; width: 100%; }
    .brand { display: flex; align-items: center; gap: 12px; }
    .brand .logo { width: 42px; height: 42px; flex: 0 0 auto; filter: drop-shadow(0 4px 14px rgba(89,224,255,.35)); }
    h1 { margin: 0; font-size: 23px; font-weight: 700; letter-spacing: .3px; line-height: 1.1; }
    h1 span { color: #59E0FF; }
    .brand .muted { margin-top: 2px; font-size: 12px; letter-spacing: .4px; }
    .nav { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
    .nav-btn { display: inline-flex; align-items: center; justify-content: center; gap: 8px;
              padding: 8px 12px; border: 1px solid rgba(255,255,255,.34); border-radius: 11px;
              background: transparent; color: #ffffff; text-decoration: none; font-size: 12.5px; font-weight: 800; }
    .nav-btn:hover { background: rgba(255,255,255,.11); }
    .nav-btn svg { width: 18px; height: 18px; flex: 0 0 auto; }
    .nav-btn.active { border-color: rgba(89,224,255,.55); background: rgba(89,224,255,.13); color: #8be9ff; }
    .header-meta { display: flex; align-items: center; gap: 8px; color: #e6d9e2; font-size: 13px; }
    .status-dot { width: 7px; height: 7px; border-radius: 50%; background: #4ade80; box-shadow: 0 0 8px #4ade80; }
    .version-pill { padding: 4px 10px; border-radius: 999px; border: 1px solid rgba(89,224,255,.35); background: rgba(89,224,255,.12); color: #8be9ff; font-size: 12px; letter-spacing: .3px; }

    /* ---------- main ---------- */
    main { width: 100%; max-width: 980px; margin: 0 auto; padding: 22px 18px 40px;
          display: grid; gap: 18px; flex: 1 0 auto; align-content: start; }
    .card { position: relative; overflow: hidden;
            background: linear-gradient(145deg, #9e1f2b 0%, #7a1420 48%, #540c15 100%);
            border: 1px solid rgba(255,255,255,.16); border-radius: 18px; padding: 18px;
            box-shadow: 0 22px 60px rgba(0,0,0,.45), inset 0 1px 0 rgba(255,255,255,.12); }
    .top-card { border-color: rgba(89,224,255,.45); box-shadow: 0 12px 40px rgba(34,211,238,.18); }
    .card::before { content: ""; position: absolute; inset: 0 0 auto; height: 1px; background: linear-gradient(90deg, transparent, rgba(255,255,255,.38), transparent); }
    .card-head { display: flex; align-items: baseline; justify-content: space-between; gap: 10px; flex-wrap: wrap; margin-bottom: 6px; }
    h2 { margin: 0; font-size: 18px; font-weight: 600; }
    .hint { color: #e6d9e2; font-size: 12.5px; }
    .muted { color: #e6d9e2; font-size: 14px; }

    .grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0 14px; }
    .field { min-width: 0; }
    .field.span2 { grid-column: 1 / -1; }
    label { display: block; font-size: 13px; color: #e6d9e2; margin: 12px 0 5px; }
    input, select { width: 100%; padding: 12px; border-radius: 9px; border: 1px solid rgba(255,255,255,.22);
                    background: #0f0e1c; color: #ffffff; font-size: 15px; }
    input:focus, select:focus { outline: 2px solid #f5e663; border-color: transparent; }

    .row { display: flex; gap: 10px; margin-top: 14px; flex-wrap: wrap; align-items: center; }
    button { border: 0; border-radius: 9px; padding: 10px 15px; font-size: 14px; cursor: pointer;
             background: #2b2745; color: #ffffff; transition: filter .15s ease, transform .1s ease; }
    button:hover { filter: brightness(1.15); }
    button:active { transform: translateY(1px); }
    button.primary { background: linear-gradient(135deg, #f5e663, #ffd84d); color: #16121f; font-weight: 800; }
    button.danger { background: #b3243c; }
    button.danger.confirm { background: #f5e663; color: #181428; font-weight: 700; }
    button.ghost { background: transparent; border: 1px solid rgba(255,255,255,.34); }

    #msg { min-height: 20px; font-size: 14px; margin: 10px 0 0; color: #e6d9e2; }
    #msg.err { color: #ff7a90; }
    #msg.ok { color: #8ef0a8; }

    .pl { display: flex; align-items: center; justify-content: space-between; gap: 12px;
          padding: 12px 14px; border-radius: 10px; background: rgba(28,26,43,.9); margin-bottom: 10px; flex-wrap: wrap; }
    .pl.active { outline: 2px solid #f5e663; }
    .pl .name { font-weight: 600; font-size: 16px; }
    .pl .meta { color: #e6d9e2; font-size: 12px; margin-top: 3px; word-break: break-all; }
    .badge { display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: 11px;
             background: #6c5ce7; margin-left: 8px; }
    .actions { display: flex; gap: 8px; flex-wrap: wrap; }
    .empty { color: #e6d9e2; font-size: 14px; margin: 0; }

    /* ---------- footer ---------- */
    .site-footer { border-top: 1px solid rgba(255,255,255,.16); background: rgba(7,7,19,.4); }
    .footer-inner { max-width: 980px; margin: 0 auto; padding: 18px; display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap; }
    .footer-inner .muted { font-size: 13px; }
    .footer-brand { display: flex; align-items: center; gap: 8px; font-size: 14px; }
    .footer-brand strong { font-weight: 600; }
    .footer-brand strong span { color: #59E0FF; }

    @media (max-width: 640px) {
      .grid { grid-template-columns: 1fr; }
      .field.span2 { grid-column: auto; }
      .header-inner { padding: 10px 14px; }
      .nav { order: 3; width: 100%; }
      .nav-btn { flex: 1 1 0; justify-content: center; }
      main { padding: 16px 14px 30px; }
      .site-header { width: calc(100% - 20px); }
    }
  </style>
</head>
<body>
<header class="site-header">
  <div class="header-inner">
    <div class="brand">
      <svg class="logo" viewBox="0 0 48 48" aria-hidden="true">
        <defs>
          <linearGradient id="spg" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" stop-color="#8B5CF6"/>
            <stop offset=".55" stop-color="#4F7BFF"/>
            <stop offset="1" stop-color="#22D3EE"/>
          </linearGradient>
        </defs>
        <rect x="1.5" y="1.5" width="45" height="45" rx="12" fill="#0b0b17" stroke="url(#spg)" stroke-width="2"/>
        <path d="M19.5 16.2 31.5 24l-12 7.8Z" fill="url(#spg)"/>
        <path d="M35 18.5a8.5 8.5 0 0 1 0 11" fill="none" stroke="#59E0FF" stroke-width="2.1" stroke-linecap="round"/>
        <path d="M38.4 15.2a13 13 0 0 1 0 17.6" fill="none" stroke="#59E0FF" stroke-opacity=".5" stroke-width="2.1" stroke-linecap="round"/>
      </svg>
      <div>
        <h1>Stream<span>player</span></h1>
        <div class="muted">Playlist manager</div>
      </div>
    </div>
    <nav class="nav">
      <a class="nav-btn active" href="/" title="Playlists">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
          <rect x="3" y="4" width="18" height="7" rx="2"/>
          <rect x="3" y="13" width="18" height="7" rx="2"/>
          <path d="M7 7.5h.01M7 16.5h.01"/>
        </svg>
        <span>Playlists</span>
      </a>
      <a class="nav-btn" href="/subtitles" title="Subtitle settings">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
          <rect x="2.5" y="5" width="19" height="14" rx="3"/>
          <path d="M9.7 10.1a2.2 2.2 0 1 0 0 3.8M16.5 10.1a2.2 2.2 0 1 0 0 3.8"/>
        </svg>
        <span>Subtitles</span>
      </a>
    </nav>
    <div class="header-meta">
      <span class="status-dot"></span>
      <span>Web admin</span>
      <span class="version-pill">v__APP_VERSION__</span>
    </div>
  </div>
</header>

<main>
  <section class="card top-card" style="border-color:#59E0FF55;box-shadow:0 12px 40px #22D3EE22">
    <div class="card-head">
      <h2>Identifiant du boîtier / Device identity</h2>
      <span class="hint">À saisir dans le portail distant pour envoyer Xtream / MAG</span>
    </div>
    <div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:12px;margin-top:10px">
      <div style="min-width:0">
        <label style="display:block;font-size:12px;color:#9A98AC;margin:6px 0 4px">Adresse locale (ce serveur)</label>
        <div id="localAddress" style="padding:10px 12px;border-radius:9px;background:#0f0e1c;border:1px solid #ffffff22;color:#59E0FF;font:600 15px ui-monospace,Menlo,Consolas,monospace;word-break:break-all">…</div>
      </div>
      <div style="min-width:0">
        <label style="display:block;font-size:12px;color:#9A98AC;margin:6px 0 4px">MAC Address (identifiant boîtier)</label>
        <div style="display:flex;align-items:center;gap:8px;min-width:0;padding:10px 12px;border-radius:9px;background:#0f0e1c;border:1px solid #ffffff22;color:#59E0FF;font:600 15px ui-monospace,Menlo,Consolas,monospace;word-break:break-all">
          <span id="deviceMac" style="min-width:0">…</span>
          <button type="button" onclick="copyId('deviceMac')" style="flex:0 0 auto;border:1px solid #59E0FF55;background:#59E0FF14;color:#59E0FF;padding:4px 9px;font-size:12px">Copier</button>
        </div>
      </div>
      <div style="min-width:0">
        <label style="display:block;font-size:12px;color:#9A98AC;margin:6px 0 4px">Device Key (6 chiffres)</label>
        <div style="display:flex;align-items:center;gap:8px;min-width:0;padding:10px 12px;border-radius:9px;background:#0f0e1c;border:1px solid #ffffff22;color:#59E0FF;font:600 15px ui-monospace,Menlo,Consolas,monospace;word-break:break-all">
          <span id="deviceKey" style="min-width:0">…</span>
          <button type="button" onclick="copyId('deviceKey')" style="flex:0 0 auto;border:1px solid #59E0FF55;background:#59E0FF14;color:#59E0FF;padding:4px 9px;font-size:12px">Copier</button>
        </div>
      </div>
    </div>
    <p style="margin:12px 0 0;font-size:13px;color:#b9b6cc">
      Portail distant : <a href="https://azroukarim.github.io/android/device.html" target="_blank" rel="noopener" style="color:#59E0FF">azroukarim.github.io/android/device.html</a>
      — entrez la MAC, la clé et le mot de passe d’accès pour gérer les serveurs de ce boîtier.
    </p>
  </section>

  <section class="card top-card">
    <div class="card-head">
      <h2 id="formTitle">Add playlist</h2>
      <span class="hint" id="formHint">Xtream account, M3U link or MAG portal</span>
    </div>
    <form id="form">
      <input type="hidden" id="pid">
      <div class="grid">
        <div class="field">
          <label for="type">Type</label>
          <select id="type">
            <option value="m3u">M3U link</option>
            <option value="xtream">Xtream account</option>
            <option value="stalker">MAG / Stalker portal</option>
          </select>
        </div>
        <div class="field">
          <label for="name">Name</label>
          <input id="name" placeholder="My provider" autocomplete="off">
        </div>
        <div class="field span2" id="row_m3u">
          <label for="url">M3U link</label>
          <input id="url" placeholder="http://host:8080/get.php?username=...&password=..." autocomplete="off" spellcheck="false">
          <p class="hint" id="xtreamHint" hidden>Xtream link detected: it will be saved as an Xtream account.</p>
        </div>
        <div class="field span2" id="row_xtream" hidden>
          <label for="server">Server URL</label>
          <input id="server" placeholder="http://host:8080" autocomplete="off" spellcheck="false">
          <div class="grid" style="margin-top:10px">
            <div class="field">
              <label for="username">Username</label>
              <input id="username" autocomplete="off" spellcheck="false">
            </div>
            <div class="field">
              <label for="password">Password</label>
              <input id="password" type="password" autocomplete="off">
            </div>
          </div>
        </div>
        <div class="field span2" id="row_stalker" hidden>
          <label for="portal">Portal URL</label>
          <input id="portal" placeholder="http://host:8080/c/" autocomplete="off" spellcheck="false">
          <div class="grid" style="margin-top:10px">
            <div class="field span2">
              <label for="mac">MAC address</label>
              <input id="mac" placeholder="00:1A:79:12:34:56" autocomplete="off" spellcheck="false">
            </div>
          </div>
          <p class="hint">The /c/ path is added automatically when missing.</p>
        </div>
      </div>
      <div class="row">
        <button class="primary" type="submit">Save playlist</button>
        <button class="ghost" type="button" id="testProvider">Test</button>
        <button class="ghost" type="button" id="reset">New / clear</button>
      </div>
      <p id="msg"></p>
      <p id="testMsg"></p>
    </form>
  </section>

  <section class="card">
    <h2>Saved playlists</h2>
    <div id="list" style="margin-top:12px"><p class="empty">Loading...</p></div>
  </section>
</main>

<footer class="site-footer">
  <div class="footer-inner">
    <div class="footer-brand"><strong>Stream<span>player</span></strong><span class="muted">v__APP_VERSION__</span></div>
    <div class="muted">Xtream · M3U · MAG playlists · manage them from any browser</div>
  </div>
</footer>
<script>
/*__IDENTITY__*/
let items = [];
let activeId = '';
const $ = (id) => document.getElementById(id);

function showIdentity() {
  const info = (typeof DEVICE_INFO === 'object' && DEVICE_INFO) ? DEVICE_INFO : {};
  $('localAddress').textContent = info.address || window.location.origin;
  $('deviceMac').textContent = info.fingerprint || 'Indisponible';
  $('deviceKey').textContent = info.deviceKey || 'Indisponible';
}

async function copyId(id) {
  const value = $(id).textContent.trim();
  if (!value || value === '…' || value === 'Indisponible') return;
  try { await navigator.clipboard.writeText(value); } catch (e) {}
}

showIdentity();
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));

function typeLabel(type) {
  if (type === 'xtream') return 'XTREAM';
  if (type === 'stalker' || type === 'mag') return 'MAG';
  return 'M3U';
}

function isXtreamLink(raw) {
  try {
    const u = new URL(raw.startsWith('http') ? raw : 'http://' + raw);
    return !!(u.searchParams.get('username') && u.searchParams.get('password'));
  } catch (e) { return false; }
}

function syncFields() {
  const type = $('type').value;
  $('row_m3u').hidden = type !== 'm3u';
  $('row_xtream').hidden = type !== 'xtream';
  $('row_stalker').hidden = type !== 'stalker' && type !== 'mag';
  $('formHint').textContent = type === 'stalker' || type === 'mag'
    ? 'MAG portal URL (…/c/) and the registered MAC address'
    : type === 'xtream'
      ? 'Xtream server, username and password'
      : 'Paste an M3U link to save it in Streamplayer';
  const raw = ($('url').value || '').trim();
  $('xtreamHint').hidden = !(type === 'm3u' && isXtreamLink(raw));
}

function render() {
  const box = $('list');
  if (!items.length) { box.innerHTML = '<p class="empty">No playlist yet. Add one above.</p>'; return; }
  box.innerHTML = items.map((p) => {
    const isX = p.type === 'xtream';
    const isM = p.type === 'stalker' || p.type === 'mag';
    const meta = isX
      ? esc(p.url) + (p.username ? '  ·  ' + esc(p.username) : '')
      : isM
        ? esc(p.url) + (p.mac ? '  ·  ' + esc(p.mac) : '')
        : esc(p.url);
    const exp = p.expiry ? '<span class="badge">Expires ' + esc(p.expiry) + '</span>' : '';
    const active = p.id === activeId ? ' active' : '';
    const state = p.type === 'm3u'
      ? (p.ready ? '  ·  ready (' + (p.count || 0) + ' items)' : '  ·  not downloaded')
      : '';
    return '<div class="pl' + active + '">' +
      '<div><div class="name">' + esc(p.name || p.url) + exp + '</div>' +
      '<div class="meta">' + typeLabel(p.type) + ' · ' + meta + state + '</div></div>' +
      '<div class="actions">' +
      (p.id === activeId
        ? '<button disabled>Active</button>'
        : ((isX || isM || p.ready)
            ? '<button class="primary" onclick="act(\'' + p.id + '\')">Activate</button>'
            : '')) +
      (p.type === 'm3u'
        ? '<button onclick="importList(\'' + p.id + '\', this)">' +
          (p.ready ? 'Reload list' : 'Load now') + '</button>'
        : '') +
      '<button onclick="edit(\'' + p.id + '\')">Edit</button>' +
      '<button class="danger" onclick="askDel(\'' + p.id + '\', this)">Delete</button>' +
      '</div></div>';
  }).join('');
}

async function load() {
  try {
    const res = await fetch('/api/list');
    const data = await res.json();
    items = data.items || [];
    activeId = data.active || '';
    render();
  } catch (e) { $('list').innerHTML = '<p class="empty">Cannot load playlists.</p>'; }
}

function fill(p) {
  const type = p ? (p.type === 'mag' ? 'stalker' : p.type) : 'm3u';
  $('pid').value = p ? p.id : '';
  $('type').value = type;
  $('name').value = p ? (p.name || '') : '';
  $('url').value = p && type === 'm3u' ? (p.url || '') : '';
  $('server').value = p && type === 'xtream' ? (p.url || '') : '';
  $('username').value = p && type === 'xtream' ? (p.username || '') : '';
  $('password').value = p && type === 'xtream' ? (p.password || '') : '';
  $('portal').value = p && type === 'stalker' ? (p.url || '') : '';
  $('mac').value = p && type === 'stalker' ? (p.mac || '') : '';
  $('formTitle').textContent = p ? 'Edit playlist' : 'Add playlist';
  syncFields();
  $('msg').textContent = '';
  $('msg').className = '';
  window.scrollTo({ top: 0, behavior: 'smooth' });
}

function edit(id) { const p = items.find((x) => x.id === id); if (p) fill(p); }

function showMsg(text, cls) {
  const m = $('msg');
  m.className = cls || '';
  m.textContent = text || '';
}

// Some mobile browsers suppress native confirm()/alert(), which made the
// Delete button look dead. Confirm inside the page instead.
let pendingDelete = '';
function askDel(id, btn) {
  if (pendingDelete !== id) {
    pendingDelete = id;
    btn.textContent = 'Confirm delete';
    btn.classList.add('confirm');
    showMsg('Tap Delete again to remove this playlist.', '');
    setTimeout(() => { if (pendingDelete === id) { pendingDelete = ''; render(); } }, 8000);
    return;
  }
  pendingDelete = '';
  del(id);
}

async function del(id) {
  showMsg('Deleting...', '');
  try {
    const res = await fetch('/api/delete', { method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({ id }) });
    const data = await res.json().catch(() => ({}));
    if (!res.ok || data.ok === false) {
      showMsg(data.error || 'Could not delete this playlist.', 'err');
      return;
    }
    showMsg('Playlist deleted.', 'ok');
  } catch (e) {
    showMsg('Network error while deleting.', 'err');
  }
  await load();
}

async function importList(id, btn) {
  if (btn) { btn.disabled = true; btn.textContent = 'Loading...'; }
  showMsg('Downloading the M3U list on the device...', '');
  try {
    const res = await fetch('/api/import', { method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({ id }) });
    const data = await res.json().catch(() => ({}));
    if (!res.ok || data.ok === false) {
      showMsg(data.error || 'Could not download this list.', 'err');
      await load();
      return;
    }
    showMsg(data.message || 'List loaded.', 'ok');
  } catch (e) {
    showMsg('Network error while downloading.', 'err');
  }
  await load();
}

async function act(id) {
  const res = await fetch('/api/activate', { method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({ id }) });
  const data = await res.json();
  if (!data.ok) alert(data.error || 'Could not activate this playlist.');
  await load();
}

$('reset').addEventListener('click', () => fill(null));
$('type').addEventListener('change', syncFields);
$('url').addEventListener('input', syncFields);
function formBody() {
  const type = $('type').value;
  return {
    id: $('pid').value,
    type: type,
    name: $('name').value.trim(),
    url: type === 'xtream' ? $('server').value.trim()
      : type === 'stalker' ? $('portal').value.trim()
      : $('url').value.trim(),
    username: type === 'xtream' ? $('username').value.trim() : '',
    password: type === 'xtream' ? $('password').value : '',
    mac: type === 'stalker' ? $('mac').value.trim() : '',
  };
}

$('form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const body = formBody();
  const msg = $('msg');
  msg.className = '';
  msg.textContent = 'Saving...';
  try {
    const res = await fetch('/api/save', { method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify(body) });
    const data = await res.json();
    if (!data.ok) { msg.className = 'err'; msg.textContent = data.error || 'Could not save.'; return; }
    msg.className = 'ok';
    msg.textContent = data.message || 'Saved.';
    fill(null);
    await load();
  } catch (err) {
    msg.className = 'err';
    msg.textContent = 'Network error.';
  }
});

$('testProvider').addEventListener('click', async () => {
  const msg = $('testMsg');
  const body = formBody();
  msg.className = '';
  msg.textContent = 'Testing from the box...';
  try {
    const res = await fetch('/api/test', { method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify(body) });
    const data = await res.json();
    if (!data.ok) {
      msg.className = 'err';
      msg.textContent = (data.status === 'expired' ? 'Expired' : 'Not connected') +
        (data.expiry ? ' · ' + data.expiry : '') +
        (data.error ? ' · ' + data.error : '');
      return;
    }
    msg.className = 'ok';
    msg.textContent = 'Connected' + (data.expiry ? ' · Expires ' + data.expiry : '') +
      ' · Saved to playlist.';
    await load();
  } catch (err) {
    msg.className = 'err';
    msg.textContent = 'Network error.';
  }
});

syncFields();
load();
</script>
</body>
</html>''';

  static const String _subtitlesPage = r'''<!doctype html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Streamplayer - Subtitles</title>
<style>
    :root { color-scheme: dark; }
    * { box-sizing: border-box; }
    [hidden] { display: none !important; }
    html, body { height: 100%; }
    body { margin: 0; min-height: 100vh; display: flex; flex-direction: column;
           font-family: "Montserrat", system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
           background:
             radial-gradient(1100px 760px at 8% 18%, #2b3199 0%, rgba(43,49,153,0) 58%),
             radial-gradient(1000px 720px at 96% 12%, #cf6a3c 0%, rgba(207,106,60,0) 58%),
             radial-gradient(900px 700px at 50% 28%, #6a2a8a 0%, rgba(106,42,138,0) 62%),
             linear-gradient(150deg, #1a1440 0%, #2a1650 30%, #5a1b3a 65%, #8a3324 100%);
           background-attachment: fixed;
           color: #ffffff; }

    /* ---------- header ---------- */
    .site-header { position: sticky; top: 0; z-index: 20;
                   width: min(1200px, calc(100% - 24px)); margin: 12px auto 0;
                   display: flex; align-items: center; justify-content: space-between; gap: 16px; flex-wrap: wrap;
                   padding: 11px 16px; border-radius: 16px;
                   background: linear-gradient(135deg, #9e1f2b 0%, #7a1420 48%, #540c15 100%);
                   border: 1px solid rgba(89,224,255,.30); backdrop-filter: blur(14px);
                   box-shadow: 0 18px 42px rgba(0,0,0,.42), inset 0 1px 0 rgba(255,255,255,.20); }
    .header-inner { display: flex; align-items: center; justify-content: space-between; gap: 14px; flex-wrap: wrap; width: 100%; }
    .brand { display: flex; align-items: center; gap: 12px; }
    .brand .logo { width: 42px; height: 42px; flex: 0 0 auto; filter: drop-shadow(0 4px 14px rgba(89,224,255,.35)); }
    h1 { margin: 0; font-size: 23px; font-weight: 700; letter-spacing: .3px; line-height: 1.1; }
    h1 span { color: #59E0FF; }
    .brand .muted { margin-top: 2px; font-size: 12px; letter-spacing: .4px; }
    .nav { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
    .nav-btn { display: inline-flex; align-items: center; justify-content: center; gap: 8px;
              padding: 8px 12px; border: 1px solid rgba(255,255,255,.34); border-radius: 11px;
              background: transparent; color: #ffffff; text-decoration: none; font-size: 12.5px; font-weight: 800; }
    .nav-btn:hover { background: rgba(255,255,255,.11); }
    .nav-btn svg { width: 18px; height: 18px; flex: 0 0 auto; }
    .nav-btn.active { border-color: rgba(89,224,255,.55); background: rgba(89,224,255,.13); color: #8be9ff; }
    .header-meta { display: flex; align-items: center; gap: 8px; color: #e6d9e2; font-size: 13px; }
    .status-dot { width: 7px; height: 7px; border-radius: 50%; background: #4ade80; box-shadow: 0 0 8px #4ade80; }
    .version-pill { padding: 4px 10px; border-radius: 999px; border: 1px solid rgba(89,224,255,.35); background: rgba(89,224,255,.12); color: #8be9ff; font-size: 12px; letter-spacing: .3px; }

    /* ---------- main ---------- */
    main { width: 100%; max-width: 980px; margin: 0 auto; padding: 22px 18px 40px;
          display: grid; gap: 18px; flex: 1 0 auto; align-content: start; }
    .card { position: relative; overflow: hidden;
            background: linear-gradient(145deg, #9e1f2b 0%, #7a1420 48%, #540c15 100%);
            border: 1px solid rgba(255,255,255,.16); border-radius: 18px; padding: 18px;
            box-shadow: 0 22px 60px rgba(0,0,0,.45), inset 0 1px 0 rgba(255,255,255,.12); }
    .top-card { border-color: rgba(89,224,255,.45); box-shadow: 0 12px 40px rgba(34,211,238,.18); }
    .card::before { content: ""; position: absolute; inset: 0 0 auto; height: 1px; background: linear-gradient(90deg, transparent, rgba(255,255,255,.38), transparent); }
    .card-head { display: flex; align-items: baseline; justify-content: space-between; gap: 10px; flex-wrap: wrap; margin-bottom: 6px; }
    h2 { margin: 0; font-size: 18px; font-weight: 600; }
    .hint { color: #e6d9e2; font-size: 12.5px; }
    .muted { color: #e6d9e2; font-size: 14px; }

    .grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0 14px; }
    .field { min-width: 0; }
    .field.span2 { grid-column: 1 / -1; }
    label { display: block; font-size: 13px; color: #e6d9e2; margin: 12px 0 5px; }
    input, select { width: 100%; padding: 12px; border-radius: 9px; border: 1px solid rgba(255,255,255,.22);
                    background: #0f0e1c; color: #ffffff; font-size: 15px; }
    input:focus, select:focus { outline: 2px solid #f5e663; border-color: transparent; }

    .row { display: flex; gap: 10px; margin-top: 14px; flex-wrap: wrap; align-items: center; }
    button { border: 0; border-radius: 9px; padding: 10px 15px; font-size: 14px; cursor: pointer;
             background: #2b2745; color: #ffffff; transition: filter .15s ease, transform .1s ease; }
    button:hover { filter: brightness(1.15); }
    button:active { transform: translateY(1px); }
    button.primary { background: linear-gradient(135deg, #f5e663, #ffd84d); color: #16121f; font-weight: 800; }
    button.danger { background: #b3243c; }
    button.danger.confirm { background: #f5e663; color: #181428; font-weight: 700; }
    button.ghost { background: transparent; border: 1px solid rgba(255,255,255,.34); }

    #msg { min-height: 20px; font-size: 14px; margin: 10px 0 0; color: #e6d9e2; }
    #msg.err { color: #ff7a90; }
    #msg.ok { color: #8ef0a8; }

    .pl { display: flex; align-items: center; justify-content: space-between; gap: 12px;
          padding: 12px 14px; border-radius: 10px; background: rgba(28,26,43,.9); margin-bottom: 10px; flex-wrap: wrap; }
    .pl.active { outline: 2px solid #f5e663; }
    .pl .name { font-weight: 600; font-size: 16px; }
    .pl .meta { color: #e6d9e2; font-size: 12px; margin-top: 3px; word-break: break-all; }
    .badge { display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: 11px;
             background: #6c5ce7; margin-left: 8px; }
    .actions { display: flex; gap: 8px; flex-wrap: wrap; }
    .empty { color: #e6d9e2; font-size: 14px; margin: 0; }

    /* ---------- footer ---------- */
    .site-footer { border-top: 1px solid rgba(255,255,255,.16); background: rgba(7,7,19,.4); }
    .footer-inner { max-width: 980px; margin: 0 auto; padding: 18px; display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap; }
    .footer-inner .muted { font-size: 13px; }
    .footer-brand { display: flex; align-items: center; gap: 8px; font-size: 14px; }
    .footer-brand strong { font-weight: 600; }
    .footer-brand strong span { color: #59E0FF; }

    @media (max-width: 640px) {
      .grid { grid-template-columns: 1fr; }
      .field.span2 { grid-column: auto; }
      .header-inner { padding: 10px 14px; }
      .nav { order: 3; width: 100%; }
      .nav-btn { flex: 1 1 0; justify-content: center; }
      main { padding: 16px 14px 30px; }
      .site-header { width: calc(100% - 20px); }
    }
  </style>
</head>
<body>
<header class="site-header">
  <div class="header-inner">
    <div class="brand">
      <svg class="logo" viewBox="0 0 48 48" aria-hidden="true">
        <defs>
          <linearGradient id="spg" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" stop-color="#8B5CF6"/>
            <stop offset=".55" stop-color="#4F7BFF"/>
            <stop offset="1" stop-color="#22D3EE"/>
          </linearGradient>
        </defs>
        <rect x="1.5" y="1.5" width="45" height="45" rx="12" fill="#0b0b17" stroke="url(#spg)" stroke-width="2"/>
        <path d="M19.5 16.2 31.5 24l-12 7.8Z" fill="url(#spg)"/>
        <path d="M35 18.5a8.5 8.5 0 0 1 0 11" fill="none" stroke="#59E0FF" stroke-width="2.1" stroke-linecap="round"/>
        <path d="M38.4 15.2a13 13 0 0 1 0 17.6" fill="none" stroke="#59E0FF" stroke-opacity=".5" stroke-width="2.1" stroke-linecap="round"/>
      </svg>
      <div>
        <h1>Stream<span>player</span></h1>
        <div class="muted">Subtitle settings</div>
      </div>
    </div>
    <nav class="nav">
      <a class="nav-btn" href="/" title="Playlists">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
          <rect x="3" y="4" width="18" height="7" rx="2"/>
          <rect x="3" y="13" width="18" height="7" rx="2"/>
          <path d="M7 7.5h.01M7 16.5h.01"/>
        </svg>
        <span>Playlists</span>
      </a>
      <a class="nav-btn active" href="/subtitles" title="Subtitle settings">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
          <rect x="2.5" y="5" width="19" height="14" rx="3"/>
          <path d="M9.7 10.1a2.2 2.2 0 1 0 0 3.8M16.5 10.1a2.2 2.2 0 1 0 0 3.8"/>
        </svg>
        <span>Subtitles</span>
      </a>
    </nav>
    <div class="header-meta">
      <span class="status-dot"></span>
      <span>Web admin</span>
      <span class="version-pill">v__APP_VERSION__</span>
    </div>
  </div>
</header>

<main>
  <section class="card top-card">
    <div class="card-head">
      <h2>Automatic subtitles</h2>
      <span class="hint">Subtitles are fetched when a movie or an episode starts</span>
    </div>
    <form id="form">
      <label class="toggle" for="auto">
        <input type="checkbox" id="auto">
        <span>
          <span class="title">Download subtitles automatically</span>
          <span class="desc">Looks for the best match, downloads it and turns it on in the player.</span>
        </span>
      </label>

      <h3>Preferences</h3>
      <div class="grid">
        <div class="field span2">
          <label for="languages">Languages</label>
          <input id="languages" placeholder="ar" autocomplete="off" spellcheck="false">
          <p class="hint">Comma separated ISO codes, first choice first. Example: <code>ar, en, fr</code></p>
        </div>
      </div>

      <h3>OpenSubtitles</h3>
      <p class="hint">Tried first. An account is required for downloads; search works with the API key alone. No account is bundled with the app.</p>
      <div class="grid">
        <div class="field span2">
          <label for="os_key">API key</label>
          <input id="os_key" autocomplete="off" spellcheck="false" placeholder="Paste your OpenSubtitles API key">
        </div>
        <div class="field">
          <label for="os_user">Username</label>
          <input id="os_user" autocomplete="off" spellcheck="false" placeholder="OpenSubtitles username">
        </div>
        <div class="field">
          <label for="os_pass">Password</label>
          <input id="os_pass" type="password" autocomplete="new-password" placeholder="OpenSubtitles password">
        </div>
      </div>

      <h3>SubDL</h3>
      <p class="hint">Used automatically when OpenSubtitles has no match or its download service is unavailable.</p>
      <div class="grid">
        <div class="field span2">
          <label for="sd_key">API key</label>
          <input id="sd_key" autocomplete="off" spellcheck="false" placeholder="Paste your SubDL API key">
        </div>
      </div>

      <div class="row">
        <button class="primary" type="submit">Save settings</button>
        <button class="ghost" type="button" id="reload">Reload</button>
        <button class="danger" type="button" id="clearCreds">Remove saved accounts</button>
      </div>
      <p class="hint" style="margin-top:8px">Saved keys and passwords are never sent back to the browser. Leave a secret field empty to keep its current value.</p>
      <p id="msg"></p>

      <div class="test-box">
        <h3 style="margin-top:8px">Test the providers</h3>
        <p class="hint">Save first, then download a sample subtitle for a movie. Nothing is played on the TV.</p>
        <div class="test-row">
          <input id="test_title" placeholder="Movie title, e.g. Inception" autocomplete="off">
          <input id="test_year" class="year" placeholder="Year" inputmode="numeric" autocomplete="off">
          <button class="ghost" type="button" id="test">Test download</button>
        </div>
        <p id="testMsg"></p>
      </div>
    </form>
  </section>

  <section class="card">
    <div class="card-head">
      <h2>How it works</h2>
      <span class="hint">No action needed on the TV</span>
    </div>
    <ol class="steps">
      <li>When a <strong>movie</strong> or a <strong>series episode</strong> starts, Streamplayer reads its title, year, season and episode.</li>
      <li>It searches <span class="pill">OpenSubtitles</span> first, then <span class="pill">SubDL</span>.</li>
      <li>The subtitle file is converted to UTF-8 (Arabic CP1256 included) and attached to the playing video.</li>
      <li>Choosing a subtitle manually from the player gear menu always takes priority.</li>
    </ol>
  </section>
</main>

<footer class="site-footer">
  <div class="footer-inner">
    <div class="footer-brand"><strong>Stream<span>player</span></strong><span class="muted">v__APP_VERSION__</span></div>
    <div class="muted">Subtitles · OpenSubtitles &amp; SubDL · manage them from any browser</div>
  </div>
</footer>
<script>
const $ = (id) => document.getElementById(id);

function secretField(id, isSet, placeholder) {
  const input = $(id);
  input.value = '';
  input.placeholder = isSet ? 'Saved - leave blank to keep' : placeholder;
}

async function load() {
  try {
    const res = await fetch('/api/subtitles');
    const data = await res.json();
    const s = data.settings || {};
    $('auto').checked = s.auto !== false;
    $('languages').value = s.languages || 'ar';
    secretField('os_user', s.opensubtitles_user_set, 'OpenSubtitles username');
    secretField('os_key', s.opensubtitles_key_set, 'Paste your OpenSubtitles API key');
    secretField('os_pass', s.opensubtitles_pass_set, 'OpenSubtitles password');
    secretField('sd_key', s.subdl_key_set, 'Paste your SubDL API key');
  } catch (err) {
    const msg = $('msg');
    msg.className = 'err';
    msg.textContent = 'Cannot load the subtitle settings.';
  }
}

$('reload').addEventListener('click', load);

$('clearCreds').addEventListener('click', async () => {
  if (!confirm('Remove the saved OpenSubtitles and SubDL accounts from this device?')) return;
  const msg = $('msg');
  msg.className = '';
  msg.textContent = 'Removing...';
  try {
    const res = await fetch('/api/subtitles', {
      method: 'POST',
      headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({ clear_credentials: true }),
    });
    const data = await res.json();
    if (!data.ok) {
      msg.className = 'err';
      msg.textContent = data.error || 'Could not remove the saved accounts.';
      return;
    }
    await load();
    msg.className = 'ok';
    msg.textContent = 'Saved accounts removed.';
  } catch (err) {
    msg.className = 'err';
    msg.textContent = 'Network error.';
  }
});

$('test').addEventListener('click', async () => {
  const msg = $('testMsg');
  const title = $('test_title').value.trim();
  if (!title) {
    msg.className = 'err';
    msg.textContent = 'Enter a movie title first.';
    return;
  }
  msg.className = '';
  msg.textContent = 'Searching and downloading... this can take a few seconds.';
  try {
    const res = await fetch('/api/subtitles/test', {
      method: 'POST',
      headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({ title, year: $('test_year').value.trim() }),
    });
    const data = await res.json();
    if (!data.ok) {
      msg.className = 'err';
      msg.textContent = data.error || 'The test failed.';
      return;
    }
    const size = data.bytes ? ' (' + Math.max(1, Math.round(data.bytes / 1024)) + ' KB)' : '';
    msg.className = 'ok';
    msg.textContent = 'Downloaded a ' + String(data.language || '').toUpperCase() +
      ' subtitle from ' + data.provider + size + '.';
  } catch (err) {
    msg.className = 'err';
    msg.textContent = 'Network error.';
  }
});

$('form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const msg = $('msg');
  msg.className = '';
  msg.textContent = 'Saving...';
  const body = {
    auto: $('auto').checked,
    languages: $('languages').value.trim() || 'ar',
    opensubtitles_key: $('os_key').value.trim(),
    opensubtitles_user: $('os_user').value.trim(),
    opensubtitles_pass: $('os_pass').value,
    subdl_key: $('sd_key').value.trim(),
  };
  try {
    const res = await fetch('/api/subtitles', {
      method: 'POST',
      headers: {'Content-Type': 'application/json'},
      body: JSON.stringify(body),
    });
    const data = await res.json();
    if (!data.ok) {
      msg.className = 'err';
      msg.textContent = data.error || 'Could not save.';
      return;
    }
    await load();
    msg.className = 'ok';
    msg.textContent = 'Saved. New movies and episodes will use these settings immediately.';
  } catch (err) {
    msg.className = 'err';
    msg.textContent = 'Network error.';
  }
});

load();
</script>
</body>
</html>''';
}
