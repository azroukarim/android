import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// A city resolved by the Open-Meteo geocoding API.
class GeoCity {
  final String name;
  final String admin1;
  final String country;
  final double latitude;
  final double longitude;

  const GeoCity({
    required this.name,
    required this.latitude,
    required this.longitude,
    this.admin1 = '',
    this.country = '',
  });

  /// "Paris, Île-de-France, France" — used in the settings result list.
  String get label {
    final parts = <String>[
      name,
      if (admin1.isNotEmpty && admin1 != name) admin1,
      if (country.isNotEmpty) country,
    ];
    return parts.join(', ');
  }

  Map<String, dynamic> toJson() => {
    'n': name,
    'a': admin1,
    'c': country,
    'lat': latitude,
    'lon': longitude,
  };

  /// Compact keys used by the local cache in SharedPreferences.
  factory GeoCity.fromJson(Map<String, dynamic> json) => GeoCity(
    name: '${json['n'] ?? ''}',
    admin1: '${json['a'] ?? ''}',
    country: '${json['c'] ?? ''}',
    latitude: _double(json['lat']),
    longitude: _double(json['lon']),
  );

  /// Open-Meteo's geocoding API uses full field names, not the cache keys.
  factory GeoCity.fromApi(Map<String, dynamic> json) => GeoCity(
    name: '${json['name'] ?? ''}',
    admin1: '${json['admin1'] ?? ''}',
    country: '${json['country'] ?? ''}',
    latitude: _double(json['latitude']),
    longitude: _double(json['longitude']),
  );

  static double _double(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
}

/// One day of the 7-day Open-Meteo forecast.
class WeatherDay {
  final DateTime date;
  final double min;
  final double max;
  final int code;

  const WeatherDay({
    required this.date,
    required this.min,
    required this.max,
    required this.code,
  });

  String get description => WeatherService.describe(code);
  IconData get icon => WeatherService.iconFor(code);

  Map<String, dynamic> toJson() => {
    'd': date.toIso8601String(),
    'min': min,
    'max': max,
    'code': code,
  };

  factory WeatherDay.fromJson(Map<String, dynamic> json) => WeatherDay(
    date: DateTime.tryParse('${json['d'] ?? ''}') ?? DateTime.now(),
    min: GeoCity._double(json['min']),
    max: GeoCity._double(json['max']),
    code: WeatherInfo._int(json['code']),
  );
}

/// Current conditions for the selected city.
class WeatherInfo {
  final String city;
  final double latitude;
  final double longitude;
  final double temperature;
  final double wind;
  final int humidity;
  final int code;
  final int fetchedAt;

  /// Seven daily forecasts (today first), when the API provided them.
  final List<WeatherDay> days;

  const WeatherInfo({
    required this.city,
    required this.latitude,
    required this.longitude,
    required this.temperature,
    required this.wind,
    required this.humidity,
    required this.code,
    required this.fetchedAt,
    this.days = const [],
  });

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(fetchedAt);

  String get description => WeatherService.describe(code);

  IconData get icon => WeatherService.iconFor(code);

  Map<String, dynamic> toJson() => {
    'city': city,
    'lat': latitude,
    'lon': longitude,
    't': temperature,
    'w': wind,
    'h': humidity,
    'code': code,
    'at': fetchedAt,
    'days': [for (final day in days) day.toJson()],
  };

  factory WeatherInfo.fromJson(Map<String, dynamic> json) => WeatherInfo(
    city: '${json['city'] ?? ''}',
    latitude: GeoCity._double(json['lat']),
    longitude: GeoCity._double(json['lon']),
    temperature: GeoCity._double(json['t']),
    wind: GeoCity._double(json['w']),
    humidity: _int(json['h']),
    code: _int(json['code']),
    fetchedAt: _int(json['at']),
    days: json['days'] is List
        ? [
            for (final day in json['days'] as List)
              if (day is Map)
                WeatherDay.fromJson(Map<String, dynamic>.from(day)),
          ]
        : const [],
  );

  static int _int(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;
}

/// Resolves a city name to coordinates and fetches the current weather from
/// Open-Meteo (free, no API key). The last result is cached so the player can
/// show it instantly, then refreshed in the background when it gets old.
class WeatherService {
  WeatherService._();

  static final WeatherService I = WeatherService._();

  static const _cityKey = 'weather.city';
  static const _cacheKey = 'weather.cache';
  static const _maxAge = Duration(minutes: 30);

  final ValueNotifier<GeoCity?> city = ValueNotifier(null);
  final ValueNotifier<WeatherInfo?> current = ValueNotifier(null);
  final ValueNotifier<bool> refreshing = ValueNotifier(false);

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cityRaw = prefs.getString(_cityKey);
      if (cityRaw != null && cityRaw.isNotEmpty) {
        city.value = GeoCity.fromJson(
          Map<String, dynamic>.from(jsonDecode(cityRaw) as Map),
        );
      }
      final cacheRaw = prefs.getString(_cacheKey);
      if (cacheRaw != null && cacheRaw.isNotEmpty) {
        current.value = WeatherInfo.fromJson(
          Map<String, dynamic>.from(jsonDecode(cacheRaw) as Map),
        );
      }
    } catch (_) {
      // A corrupt cache simply means no weather until the next refresh.
    }
    unawaited(refreshIfStale());
  }

