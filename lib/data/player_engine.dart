import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart' as vp;

import '../l10n/app_localizations.dart';
import 'playback.dart';
import 'subtitle_style.dart';

/// Playback engines offered in the TV settings screen.
///
/// `vlc` is kept as the stored preference name for backward compatibility,
/// but it is now rendered by the FFmpeg (libmpv) engine. libVLC has been
/// retired: recreating its Android surface on an aspect-ratio change detached
/// it permanently and left a black picture.
enum PlayerEngineKind { mpv, vlc, exoplayer }

/// Video display modes offered by the ÉCRAN button of the info bar.
///
/// The fixed ratios cover TV panels as well as the tall screens of recent
/// phones (18:9 to 21:9), so a phone can finally fill its whole display.
enum ScreenMode {
  auto,
  fit,
  ratio43,
  ratio169,
  ratio1610,
  ratio32,
  ratio189,
  ratio1959,
  ratio209,
  ratio219,
  ratio235,
  ratio239,
  zoom,
  zoom235,
  full,
}

extension ScreenModeInfo on ScreenMode {
  String get label => switch (this) {
    ScreenMode.auto => 'AUTO',
    ScreenMode.fit => S.current.t('mode.fit'),
    ScreenMode.ratio43 => '4:3',
    ScreenMode.ratio169 => '16:9',
    ScreenMode.ratio1610 => '16:10',
    ScreenMode.ratio32 => '3:2',
    ScreenMode.ratio189 => '18:9',
    ScreenMode.ratio1959 => '19.5:9',
    ScreenMode.ratio209 => '20:9',
    ScreenMode.ratio219 => '21:9',
    ScreenMode.ratio235 => '2.35:1',
    ScreenMode.ratio239 => '2.39:1',
    ScreenMode.zoom => 'ZOOM',
    ScreenMode.zoom235 => 'ZOOM 2.35:1',
    ScreenMode.full => S.current.t('mode.full'),
  };

  /// Ratio forced by a fixed mode, or null when the mode adapts to the
  /// source / to the screen.
  double? get fixedAspect => switch (this) {
    ScreenMode.ratio43 => 4 / 3,
    ScreenMode.ratio169 => 16 / 9,
    ScreenMode.ratio1610 => 16 / 10,
    ScreenMode.ratio32 => 3 / 2,
    ScreenMode.ratio189 => 18 / 9,
    ScreenMode.ratio1959 => 19.5 / 9,
    ScreenMode.ratio209 => 20 / 9,
    ScreenMode.ratio219 => 21 / 9,
    ScreenMode.ratio235 => 2.35,
    ScreenMode.ratio239 => 2.39,
    _ => null,
  };
}

extension PlayerEngineKindInfo on PlayerEngineKind {
  String get label => switch (this) {
    PlayerEngineKind.mpv => S.current.t('engine.mpv'),
    PlayerEngineKind.vlc => S.current.t('engine.ffmpeg'),
    PlayerEngineKind.exoplayer => S.current.t('engine.exo'),
  };

  String get shortLabel => switch (this) {
    PlayerEngineKind.mpv => 'MPV',
    PlayerEngineKind.vlc => 'FFmpeg',
    PlayerEngineKind.exoplayer => 'ExoPlayer',
  };

  String get description => switch (this) {
    PlayerEngineKind.mpv => S.current.t('engine.mpvDesc'),
    PlayerEngineKind.vlc => S.current.t('engine.ffmpegDesc'),
    PlayerEngineKind.exoplayer => S.current.t('engine.exoDesc'),
  };

  IconData get icon => switch (this) {
    PlayerEngineKind.mpv => Icons.memory_rounded,
    PlayerEngineKind.vlc => Icons.play_circle_fill_rounded,
    PlayerEngineKind.exoplayer => Icons.bolt_rounded,
  };
}

/// Player choice stored on the box. Changing it takes effect the next time a
/// movie, an episode or a channel is opened.
class PlayerEngineService {
  PlayerEngineService._();

