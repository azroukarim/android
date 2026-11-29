import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

class _HistoryEntry {
  final MediaKind kind;
  final MediaItem item;
  final int at;

  const _HistoryEntry({required this.kind, required this.item, required this.at});

  Map<String, dynamic> toJson() => {
    'k': kind.key,
    'at': at,
    'id': item.id,
    'name': item.name,
    'url': item.url,
    'logo': item.logo,
    'num': item.num,
    'rating': item.rating,
    'duration': item.duration?.inSeconds,
    'year': item.year,
    'imdb': item.imdbId,
    'tmdb': item.tmdbId,
  };

  factory _HistoryEntry.fromJson(Map<String, dynamic> json) => _HistoryEntry(
    kind: MediaKindX.fromKey(json['k']?.toString() ?? 'live'),
    at: json['at'] is num ? (json['at'] as num).toInt() : 0,
    item: MediaItem(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      logo: json['logo']?.toString() ?? '',
      num: json['num'] is num ? (json['num'] as num).toInt() : 0,
      rating: json['rating'] is num ? (json['rating'] as num).toDouble() : 0,
      duration: json['duration'] is num
          ? Duration(seconds: (json['duration'] as num).toInt())
          : null,
      year: parseMediaYear(json['year']),
      imdbId: parseImdbId(json['imdb']),
      tmdbId: parseTmdbId(json['tmdb']),
    ),
  );
}

/// Channels, movies and series the user has actually played.
///
/// The list is kept per playlist and survives restarts. It is exposed as the
/// "Derniers lus" bouquet above the provider bouquets in Live / Movies /
/// Series.
class HistoryService {
  HistoryService._();

  static final HistoryService I = HistoryService._();

  static const _maxEntries = 90;

  String? _playlistId;
  final Map<String, List<_HistoryEntry>> _entries = {};

  Future<void> ensureLoaded(String playlistId) async {
    if (_playlistId == playlistId && _entries.containsKey(playlistId)) return;
    _playlistId = playlistId;
    final cached = _entries[playlistId];
    if (cached != null) return;
    final list = <_HistoryEntry>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('playback.history.$playlistId');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final value in decoded) {
            if (value is Map) {
              list.add(
                _HistoryEntry.fromJson(Map<String, dynamic>.from(value)),
              );
            }
          }
        }
      }
    } catch (_) {
      list.clear();
    }
    _entries[playlistId] = list;
  }

  List<MediaItem> recentItems(MediaKind kind, {int limit = 60}) {
    if (_playlistId == null) return const [];
    final entries = _entries[_playlistId];
    if (entries == null) return const [];
    return entries
        .where((entry) => entry.kind == kind)
        .take(limit)
        .map((entry) => entry.item)
        .toList();
  }

  Future<void> record(
    MediaKind kind,
    MediaItem item,
    String playlistId,
  ) async {
    final identity = item.url.isNotEmpty ? item.url : item.id;
    if (identity.isEmpty) return;
    await ensureLoaded(playlistId);
    final entries = _entries.putIfAbsent(playlistId, () => []);
    entries.removeWhere(
      (entry) =>
          entry.kind == kind &&
          (entry.item.url.isNotEmpty ? entry.item.url : entry.item.id) ==
              identity,
    );
    entries.insert(0, _HistoryEntry(kind: kind, item: item, at: DateTime.now().millisecondsSinceEpoch));
    if (entries.length > _maxEntries) {
      entries.removeRange(_maxEntries, entries.length);
    }
    await _persist(playlistId);
  }

  Future<void> _persist(String playlistId) async {
    final entries = _entries[playlistId] ?? const [];
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'playback.history.$playlistId',
        jsonEncode(entries.map((entry) => entry.toJson()).toList()),
      );
    } catch (_) {
      // History is a convenience: a failed write must not break playback.
    }
  }
}
