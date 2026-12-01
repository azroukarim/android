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

  final ValueNotifier<RefreshInterval> interval = ValueNotifier(
    RefreshInterval.startup,
  );
  final ValueNotifier<bool> running = ValueNotifier(false);

  /// True once the live channel list of the current refresh has been fetched.
  final ValueNotifier<bool> channelsReady = ValueNotifier(false);
  final ValueNotifier<String> status = ValueNotifier('');

  DateTime? _last;
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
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
      // Keep the default: refresh on each app start.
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

  Future<void> runIfDue() async {
    await load();
    if (running.value) return;
    // No refresh will run this time: the "En direct" wait screen must not
    // stay up waiting for channels that will not be fetched.
    if (Repository.I.config == null) {
      channelsReady.value = true;
      return;
    }
    final period = interval.value.period;
    if (period == null) {
      channelsReady.value = true;
      return;
    }
    final last = _last;
    if (last != null &&
        period > Duration.zero &&
        DateTime.now().difference(last) < period) {
      channelsReady.value = true;
      return;
    }
    await runNow();
  }

  Future<void> runNow({void Function(double progress, String status)? onProgress}) async {
    if (running.value) return;
    final config = Repository.I.config;
    if (config == null) {
      status.value = S.current.t('refresh.noPlaylist');
      return;
    }
    running.value = true;
    channelsReady.value = false;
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
      await Repository.I.reload();
      if (config.type != 'm3u') await Repository.I.quickRefresh();
      Repository.I.refreshing.value = true;
      status.value = S.current.t('refresh.running');
      Repository.I.refreshStatus.value = status.value;

      final current = <MediaKind, List<MediaItem>>{};
      for (final kind in MediaKind.values) {
        try {
          final items = await Repository.I.fullCatalog(kind);
          if (items.isNotEmpty) current[kind] = items;
          // Home uses this to release the "En direct" waiting screen as soon
          // as the channels are refreshed, without waiting for movies/series.
          if (kind == MediaKind.live) channelsReady.value = true;
        } catch (_) {
          // One missing section must not discard the other two.
        }
      }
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
      // Whatever happened, the "En direct" wait screen must not stay up.
      channelsReady.value = true;
      Repository.I.refreshing.value = false;
      Repository.I.refreshStatus.value = status.value;
      running.value = false;
    }
  }
}