  static final PlayerEngineService I = PlayerEngineService._();

  static const _prefsKey = 'player.engine';
  static const _screenModeKey = 'player.screen_mode';

  final ValueNotifier<PlayerEngineKind> engine = ValueNotifier(
    PlayerEngineKind.mpv,
  );

  /// Display mode of the video: source aspect, 4:3, 16:9, zoom or fill.
  final ValueNotifier<ScreenMode> screenMode = ValueNotifier(ScreenMode.auto);

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getString(_prefsKey);
      for (final kind in PlayerEngineKind.values) {
        if (kind.name == value) {
          engine.value = kind;
          break;
        }
      }
      final screen = prefs.getString(_screenModeKey);
      var restored = false;
      for (final mode in ScreenMode.values) {
        if (mode.name == screen) {
          // Phones (18:9..21:9) shipped AUTO/FIT by default, which left wide
          // black bands on both sides. Migrate those legacy defaults to PLEIN
          // so the channel fills the display, while keeping any explicit choice
          // the user made (ZOOM, RÉDUIT, a fixed ratio, ...).
          if (_isTallScreen() &&
              (mode == ScreenMode.auto || mode == ScreenMode.fit)) {
            screenMode.value = ScreenMode.full;
            unawaited(
              prefs.setString(_screenModeKey, ScreenMode.full.name),
            );
          } else {
            screenMode.value = mode;
          }
          restored = true;
          break;
        }
      }
      if (!restored && _isTallScreen()) {
        screenMode.value = ScreenMode.full;
        unawaited(prefs.setString(_screenModeKey, ScreenMode.full.name));
      }
    } catch (_) {
      // Keep the default engine.
    }
  }

  /// True when the device has a phone-like tall panel (18:9 and above).
  static bool _isTallScreen() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return false;
    final size = views.first.physicalSize;
    if (size.width <= 0 || size.height <= 0) return false;
    return size.longestSide / size.shortestSide >= 1.9;
  }

  Future<void> save(PlayerEngineKind kind) async {
    engine.value = kind;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, kind.name);
    } catch (_) {
      // The choice still applies for the current session.
    }
  }

  Future<void> saveScreenMode(ScreenMode mode) async {
    screenMode.value = mode;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_screenModeKey, mode.name);
    } catch (_) {
      // The choice still applies for the current session.
    }
  }
}

/// One audio or subtitle track, in the small subset of information the TV
/// interface needs.
class AppTrack {
  final String id;
  final String? title;
  final String? language;
  final String? codec;

  /// Native media_kit track, used by the MPV engine.
  final Object? native;

  const AppTrack({
    required this.id,
    this.title,
    this.language,
    this.codec,
    this.native,
  });

  static AppTrack get off =>
      AppTrack(id: 'no', title: S.current.t('player.off'));

  bool get isOff => id == 'no';
}

/// mpv and VLC report an attached subtitle as its full cache path, e.g.
/// `Track 15 - [/data/.../cache/subtitles/AR-Zombieland Double Tap]`.
/// The TV menu only needs the file name: `Track 15 - [AR-Zombieland Double Tap]`.
String cleanSubtitleTrackTitle(String? title) {
  final text = title?.trim() ?? '';
  // Embedded tracks already have a readable title ("Track 4 - [Czech]").
  if (!text.contains('/') && !text.contains('\\')) return text;
  final prefix = RegExp(
    r'^(Track|Piste|Pista|Sous-titre|Subtitle|Subtítulo)\s+(\d+)\s*-\s*',
    caseSensitive: false,
  ).firstMatch(text);
  var body = prefix != null ? text.substring(prefix.end) : text;
  if (body.startsWith('[') && body.endsWith(']')) {
    body = body.substring(1, body.length - 1).trim();
  }
  final parts = body.split(RegExp(r'[\\/]')).where((e) => e.isNotEmpty).toList();
  var name = parts.isEmpty ? body : parts.last.trim();
  name = name
      .replaceAll(RegExp(r'\.(srt|ass|ssa|vtt|sub)$', caseSensitive: false), '')
      .trim();
  if (name.isEmpty) return text;
  final number = prefix?.group(2);
  return number == null ? '[$name]' : 'Track $number - [$name]';
}

