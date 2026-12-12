import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'models.dart';

/// Per-playlist disk cache for provider bouquets and live channels.
///
/// It is deliberately separate from the M3U database: a background refresh
/// writes it, while the Live screen reads it synchronously when it opens.
/// Switching server or restarting the app can then paint the last known
/// channel list immediately instead of waiting for a full catalogue download.
class LiveCache {
  LiveCache._();

  static final LiveCache I = LiveCache._();

  final Map<String, Future<Database>> _dbs = {};

  String _fileName(String playlistId) {
    final safe = playlistId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return 'myiptv_live_${safe.isEmpty ? 'empty' : safe}.db';
  }

  Future<Database> _db(String playlistId) {
    return _dbs.putIfAbsent(playlistId, () async {
      final dir = await getDatabasesPath();
      return openDatabase(
        p.join(dir, _fileName(playlistId)),
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE categories('
            'kind TEXT NOT NULL, id TEXT NOT NULL, name TEXT NOT NULL, '
            'pos INTEGER NOT NULL, PRIMARY KEY(kind, id))',
          );
          await db.execute(
            'CREATE TABLE items('
            'id TEXT NOT NULL, category_id TEXT NOT NULL, name TEXT NOT NULL, '
            'url TEXT NOT NULL, logo TEXT, num INTEGER NOT NULL DEFAULT 0, '
            'rating REAL NOT NULL DEFAULT 0, duration INTEGER, year INTEGER, '
            'imdb INTEGER, tmdb INTEGER, pos INTEGER NOT NULL DEFAULT 0)',
          );
          await db.execute(
            'CREATE INDEX idx_items_cat ON items(category_id, num, pos)',
          );
          await db.execute('CREATE INDEX idx_items_name ON items(name)');
          await db.execute('CREATE TABLE meta(k TEXT PRIMARY KEY, v TEXT)');
        },
      );
    });
  }

  /// Replaces the bouquet list of [kind] atomically.
  Future<void> saveCategories(
    String playlistId,
    MediaKind kind,
    List<MediaCategory> categories,
  ) async {
    if (playlistId.isEmpty) return;
    try {
      final db = await _db(playlistId);
      await db.transaction((txn) async {
        await txn.delete(
          'categories',
          where: 'kind = ?',
          whereArgs: [kind.key],
        );
        final batch = txn.batch();
        for (var i = 0; i < categories.length; i++) {
          batch.insert('categories', {
            'kind': kind.key,
            'id': categories[i].id,
            'name': categories[i].name,
            'pos': i,
          });
        }
        await batch.commit(noResult: true);
      });
    } catch (_) {
      // A cache failure must never break navigation or playback.
    }
  }

  Future<List<MediaCategory>?> loadCategories(
    String playlistId,
    MediaKind kind,
  ) async {
    if (playlistId.isEmpty) return null;
    try {
      final db = await _db(playlistId);
      final rows = await db.query(
        'categories',
        where: 'kind = ?',
        whereArgs: [kind.key],
        orderBy: 'pos ASC',
      );
      if (rows.isEmpty) return null;
      return [
        for (final row in rows)
          MediaCategory(
            row['id']?.toString() ?? '',
            row['name']?.toString() ?? '',
          ),
      ];
    } catch (_) {
      return null;
    }
  }

  /// Replaces every cached channel. Used by the scheduled background refresh
  /// and by a full-list search fetch. The whole write is one transaction, so
  /// readers see either the previous list or the new one.
  Future<void> saveAllItems(String playlistId, List<MediaItem> items) async {
    if (playlistId.isEmpty) return;
    try {
      final db = await _db(playlistId);
      await db.transaction((txn) async {
        await txn.delete('items');
        var batch = txn.batch();
        var pending = 0;
        var pos = 0;
        for (final item in items) {
          // Items without a bouquet id are still kept: the full-list cache
          // powers search, and some providers omit `category_id` on live
          // streams even when `category_id` is requested.
          batch.insert('items', _toRow(item, pos++));
          if (++pending >= 500) {
            await batch.commit(noResult: true);
            batch = txn.batch();
            pending = 0;
          }
        }
        await batch.commit(noResult: true);
        await txn.insert('meta', {
          'k': 'all_items',
          'v': DateTime.now().millisecondsSinceEpoch.toString(),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
    } catch (_) {
      // Keep the previous cache on any error.
    }
  }

  /// Replaces the channels of one bouquet. Provider item responses carry the
  /// whole bouquet at once, so this is an exact replacement.
  Future<void> saveCategoryItems(
    String playlistId,
    String categoryId,
    List<MediaItem> items,
  ) async {
    if (playlistId.isEmpty || categoryId.isEmpty) return;
    try {
      final db = await _db(playlistId);
      await db.transaction((txn) async {
        await txn.delete(
          'items',
          where: 'category_id = ?',
          whereArgs: [categoryId],
        );
        var batch = txn.batch();
        var pending = 0;
        var pos = 0;
        for (final item in items) {
          // Some panels ignore `category_id` and return the whole list. The
          // response is stored under the requested bouquet so one category
          // never overwrites the channels of another one.
          final row = _toRow(item, pos++);
          row['category_id'] = categoryId;
          batch.insert('items', row);
          if (++pending >= 500) {
            await batch.commit(noResult: true);
            batch = txn.batch();
            pending = 0;
          }
        }
        await batch.commit(noResult: true);
      });
    } catch (_) {
      // Keep the previous cache on any error.
    }
  }

  Future<List<MediaItem>?> loadCategoryItems(
    String playlistId,
    String categoryId,
  ) async {
    if (playlistId.isEmpty || categoryId.isEmpty) return null;
    try {
      final db = await _db(playlistId);
      final rows = await db.query(
        'items',
        where: 'category_id = ?',
        whereArgs: [categoryId],
        orderBy: 'num ASC, pos ASC',
      );
      if (rows.isEmpty) return null;
      return [for (final row in rows) _fromRow(row)];
    } catch (_) {
      return null;
    }
  }

  /// Searches the cached full list. Returns null when no complete list has been
  /// stored yet, so the caller falls back to a provider request.
  Future<List<MediaItem>?> searchItems(
    String playlistId,
    String query, {
    int limit = 150,
  }) async {
    if (playlistId.isEmpty) return null;
    try {
      final db = await _db(playlistId);
      final marker = await db.query(
        'meta',
        where: 'k = ?',
        whereArgs: const ['all_items'],
        limit: 1,
      );
      if (marker.isEmpty) return null;
      final rows = await db.query(
        'items',
        where: 'name LIKE ?',
        whereArgs: ['%$query%'],
        orderBy: 'name COLLATE NOCASE',
        limit: limit,
      );
      return [for (final row in rows) _fromRow(row)];
    } catch (_) {
      return null;
    }
  }

  /// Channel counts per bouquet. Only complete after a full-list refresh.
  Future<Map<String, int>?> counts(String playlistId) async {
    if (playlistId.isEmpty) return null;
    try {
      final db = await _db(playlistId);
      final marker = await db.query(
        'meta',
        where: 'k = ?',
        whereArgs: const ['all_items'],
        limit: 1,
      );
      if (marker.isEmpty) return null;
      final rows = await db.rawQuery(
        'SELECT category_id, COUNT(*) AS c FROM items GROUP BY category_id',
      );
      return {
        for (final row in rows)
          row['category_id']?.toString() ?? '':
              (row['c'] as num?)?.toInt() ?? 0,
      };
    } catch (_) {
      return null;
    }
  }

  /// Removes the cache of a deleted playlist or of an account whose address or
  /// credentials changed.
  Future<void> delete(String playlistId) async {
    final entry = _dbs.remove(playlistId);
    try {
      if (entry != null) await (await entry).close();
    } catch (_) {}
    try {
      final dir = await getDatabasesPath();
      final path = p.join(dir, _fileName(playlistId));
      for (final suffix in const ['', '-wal', '-shm']) {
        final file = File('$path$suffix');
        if (await file.exists()) await file.delete();
      }
    } catch (_) {
      // The file is recreated on the next use.
    }
  }

  Map<String, Object?> _toRow(MediaItem item, int pos) => {
    'id': item.id,
    'category_id': item.categoryId,
    'name': item.name,
    'url': item.url,
    'logo': item.logo,
    'num': item.num,
    'rating': item.rating,
    'duration': item.duration?.inSeconds,
    'year': item.year,
    'imdb': item.imdbId,
    'tmdb': item.tmdbId,
    'pos': pos,
  };

  MediaItem _fromRow(Map<String, Object?> row) {
    final seconds = (row['duration'] as num?)?.toInt();
    return MediaItem(
      id: row['id']?.toString() ?? '',
      name: row['name']?.toString() ?? '',
      url: row['url']?.toString() ?? '',
      logo: row['logo']?.toString() ?? '',
      num: (row['num'] as num?)?.toInt() ?? 0,
      rating: (row['rating'] as num?)?.toDouble() ?? 0,
      duration: seconds != null && seconds > 0
          ? Duration(seconds: seconds)
          : null,
      year: (row['year'] as num?)?.toInt(),
      imdbId: (row['imdb'] as num?)?.toInt(),
      tmdbId: (row['tmdb'] as num?)?.toInt(),
      categoryId: row['category_id']?.toString() ?? '',
    );
  }
}
