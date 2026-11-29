import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Look of the subtitles rendered by mpv (font size, text colour and
/// background). Stored on the box and editable from the TV settings screen.
class SubtitleStyleSettings {
  final double fontSize;
  final int textColor;
  final int backgroundColor;
  final int outlineColor;
  final double outlineSize;

  const SubtitleStyleSettings({
    this.fontSize = 55,
    this.textColor = 0xFFFFFFFF,
    this.backgroundColor = 0x00000000,
    this.outlineColor = 0xFF000000,
    this.outlineSize = 3,
  });

  bool get hasBackground => ((backgroundColor >> 24) & 0xFF) > 0;

  String get textHex => _mpvColor(textColor);
  String get backgroundHex => _mpvColor(backgroundColor);
  String get outlineHex => _mpvColor(outlineColor);

  SubtitleStyleSettings copyWith({
    double? fontSize,
    int? textColor,
    int? backgroundColor,
    int? outlineColor,
    double? outlineSize,
  }) {
    return SubtitleStyleSettings(
      fontSize: fontSize ?? this.fontSize,
      textColor: textColor ?? this.textColor,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      outlineColor: outlineColor ?? this.outlineColor,
      outlineSize: outlineSize ?? this.outlineSize,
    );
  }

  static String _mpvColor(int argb) {
    final rgb = argb & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  Map<String, dynamic> toJson() => {
    'font_size': fontSize,
    'text_color': textColor,
    'background_color': backgroundColor,
    'outline_color': outlineColor,
    'outline_size': outlineSize,
  };

  factory SubtitleStyleSettings.fromJson(Map<String, dynamic> json) {
    double number(String key, double fallback) {
      final value = json[key];
      if (value is num) return value.toDouble();
      return double.tryParse(value?.toString() ?? '') ?? fallback;
    }

    int color(String key, int fallback) {
      final value = json[key];
      if (value is int) return value;
      return int.tryParse(value?.toString() ?? '') ?? fallback;
    }

    const defaults = SubtitleStyleSettings();
    return SubtitleStyleSettings(
      fontSize: number('font_size', defaults.fontSize).clamp(20, 120),
      textColor: color('text_color', defaults.textColor),
      backgroundColor: color('background_color', defaults.backgroundColor),
      outlineColor: color('outline_color', defaults.outlineColor),
      outlineSize: number('outline_size', defaults.outlineSize).clamp(0, 10),
    );
  }
}

class SubtitleStyleService {
  SubtitleStyleService._();

  static final SubtitleStyleService I = SubtitleStyleService._();

  static const _prefsKey = 'subtitles.style';

  final ValueNotifier<SubtitleStyleSettings> settings = ValueNotifier(
    const SubtitleStyleSettings(),
  );

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          settings.value = SubtitleStyleSettings.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
    } catch (_) {
      // Keep the defaults.
    }
  }

  Future<void> save(SubtitleStyleSettings value) async {
    settings.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(value.toJson()));
    } catch (_) {}
  }

  /// Applies the style to an mpv player. mpv updates subtitles on screen
  /// immediately, so no restart is needed.
  Future<void> applyTo(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    final style = settings.value;
    try {
      await platform.setProperty('sub-font-size', '${style.fontSize.round()}');
      await platform.setProperty('sub-color', style.textHex);
      await platform.setProperty('sub-border-color', style.outlineHex);
      await platform.setProperty(
        'sub-border-size',
        style.outlineSize.toStringAsFixed(1),
      );
      await platform.setProperty('sub-shadow-offset', '0');
      await platform.setProperty('sub-back-color', style.backgroundHex);
      await platform.setProperty(
        'sub-border-style',
        style.hasBackground ? 'background-box' : 'outline-and-shadow',
      );
      // Default mpv position (100) sits too close to the bottom edge on
      // phones, especially in ZOOM where the bottom of the video is the
      // bottom of the screen. It also falls inside the black band that
      // 2.35/2.39 movies carry at the bottom of a 16:9 frame. 85 keeps the
      // subtitle band over the picture, above those bands.
      await platform.setProperty('sub-pos', '85');
      // Keep the user's colours even for subtitles that ship their own ASS
      // styling (positioning is preserved, colours and size are forced).
      await platform.setProperty('sub-ass-override', 'force');
    } catch (_) {
      // Styling must never break playback.
    }
  }
}