class AppTracks {
  final List<AppTrack> audio;
  final List<AppTrack> subtitle;
  final int? videoBitrate;

  const AppTracks({
    this.audio = const [],
    this.subtitle = const [],
    this.videoBitrate,
  });
}

class AppTrackSelection {
  final AppTrack? audio;
  final AppTrack? subtitle;

  const AppTrackSelection({this.audio, this.subtitle});
}

/// Common interface used by the full-screen [PlayerScreen] for the three
/// playback engines. Every engine feeds the same UI: position, duration,
/// buffering, tracks and external subtitles.
abstract class AppPlayerEngine {
  PlayerEngineKind get kind;

  Widget get video;

  Stream<bool> get buffering;
  Stream<bool> get playing;
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<int?> get width;
  Stream<int?> get height;
  Stream<AppTracks> get tracks;
  Stream<AppTrackSelection> get selection;
  Stream<bool> get completed;

  bool get isPlaying;

  /// Live values read directly from the engine. The broadcast streams can
  /// miss the first duration update on some VOD/HLS episodes, so the player
  /// screen also polls these once a second.
  Duration get currentPosition;
  Duration get currentDuration;

  Future<void> open(String url);
  Future<void> playOrPause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> setAudioTrack(AppTrack? track);
  Future<void> setScreenMode(ScreenMode mode);
  Future<void> setSubtitleTrack(AppTrack? track);
  Future<void> setSubtitleFile(String path, {String? title, String? language});
  Future<void> stop();
  Future<void> dispose();
}

AppPlayerEngine createPlayerEngine({
  required String initialUrl,
  bool deferInitial = false,
  bool forceStereo = false,
}) {
  final start = deferInitial ? '' : initialUrl;
  if (start.isEmpty && !deferInitial) return MpvPlayerEngine();
  return switch (PlayerEngineService.I.engine.value) {
    // FFmpeg replaces libVLC entirely: same media_kit/libmpv core as MPV.
    PlayerEngineKind.vlc => MpvPlayerEngine(displayKind: PlayerEngineKind.vlc),
    PlayerEngineKind.exoplayer => ExoPlayerEngine(start),
    PlayerEngineKind.mpv => MpvPlayerEngine(),
  };
}

// ---------------------------------------------------------------------------
// MPV (media_kit) — the historical engine of the app.
// ---------------------------------------------------------------------------

class MpvPlayerEngine implements AppPlayerEngine {
  /// The "FFmpeg" choice uses the same long-lived media_kit player as MPV; the
  /// distinct [displayKind] only keeps the settings screen selection accurate.
  MpvPlayerEngine({this.displayKind = PlayerEngineKind.mpv}) {
    _player = PlaybackService.I.player;
    _controller = PlaybackService.I.controller;
    // The Live Mini TV and the full-screen player share one media_kit player.
    // When OK is pressed twice the preview is stopped and the player is opened
    // again. media_kit's width stream is a broadcast stream (no replay): a
    // Video widget mounted before the new stream reports its dimensions keeps
    // its texture hidden until the tree happens to be rebuilt — which is why
    // the picture only appeared after changing the aspect ratio. Recreate the
    // Video widget once valid dimensions arrive so the surface is refreshed
    // immediately.
    _widthSub = _player.stream.width.listen((width) {
      final valid = (width ?? 0) > 0;
      if (valid && !_hadVideoDimensions) {
        _surfaceGeneration.value++;
      }
      // Reset on every load cycle (the stop/open of a new source emits null
      // first) so a second source always gets a fresh surface.
      _hadVideoDimensions = valid;
    });
    _video = ValueListenableBuilder<int>(
      valueListenable: _surfaceGeneration,
      builder: (context, generation, _) => _buildVideo(generation),
    );
  }

