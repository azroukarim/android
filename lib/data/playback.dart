import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'subtitle_style.dart';

/// One media_kit [Player] shared by the whole app.
///
/// Creating and disposing players while switching between the Live preview
/// (Mini TV) and the full-screen player caused native callbacks to fire after
/// their Dart callback was deleted (SIGABRT: "Callback invoked after it has
/// been deleted"). A single long-lived player avoids that class of crash and
/// also makes zapping instant.
class PlaybackService {
  PlaybackService._();

  static final PlaybackService I = PlaybackService._();

  Player? _player;
  VideoController? _controller;
  Future<void>? _tuned;

  /// True while the full-screen player is on top of the Live screen. The Mini
  /// TV stops rendering its Video widget then, otherwise two Video widgets
  /// would decode/upload the same frames and the picture stutters on low-end
  /// boxes.
  final ValueNotifier<bool> fullscreen = ValueNotifier(false);

  Player get player => _player ??= _createPlayer();

  VideoController get controller => _controller ??= VideoController(player);

  Player _createPlayer() {
    final player = Player(
      configuration: const PlayerConfiguration(
        title: 'Streamplayer',
        // Read-ahead cache: enough to absorb Wi-Fi jitter without eating the
        // memory of a low-end box.
        bufferSize: 32 * 1024 * 1024,
      ),
    );
    _tuned = _tune(player).then((_) => SubtitleStyleService.I.applyTo(player));
    return player;
  }

  /// Re-applies the subtitle look to the live player when the user changes it
  /// in the TV settings screen.
  Future<void> applySubtitleStyle() async {
    final player = _player;
    if (player == null) return;
    await (_tuned ?? Future<void>.value());
    await SubtitleStyleService.I.applyTo(player);
  }

  /// Lower-end TV boxes choke on media_kit's default disk cache and on very
  /// large read-ahead buffers, which also makes live zapping feel slow.
  Future<void> _tune(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    const properties = <String, String>{
      'cache': 'yes',
      'cache-on-disk': 'no',
      // A few seconds of network cache keeps live streams smooth when the
      // Wi-Fi has small hiccups.
      'cache-secs': '8',
      'demuxer-readahead-secs': '2',
      'demuxer-max-bytes': '33554432',
      'demuxer-max-back-bytes': '16777216',
      // 0 lets libavformat use its own default (≈5 s), which is enough to
      // detect the total duration of many series episodes. Forcing 1 s made
      // startup faster but left the duration at --:-- for some containers.
      'demuxer-lavf-analyzeduration': '0',
      'network-timeout': '15',
      // Hardware decode first (MediaCodec on this Amlogic box). "auto-safe"
      // deliberately rejects several MediaCodec paths, so 4K/10-bit HEVC
      // silently fell back to software and crawled. "auto" keeps the same
      // fallback but actually allows the box's decoders. The stereo downmix
      // below is untouched, so MAG/Stalker audio is unaffected.
      'hwdec': 'auto',
      'vd-lavc-threads': '6',
      // Many MAG/Stalker channels carry 5.1 AC3/E-AC3 audio. Several TV boxes
      // open a 5.1 AudioTrack but output silence (HDMI stereo / no passthrough).
      // Downmixing to stereo keeps Xtream untouched and restores MAG audio.
      'audio-channels': 'stereo',
      // Cheap scaling: the UI only has to reach 720p/1080p.
      'scale': 'bilinear',
      'dscale': 'bilinear',
      'cscale': 'bilinear',
      'deband': 'no',
    };
    try {
      for (final entry in properties.entries) {
        await platform.setProperty(entry.key, entry.value);
      }
    } catch (_) {
      // Keep the player usable even if an option is not supported.
    }
  }

  /// Opens [url] with the given audio state.
  Future<void> open(String url, {bool muted = false}) async {
    await (_tuned ?? Future<void>.value());
    // Give VOD streams a larger analysis window so mpv can detect their total
    // duration; keep live streams snappy.
    final platform = player.platform;
    if (platform is NativePlayer) {
      final vod = !url.contains('/live/');
      try {
        await platform.setProperty(
          'demuxer-lavf-analyzeduration',
          vod ? '10' : '1',
        );
      } catch (_) {}
    }
    await player.setVolume(muted ? 0 : 100);
    await player.open(Media(url));
  }

  Future<void> setMuted(bool muted) => player.setVolume(muted ? 0 : 100);

  Future<void> stop() => player.stop();

  /// Stops the shared MPV player only if the Live preview (or a previous MPV
  /// playback) already created it. Avoids instantiating libmpv just to stop
  /// it when the user watches with VLC or ExoPlayer.
  Future<void> stopIfCreated() async {
    final player = _player;
    if (player == null) return;
    await player.stop();
  }
}
