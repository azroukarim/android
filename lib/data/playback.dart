import 'dart:io';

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

  /// Cached ABI probe result: true on x86/x86_64 Android hosts, where
  /// MediaCodec cannot render into the video surface (see [_tune]).
  static bool? _softwareDecodeOnly;

  /// Reads the ABI of the Android host. Kept dependency-free (no extra plugin)
  /// because it only runs once, before the first stream is opened.
  static Future<bool> _probeSoftwareDecode() async {
    // /proc/cpuinfo is world-readable and already names the host CPU.
    try {
      final cpuInfo = await File('/proc/cpuinfo').readAsString();
      if (cpuInfo.contains('x86') ||
          cpuInfo.contains('AuthenticAMD') ||
          cpuInfo.contains('GenuineIntel')) {
        return true;
      }
      return false;
    } catch (_) {
      // Sandboxed process: fall back to the property probe below.
    }
    try {
      final result = await Process.run('getprop', ['ro.product.cpu.abi']);
      return '${result.stdout}'.trim().startsWith('x86');
    } catch (_) {
      // If the probe is unavailable, keep the historical hardware path.
      return false;
    }
  }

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
    final softwareDecode =
        _softwareDecodeOnly ??= await _probeSoftwareDecode();
    final properties = <String, String>{
      'cache': 'yes',
      'cache-on-disk': 'no',
      // A few seconds of network cache keeps live streams smooth when the
      // Wi-Fi has small hiccups.
      'cache-secs': '8',
      'demuxer-readahead-secs': '2',
      'demuxer-max-bytes': '33554432',
      'demuxer-max-back-bytes': '16777216',
      // Set once, before any video output exists. Calling
      // mpv_set_property_string for this option while another stream is still
      // playing blocks the main isolate on WSA and freezes the app (ANR).
      // 5 s is libavformat's own default: enough to detect VOD duration while
      // keeping live zapping acceptable.
      'demuxer-lavf-analyzeduration': '5',
      'network-timeout': '15',
      // Hardware decode first (MediaCodec on this Amlogic box). "auto-safe"
      // deliberately rejects several MediaCodec paths, so 4K/10-bit HEVC
      // silently fell back to software and crawled. "auto" keeps the same
      // fallback but actually allows the box's decoders. The stereo downmix
      // below is untouched, so MAG/Stalker audio is unaffected.
      // On x86/x86_64 Android hosts (WSA, emulators, x86 Chromebooks) the only
      // codec is the Latte/OMX software bridge, which cannot feed a surface:
      // it logs "setPortMode on output to DynamicANWBuffer failed" and libmpv
      // retries forever without producing a frame, leaving a black screen and
      // a frozen UI. Those hosts must decode inside libavcodec instead.
      'hwdec': softwareDecode ? 'no' : 'auto',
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
  ///
  /// No mpv property is changed here: every option is applied once by [_tune]
  /// before playback starts. Changing a property on the main isolate while a
  /// WSA video output is active deadlocks libmpv and freezes the UI.
  Future<void> open(String url, {bool muted = false}) async {
    await (_tuned ?? Future<void>.value());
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
