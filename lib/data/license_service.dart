import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Identifiers collected from the Android device. A globally-administered
/// (factory) MAC address is preferred; ANDROID_ID is the reliable fallback on
/// Android 10+ where the real Wi-Fi MAC is randomised.
class DeviceIdentity {
  final String? androidId;
  final String model;
  final String device;
  final String manufacturer;
  final List<String> macs;
  final List<String> stableMacs;

  const DeviceIdentity({
    this.androidId,
    this.model = '',
    this.device = '',
    this.manufacturer = '',
    this.macs = const <String>[],
    this.stableMacs = const <String>[],
  });

  factory DeviceIdentity.fromMap(Map<dynamic, dynamic> map) {
    final rawMacs = map['macs'];
    final rawStable = map['stableMacs'];
    final macs = rawMacs is List
        ? rawMacs.map((e) => e.toString().toUpperCase()).toList()
        : const <String>[];
    return DeviceIdentity(
      androidId: map['androidId'] as String?,
      model: (map['model'] as String?) ?? '',
      device: (map['device'] as String?) ?? '',
      manufacturer: (map['manufacturer'] as String?) ?? '',
      macs: macs,
      stableMacs: rawStable is List
          ? rawStable.map((e) => e.toString().toUpperCase()).toList()
          // Older native builds do not send the split list; fall back to the
          // full list so a real Ethernet MAC still wins over ANDROID_ID.
          : macs,
    );
  }
}

class LicenseStatus {
  final bool active;
  final String? expiresAt;
  final String? serverTime;

  const LicenseStatus({
    required this.active,
    this.expiresAt,
    this.serverTime,
  });
}

/// Last known licence state, read from the local cache so screens such as the
/// playlist list can show the remaining days without hitting the network.
class LicenseSnapshot {
  final bool active;

  /// `null` when the licence has no expiry date (unlimited).
  final DateTime? expiresAt;
  final DateTime? checkedAt;

  const LicenseSnapshot({
    required this.active,
    this.expiresAt,
    this.checkedAt,
  });

  /// Days left before [expiresAt], or `null` when the licence is unlimited.
  int? get daysLeft {
    final end = expiresAt;
    if (end == null) return null;
    final remaining = end.difference(DateTime.now());
    if (remaining.isNegative) return 0;
    return (remaining.inHours / 24).ceil();
  }

  /// French label shown in the playlist header: the licence is described by its
  /// expiration date instead of a countdown in days. The 2063 preset of the
  /// admin panel is the "lifetime" option, so it is shown as unlimited.
  String get label {
    if (!active) return 'Non activé';
    final end = expiresAt;
    if (end == null || end.year >= 2063) return 'Activation : illimitée';
    if (end.isBefore(DateTime.now())) return 'Activation : expirée';
    final d = end.toLocal();
    final day = d.day.toString().padLeft(2, '0');
    final month = d.month.toString().padLeft(2, '0');
    return "Activation : jusqu'au $day/$month/${d.year}";
  }
}

class LicenseException implements Exception {
  final String message;

  const LicenseException(this.message);

  @override
  String toString() => message;
}

/// Checks the Supabase Edge Function that authorises one device.
class LicenseService {
  LicenseService._();

  static final LicenseService I = LicenseService._();

  static const MethodChannel _channel = MethodChannel('streamplayer/license');

  static const String _projectUrl = 'https://xcuihzyekoplwxoblpxv.supabase.co';
  static const String _publishableKey =
      'sb_publishable_Dop7THLCuE0lLliWEyY9vg_MllGTnZ-';
  static const String _functionUrl =
      '$_projectUrl/functions/v1/quick-handler';

  /// Offline tolerance after a successful online check.
  static const Duration grace = Duration(days: 3);

  /// How far the wall clock may move backwards before the cached licence is
  /// discarded. NTP corrections and RTC drift stay well below this, while a
  /// deliberate rewind used to extend [grace] is caught.
  static const Duration clockTolerance = Duration(hours: 6);

