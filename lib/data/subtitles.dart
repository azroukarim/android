import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// Subtitle provider settings, stored on the box and editable from the LAN
/// web admin (the "CC" button in its header).
class SubtitleSettings {
  final bool autoDownload;
  final String languages;
  final String openSubtitlesKey;
  final String openSubtitlesUser;
  final String openSubtitlesPass;
  final String subdlKey;

  const SubtitleSettings({
    this.autoDownload = true,
    this.languages = 'ar',
    this.openSubtitlesKey = '',
    this.openSubtitlesUser = '',
    this.openSubtitlesPass = '',
    this.subdlKey = '',
  });

  // No provider account is bundled with the app. The box owner enters their
  // own OpenSubtitles/SubDL credentials from the local web admin; they are
  // stored only on that device.

  List<String> get languageList {
    final list = languages
        .split(RegExp(r'[,;/\s]+'))
        .map((e) => e.trim().toLowerCase())
        .where((e) => RegExp(r'^[a-z]{2,3}$').hasMatch(e))
        .toList();
    if (list.isEmpty) return const ['ar'];
    return list;
  }

  SubtitleSettings copyWith({
    bool? autoDownload,
    String? languages,
    String? openSubtitlesKey,
    String? openSubtitlesUser,
    String? openSubtitlesPass,
    String? subdlKey,
  }) {
    return SubtitleSettings(
      autoDownload: autoDownload ?? this.autoDownload,
      languages: languages ?? this.languages,
      openSubtitlesKey: openSubtitlesKey ?? this.openSubtitlesKey,
      openSubtitlesUser: openSubtitlesUser ?? this.openSubtitlesUser,
      openSubtitlesPass: openSubtitlesPass ?? this.openSubtitlesPass,
      subdlKey: subdlKey ?? this.subdlKey,
    );
  }

  Map<String, dynamic> toJson() => {
    'auto': autoDownload,
    'languages': languages,
    'opensubtitles_key': openSubtitlesKey,
    'opensubtitles_user': openSubtitlesUser,
    'opensubtitles_pass': openSubtitlesPass,
    'subdl_key': subdlKey,
  };

  factory SubtitleSettings.fromJson(Map<String, dynamic> json) {
    String str(String key, String fallback) {
      if (!json.containsKey(key) || json[key] == null) return fallback;
      return json[key].toString().trim();
    }

    final languages = str('languages', 'ar');
    return SubtitleSettings(
      autoDownload: json['auto'] is bool
          ? json['auto'] as bool
          : json['auto']?.toString() != 'false',
      languages: languages.isEmpty ? 'ar' : languages,
      openSubtitlesKey: str('opensubtitles_key', ''),
      openSubtitlesUser: str('opensubtitles_user', ''),
      openSubtitlesPass: str('opensubtitles_pass', ''),
      subdlKey: str('subdl_key', ''),
    );
  }
}

/// A subtitle file that was downloaded and attached to the player.
class SubtitleResult {
  final String path;
  final String language;
  final String provider;
  final String title;

  const SubtitleResult({
    required this.path,
    required this.language,
    required this.provider,
    this.title = '',
  });
}

/// Downloads subtitles for movies and episodes from OpenSubtitles (fallback)
/// and SubDL.
///
/// OpenSubtitles is tried first because its files are usually cleaner; when
/// its download endpoint is unavailable (HTTP 503 happens regularly) SubDL is
/// used instead. Files are cached in the app temporary directory and converted
/// to UTF-8 so Arabic (CP1256) subtitles display correctly in mpv.
class SubtitleService {
  SubtitleService._();

  static final SubtitleService I = SubtitleService._();

  static const String _userAgent = 'Streamplayer v5.3.43';
  static const String _osBase = 'https://api.opensubtitles.com/api/v1';
  static const String _sdDownloadBase = 'https://dl.subdl.com';
  static const String _prefsKey = 'subtitles.settings';
  static const String _credentialsResetKey = 'subtitles.credentials.reset.v137';

  final ValueNotifier<SubtitleSettings> settings = ValueNotifier(
    const SubtitleSettings(),
  );