  /// Looks up a city by name. Returns an empty list when nothing matches.
  Future<List<GeoCity>> search(String query) async {
    final name = query.trim();
    if (name.length < 2) return const [];
    final uri = Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
      'name': name,
      'count': '8',
      'language': 'fr',
      'format': 'json',
    });
    final response = await http
        .get(uri)
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final results = decoded is Map ? decoded['results'] : null;
    if (results is! List) return const [];
    return [
      for (final entry in results)
        if (entry is Map)
          GeoCity.fromApi(Map<String, dynamic>.from(entry)),
    ].where((city) => city.name.isNotEmpty).toList();
  }

  /// Fetches the current conditions for [city] from Open-Meteo.
  Future<WeatherInfo> fetch(GeoCity city) async {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': city.latitude.toStringAsFixed(4),
      'longitude': city.longitude.toStringAsFixed(4),
      'current':
          'temperature_2m,relative_humidity_2m,weather_code,wind_speed_10m',
      'daily': 'weather_code,temperature_2m_max,temperature_2m_min',
      'forecast_days': '7',
      'timezone': 'auto',
    });
    final response = await http
        .get(uri)
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final data = decoded is Map ? decoded['current'] : null;
    if (data is! Map) {
      throw const FormatException('missing current weather');
    }
    return WeatherInfo(
      city: city.name,
      latitude: city.latitude,
      longitude: city.longitude,
      temperature: GeoCity._double(data['temperature_2m']),
      wind: GeoCity._double(data['wind_speed_10m']),
      humidity: WeatherInfo._int(data['relative_humidity_2m']),
      code: WeatherInfo._int(data['weather_code']),
      fetchedAt: DateTime.now().millisecondsSinceEpoch,
      days: _parseDaily(decoded is Map ? decoded['daily'] : null),
    );
  }

  static List<WeatherDay> _parseDaily(Object? raw) {
    if (raw is! Map) return const [];
    final times = raw['time'];
    final codes = raw['weather_code'];
    final maxima = raw['temperature_2m_max'];
    final minima = raw['temperature_2m_min'];
    if (times is! List || codes is! List || maxima is! List || minima is! List) {
      return const [];
    }
    final days = <WeatherDay>[];
    for (var i = 0; i < times.length; i++) {
      final date = DateTime.tryParse('${times[i]}');
      if (date == null) continue;
      days.add(
        WeatherDay(
          date: date,
          min: GeoCity._double(minima[i]),
          max: GeoCity._double(maxima[i]),
          code: WeatherInfo._int(codes[i]),
        ),
      );
    }
    return days;
  }

  /// Saves the city and fetches its weather. Throws when the network fails so
  /// the settings screen can show an error; the previous city is replaced.
  Future<void> selectCity(GeoCity next) async {
    city.value = next;
    current.value = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cityKey, jsonEncode(next.toJson()));
      await prefs.remove(_cacheKey);
    } catch (_) {
      // The choice still applies for the current session.
    }
    refreshing.value = true;
    try {
      final info = await fetch(next);
      current.value = info;
      await _saveCache(info);
    } finally {
      refreshing.value = false;
    }
  }

  Future<void> removeCity() async {
    city.value = null;
    current.value = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cityKey);
      await prefs.remove(_cacheKey);
    } catch (_) {
      // Nothing else to clear.
    }
  }

  /// Refreshes in the background when the cached weather is older than 30
  /// minutes. [force] bypasses the age check (manual refresh).
  Future<void> refreshIfStale({bool force = false}) async {
    final selected = city.value;
    if (selected == null || refreshing.value) return;
    final info = current.value;
    final fresh =
        info != null && DateTime.now().difference(info.time) < _maxAge;
    if (!force && fresh) return;
    refreshing.value = true;
    try {
      final next = await fetch(selected);
      current.value = next;
      await _saveCache(next);
    } catch (_) {
      // Keep the cached value; the next attempt will retry.
    } finally {
      refreshing.value = false;
    }
  }

  Future<void> _saveCache(WeatherInfo info) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, jsonEncode(info.toJson()));
    } catch (_) {
      // Caching is best effort.
    }
  }

  /// Short French description used in the settings weather card.
  static String describe(int code) {
    if (code == 0) return 'Ciel dégagé';
    if (code == 1) return 'Plutôt dégagé';
    if (code == 2) return 'Partiellement nuageux';
    if (code == 3) return 'Couvert';
    if (code == 45 || code == 48) return 'Brouillard';
    if (code >= 51 && code <= 57) return 'Bruine';
    if (code >= 61 && code <= 67) return 'Pluie';
    if (code >= 71 && code <= 77) return 'Neige';
    if (code >= 80 && code <= 82) return 'Averses';
    if (code == 85 || code == 86) return 'Averses de neige';
    if (code >= 95) return 'Orage';
    return 'Météo';
  }

  static IconData iconFor(int code) {
    if (code == 0) return Icons.wb_sunny_rounded;
    if (code == 1) return Icons.wb_sunny_outlined;
    if (code == 2) return Icons.wb_cloudy_rounded;
    if (code == 3) return Icons.cloud_rounded;
    if (code == 45 || code == 48) return Icons.foggy;
    if (code >= 51 && code <= 57) return Icons.grain_rounded;
    if (code >= 61 && code <= 67) return Icons.umbrella_rounded;
    if (code >= 71 && code <= 77) return Icons.ac_unit_rounded;
    if (code >= 80 && code <= 82) return Icons.grain_rounded;
    if (code == 85 || code == 86) return Icons.ac_unit_rounded;
    if (code >= 95) return Icons.thunderstorm_rounded;
    return Icons.thermostat_rounded;
  }
}
