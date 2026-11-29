import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/weather_service.dart';

void main() {
  test('reads Open-Meteo geocoding fields', () {
    final city = GeoCity.fromApi({
      'name': 'Alger',
      'admin1': 'Alger',
      'country': 'Algérie',
      'latitude': 36.73225,
      'longitude': 3.04232,
    });
    expect(city.name, 'Alger');
    expect(city.admin1, 'Alger');
    expect(city.country, 'Algérie');
    expect(city.latitude, 36.73225);
    expect(city.longitude, 3.04232);
    expect(city.label, 'Alger, Algérie');
  });

  test('keeps the 7-day forecast through the local cache format', () {
    final info = WeatherInfo(
      city: 'Alger',
      latitude: 36.7,
      longitude: 3.0,
      temperature: 14,
      wind: 12,
      humidity: 42,
      code: 3,
      fetchedAt: 1000,
      days: [
        WeatherDay(
          date: DateTime(2026, 11, 28),
          min: 8,
          max: 17,
          code: 3,
        ),
        WeatherDay(
          date: DateTime(2026, 11, 29),
          min: 9,
          max: 19,
          code: 0,
        ),
      ],
    );
    final restored = WeatherInfo.fromJson(
      Map<String, dynamic>.from(jsonDecode(jsonEncode(info.toJson())) as Map),
    );
    expect(restored.days.length, 2);
    expect(restored.days.first.max, 17);
    expect(restored.days.last.code, 0);
  });

  test('still reads the compact local cache format', () {
    final city = GeoCity.fromJson({
      'n': 'Oran',
      'a': 'Oran',
      'c': 'Algérie',
      'lat': 35.69906,
      'lon': -0.64842,
    });
    expect(city.name, 'Oran');
    expect(city.latitude, 35.69906);
  });
}
