import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'repository.dart';

/// Saved playback position for one movie / episode.
class ResumeEntry {
  final Duration position;
  final Duration duration;
  final int updatedAt;

  const ResumeEntry({
    required this.position,
    required this.duration,
    required this.updatedAt,
  });

  /// Any real playback position is worth offering to the user. Even a position
  /// near the end is kept: the confirmation dialog lets them restart instead.
  bool get isUseful => position.inSeconds >= 8;

  Map<String, dynamic> toJson() => {
    'p': position.inMilliseconds,
    'd': duration.inMilliseconds,
    't': updatedAt,
  };

  factory ResumeEntry.fromJson(Map<String, dynamic> json) => ResumeEntry(
    position: Duration(milliseconds: _int(json['p'])),
    duration: Duration(milliseconds: _int(json['d'])),
    updatedAt: _int(json['t']),
  );

  static int _int(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;
}

/// Stores where the user stopped each movie or episode, per playlist.
///
/// The position is written every few seconds while a VOD stream plays and on
/// exit, so reopening the same item resumes exactly where it was left. Live
/// channels are never stored.
class ResumeService {
  ResumeService._();

  static final ResumeService I = ResumeService._();

  static const _prefsKey = 'resume.positions';
  static const _enabledKey = 'resume.enabled';
  static const _maxEntries = 300;

  /// The user can turn automatic resume off in Settings.
  final ValueNotifier<bool> enabled = ValueNotifier(true);

  final Map<String, ResumeEntry> _entries = {};
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    enabled.value = prefs.getBool(_enabledKey) ?? true;
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final value = entry.value;
          if (value is Map) {
            _entries[entry.key.toString()] = ResumeEntry.fromJson(
              Map<String, dynamic>.from(value),
            );
          }
        }
      }
    } catch (_) {
      _entries.clear();
    }
  }

  String _key(MediaKind kind, MediaItem item) {
    final playlist = Repository.I.config?.id ?? '';
    final identity = item.id.isNotEmpty ? item.id : item.url;
    return '$playlist|${kind.key}|$identity';
  }

  Future<void> setEnabled(bool value) async {
    enabled.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_enabledKey, value);
    } catch (_) {
      // The choice still applies for the current session.
    }
  }

  ResumeEntry? entryFor(MediaKind kind, MediaItem item) {
    if (kind == MediaKind.live || !enabled.value) return null;
    final entry = _entries[_key(kind, item)];
    if (entry == null || !entry.isUseful) return null;
    return entry;
  }

  Future<void> save(
    MediaKind kind,
    MediaItem item,
    Duration position,
    Duration duration,
  ) async {
    if (kind == MediaKind.live) return;
    if (position.inSeconds < 8) return;
    _entries[_key(kind, item)] = ResumeEntry(
      position: position,
      duration: duration,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _persist();
  }

  Future<void> clear(MediaKind kind, MediaItem item) async {
    if (_entries.remove(_key(kind, item)) != null) {
      await _persist();
    }
  }

  Future<void> _persist() async {
    if (_entries.length > _maxEntries) {
      final ordered = _entries.entries.toList()
        ..sort((a, b) => a.value.updatedAt.compareTo(b.value.updatedAt));
      for (final entry in ordered.take(_entries.length - _maxEntries)) {
        _entries.remove(entry.key);
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode({
        for (final entry in _entries.entries) entry.key: entry.value.toJson(),
      }),
    );
  }
}
