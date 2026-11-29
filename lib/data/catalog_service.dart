import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// Reserved bouquet ids. They are never returned by a provider and are always
/// shown, even when the user hides real bouquets for a playlist.
const String kNewCategoryId = '@new';
const String kRecentCategoryId = '@recent';

bool isVirtualCategory(String id) =>
    id == kNewCategoryId || id == kRecentCategoryId;

class _Snapshot {
  final Map<String, List<MediaItem>> newItems;
  final Map<String, Set<String>> known;
  final int updatedAt;
  final bool baseline;

  const _Snapshot({
    this.newItems = const {},
    this.known = const {},
    this.updatedAt = 0,
    this.baseline = false,
  });
}

/// Compares the provider catalogue with the previous refresh and keeps the
/// items that were added since then.
///
/// The first successful refresh only creates the baseline, so a whole catalogue
/// is never reported as "new". Later refreshes replace the "Nouveautés" bouquet
/// with the additions of the last comparison.
class CatalogService {
  CatalogService._();

  static final CatalogService I = CatalogService._();

  static const _maxNewPerKind = 300;

  /// Bumped after every successful refresh so open screens can refresh counts.
  final ValueNotifier<int> version = ValueNotifier(0);

  String? _playlistId;
  final Map<String, _Snapshot> _snapshots = {};

  Future<void> ensureLoaded(String playlistId) async {
    if (_playlistId == playlistId && _snapshots.containsKey(playlistId)) return;
    _playlistId = playlistId;
    final cached = _snapshots[playlistId];
    if (cached != null) return;
    final snapshot = await _read(playlistId);
    _snapshots[playlistId] = snapshot;
  }

  List<MediaItem> newItems(MediaKind kind) {
    final id = _playlistId;
    if (id == null) return const [];
    return _snapshots[id]?.newItems[kind.key] ?? const [];
  }

  int updatedAt() {
    final id = _playlistId;
    if (id == null) return 0;
    return _snapshots[id]?.updatedAt ?? 0;
  }

  bool hasBaseline() {
    final id = _playlistId;
    if (id == null) return false;
    return _snapshots[id]?.baseline ?? false;
  }

  /// [current] must only contain kinds that were fetched successfully. Kinds
  /// missing from the map keep their previous baseline and new list.
  Future<void> applySnapshot(
    String playlistId,
    Map<MediaKind, List<MediaItem>> current, {
    required bool stableIds,
  }) async {
    final previous = _snapshots[playlistId] ?? const _Snapshot();
    final newItems = <String, List<MediaItem>>{
      for (final entry in previous.newItems.entries)
        entry.key: List<MediaItem>.of(entry.value),
    };
    final known = <String, Set<String>>{
      for (final entry in previous.known.entries)
        entry.key: Set<String>.of(entry.value),
    };

    for (final kind in MediaKind.values) {
      final items = current[kind];
      if (items == null) continue;
      final ids = <String>{};
      final byId = <String, MediaItem>{};
      for (final item in items) {
        final key = _key(item, stableIds);
        if (key.isEmpty) continue;
        ids.add(key);
        byId.putIfAbsent(key, () => item);
      }
      final oldIds = previous.known[kind.key];
      if (previous.baseline && oldIds != null) {
        final added = ids.difference(oldIds);
        // Provider order is preserved so newly added items appear predictably.
        newItems[kind.key] = ids
            .where(added.contains)
            .map((key) => byId[key]!)
            .take(_maxNewPerKind)
            .toList();
      } else {
        newItems[kind.key] = const [];
      }
      known[kind.key] = ids;
    }

    final snapshot = _Snapshot(
      newItems: newItems,
      known: known,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      baseline: true,
    );
    _snapshots[playlistId] = snapshot;
    _playlistId = playlistId;
    await _write(playlistId, snapshot);
    version.value++;
  }

  String _key(MediaItem item, bool stableIds) {
    if (stableIds && item.id.isNotEmpty) return 'id:${item.id}';
    // M3U row ids change on every import, so the URL is the stable identity.
    return 'url:${item.url.isNotEmpty ? item.url : item.name}';
  }

  Future<File> _file(String playlistId) async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, 'catalog_${playlistId.isEmpty ? 'empty' : playlistId}.json'));
  }

  Future<_Snapshot> _read(String playlistId) async {
    try {
      final file = await _file(playlistId);
      if (!await file.exists()) return const _Snapshot();
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return const _Snapshot();
      final rawNew = decoded['new'];
      final rawKnown = decoded['known'];
      final newItems = <String, List<MediaItem>>{};
      final known = <String, Set<String>>{};
      if (rawNew is Map) {
        for (final entry in rawNew.entries) {
          if (entry.value is List) {
            newItems[entry.key.toString()] = (entry.value as List)
                .whereType<Map>()
                .map(
                  (value) => _itemFromJson(Map<String, dynamic>.from(value)),
                )
                .toList();
          }
        }
      }
      if (rawKnown is Map) {
        for (final entry in rawKnown.entries) {
          if (entry.value is List) {
            known[entry.key.toString()] =
                (entry.value as List).map((value) => value.toString()).toSet();
          }
        }
      }
      return _Snapshot(
        newItems: newItems,
        known: known,
        updatedAt: decoded['updatedAt'] is num
            ? (decoded['updatedAt'] as num).toInt()
            : 0,
        baseline: decoded['baseline'] == true,
      );
    } catch (_) {
      return const _Snapshot();
    }
  }

  Future<void> _write(String playlistId, _Snapshot snapshot) async {
    try {
      final file = await _file(playlistId);
      await file.writeAsString(
        jsonEncode({
          'baseline': snapshot.baseline,
          'updatedAt': snapshot.updatedAt,
          'new': {
            for (final entry in snapshot.newItems.entries)
              entry.key: entry.value.map((item) => _itemToJson(item)).toList(),
          },
          'known': {
            for (final entry in snapshot.known.entries)
              entry.key: entry.value.toList(),
          },
        }),
      );
    } catch (_) {
      // The in-memory snapshot still works for the current session.
    }
  }

  Map<String, dynamic> _itemToJson(MediaItem item) => {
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

  MediaItem _itemFromJson(Map<String, dynamic> json) => MediaItem(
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
  );
}