  Widget _buildVideo(int generation) {
    // The native mpv surface keeps the source aspect. ÉCRAN is applied by
    // Flutter so PLEIN really covers the whole screen on phones and TVs, and
    // 4:3 / 16:9 / ZOOM behave the same on every engine.
    return ValueListenableBuilder<ScreenMode>(
      valueListenable: _mode,
      builder: (context, mode, _) {
        final fixed = mode.fixedAspect;
        final cropping = mode == ScreenMode.zoom || mode == ScreenMode.zoom235;
        final fit = switch (mode) {
          ScreenMode.zoom || ScreenMode.zoom235 => BoxFit.cover,
          ScreenMode.full => BoxFit.fill,
          ScreenMode.fit => BoxFit.contain,
          _ => fixed != null ? BoxFit.fill : BoxFit.contain,
        };
        Widget picture = LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : null;
            final h = constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : null;
            return Video(
              key: ValueKey('mpv-surface-$generation'),
              controller: _controller,
              controls: NoVideoControls,
              width: w,
              height: h,
              fit: fit,
              // ZOOM crops the picture to fill the screen. mpv renders the
              // subtitles inside the video frame, so a centred crop cuts the
              // bottom of the subtitle in half. Aligning the crop to the
              // bottom keeps the subtitle band on screen and crops the top.
              alignment: cropping ? Alignment.bottomCenter : Alignment.center,
            );
          },
        );
        if (fixed != null) {
          picture = Center(
            child: AspectRatio(aspectRatio: fixed, child: picture),
          );
        } else if (mode == ScreenMode.zoom235) {
          // Crop the picture to a 2.35:1 scope frame, centred on the screen.
          picture = Center(
            child: AspectRatio(aspectRatio: 2.35, child: picture),
          );
        } else if (mode == ScreenMode.fit) {
          // Réduit: keep the whole picture but shrink it slightly, which
          // uncovers the edges hidden by notches and rounded corners.
          picture = FractionallySizedBox(
            widthFactor: 0.92,
            heightFactor: 0.92,
            child: picture,
          );
        }
        return picture;
      },
    );
  }

  final PlayerEngineKind displayKind;
  late final mk.Player _player;
  late final VideoController _controller;
  late final Widget _video;
  late final StreamSubscription<int?> _widthSub;
  bool _hadVideoDimensions = false;
  final ValueNotifier<int> _surfaceGeneration = ValueNotifier(0);
  final ValueNotifier<ScreenMode> _mode = ValueNotifier(ScreenMode.auto);

  @override
  PlayerEngineKind get kind => displayKind;

  @override
  Widget get video => _video;

  @override
  Stream<bool> get buffering => _player.stream.buffering;

  @override
  Stream<bool> get playing => _player.stream.playing;

  @override
  Stream<Duration> get position => _player.stream.position;

  @override
  Stream<Duration> get duration => _player.stream.duration;

  @override
  Stream<int?> get width => _player.stream.width;

  @override
  Stream<int?> get height => _player.stream.height;

  @override
  Stream<bool> get completed => _player.stream.completed;

  @override
  Stream<AppTracks> get tracks => _player.stream.tracks.map((tracks) {
    return AppTracks(
      audio: [
        for (final track in tracks.audio)
          AppTrack(
            id: track.id,
            title: track.title,
            language: track.language,
            codec: track.codec,
            native: track,
          ),
      ],
      subtitle: [
        for (final track in tracks.subtitle)
          if (track.id != 'no')
            AppTrack(
              id: track.id,
              title: track.title,
              language: track.language,
              codec: track.codec,
              native: track,
            ),
      ],
      videoBitrate: tracks.video.isNotEmpty ? tracks.video.first.bitrate : null,
    );
  });

  @override
  Stream<AppTrackSelection> get selection => _player.stream.track.map((track) {
    final audio = track.audio;
    final subtitle = track.subtitle;
    return AppTrackSelection(
      audio: AppTrack(
        id: audio.id,
        title: audio.title,
        language: audio.language,
        codec: audio.codec,
        native: audio,
      ),
      subtitle: subtitle.id == 'no'
          ? null
          : AppTrack(
              id: subtitle.id,
              title: subtitle.title,
              language: subtitle.language,
              codec: subtitle.codec,
              native: subtitle,
            ),
    );
  });

  @override
  bool get isPlaying => _player.state.playing;

  @override
  Duration get currentPosition => _player.state.position;

  @override
  Duration get currentDuration => _player.state.duration;

  @override
  Future<void> open(String url) async {
    await PlaybackService.I.open(url);
    await _applyScreenMode();
  }

  @override
  Future<void> setScreenMode(ScreenMode mode) async {
    _mode.value = mode;
    await _applyScreenMode();
  }

  Future<void> _applyScreenMode() async {
    final platform = _player.platform;
    if (platform is! mk.NativePlayer) return;
    try {
      // Keep the native surface neutral; Flutter's Video widget applies the
      // selected fit. This avoids double letterboxing that prevented PLEIN
      // from filling the screen.
      await platform.setProperty('panscan', '0');
      await platform.setProperty('video-aspect-override', 'no');
    } catch (_) {
      // Some mpv builds may not expose one of these properties.
    }
  }

  @override
  Future<void> playOrPause() => _player.playOrPause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) =>
      _player.setVolume(volume.clamp(0, 100).toDouble());

  @override
  Future<void> setAudioTrack(AppTrack? track) async {
    final native = track?.native;
    if (native is mk.AudioTrack) {
      await _player.setAudioTrack(native);
    }
  }

  @override
  Future<void> setSubtitleTrack(AppTrack? track) async {
    final native = track?.native;
    if (native is mk.SubtitleTrack) {
      await _player.setSubtitleTrack(native);
    } else if (track == null || track.isOff) {
      await _player.setSubtitleTrack(mk.SubtitleTrack.no());
    }
  }

  @override
  Future<void> setSubtitleFile(
    String path, {
    String? title,
    String? language,
  }) async {
    await _player.setSubtitleTrack(
      mk.SubtitleTrack.uri(path, title: title, language: language),
    );
  }

  @override
  Future<void> stop() => PlaybackService.I.stop();

  @override
  Future<void> dispose() async {
    // The MPV player is shared with the Live preview: stop it, never dispose.
    await _widthSub.cancel();
    _surfaceGeneration.dispose();
    await PlaybackService.I.stop();
    _mode.dispose();
  }
}

