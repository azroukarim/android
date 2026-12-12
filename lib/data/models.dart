import '../l10n/app_localizations.dart';

enum MediaKind { live, movie, series }

extension MediaKindX on MediaKind {
  String get key => name;

  String get label => switch (this) {
    MediaKind.live => S.current.t('nav.live'),
    MediaKind.movie => S.current.t('nav.movies'),
    MediaKind.series => S.current.t('nav.series'),
  };

  static MediaKind fromKey(String key) => MediaKind.values.firstWhere(
    (e) => e.name == key,
    orElse: () => MediaKind.live,
  );
}

class MediaCategory {
  final String id;
  final String name;
  final int count;

  const MediaCategory(this.id, this.name, {this.count = 0});
}

class MediaItem {
  final String id;
  final String name;
  final String url;
  final String logo;
  final int num;
  final double rating;
  final Duration? duration;

  /// Release year from the provider metadata, when available. Used to search
  /// for the right subtitle instead of relying on the title alone.
  final int? year;

  /// IMDb/TMDb ids from the provider metadata. A subtitle searched by id is
  /// guaranteed to belong to the exact movie being played.
  final int? imdbId;
  final int? tmdbId;

  /// Provider bouquet id. Used by the on-disk live cache; empty when the
  /// provider does not expose one.
  final String categoryId;

  const MediaItem({
    required this.id,
    required this.name,
    required this.url,
    this.logo = '',
    this.num = 0,
    this.rating = 0,
    this.duration,
    this.year,
    this.imdbId,
    this.tmdbId,
    this.categoryId = '',
  });
}

/// Parses an IMDb id such as `tt816692`, `816692` or an IMDb URL. The returned
/// value is the numeric part (without `tt`), matching OpenSubtitles' `imdb_id`.
int? parseImdbId(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    final value = raw.toInt();
    // Ratings such as 8.6 are not ids; real IMDb ids are at least 4 digits.
    return value >= 1000 && value <= 99999999 ? value : null;
  }
  final text = raw.toString().trim();
  final tt = RegExp(
    r'tt(\d{1,8})(?!\d)',
    caseSensitive: false,
  ).firstMatch(text);
  final plain = RegExp(r'^(\d{4,8})$').firstMatch(text);
  final match = tt ?? plain;
  if (match == null) return null;
  final value = int.tryParse(match.group(1)!);
  return value != null && value > 0 && value <= 99999999 ? value : null;
}

/// Parses a TMDb id from provider metadata.
int? parseTmdbId(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    final value = raw.toInt();
    return value > 0 && value <= 999999999 ? value : null;
  }
  final value = int.tryParse(raw.toString().trim());
  return value != null && value > 0 && value <= 999999999 ? value : null;
}

/// Reads a release year from provider values such as `2014`, `2014-11-07` or
/// `07/11/2014`. Returns null for missing or implausible values.
int? parseMediaYear(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    final year = raw.toInt();
    return year >= 1900 && year <= 2100 ? year : null;
  }
  final matches = RegExp(
    r'(?<!\d)((?:19|20)\d{2})(?!\d)',
  ).allMatches(raw.toString());
  for (final match in matches) {
    final year = int.tryParse(match.group(1) ?? '');
    if (year != null && year >= 1900 && year <= 2100) return year;
  }
  return null;
}

/// Parses a duration coming from a provider (Xtream/Stalker/M3U) which may be
/// either a number of seconds or a `HH:MM:SS` / `MM:SS` string.
Duration? parseMediaDuration(dynamic raw) {
  if (raw == null) return null;
  if (raw is num) {
    final seconds = raw.toInt();
    return seconds > 0 ? Duration(seconds: seconds) : null;
  }
  final s = raw.toString().trim();
  if (s.isEmpty) return null;
  final parts = s.split(':');
  if (parts.length >= 2) {
    int h = 0, m = 0, sec = 0;
    if (parts.length == 3) {
      h = int.tryParse(parts[0]) ?? 0;
      m = int.tryParse(parts[1]) ?? 0;
      sec = int.tryParse(parts[2]) ?? 0;
    } else {
      m = int.tryParse(parts[0]) ?? 0;
      sec = int.tryParse(parts[1]) ?? 0;
    }
    final d = Duration(hours: h, minutes: m, seconds: sec);
    return d.inSeconds > 0 ? d : null;
  }
  final n = int.tryParse(s);
  if (n != null && n > 0) return Duration(seconds: n);
  return null;
}

/// One programme from the provider EPG (Xtream `get_short_epg`).
class EpgEntry {
  final String title;
  final String description;
  final DateTime? start;
  final DateTime? end;
  final bool nowPlaying;

  const EpgEntry({
    required this.title,
    this.description = '',
    this.start,
    this.end,
    this.nowPlaying = false,
  });

  double? get progress {
    final s = start;
    final e = end;
    if (s == null || e == null) return null;
    final total = e.difference(s).inSeconds;
    if (total <= 0) return null;
    final elapsed = DateTime.now().difference(s).inSeconds;
    return (elapsed / total).clamp(0.0, 1.0);
  }

  String get timeRange {
    String fmt(DateTime? d) => d == null
        ? ''
        : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (start == null && end == null) return '';
    return '${fmt(start)} - ${fmt(end)}';
  }
}
