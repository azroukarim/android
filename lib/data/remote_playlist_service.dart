import 'dart:convert';

import 'package:http/http.dart' as http;

import 'license_service.dart';
import 'repository.dart';

/// Receives playlists that the administrator pushed from the web panel.
///
/// The panel stores a row in `remote_playlists` for one device (MAC + Device
/// Key). This service asks Supabase for the pending rows at startup, saves
/// them with [Repository.savePlaylist] and then acknowledges them so they are
/// only delivered once. Every network / SQL error is silent: a missing table
/// or an offline box must never block the player.
class RemotePlaylistService {
  RemotePlaylistService._();

  static final RemotePlaylistService I = RemotePlaylistService._();

  static const String _projectUrl = 'https://xcuihzyekoplwxoblpxv.supabase.co';
  static const String _publishableKey =
      'sb_publishable_Dop7THLCuE0lLliWEyY9vg_MllGTnZ-';

  bool _running = false;
  bool _reporting = false;
  int _reportSequence = 0;

  /// Publishes every server configured locally so the isolated portal can
  /// display what is really on the box, not only admin-pushed playlists.
  Future<int> report() async {
    if (_reporting) return 0;
    _reporting = true;
    try {
      final identity = await LicenseService.I.identity();
      final candidates = LicenseService.I.candidates(identity);
      final deviceKey = LicenseService.I.deviceKey(identity);
      if (candidates.isEmpty || deviceKey == null) return 0;

      final servers = Repository.I.playlists.map((playlist) {
        return <String, dynamic>{
          'local_id': playlist.id,
          'type': playlist.type,
          'name': playlist.name,
          'url': playlist.url,
          'username': playlist.username,
          'password': playlist.password,
          'mac': playlist.mac,
          'is_active': true,
        };
      }).toList();

      final result = await _rpc('device_report_servers', <String, dynamic>{
        'p_fingerprint': candidates.first,
        'p_key': deviceKey,
        'p_servers': servers,
      });
      if (result is num) return result.toInt();
      return 0;
    } catch (_) {
      return 0;
    } finally {
      _reporting = false;
    }
  }

  /// Debounced variant used after local playlist changes: only the last change
  /// in a burst is uploaded.
  void scheduleReport() {
    final sequence = ++_reportSequence;
    Future<void>.microtask(() async {
      if (sequence == _reportSequence) await report();
    });
  }

  /// Downloads a Device Key changed from the isolated portal and stores it in
  /// [LicenseService], so every screen and RPC immediately uses the new value.
  /// Returns the key the app should use from now on.
  Future<String> syncDeviceKey(String fingerprint, String currentKey) async {
    final result = await _rpc('device_key_fetch', <String, dynamic>{
      'p_fingerprint': fingerprint,
      'p_key': currentKey,
    });
    final fetched = result?.toString().trim() ?? '';
    if (RegExp(r'^\d{6}$').hasMatch(fetched) && fetched != currentKey) {
      await LicenseService.I.setKeyOverride(fingerprint, fetched);
      return fetched;
    }
    return currentKey;
  }

