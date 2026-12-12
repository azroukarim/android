import 'dart:convert';
import 'dart:isolate';

import 'package:http/http.dart' as http;

import 'models.dart';

class XtreamApi {
  final String server;
  final String username;
  final String password;

  XtreamApi(this.server, this.username, this.password);
  String get _base =>
      '$server/player_api.php?username=$username&password=$password';

  static const _timeout = Duration(seconds: 30);

  Future<Map<String, dynamic>> serverInfo() async {
    final r = await http
        .get(Uri.parse('$_base&action=get_server_info'))
        .timeout(_timeout);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  /// Standard Xtream account call: returns `user_info` (auth, status, expiry)
  /// and `server_info`. Used to check a saved playlist before switching to it.
  Future<Map<String, dynamic>> accountInfo() async {
    final r = await http.get(Uri.parse(_base)).timeout(_timeout);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  Future<String> _rawBody(String action, [String extra = '']) async {
    final r = await http
        .get(Uri.parse('$_base&action=$action$extra'))
        .timeout(_timeout);
    return r.body;
  }

  Future<List<Map<String, dynamic>>> _list(
    String action, [
    String extra = '',
  ]) async {
    final data = jsonDecode(await _rawBody(action, extra));
    if (data is List) return data.cast<Map<String, dynamic>>();
    return <Map<String, dynamic>>[];
  }

  Future<List<MediaCategory>> categories(MediaKind kind) async {
    final action = switch (kind) {
      MediaKind.live => 'get_live_categories',
      MediaKind.movie => 'get_vod_categories',
      MediaKind.series => 'get_series_categories',
    };
    final data = await _list(action);
    return data
        .map(
          (e) => MediaCategory(
            e['category_id'].toString(),
            e['category_name']?.toString() ?? '',
          ),
        )
        .toList();
  }

  /// Number of streams in each category. The Xtream category lists do not
  /// include it, so it is computed from the full stream list.
  Future<Map<String, int>> categoryCounts(MediaKind kind) async {
    final action = switch (kind) {
      MediaKind.live => 'get_live_streams',
      MediaKind.movie => 'get_vod_streams',
      MediaKind.series => 'get_series',
    };
    // Big lists (a VOD catalogue can exceed 90 MB) are decoded in a
    // background isolate: jsonDecode + the MediaItem mapping used to block
    // the UI thread for several seconds on every app start.
    final body = await _rawBody(action);
    return Isolate.run(() => _countXtreamCategories(body));
  }

  /// All the streams of [kind], in a single request. Used for search.
  Future<List<MediaItem>> allItems(MediaKind kind) async {
    final action = switch (kind) {
      MediaKind.live => 'get_live_streams',
      MediaKind.movie => 'get_vod_streams',
      MediaKind.series => 'get_series',
    };
    final body = await _rawBody(action);
    return Isolate.run(
      () => _parseXtreamItems(body, kind, server, username, password),
    );
  }

  Future<List<MediaItem>> items(MediaKind kind, String categoryId) async {
    final action = switch (kind) {
      MediaKind.live => 'get_live_streams',
      MediaKind.movie => 'get_vod_streams',
      MediaKind.series => 'get_series',
    };
    final body = await _rawBody(action, '&category_id=$categoryId');
    return Isolate.run(
      () => _parseXtreamItems(body, kind, server, username, password),
    );
  }

  Future<List<MediaItem>> seriesEpisodes(int seriesId) async {
    final r = await http
        .get(Uri.parse('$_base&action=get_series_info&series_id=$seriesId'))
        .timeout(_timeout);
    final data = jsonDecode(r.body);
    if (data is! Map<String, dynamic>) return [];
    final episodes = data['episodes'];
    final result = <MediaItem>[];
    if (episodes is Map) {
      episodes.forEach((season, list) {
        if (list is List) {
          for (final ep in list) {
            if (ep is! Map) continue;
            final id = ep['id']?.toString() ?? '';
            if (id.isEmpty) continue;
            final ext = ep['container_extension']?.toString() ?? 'mp4';
            // Xtream returns the real duration inside `info`
            // (`duration_secs` / `duration`). This is the only source for
            // MPEG-TS episodes: a raw .ts stream carries no total duration,
            // so VLC/MPV cannot report one and the UI would stay on --:--.
            final info = ep['info'];
            final infoMap = info is Map ? info : const {};
            result.add(
              MediaItem(
                id: id,
                name:
                    ('S${season}E${ep['episode_num'] ?? ep['episode'] ?? ''} '
                            '${ep['title'] ?? ''}')
                        .trim(),
                url: '$server/series/$username/$password/$id.$ext',
                duration: parseMediaDuration(
                  infoMap['duration_secs'] ??
                      infoMap['duration'] ??
                      ep['duration'] ??
                      ep['duration_secs'] ??
                      ep['duration_sec'],
                ),
                year: parseMediaYear(
                  infoMap['releasedate'] ??
                      infoMap['year'] ??
                      ep['releasedate'],
                ),
                imdbId: parseImdbId(
                  infoMap['imdb_id'] ?? infoMap['imdb'] ?? ep['imdb_id'],
                ),
                tmdbId: parseTmdbId(
                  infoMap['tmdb_id'] ?? infoMap['tmdb'] ?? ep['tmdb_id'],
                ),
              ),
            );
          }
        }
      });
    }
    return result;
  }

  /// Current/next programmes for a live stream (Xtream short EPG).
  Future<List<EpgEntry>> shortEpg(String streamId, {int limit = 4}) async {
    try {
      final r = await http
          .get(
            Uri.parse(
              '$_base&action=get_short_epg&stream_id=$streamId&limit=$limit',
            ),
          )
          .timeout(const Duration(seconds: 15));
      final data = jsonDecode(r.body);
      if (data is! Map) return const [];
      final list = data['epg_listings'];
      if (list is! List) return const [];
      final result = <EpgEntry>[];
      for (final raw in list) {
        if (raw is! Map) continue;
        final title = _decode(raw['title']);
        if (title.isEmpty) continue;
        result.add(
          EpgEntry(
            title: title,
            description: _decode(raw['description']),
            start: DateTime.tryParse(raw['start']?.toString() ?? ''),
            end: DateTime.tryParse(raw['end']?.toString() ?? ''),
            nowPlaying: raw['now_playing']?.toString() == '1',
          ),
        );
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  static String _decode(Object? value) {
    final text = value?.toString() ?? '';
    if (text.isEmpty) return '';
    try {
      final bytes = base64.decode(text);
      final decoded = utf8.decode(bytes, allowMalformed: true);
      return decoded.trim();
    } catch (_) {
      return text.trim();
    }
  }
}

/// Decodes an Xtream list and maps it to [MediaItem]s. Runs in a background
/// isolate: a VOD catalogue can exceed 90 MB and decoding it on the UI thread
/// froze the interface for several seconds on every app start.
List<MediaItem> _parseXtreamItems(
  String body,
  MediaKind kind,
  String server,
  String username,
  String password,
) {
  final data = jsonDecode(body);
  final items = <MediaItem>[];
  if (data is List) {
    for (final entry in data) {
      if (entry is Map) {
        items.add(
          _xtreamItem(
            kind,
            entry.cast<String, dynamic>(),
            server,
            username,
            password,
          ),
        );
      }
    }
  }
  return items;
}

MediaItem _xtreamItem(
  MediaKind kind,
  Map<String, dynamic> e,
  String server,
  String username,
  String password,
) {
  final rawId = e['stream_id'] ?? e['series_id'] ?? 0;
  final id = rawId.toString();
  final ext = e['container_extension']?.toString();
  final url = switch (kind) {
    MediaKind.live => '$server/live/$username/$password/$id.${ext ?? 'ts'}',
    MediaKind.movie => '$server/movie/$username/$password/$id.${ext ?? 'mp4'}',
    MediaKind.series =>
      '$server/series/$username/$password/$id.${ext ?? 'mp4'}',
  };
  final numValue = e['num'];
  // Some panels only expose the duration inside the nested `info` object.
  final info = e['info'];
  final infoMap = info is Map ? info : const {};
  return MediaItem(
    id: id,
    name: e['name']?.toString() ?? '',
    url: url,
    logo: (e['stream_icon'] ?? e['cover'] ?? e['movie_image'] ?? '').toString(),
    num: numValue is num
        ? numValue.toInt()
        : int.tryParse(numValue?.toString() ?? '') ?? 0,
    rating: double.tryParse(e['rating']?.toString() ?? '') ?? 0,
    duration: parseMediaDuration(
      infoMap['duration_secs'] ??
          infoMap['duration'] ??
          e['duration'] ??
          e['duration_secs'] ??
          e['duration_sec'],
    ),
    year: parseMediaYear(
      infoMap['releasedate'] ??
          infoMap['release_date'] ??
          e['releasedate'] ??
          infoMap['year'] ??
          e['year'],
    ),
    imdbId: parseImdbId(
      infoMap['imdb_id'] ?? infoMap['imdb'] ?? e['imdb_id'] ?? e['imdb'],
    ),
    // Xtream exposes the TMDb id as `tmdb` on the VOD stream object but as
    // `tmdb_id` inside the `info` object of get_vod_info. Without this field
    // the subtitle search cannot filter by id and picks unrelated films
    // sharing a word in the title.
    tmdbId: parseTmdbId(
      infoMap['tmdb_id'] ?? infoMap['tmdb'] ?? e['tmdb_id'] ?? e['tmdb'],
    ),
    categoryId: e['category_id']?.toString() ?? '',
  );
}

Map<String, int> _countXtreamCategories(String body) {
  final data = jsonDecode(body);
  final counts = <String, int>{};
  if (data is List) {
    for (final e in data) {
      if (e is! Map) continue;
      final id = e['category_id']?.toString();
      if (id == null || id.isEmpty) continue;
      counts[id] = (counts[id] ?? 0) + 1;
    }
  }
  return counts;
}
