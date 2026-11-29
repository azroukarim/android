import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/license_service.dart';

void main() {
  test('server-reported expiry is enforced with the server clock', () {
    const serverTime = '2026-11-25T12:00:00+00:00';
    expect(
      LicenseService.licenceIsActive(
        serverActive: true,
        expiresAt: '2026-11-25T14:00:00+00:00',
        serverTime: serverTime,
      ),
      isTrue,
    );
    expect(
      LicenseService.licenceIsActive(
        serverActive: true,
        expiresAt: '2026-11-25T11:00:00+00:00',
        serverTime: serverTime,
      ),
      isFalse,
      reason: 'an expired 2-hour licence must stop even if the function says active',
    );
    expect(
      LicenseService.licenceIsActive(
        serverActive: true,
        expiresAt: null,
        serverTime: serverTime,
      ),
      isTrue,
      reason: 'no expiry means unlimited',
    );
    expect(
      LicenseService.licenceIsActive(
        serverActive: false,
        expiresAt: null,
        serverTime: serverTime,
      ),
      isFalse,
    );
  });

  test('offline grace stops at the licence expiry', () {
    final now = DateTime(2026, 11, 25, 12);
    int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
    String at(Duration d) => now.add(d).toIso8601String();

    // 2-hour licence, checked an hour ago: still inside both windows.
    expect(
      LicenseService.graceStillValid(
        checkedAtMs: ago(const Duration(hours: 1)),
        expiresAt: at(const Duration(hours: 1)),
        now: now,
      ),
      isTrue,
    );
    // Same licence, expiry already passed: the grace must not extend it.
    expect(
      LicenseService.graceStillValid(
        checkedAtMs: ago(const Duration(hours: 1)),
        expiresAt: at(const Duration(minutes: -1)),
        now: now,
      ),
      isFalse,
    );
    // Unlimited licence: only the grace window matters.
    expect(
      LicenseService.graceStillValid(
        checkedAtMs: ago(const Duration(days: 2)),
        expiresAt: null,
        now: now,
      ),
      isTrue,
    );
    expect(
      LicenseService.graceStillValid(
        checkedAtMs: ago(const Duration(days: 4)),
        expiresAt: null,
        now: now,
      ),
      isFalse,
    );
    // Without a recorded check there is nothing to trust.
    expect(
      LicenseService.graceStillValid(
        checkedAtMs: null,
        expiresAt: null,
        now: now,
      ),
      isFalse,
    );
  });

  test('derived MAC is stable, MAC-shaped and unique per ANDROID_ID', () {
    final a = LicenseService.derivedMacFor('abc123');
    final b = LicenseService.derivedMacFor('abc123');
    final c = LicenseService.derivedMacFor('different');
    expect(a, isNotNull);
    expect(a, b, reason: 'same ANDROID_ID must give the same MAC');
    expect(a, isNot(c), reason: 'different devices must differ');
    expect(
      RegExp(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$').hasMatch(a!),
      isTrue,
      reason: 'must look like a MAC address',
    );
    // Locally administered + unicast (first octet bit 1 set, bit 0 clear).
    expect(int.parse(a.substring(0, 2), radix: 16) & 0x03, 0x02);
    expect(LicenseService.derivedMacFor(''), isNull);
    expect(LicenseService.derivedMacFor(null), isNull);
  });

  test('derived MAC keeps the exact values already given to the servers', () {
    // Locked vectors: changing the salt or the hashing would move every
    // already-licensed device to a new identity, so this test must never be
    // updated casually.
    expect(
      LicenseService.derivedMacFor('24f9a6ab80b11460'),
      '7A:94:15:36:29:91',
    );
    expect(
      LicenseService.derivedMacFor('54203c34b77c36f2'),
      '12:63:89:50:3C:F9',
    );
  });

  test('device key is six digits, stable and unique per ANDROID_ID', () {
    final a = LicenseService.deviceKeyFor('e1d6c1ceaeba055c');
    expect(a, '925492');
    expect(LicenseService.deviceKeyFor('e1d6c1ceaeba055c'), a);
    expect(LicenseService.deviceKeyFor('different'), isNot(a));
    expect(RegExp(r'^\d{6}$').hasMatch(a!), isTrue);
    expect(LicenseService.deviceKeyFor(''), isNull);
    expect(LicenseService.deviceKeyFor(null), isNull);
  });

  test('device key keeps the exact values already shown to customers', () {
    // Locked vectors: the panel stores this key next to the MAC, so changing
    // the salt would detach every existing remote-playlist entry.
    expect(LicenseService.deviceKeyFor('24f9a6ab80b11460'), '372069');
    expect(LicenseService.deviceKeyFor('54203c34b77c36f2'), '288891');
  });

  test('clock rollback beyond tolerance invalidates the offline grace', () {
    final now = DateTime(2026, 11, 25, 12);
    final seen = now.millisecondsSinceEpoch;

    expect(
      LicenseService.clockRolledBack(highestSeenMs: null, now: now),
      isFalse,
      reason: 'a fresh install has nothing to compare with',
    );
    expect(
      LicenseService.clockRolledBack(highestSeenMs: seen, now: now),
      isFalse,
    );
    expect(
      LicenseService.clockRolledBack(
        highestSeenMs: seen,
        now: now.subtract(const Duration(minutes: 10)),
      ),
      isFalse,
      reason: 'small NTP / RTC corrections stay allowed',
    );
    expect(
      LicenseService.clockRolledBack(
        highestSeenMs: seen,
        now: now.subtract(const Duration(hours: 12)),
      ),
      isTrue,
      reason: 'rewinding the date must not extend the licence',
    );
  });

  test('license candidates use the derived MAC first, then stable MACs and '
      'ANDROID_ID', () {
    const identity = DeviceIdentity(
      androidId: 'abc123',
      model: 'Box',
      device: 'box_device',
      macs: <String>['AA:BB:CC:DD:EE:FF', '11:22:33:44:55:66'],
      stableMacs: <String>['AA:BB:CC:DD:EE:FF', '11:22:33:44:55:66'],
    );

    expect(LicenseService.I.candidates(identity), <String>[
      LicenseService.derivedMacFor('abc123')!,
      'AA:BB:CC:DD:EE:FF',
      '11:22:33:44:55:66',
      'abc123',
      'abc123_box_device',
    ]);
  });

  test('license candidates ignore randomised Wi-Fi MACs', () {
    const identity = DeviceIdentity(
      androidId: 'abc123',
      device: 'box_device',
      macs: <String>['02:AA:BB:CC:DD:EE'],
    );

    expect(LicenseService.I.candidates(identity), <String>[
      LicenseService.derivedMacFor('abc123')!,
      'abc123',
      'abc123_box_device',
    ]);
  });

  test('license candidates are empty without identifiers', () {
    expect(
      LicenseService.I.candidates(const DeviceIdentity()),
      isEmpty,
    );
  });

  String fmt(DateTime d) {
    final l = d.toLocal();
    return "Activation : jusqu'au "
        '${l.day.toString().padLeft(2, '0')}/'
        '${l.month.toString().padLeft(2, '0')}/'
        '${l.year}';
  }

  test('license snapshot label shows the expiration date', () {
    final inTenDays = DateTime.now().add(const Duration(days: 10));
    expect(
      const LicenseSnapshot(active: true).label,
      'Activation : illimitée',
    );
    expect(
      LicenseSnapshot(active: true, expiresAt: inTenDays).daysLeft,
      10,
    );
    expect(
      LicenseSnapshot(active: true, expiresAt: inTenDays).label,
      fmt(inTenDays),
    );
    expect(
      LicenseSnapshot(
        active: true,
        expiresAt: DateTime(2063, 12, 31, 23, 59),
      ).label,
      'Activation : illimitée',
    );
    expect(
      LicenseSnapshot(
        active: true,
        expiresAt: DateTime.now().subtract(const Duration(days: 1)),
      ).label,
      'Activation : expirée',
    );
    expect(const LicenseSnapshot(active: false).label, 'Non activé');
  });

  test('short licences are labelled by their expiration date', () {
    String labelIn(Duration duration) => LicenseSnapshot(
          active: true,
          expiresAt: DateTime.now().add(duration),
        ).label;

    final twoHalf = DateTime.now().add(const Duration(hours: 2, minutes: 30));
    final oneHalf = DateTime.now().add(const Duration(hours: 1, minutes: 30));
    final halfHour = DateTime.now().add(const Duration(minutes: 30, seconds: 30));
    final oneDay = DateTime.now().add(const Duration(days: 1, hours: 1));

    expect(labelIn(const Duration(hours: 2, minutes: 30)), fmt(twoHalf));
    expect(labelIn(const Duration(hours: 1, minutes: 30)), fmt(oneHalf));
    expect(labelIn(const Duration(minutes: 30, seconds: 30)), fmt(halfHour));
    expect(labelIn(const Duration(days: 1, hours: 1)), fmt(oneDay));
  });
}