// ---------------------------------------------------------------------------
// ExoPlayer (video_player)
// ---------------------------------------------------------------------------

class _SubtitleCue {
  final Duration start;
  final Duration end;
  final String text;

  const _SubtitleCue({
    required this.start,
    required this.end,
    required this.text,
  });
}

class ExoPlayerEngine implements AppPlayerEngine {
  ExoPlayerEngine(String initialUrl) {
    _video = _ExoVideo(engine: this);
    _load(initialUrl);
  }

  late final Widget _video;
  final ValueNotifier<int> revision = ValueNotifier(0);
  ScreenMode _screenMode = ScreenMode.auto;

  vp.VideoPlayerController? controller;
  List<_SubtitleCue> _cues = const [];
  AppTrack? _externalTrack;
  bool _subtitleEnabled = false;
  bool _disposed = false;
  bool _endedSent = false;
  int _loadToken = 0;

  final _buffering = StreamController<bool>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _width = StreamController<int?>.broadcast();
  final _height = StreamController<int?>.broadcast();
  final _tracks = StreamController<AppTracks>.broadcast();
  final _selection = StreamController<AppTrackSelection>.broadcast();
  final _completed = StreamController<bool>.broadcast();

  bool? _lastBuffering;
  bool? _lastPlaying;
  String? _lastSubtitleId;

