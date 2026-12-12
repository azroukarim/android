import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import 'catalog_service.dart';
import 'models.dart';
import 'repository.dart';

enum RefreshInterval { startup, h24, h48, weekly, never }

extension RefreshIntervalInfo on RefreshInterval {
  String get key => switch (this) {
    RefreshInterval.startup => 'startup',
    RefreshInterval.h24 => '24h',
    RefreshInterval.h48 => '48h',
    RefreshInterval.weekly => 'weekly',
    RefreshInterval.never => 'never',
  };

  String get labelKey => switch (this) {
    RefreshInterval.startup => 'refresh.startup',
    RefreshInterval.h24 => 'refresh.h24',
    RefreshInterval.h48 => 'refresh.h48',
    RefreshInterval.weekly => 'refresh.weekly',
    RefreshInterval.never => 'refresh.never',
  };

  Duration? get period => switch (this) {
    RefreshInterval.startup => Duration.zero,
    RefreshInterval.h24 => const Duration(hours: 24),
    RefreshInterval.h48 => const Duration(hours: 48),
    RefreshInterval.weekly => const Duration(days: 7),
    RefreshInterval.never => null,
  };
}

/// Runs the scheduled catalogue refresh and records what was added since the
/// previous one (used by the "Nouveautés" bouquet).
class RefreshService {
  RefreshService._();

  static final RefreshService I = RefreshService._();

  static const _intervalKey = 'refresh.interval';
  static const _lastKey = 'refresh.last';
  static const _dailyDefaultKey = 'refresh.default.h24.v138';

  final ValueNotifier<RefreshInterval> interval = ValueNotifier(
    RefreshInterval.h24,
  );
  final ValueNotifier<bool> running = ValueNotifier(false);
  final ValueNotifier<String> status = ValueNotifier('');

  DateTime? _last;
  bool _loaded = false;
  bool _cancelRequested = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool(_dailyDefaultKey) ?? false)) {
        // 5.3.138: earlier builds refreshed the whole catalogue at every app
        // start and blocked the Live screen while it ran. Existing installs
        // move to the daily background refresh once; an explicit choice made
        // later is never overridden.
        final saved = prefs.getString(_intervalKey);
        if (saved == null || saved == RefreshInterval.startup.key) {
          await prefs.setString(_intervalKey, RefreshInterval.h24.key);
        }
        await prefs.setBool(_dailyDefaultKey, true);
      }
      for (final option in RefreshInterval.values) {
        if (option.key == prefs.getString(_intervalKey)) {
          interval.value = option;
          break;
        }
      }
      final last = prefs.getInt(_lastKey);
      if (last != null && last > 0) {
        _last = DateTime.fromMillisecondsSinceEpoch(last);
      }
    } catch (_) {
      // Keep the default: refresh once per day.
    }
  }

  Future<void> save(RefreshInterval next) async {
    interval.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_intervalKey, next.key);
    } catch (_) {
      // The choice still applies for the current session.
    }
  }

  DateTime? get lastRun => _last;

  /// Asks the refresh currently running to stop at the next safe point. Used
  /// when the user switches to another playlist.
  void cancel() {
    _cancelRequested = true;
  }

  /// Completes when no refresh is running anymore.
  Future<void> waitStopped() async {
    if (!running.value) return;
    final done = Completer<void>();
    void check() {
      if (!running.value && !done.isCompleted) done.complete();
    }

    running.addListener(check);
    try {
      await done.future;
    } finally {
      running.removeListener(check);
    }
  }

  Future<void> runIfDue() async {
    await load();
    if (running.value) return;
    final config = Repository.I.config;
    if (config == null) return;
    final period = interval.value.period;
    if (period == null) return;
    final last = _last;
    if (last != null &&
        period > Duration.zero &&
        DateTime.now().difference(last) < period) {
      return;
    }
    // An imported M3U list already lives in its local database, so opening it
    // is instant. Downloading the whole list again on every start would block
    // that database for seconds; the manual "Refresh" action still re-imports.
    if (config.type == 'm3u' && await Repository.I.isM3uImported(config.id)) {
      return;
    }
    await runNow();
  }

  /// Stop a refresh that belongs to a playlist which is no longer active, so
  /// its catalogue can never be saved under the new playlist.
  bool _stale(String playlistId) =>
      _cancelRequested || Repository.I.config?.id != playlistId;

  Future<void> runNow({
    void Function(double progress, String status)? onProgress,
  }) async {
    if (running.value) return;
    final config = Repository.I.config;
    if (config == null) {
      status.value = S.current.t('refresh.noPlaylist');
      return;
    }
    _cancelRequested = false;
    running.value = true;
    status.value = S.current.t('refresh.running');
    Repository.I.refreshing.value = true;
    Repository.I.refreshStatus.value = status.value;

    try {
      if (config.type == 'm3u') {
        await Repository.I.importM3u(
          config.url,
          playlistId: config.id,
          onProgress: (progress, message) {
            onProgress?.call(progress, message);
            status.value = message;
            Repository.I.refreshStatus.value = message;
          },
        );
      }
      if (_stale(config.id)) return;
      await Repository.I.reload();
      if (_stale(config.id)) return;
      if (config.type != 'm3u') await Repository.I.quickRefresh();
      if (_stale(config.id)) return;
      Repository.I.refreshing.value = true;
      status.value = S.current.t('refresh.running');
      Repository.I.refreshStatus.value = status.value;

      final current = <MediaKind, List<MediaItem>>{};
      for (final kind in MediaKind.values) {
        if (_stale(config.id)) return;
        try {
          final items = await Repository.I.fullCatalog(kind);
          if (items.isNotEmpty) current[kind] = items;
        } catch (_) {
          // One missing section must not discard the other two.
        }
      }
      if (_stale(config.id)) return;
      if (current.isEmpty) {
        throw Exception(S.current.t('refresh.empty'));
      }
      await CatalogService.I.applySnapshot(
        config.id,
        current,
        // M3U row ids are regenerated on each import; its URL is stable.
        stableIds: config.type != 'm3u',
      );
      _last = DateTime.now();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_lastKey, _last!.millisecondsSinceEpoch);
      status.value = S.current.t('refresh.done');
      onProgress?.call(1, status.value);
    } catch (e) {
      status.value = S.current.t('refresh.failed', {'error': '$e'});
    } finally {
      Repository.I.refreshing.value = false;
      Repository.I.refreshStatus.value = status.value;
      running.value = false;
    }
  }
}