  /// Applies edits/deletions requested from the isolated portal to the local
  /// servers, then acknowledges them so they are not replayed on next launch.
  Future<int> applyCommands() async {
    final identity = await LicenseService.I.identity();
    final candidates = LicenseService.I.candidates(identity);
    final deviceKey = LicenseService.I.deviceKey(identity);
    if (candidates.isEmpty || deviceKey == null) return 0;
    final fingerprint = candidates.first;

    final pending = await _rpc('pull_remote_commands', <String, dynamic>{
      'p_fingerprint': fingerprint,
      'p_key': deviceKey,
    });
    if (pending is! List || pending.isEmpty) return 0;

    var applied = 0;
    for (final raw in pending) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final id = row['id']?.toString() ?? '';
      final action = row['action']?.toString() ?? '';
      final localId = row['local_id']?.toString() ?? '';
      if (id.isEmpty || localId.isEmpty) continue;

      try {
        if (action == 'delete_server') {
          await Repository.I.deletePlaylist(localId);
        } else if (action == 'update_server') {
          PlaylistConfig? existing;
          for (final playlist in Repository.I.playlists) {
            if (playlist.id == localId) {
              existing = playlist;
              break;
            }
          }
          if (existing == null) {
            // Already removed locally: still acknowledge the command.
          } else {
            final type = (row['type']?.toString() ?? existing.type).toLowerCase();
            final updated = PlaylistConfig(
              id: existing.id,
              type: type == 'xtream' || type == 'm3u' || type == 'stalker'
                  ? type
                  : existing.type,
              name: row['name']?.toString() ?? existing.name,
              url: row['url']?.toString() ?? existing.url,
              username: row['username']?.toString() ?? existing.username,
              password: row['password']?.toString() ?? existing.password,
              expiry: existing.expiry,
              mac: row['mac']?.toString() ?? existing.mac,
              visibleCategories: existing.visibleCategories,
            );
            final saved = await Repository.I.savePlaylist(
              updated,
              activate: Repository.I.config?.id == localId,
            );
            if (saved.type == 'm3u' &&
                !await Repository.I.isM3uImported(saved.id)) {
              await Repository.I.importM3u(
                saved.url,
                playlistId: saved.id,
                onProgress: (_, _) {},
              );
            }
          }
        } else {
          continue;
        }
        await _rpc('ack_remote_command', <String, dynamic>{
          'p_id': id,
          'p_fingerprint': fingerprint,
          'p_key': deviceKey,
        });
        applied++;
      } catch (_) {
        // Keep the command pending: the next launch will try again.
      }
    }
    if (applied > 0) {
      await report();
    }
    return applied;
  }

  /// Returns the number of playlists imported.
  Future<int> sync() async {
    if (_running) return 0;
    _running = true;
    try {
      final identity = await LicenseService.I.identity();
      final candidates = LicenseService.I.candidates(identity);
      var deviceKey = LicenseService.I.deviceKey(identity);
      if (candidates.isEmpty || deviceKey == null) return 0;
      final fingerprint = candidates.first;

      // A key changed from device.html is adopted before any other RPC.
      deviceKey = await syncDeviceKey(fingerprint, deviceKey);

      // Portal edits/deletions of local servers are applied first.
      await applyCommands();

      final pending = await _rpc('pull_remote_playlists', <String, dynamic>{
        'p_fingerprint': fingerprint,
        'p_key': deviceKey,
      });
      if (pending is! List || pending.isEmpty) return 0;

      var imported = 0;
      for (final raw in pending) {
        if (raw is! Map) continue;
        final row = Map<String, dynamic>.from(raw);
        final config = _configFrom(row);
        if (config == null) continue;
        try {
          final saved = await Repository.I.savePlaylist(config, activate: true);
          if (saved.type == 'm3u' &&
              !await Repository.I.isM3uImported(saved.id)) {
            await Repository.I.importM3u(
              saved.url,
              playlistId: saved.id,
              onProgress: (_, _) {},
            );
          }
          imported++;
          final id = row['id']?.toString() ?? '';
          if (id.isNotEmpty) {
            await _rpc('ack_remote_playlist', <String, dynamic>{
              'p_id': id,
              'p_fingerprint': fingerprint,
              'p_key': deviceKey,
            });
          }
        } catch (_) {
          // Keep it pending: the next launch will try again.
        }
      }
      if (imported > 0) {
        await Repository.I.quickRefresh();
      }
      return imported;
    } catch (_) {
      return 0;
    } finally {
      _running = false;
    }
  }

  Future<dynamic> _rpc(String name, Map<String, dynamic> body) async {
    final response = await http
        .post(
          Uri.parse('$_projectUrl/rest/v1/rpc/$name'),
          headers: <String, String>{
            'Content-Type': 'application/json',
            'apikey': _publishableKey,
            'Authorization': 'Bearer $_publishableKey',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) return null;
    if (response.body.trim().isEmpty) return null;
    return jsonDecode(response.body);
  }

  PlaylistConfig? _configFrom(Map<String, dynamic> row) {
    final type = (row['type']?.toString() ?? '').toLowerCase();
    final name = row['name']?.toString().trim() ?? '';
    final url = row['url']?.toString().trim() ?? '';
    final username = row['username']?.toString().trim() ?? '';
    final password = row['password']?.toString() ?? '';
    final mac = row['mac']?.toString().trim() ?? '';

    if (type == 'xtream') {
      // Accept either a complete Xtream link or a server URL + credentials.
      final parsed = username.isEmpty || password.isEmpty
          ? PlaylistConfig.fromXtreamUrl(url)
          : null;
      if (parsed != null) {
        return parsed.copyWith(name: name.isEmpty ? parsed.name : name);
      }
      if (url.isEmpty || username.isEmpty || password.isEmpty) return null;
      return PlaylistConfig(
        type: 'xtream',
        name: name.isEmpty ? Uri.tryParse(url)?.host ?? 'Xtream' : name,
        url: url.endsWith('/') ? url.substring(0, url.length - 1) : url,
        username: username,
        password: password,
      );
    }

    if (type == 'm3u') {
      if (!_isHttp(url)) return null;
      return PlaylistConfig(
        type: 'm3u',
        name: name.isEmpty ? Uri.tryParse(url)?.host ?? 'Playlist' : name,
        url: url,
      );
    }

    if (type == 'stalker') {
      if (!_isHttp(url) || mac.isEmpty) return null;
      return PlaylistConfig(
        type: 'stalker',
        name: name.isEmpty ? Uri.tryParse(url)?.host ?? 'MAG' : name,
        url: url,
        mac: mac,
      );
    }

    return null;
  }

  bool _isHttp(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }
}