  @override
  PlayerEngineKind get kind => PlayerEngineKind.exoplayer;

  @override
  Widget get video => _video;

  @override
  Stream<bool> get buffering => _buffering.stream;

  @override
  Stream<bool> get playing => _playing.stream;

  @override
  Stream<Duration> get position => _position.stream;

  @override
  Stream<Duration> get duration => _duration.stream;

  @override
  Stream<int?> get width => _width.stream;

  @override
  Stream<int?> get height => _height.stream;

  @override
  Stream<AppTracks> get tracks => _tracks.stream;

  @override
  Stream<AppTrackSelection> get selection => _selection.stream;

  @override
  Stream<bool> get completed => _completed.stream;

  @override
  bool get isPlaying => controller?.value.isPlaying ?? false;

  @override
  Duration get currentPosition => controller?.value.position ?? Duration.zero;

  @override
  Duration get currentDuration => controller?.value.duration ?? Duration.zero;

  Future<void> _load(String url) async {
    final token = ++_loadToken;
    final old = controller;
    controller = null;
    revision.value++;
    if (old != null) {
      old.removeListener(_onValue);
      await old.dispose();
    }
    if (_disposed || token != _loadToken) return;

    final next = vp.VideoPlayerController.networkUrl(Uri.parse(url));
    controller = next;
    _cues = const [];
    _externalTrack = null;
    _subtitleEnabled = false;
    _endedSent = false;
    // Force fresh buffering/playing events for this source: the UI resets its
    // spinner on every open, so an unchanged engine state must be re-emitted.
    _lastBuffering = null;
    _lastPlaying = null;
    next.addListener(_onValue);
    revision.value++;
    _emitTracks();
    _emitSelection();

    try {
      await next.initialize();
      if (_disposed || token != _loadToken || !identical(controller, next)) {
        return;
      }
      await next.play();
      // The controller is ready now: force a surface refresh (remount) so the
      // freshly initialized native player gets a live video surface.
      revision.value++;
      _onValue();
    } catch (_) {
      // The UI keeps the buffering spinner; the user can zap or go back.
    }
  }

  void _onValue() {
    if (_disposed) return;
    final value = controller?.value;
    if (value == null) return;

    final buffering = !value.isInitialized || value.isBuffering;
    if (buffering != _lastBuffering) {
      _lastBuffering = buffering;
      _buffering.add(buffering);
    }

    if (value.isPlaying != _lastPlaying) {
      _lastPlaying = value.isPlaying;
      _playing.add(value.isPlaying);
    }

    _position.add(value.position);
    _duration.add(value.duration);

    final w = value.size.width.round();
    final h = value.size.height.round();
    if (w > 0 && h > 0) {
      _width.add(w);
      _height.add(h);
    }

    if (value.isCompleted) {
      if (!_endedSent) {
        _endedSent = true;
        _completed.add(true);
      }
    } else {
      _endedSent = false;
    }
  }

  void _emitTracks() {
    _tracks.add(AppTracks(audio: const [], subtitle: [?_externalTrack]));
  }

  void _emitSelection() {
    final subtitle = _subtitleEnabled ? _externalTrack : null;
    if (subtitle?.id == _lastSubtitleId) return;
    _lastSubtitleId = subtitle?.id;
    _selection.add(AppTrackSelection(audio: null, subtitle: subtitle));
  }

  @override
  Future<void> open(String url) => _load(url);

  @override
  Future<void> playOrPause() async {
    final value = controller?.value;
    if (value == null) return;
    if (value.isPlaying) {
      await controller?.pause();
    } else {
      await controller?.play();
    }
  }

  @override
  Future<void> seek(Duration position) async {
    await controller?.seekTo(position);
  }

  @override
  Future<void> setVolume(double volume) async {
    await controller?.setVolume((volume.clamp(0, 100)) / 100);
  }

