import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Controls whether adult (+18) categories/channels are visible in the app.
///
/// Default is hidden. The setting is persisted locally and applied to the
/// category lists and search results loaded from the provider.
class AdultContentService {
  AdultContentService._();

  static final AdultContentService I = AdultContentService._();

  static const _key = 'settings.showAdultContent';

  final ValueNotifier<bool> showAdult = ValueNotifier(false);
  bool _loaded = false;

  /// Lower-case markers found in (almost) every provider spelling:
  /// adult, adults, adulte(s), adultos, adulti, adulthood, xxx, porn(o),
  /// pornographie, pornografía, erotic, erotik, érotique, erótica, etc.
  static const List<String> _markers = <String>[
    'adult',
    'xxx',
    'porn',
    'erotic',
    'erotik',
    'erotique',
    'érotique',
    'erotisme',
    'érotisme',
    'erotisch',
    'erótic',
    'erwachsen',
    'yetişkin',
    'взросл',
    'playboy',
    'redlight',
    'red light',
    // Arabic providers: "إباحي/إباحية", "للكبار", "سكس", "بورن".
    'إباح',
    'للكبار',
    'سكس',
    'بورن',
    '🔞',
  ];

  /// Explicit age ratings. Kept strict so a channel such as "Canal 18" is not
  /// mistaken for adult content.
  static final RegExp _ageRating = RegExp(
    r'(18\s*\+|\+\s*18|\b18\s*(ans|años|yaş|plus)\b)',
    caseSensitive: false,
  );

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      showAdult.value = prefs.getBool(_key) ?? false;
    } catch (_) {
      showAdult.value = false;
    }
  }

  Future<void> setShowAdult(bool value) async {
    showAdult.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, value);
    } catch (_) {
      // The choice still applies for the current session.
    }
  }

  bool isAdultName(String? name) {
    final value = name?.trim().toLowerCase() ?? '';
    if (value.isEmpty) return false;
    for (final marker in _markers) {
      if (value.contains(marker)) return true;
    }
    return _ageRating.hasMatch(value);
  }
}
