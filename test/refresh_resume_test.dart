import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/catalog_service.dart';
import 'package:myiptv_pro/data/refresh_service.dart';
import 'package:myiptv_pro/data/resume_service.dart';

void main() {
  group('refresh schedule', () {
    test('timing options expose their period', () {
      expect(RefreshInterval.startup.period, Duration.zero);
      expect(RefreshInterval.h24.period, const Duration(hours: 24));
      expect(RefreshInterval.h48.period, const Duration(hours: 48));
      expect(RefreshInterval.weekly.period, const Duration(days: 7));
      expect(RefreshInterval.never.period, isNull);
    });

    test('each option has a stable saved key', () {
      expect(
        RefreshInterval.values.map((option) => option.key).toSet().length,
        RefreshInterval.values.length,
      );
    });
  });

  group('resume entries', () {
    test('only a meaningful position is useful', () {
      expect(
        ResumeEntry(
          position: const Duration(seconds: 3),
          duration: const Duration(minutes: 10),
          updatedAt: 0,
        ).isUseful,
        isFalse,
      );
      expect(
        ResumeEntry(
          position: const Duration(minutes: 2),
          duration: const Duration(minutes: 10),
          updatedAt: 0,
        ).isUseful,
        isTrue,
      );
      // Even a position close to the end is offered: the new dialog lets the
      // user choose to restart instead of resuming at the credits.
      expect(
        ResumeEntry(
          position: const Duration(minutes: 9, seconds: 50),
          duration: const Duration(minutes: 10),
          updatedAt: 0,
        ).isUseful,
        isTrue,
      );
    });
  });

  test('smart bouquet ids are reserved', () {
    expect(isVirtualCategory(kNewCategoryId), isTrue);
    expect(isVirtualCategory(kRecentCategoryId), isTrue);
    expect(isVirtualCategory('17'), isFalse);
  });
}