  @override
  Future<void> setScreenMode(ScreenMode mode) async {
    // Always refresh the surface when the display mode changes. Skipping the
    // rebuild when the mode was unchanged left the native video surface with
    // the stale attachment of the previous session, so the picture stayed
    // black until the user moved the aspect ratio by hand (which is what
    // finally triggered the rebuild).
    _screenMode = mode;
    revision.value++;
  }

  @override
  Future<void> setAudioTrack(AppTrack? track) async {
    // video_player does not expose ExoPlayer's audio track selection.
  }

  @override
  Future<void> setSubtitleTrack(AppTrack? track) async {
    if (track == null || track.isOff) {
      _subtitleEnabled = false;
    } else if (track.id == _externalTrack?.id) {
      _subtitleEnabled = true;
    }
    _emitSelection();
  }

  @override
  Future<void> setSubtitleFile(
    String path, {
    String? title,
    String? language,
  }) async {
    try {
      final bytes = await File(path).readAsBytes();
      final raw = utf8.decode(bytes, allowMalformed: true);
      _cues = _parseSrt(raw);
      _externalTrack = AppTrack(
        id: 'external',
        title: title ?? 'Sous-titres',
        language: language,
      );
      _subtitleEnabled = true;
      revision.value++;
      _emitTracks();
      _emitSelection();
    } catch (_) {
      // A missing subtitle must never interrupt playback.
    }
  }