  static const String _keyActive = 'license.active';
  static const String _keyCheckedAt = 'license.checked_at';
  static const String _keyExpiresAt = 'license.expires_at';

  /// Highest wall-clock value ever seen while the licence was trusted. It only
  /// grows, so rewinding the clock can never extend the offline grace period.
  static const String _keySeenAt = 'license.seen_at';

  /// Device Keys changed from the isolated portal, keyed by device fingerprint.
  /// They override the derived key everywhere in the app until the portal sets
  /// another one. Stored as JSON so one installation can serve several legacy
  /// fingerprints during migration.
  static const String _keyOverrides = 'license.device_key_overrides';
  static final Map<String, String> _keyOverridesCache = <String, String>{};

  Future<void> loadKeyOverrides() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyOverrides);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      _keyOverridesCache.clear();
      for (final entry in decoded.entries) {
        final value = entry.value?.toString() ?? '';
        if (RegExp(r'^\d{6}$').hasMatch(value)) {
          _keyOverridesCache[entry.key.toString().toUpperCase()] = value;
        }
      }
    } catch (_) {
      // A corrupt cache must never prevent the player from starting.
    }
  }

  Future<void> setKeyOverride(String fingerprint, String key) async {
    final fp = fingerprint.trim().toUpperCase();
    if (fp.isEmpty || !RegExp(r'^\d{6}$').hasMatch(key.trim())) return;
    _keyOverridesCache[fp] = key.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyOverrides, jsonEncode(_keyOverridesCache));
  }

  Future<DeviceIdentity> identity() async {
    try {
      final result = await _channel.invokeMapMethod<dynamic, dynamic>(
        'deviceInfo',
      );
      if (result != null) return DeviceIdentity.fromMap(result);
    } on PlatformException {
      // Fall through to an empty identity; the activation screen will show
      // what is available and the retry button will try again.
    }
    return const DeviceIdentity();
  }

  /// Salt that keeps the derived MAC identical across every app version.
  /// Never change it: doing so would change the identifier of every device.
  static const String _derivedSalt = 'streamplayer-device-v1';

  /// Stable MAC-formatted identifier derived from the device ANDROID_ID.
  ///
  /// Since Android 8 the ANDROID_ID is scoped to the app signing key and the
  /// user, so it survives app updates, data clears and reinstalls, and only
  /// changes after a factory reset — exactly the lifetime requested for this
  /// identifier. The first octet is forced to `0x02` (locally administered,
  /// unicast) so the value can never collide with a real vendor MAC.
  static String? derivedMacFor(String? seed) {
    final value = seed?.trim() ?? '';
    if (value.isEmpty) return null;
    final digest = sha256.convert(utf8.encode('$_derivedSalt|$value')).bytes;
    final first = 0x02 | (digest[0] & 0xFC);
    final bytes = <int>[
      first,
      digest[1],
      digest[2],
      digest[3],
      digest[4],
      digest[5],
    ];
    return bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(':');
  }

  /// Salt of the short numeric Device Key. It is independent from the derived
  /// MAC salt so changing one never changes the other.
  static const String _deviceKeySalt = 'streamplayer-device-key-v1';

  /// Six-digit key shown to the customer next to the MAC. The administrator
  /// enters both values on the web panel before pushing a playlist remotely.
  ///
  /// Like [derivedMacFor], it is computed from the ANDROID_ID, so it survives
  /// updates / reinstalls and changes only after a factory reset.
  static String? deviceKeyFor(String? seed) {
    final value = seed?.trim() ?? '';
    if (value.isEmpty) return null;
    final digest = sha256.convert(utf8.encode('$_deviceKeySalt|$value')).bytes;
    final number =
        ((digest[0] << 24) |
            (digest[1] << 16) |
            (digest[2] << 8) |
            digest[3]) %
        1000000;
    return number.toString().padLeft(6, '0');
  }

  /// Device Key of [id], or `null` when the ANDROID_ID is unavailable.
  ///
  /// A key changed from the isolated portal wins over the derived value; the
  /// derived key remains the fallback until an override is downloaded.
  String? deviceKey(DeviceIdentity id) {
    for (final candidate in candidates(id)) {
      final override = _keyOverridesCache[candidate.toUpperCase()];
      if (override != null && override.isNotEmpty) return override;
    }
    return deviceKeyFor(id.androidId);
  }

  /// Every value the administrator is allowed to put in
  /// `licenses.device_fingerprint`. The stable derived MAC comes first so the
  /// identifier stored in Supabase never changes unless the device is wiped;
  /// real MACs and ANDROID_ID stay in the list so existing licences keep
  /// working.
  List<String> candidates(DeviceIdentity id) {
    final values = <String>[];
    final derived = derivedMacFor(id.androidId);
    if (derived != null && derived.isNotEmpty) values.add(derived);
    for (final mac in id.stableMacs) {
      if (mac.isNotEmpty) values.add(mac);
    }
    if (id.androidId != null && id.androidId!.isNotEmpty) {
      values.add(id.androidId!);
      if (id.device.isNotEmpty) {
        values.add('${id.androidId}_${id.device}');
      }
    }
    final seen = <String>{};
    return values.where((value) => seen.add(value)).toList();
  }

  Future<LicenseStatus> checkOnline() async {
    final fingerprints = candidates(await identity());
    if (fingerprints.isEmpty) {
      throw const LicenseException('Aucun identifiant de device disponible');
    }

    final http.Response response;
    try {
      response = await http
          .post(
            Uri.parse(_functionUrl),
            headers: <String, String>{
              'Content-Type': 'application/json',
              'apikey': _publishableKey,
              'Authorization': 'Bearer $_publishableKey',
            },
            body: jsonEncode(<String, dynamic>{
              // `device_fingerprint` keeps compatibility with the first
              // version of the Edge Function; the list lets the updated
              // function accept any MAC / ANDROID_ID of the device.
              'device_fingerprint': fingerprints.first,
              'device_fingerprints': fingerprints,
            }),
          )
          .timeout(const Duration(seconds: 20));
    } on Exception catch (error) {
      throw LicenseException('Connexion impossible: $error');
    }

    if (response.statusCode != 200) {
      throw LicenseException(
        'HTTP ${response.statusCode}: ${response.body}',
      );
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw const LicenseException('Réponse serveur invalide');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const LicenseException('Réponse serveur invalide');
    }

    return LicenseStatus(
      // Safety net: even if the Edge Function forgot to filter `expires_at`,
      // a short activation must stop at its expiry. The comparison uses the
      // server clock returned in the same response, so a box with a wrong
      // date cannot lock itself out.
      active: licenceIsActive(
        serverActive: decoded['active'] == true,
        expiresAt: decoded['expires_at'] as String?,
        serverTime: decoded['server_time'] as String?,
      ),
      expiresAt: decoded['expires_at'] as String?,
      serverTime: decoded['server_time'] as String?,
    );
  }

  /// True when the server says the licence is active **and** it has not
  /// expired, judged with the server clock. Exposed for tests.
  @visibleForTesting
  static bool licenceIsActive({
    required bool serverActive,
    required String? expiresAt,
    required String? serverTime,
  }) {
    if (!serverActive) return false;
    if (expiresAt == null) return true;
    final end = DateTime.tryParse(expiresAt);
    if (end == null) return true;
    final reference =
        (serverTime == null ? null : DateTime.tryParse(serverTime)) ??
            DateTime.now();
    return end.isAfter(reference);
  }

  /// Returns true when the device is licensed. A successful online check is
  /// cached for [grace] so the player keeps working without a network.
  ///
  /// The cache is discarded when the device clock has been moved backwards by
  /// more than [clockTolerance], otherwise rewinding the date would keep an
  /// expired licence alive forever.
  Future<bool> isActivated() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();

    if (clockRolledBack(highestSeenMs: prefs.getInt(_keySeenAt), now: now)) {
      await invalidate();
      return false;
    }

    final checkedAt = prefs.getInt(_keyCheckedAt);
    final cachedExpiry = prefs.getString(_keyExpiresAt);
    if (prefs.getBool(_keyActive) == true &&
        graceStillValid(
          checkedAtMs: checkedAt,
          expiresAt: cachedExpiry,
          now: now,
        )) {
      await _markSeen(prefs, now);
      return true;
    }

    try {
      final status = await checkOnline();
      if (status.active) {
        final stamp = DateTime.now();
        await prefs.setBool(_keyActive, true);
        await prefs.setInt(_keyCheckedAt, stamp.millisecondsSinceEpoch);
        await _storeExpiry(prefs, status.expiresAt);
        await _markSeen(prefs, stamp);
        return true;
      }
    } on LicenseException {
      // Keep the cached state; the activation screen will explain the error.
    }
    await prefs.setBool(_keyActive, false);
    return false;
  }

  Future<void> cacheStatus(bool active, {String? expiresAt}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyActive, active);
    await prefs.setInt(_keyCheckedAt, DateTime.now().millisecondsSinceEpoch);
    if (active) await _storeExpiry(prefs, expiresAt);
    await _markSeen(prefs, DateTime.now());
  }

  /// True when [now] is more than [tolerance] behind the highest value ever
  /// recorded. Exposed for tests.
  @visibleForTesting
  static bool clockRolledBack({
    required int? highestSeenMs,
    required DateTime now,
    Duration tolerance = clockTolerance,
  }) {
    if (highestSeenMs == null) return false;
    return now.millisecondsSinceEpoch <
        highestSeenMs - tolerance.inMilliseconds;
  }

  /// True when the cached licence may still be trusted offline: the last
  /// successful check is inside [window] **and** the licence itself has not
  /// expired. A 2-hour activation therefore stops after 2 hours even without
  /// a network, instead of lasting the whole grace period.
  @visibleForTesting
  static bool graceStillValid({
    required int? checkedAtMs,
    required String? expiresAt,
    required DateTime now,
    Duration window = grace,
  }) {
    if (checkedAtMs == null) return false;
    final end = expiresAt == null ? null : DateTime.tryParse(expiresAt);
    if (end != null && !end.isAfter(now)) return false;
    return now.difference(
          DateTime.fromMillisecondsSinceEpoch(checkedAtMs),
        ) <
        window;
  }

  Future<void> _markSeen(SharedPreferences prefs, DateTime now) async {
    final seen = prefs.getInt(_keySeenAt);
    final stamp = now.millisecondsSinceEpoch;
    if (seen == null || stamp > seen) {
      await prefs.setInt(_keySeenAt, stamp);
    }
  }

  Future<void> _storeExpiry(
    SharedPreferences prefs,
    String? expiresAt,
  ) async {
    if (expiresAt == null || expiresAt.isEmpty) {
      await prefs.remove(_keyExpiresAt);
      return;
    }
    await prefs.setString(_keyExpiresAt, expiresAt);
  }

  /// Licence state kept from the last successful online check. Used by the
  /// playlist screen to display the remaining days without a network call.
  Future<LicenseSnapshot> cached() async {
    final prefs = await SharedPreferences.getInstance();
    final checkedAt = prefs.getInt(_keyCheckedAt);
    final expiresAt = prefs.getString(_keyExpiresAt);
    return LicenseSnapshot(
      active: prefs.getBool(_keyActive) == true,
      expiresAt: expiresAt == null ? null : DateTime.tryParse(expiresAt),
      checkedAt: checkedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(checkedAt),
    );
  }

  Future<void> invalidate() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyActive);
    await prefs.remove(_keyCheckedAt);
    await prefs.remove(_keyExpiresAt);
  }
}