  final Map<String, SubtitleResult> _cache = {};
  String? _osToken;
  DateTime _osTokenAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          settings.value = SubtitleSettings.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
      // 5.3.137 security cleanup: earlier builds embedded the owner's
      // provider accounts and may have saved them on the box. Wipe the
      // provider credentials once, while keeping the language and automatic
      // download preferences.
      if (!(prefs.getBool(_credentialsResetKey) ?? false)) {
        final cleaned = settings.value.copyWith(
          openSubtitlesKey: '',
          openSubtitlesUser: '',
          openSubtitlesPass: '',
          subdlKey: '',
        );
        settings.value = cleaned;
        _osToken = null;
        _osTokenAt = DateTime.fromMillisecondsSinceEpoch(0);
        await prefs.setString(_prefsKey, jsonEncode(cleaned.toJson()));
        await prefs.setBool(_credentialsResetKey, true);
      }
    } catch (_) {
      // Keep the empty defaults.
    }
  }

  Future<void> save(SubtitleSettings value) async {
    final previous = settings.value;
    if (previous.openSubtitlesKey != value.openSubtitlesKey ||
        previous.openSubtitlesUser != value.openSubtitlesUser ||
        previous.openSubtitlesPass != value.openSubtitlesPass) {
      // Never keep an authenticated session after its credentials change or
      // are removed from the web admin.
      _osToken = null;
      _osTokenAt = DateTime.fromMillisecondsSinceEpoch(0);
    }
    settings.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(value.toJson()));
    } catch (_) {
      // The settings stay active for this session even if storage fails.
    }
  }

  /// Titles tried for a media item, in order. Exposed for diagnostics/tests:
  /// IPTV panels often include a channel prefix in the VOD name.
  static List<String> titleCandidates(
    MediaItem item,
    MediaKind kind,
    String groupName,
  ) {
    final query = _SubtitleQuery.from(item, kind, groupName);
    final titles = <String>[
      for (final alternate in query.alternateTitles)
        if (alternate.isNotEmpty && alternate != query.title) alternate,
      query.title,
    ];
    final raw = item.name.trim();
    if (raw.isNotEmpty && !titles.contains(raw)) titles.add(raw);
    return titles;
  }

  /// Downloads the best matching subtitle for [item], or returns null when
  /// auto-download is disabled or no provider has a match.
  ///
  /// [kind] must be movie or series; [groupName] is the movie category for
  /// movies (unused) and the series title for episodes.
  Future<SubtitleResult?> downloadFor(
    MediaItem item, {
    required MediaKind kind,
    String groupName = '',
    SubtitleSettings? override,
    int? durationSeconds,
  }) async {
    final current = override ?? settings.value;
    if (!current.autoDownload) return null;
    var query = _SubtitleQuery.from(item, kind, groupName);
    // Items opened from "Derniers lus" can lose the provider duration. The
    // player knows the real duration, so prefer it when choosing the release.
    if ((durationSeconds == null || durationSeconds <= 0) &&
        item.duration != null) {
      durationSeconds = item.duration!.inSeconds;
    }
    if (durationSeconds != null && durationSeconds > 0) {
      query = query.copyWith(durationSeconds: durationSeconds);
    }
    if (query.title.trim().isEmpty) return null;

    final langs = current.languageList;
    final dir = await _subtitleDir();
    if (dir == null) return null;

    // VOD names often include the channel/bouquet ("HBO - Movie - 4K").
    // Try the extracted movie title first: searching the raw name can return
    // an unrelated film whose release happens to share the channel prefix.
    // The full name stays as a fallback for series or unusual titles.
    final attempts = <_SubtitleQuery>[
      for (final title in query.alternateTitles)
        if (title.trim().isNotEmpty && title != query.title)
          query.copyWith(title: title),
      query,
    ];
    // The raw panel name (with quality/year tags) is still useful for titles
    // whose localised name is only indexed that way by SubDL, e.g.
    // "FR -4K Malfaisante (2026)" -> "Other Mommy".
    final rawTitle = item.name.trim();
    if (rawTitle.isNotEmpty &&
        !attempts.any((a) => a.title == rawTitle)) {
      attempts.add(query.copyWith(title: rawTitle));
    }
    for (final attempt in attempts) {
      final cacheKey =
          '${attempt.cacheKey()}|${langs.join(',')}|'
          '${current.openSubtitlesKey.hashCode}|${current.subdlKey.hashCode}';
      final cached = _cache[cacheKey];
      if (cached != null && await File(cached.path).exists()) return cached;

      var result = await _downloadOpenSubtitles(attempt, langs, current, dir);
      result ??= await _downloadSubdl(attempt, langs, current, dir);
      if (result != null) {
        _cache[cacheKey] = result;
        return result;
      }
    }
    return null;
  }

  /// Downloads a sample subtitle to verify the saved provider keys from the
  /// web admin. The result contains no file path, only provider details.
  Future<Map<String, dynamic>> testDownload(
    String title, {
    int? year,
    int? durationSeconds,
  }) async {
    final clean = title.trim();
    if (clean.isEmpty) {
      return {'ok': false, 'error': 'Enter a movie title to test'};
    }
    final name = year == null ? clean : '$clean ($year)';
    final result = await downloadFor(
      MediaItem(id: 'test', name: name, url: ''),
      kind: MediaKind.movie,
      override: settings.value.copyWith(autoDownload: true),
      durationSeconds: durationSeconds,
    );
    if (result == null) {
      return {
        'ok': false,
        'error':
            'No subtitle found. Check the keys, the languages and the TV network connection.',
      };
    }
    var bytes = 0;
    try {
      bytes = await File(result.path).length();
    } catch (_) {}
    final response = <String, dynamic>{
      'ok': true,
      'provider': result.provider,
      'language': result.language,
      'bytes': bytes,
      'release': result.title,
    };
    try {
      final range = subtitleCueRange(await File(result.path).readAsBytes());
      if (range != null) {
        response['first'] = range.first;
        response['last'] = range.last;
      }
    } catch (_) {}
    return response;
  }

  Future<Directory?> _subtitleDir() async {
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, 'subtitles'));
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // OpenSubtitles
  // ---------------------------------------------------------------------------

  Future<String?> _openSubtitlesToken(SubtitleSettings cfg) async {
    final now = DateTime.now();
    if (_osToken != null &&
        now.difference(_osTokenAt) < const Duration(hours: 12)) {
      return _osToken;
    }
    final user = cfg.openSubtitlesUser.trim();
    final pass = cfg.openSubtitlesPass;
    if (user.isEmpty || pass.isEmpty) return null;
    try {
      final response = await http
          .post(
            Uri.parse('$_osBase/login'),
            headers: {
              'Api-Key': cfg.openSubtitlesKey.trim(),
              'User-Agent': _userAgent,
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'username': user, 'password': pass}),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final token = data is Map ? data['token']?.toString() : null;
      if (token != null && token.isNotEmpty) {
        _osToken = token;
        _osTokenAt = now;
        return token;
      }
    } catch (_) {}
    return null;
  }

  Future<SubtitleResult?> _downloadOpenSubtitles(
    _SubtitleQuery query,
    List<String> languages,
    SubtitleSettings cfg,
    Directory dir,
  ) async {
    final key = cfg.openSubtitlesKey.trim();
    if (key.isEmpty) return null;
    try {
      final params = <String, String>{
        'query': query.title,
        'languages': languages.join(','),
        'type': query.isSeries ? 'episode' : 'movie',
        'order_by': 'download_count',
        'order_direction': 'desc',
      };
      if (query.year != null) params['year'] = '${query.year}';
      // Searching by the exact provider id is the strongest possible match:
      // OpenSubtitles then returns subtitles for this movie only, even when
      // another film shares the same title.
      if (query.imdbId != null) {
        params['imdb_id'] = '${query.imdbId}';
      } else if (query.tmdbId != null) {
        params['tmdb_id'] = '${query.tmdbId}';
      }
      if (query.isSeries && query.season != null) {
        params['season_number'] = '${query.season}';
      }
      if (query.isSeries && query.episode != null) {
        params['episode_number'] = '${query.episode}';
      }
      final response = await http
          .get(
            Uri.https('api.opensubtitles.com', '/api/v1/subtitles', params),
            headers: {
              'Api-Key': key,
              'User-Agent': _userAgent,
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map || data['data'] is! List) return null;

      // Score every candidate so we do not blindly take the first result (which
      // is often a different movie sharing a similar title). Prefer an exact
      // title + year match; reject candidates whose year clearly disagrees.
      final scored = <Map<String, dynamic>>[];
      for (final entry in (data['data'] as List)) {
        if (entry is! Map) continue;
        final attributes = entry['attributes'];
        if (attributes is! Map) continue;
        final details = attributes['feature_details'];
        final featureTitle = details is Map
            ? (details['title'] ?? '').toString()
            : '';
        final featureYear = details is Map
            ? int.tryParse(details['year']?.toString() ?? '')
            : null;
        final featureImdb = details is Map
            ? parseImdbId(details['imdb_id'])
            : null;
        final featureTmdb = details is Map
            ? parseTmdbId(details['tmdb_id'])
            : null;
        if (query.year != null &&
            featureYear != null &&
            featureYear != query.year) {
          continue; // wrong year -> wrong movie
        }
        if (query.imdbId != null &&
            featureImdb != null &&
            featureImdb != query.imdbId) {
          continue; // exact id mismatch -> a different film
        }
        if (query.tmdbId != null &&
            featureTmdb != null &&
            featureTmdb != query.tmdbId) {
          continue;
        }
        // OpenSubtitles sometimes attaches a release name from another movie
        // to a correct feature entry (seen with Zombieland: Double Tap). The
        // upload name must agree too, otherwise a wrong file can be picked.
        final releaseName = (attributes['release'] ?? '').toString();
        final releaseScore = query.isSeries
            ? 0
            : subtitleTitleScore(query.title, releaseName);
        int score;
        if (query.isSeries) {
          // For episodes OpenSubtitles may report the episode title instead of
          // the series title, so a title comparison would reject valid files.
          // Season/episode and year are the reliable identifiers here.
          final fs = details is Map
              ? int.tryParse(details['season_number']?.toString() ?? '')
              : null;
          final fe = details is Map
              ? int.tryParse(details['episode_number']?.toString() ?? '')
              : null;
          if (query.season != null && fs != null && fs != query.season) {
            continue;
          }
          if (query.episode != null && fe != null && fe != query.episode) {
            continue;
          }
          score = 0;
        } else {
          score = subtitleTitleScore(query.title, featureTitle);
          if (score < 0) {
            // The panel can use a French title while the provider lists the
            // Spanish/English one. With the year already verified, a close
            // spelling of one distinctive word is enough for a fallback.
            final fuzzy = subtitleFuzzyScore(query.title, featureTitle);
            if (fuzzy == 0) continue;
            score = fuzzy >= 80 ? 60 : 50;
          } else if (releaseScore < 0) {
            score -= 30; // upload name belongs to another movie
          } else if (releaseScore >= 70) {
            score += 10;
          }
        }
        scored.add({
          'entry': entry,
          'attributes': attributes,
          'score':
              score +
              (featureYear == query.year && query.year != null ? 5 : 0) +
              (featureImdb == query.imdbId && query.imdbId != null ? 50 : 0) +
              (featureTmdb == query.tmdbId && query.tmdbId != null ? 30 : 0),
        });
      }
      scored.sort((a, b) {
        final s = (b['score'] as int).compareTo(a['score'] as int);
        if (s != 0) return s;
        final da = (a['attributes'] as Map)['download_count'];
        final db = (b['attributes'] as Map)['download_count'];
        return (int.tryParse(db?.toString() ?? '0') ?? 0).compareTo(
          int.tryParse(da?.toString() ?? '0') ?? 0,
        );
      });

      final token = await _openSubtitlesToken(cfg);
      if (token == null) return null;

      // Download the best few candidates and compare their last cue with the
      // movie duration. Different releases of the same film can be a few
      // minutes apart; picking the closest one avoids drifting subtitles.
      final downloaded = <Map<String, dynamic>>[];
      for (final cand in scored.take(6)) {
        final attributes = cand['attributes'] as Map;
        final language = (attributes['language'] ?? '')
            .toString()
            .toLowerCase();
        // The API already filters by language, but a defensive check keeps a
        // Persian result from slipping in when Arabic was requested.
        if (language.isNotEmpty && !languages.contains(language)) continue;
        final files = attributes['files'];
        if (files is! List || files.isEmpty) continue;
        for (final f in files) {
          if (f is! Map) continue;
          final file = f;
          final fileId = int.tryParse(file['file_id']?.toString() ?? '');
          if (fileId == null) continue;

          final link = await _openSubtitlesLink(fileId, token, cfg);
          if (link == null) continue;
          final bytes = await _httpBytes(
            link,
            headers: {'User-Agent': _userAgent},
          );
          if (bytes == null || bytes.isEmpty) continue;
          final ext = _subtitleExtension(
            file['file_name']?.toString() ?? '',
          ).replaceFirst('.', '');
          final details = attributes['feature_details'];
          final featureTitle = details is Map ? details['title'] : null;
          final release = (attributes['release'] ?? featureTitle ?? '')
              .toString();
          downloaded.add({
            'bytes': bytes,
            'language': language.isEmpty ? languages.first : language,
            'extension': ext,
            'release': release,
            'score': combinedSubtitleScore(
              cand['score'] as int,
              subtitleTimingScore(bytes, query.durationSeconds),
            ),
          });
          break;
        }
      }
      if (downloaded.isEmpty) return null;
      downloaded.sort((a, b) => (b['score'] as int).compareTo(a['score'] as int));
      final best = downloaded.first;
      final path = await _writeFile(
        dir,
        best['bytes'] as Uint8List,
        query: query,
        language: best['language'] as String,
        extension: best['extension'] as String,
      );
      if (path == null) return null;
      return SubtitleResult(
        path: path,
        language: best['language'] as String,
        provider: 'OpenSubtitles',
        title: best['release'] as String,
      );
    } catch (_) {
      // Fall through to SubDL.
    }
    return null;
  }

  Future<String?> _openSubtitlesLink(
    int fileId,
    String token,
    SubtitleSettings cfg,
  ) async {
    try {
      final response = await http
          .post(
            Uri.parse('$_osBase/download'),
            headers: {
              'Api-Key': cfg.openSubtitlesKey.trim(),
              'User-Agent': _userAgent,
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({'file_id': fileId, 'sub_format': 'srt'}),
          )
          .timeout(const Duration(seconds: 25));
      if (response.statusCode == 401) _osToken = null;
      if (response.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final link = data is Map ? data['link']?.toString() : null;
      return (link == null || link.isEmpty) ? null : link;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // SubDL
  // ---------------------------------------------------------------------------

  Future<SubtitleResult?> _downloadSubdl(
    _SubtitleQuery query,
    List<String> languages,
    SubtitleSettings cfg,
    Directory dir,
  ) async {
    final key = cfg.subdlKey.trim();
    if (key.isEmpty) return null;
    try {
      final params = <String, String>{
        'api_key': key,
        'film_name': query.title,
        'type': query.isSeries ? 'tv' : 'movie',
        'languages': languages.map((e) => e.toUpperCase()).join(','),
        'subs_per_page': '30',
        'unpack': '1',
      };
      if (query.year != null) params['year'] = '${query.year}';
      if (query.isSeries && query.season != null) {
        params['season_number'] = '${query.season}';
      }
      if (query.isSeries && query.episode != null) {
        params['episode_number'] = '${query.episode}';
      }
      final response = await http
          .get(Uri.https('api.subdl.com', '/api/v1/subtitles', params))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map) return null;
      final list = data['subtitles'];
      if (list is! List) return null;

      final candidates = <Map>[];
      for (final entry in list) {
        if (entry is! Map) continue;
        final language = _isoLanguage(
          (entry['language'] ?? entry['lang'] ?? '').toString(),
        );
        if (language.isNotEmpty && !languages.contains(language)) continue;
        // Reject candidates whose year clearly disagrees with the request.
        if (query.year != null) {
          final entryYear =
              int.tryParse(entry['year']?.toString() ?? '') ??
              _yearFromText(entry['release_name']?.toString() ?? '');
          if (entryYear != null && entryYear != query.year) continue;
        }
        // For series, reject candidates that target a different episode.
        if (query.isSeries &&
            query.season != null &&
            query.episode != null &&
            !_matchesEpisode(entry, query)) {
          continue;
        }
        candidates.add(entry);
      }
      // Prefer subtitles whose season/episode exactly match, then by title
      // similarity to the requested movie.
      candidates.sort((a, b) {
        final am = _matchesEpisode(a, query) ? 0 : 1;
        final bm = _matchesEpisode(b, query) ? 0 : 1;
        final r = am.compareTo(bm);
        if (r != 0) return r;
        final at = subtitleTitleScore(
          query.title,
          (a['release_name'] ?? '').toString(),
        );
        final bt = subtitleTitleScore(
          query.title,
          (b['release_name'] ?? '').toString(),
        );
        return bt.compareTo(at);
      });

      for (final entry in candidates.take(6)) {
        final rawLanguage =
            (entry['language'] ?? entry['lang'] ?? languages.first).toString();
        final language = _isoLanguage(rawLanguage);
        final unpack = entry['unpack_files'];
        if (unpack is List && unpack.isNotEmpty) {
          for (final file in unpack) {
            if (file is! Map) continue;
            final name = file['name']?.toString() ?? '';
            // A season pack can mix several languages: keep only the ones the
            // user asked for, otherwise a Persian file can be picked while
            // Arabic was selected.
            final fileLanguage = _isoLanguage(
              (file['language'] ?? entry['language'] ?? '').toString(),
            );
            if (fileLanguage.isNotEmpty && !languages.contains(fileLanguage)) {
              continue;
            }
            // Packs also contain every episode: keep the requested one.
            if (!_fileMatchesEpisode(name, query)) continue;
            final chosenLanguage = fileLanguage.isNotEmpty
                ? fileLanguage
                : (language.isEmpty ? languages.first : language);
            var ext = _subtitleExtension(name);
            if (ext.isEmpty) {
              final format = file['format']?.toString().toLowerCase() ?? '';
              if (const ['srt', 'ass', 'ssa', 'vtt', 'sub'].contains(format)) {
                ext = '.$format';
              }
            }
            if (ext.isEmpty) continue;
            final url = file['url']?.toString() ?? '';
            if (url.isEmpty) continue;
            final bytes = await _httpBytes('$_sdDownloadBase$url');
            if (bytes == null || bytes.isEmpty) continue;
            final path = await _writeFile(
              dir,
              bytes,
              query: query,
              language: chosenLanguage,
              extension: ext.replaceFirst('.', ''),
            );
            if (path != null) {
              return SubtitleResult(
                path: path,
                language: chosenLanguage,
                provider: 'SubDL',
                title: entry['release_name']?.toString() ?? '',
              );
            }
          }
        }

        if (!_fileMatchesEpisode(
          entry['release_name']?.toString() ?? '',
          query,
        )) {
          continue;
        }
        final url = entry['url']?.toString() ?? '';
        if (url.isEmpty) continue;
        final bytes = await _httpBytes('$_sdDownloadBase$url');
        if (bytes == null || bytes.isEmpty) continue;
        final extracted = _extractSubtitle(bytes);
        if (extracted == null) continue;
        final path = await _writeFile(
          dir,
          extracted.bytes,
          query: query,
          language: language.isEmpty ? languages.first : language,
          extension: extracted.extension,
        );
        if (path != null) {
          return SubtitleResult(
            path: path,
            language: language.isEmpty ? languages.first : language,
            provider: 'SubDL',
            title: entry['release_name']?.toString() ?? '',
          );
        }
      }
    } catch (_) {}
    return null;
  }

  bool _matchesEpisode(Map entry, _SubtitleQuery query) {
    if (!query.isSeries) return true;
    final season = int.tryParse(entry['season']?.toString() ?? '');
    final episode = int.tryParse(entry['episode']?.toString() ?? '');
    final seasonOk =
        query.season == null ||
        season == null ||
        season == 0 ||
        season == query.season;
    final episodeOk =
        query.episode == null ||
        episode == null ||
        episode == 0 ||
        episode == query.episode;
    return seasonOk && episodeOk;
  }

  /// Checks a file name such as `Show.S07E03.srt` against the requested
  /// episode. Names without a season/episode marker are accepted.
  static bool _fileMatchesEpisode(String name, _SubtitleQuery query) {
    if (!query.isSeries || query.season == null || query.episode == null) {
      return true;
    }
    final match = RegExp(
      r'[Ss](\d{1,2})[ ._-]*[Ee](\d{1,3})',
    ).firstMatch(name);
    if (match == null) return true;
    return int.tryParse(match.group(1) ?? '') == query.season &&
        int.tryParse(match.group(2) ?? '') == query.episode;
  }

  // ---------------------------------------------------------------------------
  // Files and encoding
  // ---------------------------------------------------------------------------

  Future<Uint8List?> _httpBytes(
    String url, {
    Map<String, String>? headers,
  }) async {
    try {
      final response = await http
          .get(Uri.parse(url), headers: {'User-Agent': _userAgent, ...?headers})
          .timeout(const Duration(seconds: 45));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) return null;
      return response.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  _ExtractedSubtitle? _extractSubtitle(Uint8List bytes) {
    if (bytes.length < 4) return null;
    if (bytes[0] == 0x50 && bytes[1] == 0x4B) {
      try {
        final archive = ZipDecoder().decodeBytes(bytes, verify: false);
        for (final file in archive.files) {
          if (!file.isFile) continue;
          final ext = _subtitleExtension(file.name);
          if (ext.isEmpty) continue;
          final data = file.readBytes();
          if (data == null || data.isEmpty) continue;
          return _ExtractedSubtitle(data, ext.replaceFirst('.', ''));
        }
      } catch (_) {
        return null;
      }
      return null;
    }
    return _ExtractedSubtitle(bytes, 'srt');
  }

  /// Names a downloaded subtitle `AR-Movie Name.srt` (the language code comes
  /// from the local web admin and is upper-cased). This replaces the old
  /// provider/cache slug so the file is readable and obvious on the box.
  static String subtitleFileName({
    required String title,
    required String language,
    String extension = 'srt',
  }) {
    final lang = language.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    var name = title
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (name.isEmpty) name = 'Subtitle';
    if (name.length > 120) name = name.substring(0, 120).trimRight();
    final ext = extension.isEmpty
        ? 'srt'
        : extension.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    return '${lang.isEmpty ? 'SUB' : lang}-$name.${ext.isEmpty ? 'srt' : ext}';
  }

  Future<String?> _writeFile(
    Directory dir,
    Uint8List bytes, {
    required _SubtitleQuery query,
    required String language,
    required String extension,
  }) async {
    try {
      final text = decodeSubtitle(bytes, language: language);
      if (text.trim().isEmpty) return null;
      // Providers sometimes label a Persian (or Urdu) file as Arabic. Skip it
      // so the next candidate is tried instead of showing the wrong language.
      if (!contentMatchesLanguage(text, language)) return null;
      final file = File(
        p.join(
          dir.path,
          subtitleFileName(
            title: query.title,
            language: language,
            extension: extension,
          ),
        ),
      );
      await file.writeAsString(text, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Rejects a subtitle whose script does not match the requested language.
  ///
  /// Arabic and Persian share the Arabic alphabet, but Persian uses the extra
  /// letters پ چ ژ گ and the Persian forms ی / ک (and ۰-۹ digits). A file full
  /// of those is Persian, even when the provider tagged it "Arabic".
  static bool contentMatchesLanguage(String text, String language) {
    final lang = language.toLowerCase();
    if (lang != 'ar') return true;
    var persian = 0;
    var arabic = 0;
    for (final rune in text.runes) {
      if (rune >= 0x0600 && rune <= 0x06FF) arabic++;
      if (_persianLetters.contains(rune) || (rune >= 0x06F0 && rune <= 0x06F9)) {
        persian++;
      }
    }
    final total = arabic + persian;
    if (total < 30) return true; // Not enough text to decide.
    return persian / total < 0.03;
  }

  static const Set<int> _persianLetters = {
    0x067E, // پ
    0x0686, // چ
    0x0698, // ژ
    0x06A9, // ک
    0x06AF, // گ
    0x06C0, // ۀ
    0x06CC, // ی
  };

  /// Rewards subtitle files whose last cue ends near the movie duration and
  /// whose first cue appears near the beginning. Downloads of the same movie
  /// can differ by several minutes; this keeps the closest one.
  static int subtitleTimingScore(Uint8List bytes, int? durationSeconds) {
    if (durationSeconds == null || durationSeconds <= 0) return 0;
    final range = subtitleCueRange(bytes);
    if (range == null) return 0;
    final first = range.first;
    final last = range.last;
    final diff = (last - durationSeconds).abs();
    var score = 0;
    if (diff <= 180) {
      score = 100;
    } else if (diff <= 900) {
      score = 100 - ((diff - 180) / 8).round();
    } else {
      score = -60;
    }
    if (first > 120) score -= 20;
    return score;
  }

  /// The duration is only a tie-breaker between versions of the *same* movie.
  /// A fuzzy title match must never beat an exact one just because its cues
  /// happen to end near the movie duration.
  static int combinedSubtitleScore(int identityScore, int timingScore) =>
      identityScore + (identityScore >= 80 ? timingScore : 0);

  /// First and last cue times (seconds) of a subtitle file, for diagnostics.
  static ({int first, int last})? subtitleCueRange(Uint8List bytes) {
    final text = decodeSubtitle(bytes);
    final matches = RegExp(
      r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*'
      r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})',
    ).allMatches(text);
    if (matches.isEmpty) return null;
    var first = 1 << 30;
    var last = 0;
    for (final m in matches) {
      final start =
          (int.tryParse(m.group(1)!) ?? 0) * 3600 +
          (int.tryParse(m.group(2)!) ?? 0) * 60 +
          (int.tryParse(m.group(3)!) ?? 0);
      final end =
          (int.tryParse(m.group(5)!) ?? 0) * 3600 +
          (int.tryParse(m.group(6)!) ?? 0) * 60 +
          (int.tryParse(m.group(7)!) ?? 0);
      if (start < first) first = start;
      if (end > last) last = end;
    }
    return (first: first, last: last);
  }

  static String _subtitleExtension(String name) {
    final lower = name.toLowerCase();
    for (final ext in const ['.srt', '.ass', '.ssa', '.vtt', '.sub']) {
      if (lower.endsWith(ext)) return ext;
    }
    return '';
  }

  static String _isoLanguage(String raw) {
    final value = raw.trim().toLowerCase();
    if (value.isEmpty) return '';
    const names = {
      'arabic': 'ar',
      'english': 'en',
      'french': 'fr',
      'spanish': 'es',
      'german': 'de',
      'italian': 'it',
      'portuguese': 'pt',
      'turkish': 'tr',
      'russian': 'ru',
      'dutch': 'nl',
      'polish': 'pl',
      'hindi': 'hi',
      'urdu': 'ur',
      'persian': 'fa',
      'farsi': 'fa',
    };
    if (names.containsKey(value)) return names[value]!;
    if (RegExp(r'^[a-z]{2,3}$').hasMatch(value)) return value;
    return value.substring(0, value.length >= 2 ? 2 : value.length);
  }

  /// Similarity between the requested movie title and a subtitle release name.
  /// Higher is better; a negative score means the releases are unrelated and
  /// the candidate must not be downloaded.
  static int subtitleTitleScore(String query, String candidate) {
    final q = _normalizeTitle(query);
    final c = _normalizeTitle(candidate);
    if (q.isEmpty || c.isEmpty) return -1;
    if (c == q) return 100;
    if (c.contains(q) || q.contains(c)) return 90;
    final qTokens = q.split(' ').where((t) => t.length > 1).toSet();
    final cTokens = c.split(' ').where((t) => t.length > 1).toSet();
    if (qTokens.isEmpty || cTokens.isEmpty) return -1;
    final common = qTokens.intersection(cTokens).length;
    final coverage = common / qTokens.length;
    // Most of the movie title must be present: "The Dark Knight" must not
    // match "Dark Shadows" just because they share the word "dark".
    if (coverage < 0.6) return -1;
    return (coverage * 70).round() +
        (common == qTokens.length ? 10 : 0) +
        (common > 1 ? 5 : 0);
  }

  /// Loose similarity for titles translated between languages, e.g. the French
  /// `Apocalypse Z Nouveau Monde` and the Spanish `Apocalipsis Z Nuevo Mundo`.
  /// Exact matches are handled by [subtitleTitleScore]; this is only a fallback
  /// so a distinctive title word still finds the right film.
  static int subtitleFuzzyScore(String query, String candidate) {
    final q = _normalizeTitle(query)
        .split(' ')
        .where((w) => w.length > 2)
        .toList();
    final c = _normalizeTitle(candidate)
        .split(' ')
        .where((w) => w.length > 2)
        .toList();
    if (q.isEmpty || c.isEmpty) return 0;
    var best = 0;
    var matches = 0;
    for (final a in q) {
      var tokenBest = 0;
      for (final b in c) {
        final score = _tokenSimilarity(a, b);
        if (score > tokenBest) tokenBest = score;
      }
      if (tokenBest >= 55) matches++;
      if (tokenBest > best) best = tokenBest;
    }
    if (best < 55) return 0;
    // A single shared word is not enough: "The Last Apocalypse" must not beat
    // "Apocalipsis Z: Nuevo mundo" just because both contain "apocalypse".
    if (q.length > 1 && matches < 2) return 0;
    return best + (matches > 1 ? 10 : 0);
  }

  /// Combines shared letter pairs with edit distance. Translations between
  /// Romance languages ("nouveau"/"nuevo", "monde"/"mundo") share few bigrams
  /// but are close enough in spelling to be recognised.
  static int _tokenSimilarity(String a, String b) {
    final bigram = _bigramSimilarity(a, b);
    final edit = _editSimilarity(a, b);
    return bigram > edit ? bigram : edit;
  }

  static int _editSimilarity(String a, String b) {
    if (a == b) return 100;
    if (a.isEmpty || b.isEmpty) return 0;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    var cur = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      cur[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var best = prev[j] + 1;
        final insertion = cur[j - 1] + 1;
        if (insertion < best) best = insertion;
        final substitution = prev[j - 1] + cost;
        if (substitution < best) best = substitution;
        cur[j] = best;
      }
      final swap = prev;
      prev = cur;
      cur = swap;
    }
    final longest = a.length > b.length ? a.length : b.length;
    return (100 * (longest - prev[b.length]) / longest).round();
  }

  static int _bigramSimilarity(String a, String b) {
    final x = _bigrams(a);
    final y = _bigrams(b);
    if (x.isEmpty || y.isEmpty) return 0;
    final common = x.intersection(y).length;
    return (200 * common / (x.length + y.length)).round();
  }

  static Set<String> _bigrams(String value) {
    final out = <String>{};
    for (var i = 0; i < value.length - 1; i++) {
      out.add(value.substring(i, i + 2));
    }
    return out;
  }

  static String _normalizeTitle(String value) {
    const stopWords = {
      'the', 'a', 'an', 'and', 'of', 'le', 'la', 'les', 'de', 'des', 'du',
      'el', 'los', 'las', 'et', 'und',
    };
    final words = value
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
        .split(RegExp(r'\s+'))
        .where((word) => word.length > 1 && !stopWords.contains(word));
    return words.join(' ').trim();
  }

  static int? _yearFromText(String value) {
    final m = RegExp(r'(19|20)\d{2}').firstMatch(value);
    if (m == null) return null;
    return int.tryParse(m.group(0)!);
  }
}

class _ExtractedSubtitle {
  final Uint8List bytes;
  final String extension;
  const _ExtractedSubtitle(this.bytes, this.extension);
}

class _SubtitleQuery {
  final String title;
  final int? year;
  final int? season;
  final int? episode;
  final bool isSeries;
  final int? imdbId;
  final int? tmdbId;
  final int? durationSeconds;

  /// Alternative titles tried when the provider name contains a channel
  /// prefix/suffix, e.g. `HBO - Zombieland: Double Tap - 4K`.
  final List<String> alternateTitles;

  const _SubtitleQuery({
    required this.title,
    this.year,
    this.season,
    this.episode,
    this.isSeries = false,
    this.imdbId,
    this.tmdbId,
    this.durationSeconds,
    this.alternateTitles = const [],
  });

  _SubtitleQuery copyWith({String? title, int? durationSeconds}) =>
      _SubtitleQuery(
        title: title ?? this.title,
        year: year,
        season: season,
        episode: episode,
        isSeries: isSeries,
        imdbId: imdbId,
        tmdbId: tmdbId,
        durationSeconds: durationSeconds ?? this.durationSeconds,
        alternateTitles: alternateTitles,
      );

  String cacheKey() =>
      '${isSeries ? 'tv' : 'movie'}_${title}_${year ?? ''}_'
      '${season ?? ''}_${episode ?? ''}_${imdbId ?? ''}_${tmdbId ?? ''}_'
      '${durationSeconds ?? ''}';

  factory _SubtitleQuery.from(
    MediaItem item,
    MediaKind kind,
    String groupName,
  ) {
    final series = kind == MediaKind.series;
    var raw = series && groupName.trim().isNotEmpty ? groupName : item.name;
    raw = raw
        .replaceAll(
          RegExp(r'\.(mkv|mp4|avi|ts|m3u8)$', caseSensitive: false),
          '',
        )
        .replaceAll('_', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    int? season;
    int? episode;
    if (series) {
      final match =
          RegExp(
            r'\bS\s*(\d{1,2})\s*[Ee]\s*(\d{1,3})\b',
          ).firstMatch(item.name) ??
          RegExp(r'\b(\d{1,2})\s*[xX]\s*(\d{1,3})\b').firstMatch(item.name);
      if (match != null) {
        season = int.tryParse(match.group(1) ?? '');
        episode = int.tryParse(match.group(2) ?? '');
      }
    }

    // Provider metadata (Xtream `releasedate`, Stalker `year`) is the most
    // reliable source. Only fall back to a year embedded in the title.
    int? year = item.year;
    final bracket = RegExp(
      r'[\(\[]\s*((?:19|20)\d{2})\s*[\)\]]',
    ).firstMatch(raw);
    if (bracket != null) {
      year ??= int.tryParse(bracket.group(1) ?? '');
      raw = raw.replaceRange(bracket.start, bracket.end, ' ');
    } else {
      final matches = RegExp(
        r'(?<!\d)((?:19|20)\d{2})(?!\d)',
      ).allMatches(raw).toList();
      if (matches.isNotEmpty) {
        final match = matches.last;
        year ??= int.tryParse(match.group(1) ?? '');
        raw = raw.replaceRange(match.start, match.end, ' ');
      }
    }
    raw = raw
        .replaceAll(
          RegExp(
            r'\b(2160p|1080p|720p|480p|4k|uhd|full hd|hd|hdr|bluray|'
            r'blu-ray|web-dl|webrip|hdtv|x264|x265|hevc|aac|multi|vf|'
            r'vostfr|vost|repack|proper)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'[\[\]\(\)\{\}]'), ' ')
        .replaceAll(RegExp(r'\s*[-|–—]\s*'), ' - ')
        .replaceAll(RegExp(r'(?:\s*-\s*)+$'), '')
        .replaceAll(RegExp(r'^\s*-\s*'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    var clean = raw;
    if (clean.isEmpty) clean = item.name.trim();

    // Many panels prefix the movie with a language/quality tag without a dash:
    // "[FR] Scream 7 (2026)" or "|VOD-FR| FILMS 4K UHD". Searching that raw
    // prefix hides the real title from OpenSubtitles, so strip it before the
    // channel/bouquet extraction below.
    clean = clean
        .replaceFirst(
          RegExp(
            r'^(?:\s*[|\[]?\s*(?:FR|VF|VO|VOSTFR|VOST|MULTI|VOD|FILMS?|UHD|4K)'
            r'(?=\s|$|[|\]\-:])\s*[|\]\-:]?\s*)+',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    if (clean.isEmpty) clean = raw;

    // VOD names from IPTV panels often look like
    // "HBO - Zombieland: Double Tap - 4K". Keep the full name as the first
    // attempt, but also try the segment that actually looks like a movie
    // title when the panel prepends a channel/bouquet name.
    final alternates = <String>[];
    final segments = clean
        .split(RegExp(r'\s+[-|]\s+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (segments.length >= 2) {
      final best = segments.reduce((a, b) {
        final score = (String s) => s.length + s.split(' ').length * 3;
        return score(b) >= score(a) ? b : a;
      });
      if (best.isNotEmpty && best != clean) alternates.add(best);
      final withoutFirst = segments.sublist(1).join(' ').trim();
      if (withoutFirst.isNotEmpty &&
          withoutFirst != clean &&
          !alternates.contains(withoutFirst)) {
        alternates.add(withoutFirst);
      }
    }

    // "Apocalypse Z : Nouveau Monde" is often listed abroad under its original
    // title only. Also try the part before the colon.
    final colonBase = alternates.isEmpty ? clean : alternates.first;
    final colon = colonBase.indexOf(':');
    if (colon > 2) {
      final head = colonBase.substring(0, colon).trim();
      if (head.length >= 3 &&
          head != clean &&
          !alternates.contains(head)) {
        alternates.add(head);
      }
    }

    return _SubtitleQuery(
      title: clean,
      year: year,
      season: season,
      episode: episode,
      isSeries: series,
      imdbId: item.imdbId,
      tmdbId: item.tmdbId,
      durationSeconds: item.duration?.inSeconds,
      alternateTitles: alternates,
    );
  }
}

/// Decodes a subtitle file to UTF-8 text.
///
/// Subtitle sites still ship Arabic files in Windows-1256; mpv expects UTF-8.
/// UTF-8 is used as-is when valid, otherwise CP1256 is tried (Arabic) and
/// CP1252 as the last resort.
String decodeSubtitle(List<int> input, {String language = ''}) {
  var bytes = input;
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    bytes = bytes.sublist(3);
  }
  if (bytes.isEmpty) return '';

  try {
    return utf8.decode(bytes);
  } on FormatException {
    // Not UTF-8.
  }

  final cp1256 = _decodeSingleByte(bytes, _cp1256High);
  final cp1252 = _decodeSingleByte(bytes, _cp1252High, latinFallback: true);
  final lower = language.toLowerCase();
  if (lower == 'ar' || lower == 'fa' || lower == 'ur') return cp1256;
  if (lower.isNotEmpty) return cp1252;

  final arabic1256 = _arabicCount(cp1256);
  final arabic1252 = _arabicCount(cp1252);
  if (arabic1256 <= arabic1252 && _looksLikeWindows1252(bytes)) {
    return cp1252;
  }
  return arabic1256 >= arabic1252 ? cp1256 : cp1252;
}

String _decodeSingleByte(
  List<int> bytes,
  String high, {
  bool latinFallback = false,
}) {
  final out = StringBuffer();
  for (final byte in bytes) {
    if (byte < 0x80) {
      out.writeCharCode(byte);
    } else if (byte <= 0xFF) {
      // CP1252 shares Latin-1 for 0xA0-0xFF; only 0x80-0x9F is special.
      if (latinFallback && byte >= 0xA0) {
        out.writeCharCode(byte);
      } else {
        out.writeCharCode(high.codeUnitAt(byte - 0x80));
      }
    }
  }
  return out.toString();
}

int _arabicCount(String text) {
  var count = 0;
  for (final rune in text.runes) {
    if (rune >= 0x0600 && rune <= 0x06FF) count++;
  }
  return count;
}

bool _looksLikeWindows1252(List<int> bytes) {
  // CP1252 has many accented letters in 0xC0-0xFF; Arabic CP1256 uses these
  // bytes for connected Arabic letters. A high proportion of 0xE0-0xFA bytes
  // is typical of Arabic text.
  var arabicRange = 0;
  for (final byte in bytes) {
    if (byte >= 0xC0 && byte <= 0xFA) arabicRange++;
  }
  return arabicRange < bytes.length * 0.25;
}

// CP1256 code points for bytes 0x80..0xFF.
const String _cp1256High =
    '\u20AC\u067E\u201A\u0192\u201E\u2026\u2020\u2021\u02C6\u2030\u0679\u2039\u0152\u0686\u0698\u0688\u06AF\u2018\u2019\u201C\u201D\u2022\u2013\u2014\u06A9\u2122\u0691\u203A\u0153\u200C\u200D\u06BA\u00A0\u060C\u00A2\u00A3\u00A4\u00A5\u00A6\u00A7\u00A8\u00A9\u06BE\u00AB\u00AC\u00AD\u00AE\u00AF\u00B0\u00B1\u00B2\u00B3\u00B4\u00B5\u00B6\u00B7\u00B8\u00B9\u061B\u00BB\u00BC\u00BD\u00BE\u061F\u06C1\u0621\u0622\u0623\u0624\u0625\u0626\u0627\u0628\u0629\u062A\u062B\u062C\u062D\u062E\u062F\u0630\u0631\u0632\u0633\u0634\u0635\u0636\u00D7\u0637\u0638\u0639\u063A\u0640\u0641\u0642\u0643\u00E0\u0644\u00E2\u0645\u0646\u0647\u0648\u00E7\u00E8\u00E9\u00EA\u00EB\u0649\u064A\u00EE\u00EF\u064B\u064C\u064D\u064E\u00F4\u064F\u0650\u00F7\u0651\u00F9\u0652\u00FB\u00FC\u200E\u200F\u06D2';

// CP1252 code points for bytes 0x80..0x9F.
const String _cp1252High =
    '\u20AC\u0081\u201A\u0192\u201E\u2026\u2020\u2021\u02C6\u2030\u0160\u2039\u0152\u008D\u017D\u008F\u0090\u2018\u2019\u201C\u201D\u2022\u2013\u2014\u02DC\u2122\u0161\u203A\u0153\u009D\u017E\u0178';