  @override
  Future<void> stop() async {
    try {
      await controller?.pause();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _loadToken++;
    final old = controller;
    controller = null;
    old?.removeListener(_onValue);
    await old?.dispose();
    revision.dispose();
    await _buffering.close();
    await _playing.close();
    await _position.close();
    await _duration.close();
    await _width.close();
    await _height.close();
    await _tracks.close();
    await _selection.close();
    await _completed.close();
  }

  String? _cueAt(Duration position) {
    if (!_subtitleEnabled || _cues.isEmpty) return null;
    for (final cue in _cues) {
      if (position >= cue.start && position <= cue.end) return cue.text;
      if (cue.start > position) break;
    }
    return null;
  }

  static List<_SubtitleCue> _parseSrt(String raw) {
    final cues = <_SubtitleCue>[];
    final normalized = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceFirst('\uFEFF', '');
    final blocks = normalized.split(RegExp(r'\n\s*\n'));
    for (final block in blocks) {
      final lines = block
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
      if (lines.isEmpty) continue;
      final timeIndex = lines.indexWhere((line) => line.contains('-->'));
      if (timeIndex < 0) continue;
      final parts = lines[timeIndex].split('-->');
      if (parts.length < 2) continue;
      final start = _parseTime(parts[0].trim());
      final end = _parseTime(parts[1].trim().split(' ').first);
      if (start == null || end == null) continue;
      final text = lines
          .skip(timeIndex + 1)
          .join('\n')
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .replaceAll(RegExp(r'\{\\[^}]+\}'), '')
          .trim();
      if (text.isEmpty) continue;
      cues.add(_SubtitleCue(start: start, end: end, text: text));
    }
    cues.sort((a, b) => a.start.compareTo(b.start));
    return cues;
  }

  static Duration? _parseTime(String value) {
    final match = RegExp(
      r'(?:(\d+):)?(\d{1,2}):(\d{1,2})[,.](\d{1,3})',
    ).firstMatch(value);
    if (match == null) return null;
    final hours = int.tryParse(match.group(1) ?? '0') ?? 0;
    final minutes = int.tryParse(match.group(2) ?? '0') ?? 0;
    final seconds = int.tryParse(match.group(3) ?? '0') ?? 0;
    final millis = int.tryParse(match.group(4)!.padRight(3, '0')) ?? 0;
    return Duration(
      hours: hours,
      minutes: minutes,
      seconds: seconds,
      milliseconds: millis,
    );
  }

  Widget subtitleOverlay(vp.VideoPlayerValue value) {
    final text = _cueAt(value.position);
    if (text == null) return const SizedBox.shrink();
    final style = SubtitleStyleService.I.settings.value;
    final background = Color(style.backgroundColor);
    final outline = Color(style.outlineColor);
    final fontSize = (style.fontSize * 0.62).clamp(16.0, 64.0);
    // Keep the same 15% bottom margin as the native engines. Using the
    // logical screen height keeps the position correct on both phones and
    // 1080p TV boxes (a fixed 64 px was far too low on a TV).
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final screenHeight = views.isEmpty
        ? 0.0
        : views.first.physicalSize.height / views.first.devicePixelRatio;
    final bottom = screenHeight > 0 ? screenHeight * 0.15 : 64.0;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(70, 0, 70, bottom),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          color: background,
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(style.textColor),
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              height: 1.25,
              shadows: [
                for (final offset in const [1.0, -1.0])
                  Shadow(
                    color: outline,
                    offset: Offset(offset, offset),
                    blurRadius: 0,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ExoVideo extends StatelessWidget {
  final ExoPlayerEngine engine;

  const _ExoVideo({required this.engine});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: engine.revision,
      builder: (context, _, _) {
        final controller = engine.controller;
        if (controller == null || !controller.value.isInitialized) {
          return const ColoredBox(color: Colors.black);
        }
        return ValueListenableBuilder<vp.VideoPlayerValue>(
          valueListenable: controller,
          builder: (context, value, _) {
            // VideoPlayerValue.aspectRatio falls back to 1.0 when the size is
            // still unknown, which would stretch the video into a square.
            final size = value.size;
            final ratio = size.width > 1 && size.height > 1
                ? size.width / size.height
                : 16 / 9;
            final mode = engine._screenMode;
            final sourceWidth = size.width > 1 ? size.width : 1920.0;
            final sourceHeight = size.height > 1 ? size.height : 1080.0;
            Widget picture = vp.VideoPlayer(
              controller,
              // A changing key forces a real remount of the platform view, so
              // the texture/surface is re-attached with the freshly initialized
              // controller. A plain rebuild was not enough: the picture stayed
              // black until the aspect ratio was changed by hand.
              key: ValueKey('exo-${engine.revision.value}'),
            );
            if (mode == ScreenMode.zoom || mode == ScreenMode.full) {
              picture = FittedBox(
                fit: mode == ScreenMode.full ? BoxFit.fill : BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: sourceWidth,
                  height: sourceHeight,
                  child: picture,
                ),
              );
            } else if (mode == ScreenMode.zoom235) {
              picture = Center(
                child: AspectRatio(
                  aspectRatio: 2.35,
                  child: FittedBox(
                    fit: BoxFit.cover,
                    clipBehavior: Clip.hardEdge,
                    child: SizedBox(
                      width: sourceWidth,
                      height: sourceHeight,
                      child: picture,
                    ),
                  ),
                ),
              );
            } else {
              final fixed = mode.fixedAspect;
              if (fixed != null) {
                // Forced ratios stretch the source, exactly like mpv.
                picture = Center(
                  child: AspectRatio(
                    aspectRatio: fixed,
                    child: FittedBox(
                      fit: BoxFit.fill,
                      clipBehavior: Clip.hardEdge,
                      child: SizedBox(
                        width: sourceWidth,
                        height: sourceHeight,
                        child: picture,
                      ),
                    ),
                  ),
                );
              } else if (mode == ScreenMode.fit) {
                picture = Center(
                  child: FractionallySizedBox(
                    widthFactor: 0.92,
                    heightFactor: 0.92,
                    child: AspectRatio(aspectRatio: ratio, child: picture),
                  ),
                );
              } else {
                picture = Center(
                  child: AspectRatio(aspectRatio: ratio, child: picture),
                );
              }
            }
            return Stack(
              fit: StackFit.expand,
              children: [picture, engine.subtitleOverlay(value)],
            );
          },
        );
      },
    );
  }
}