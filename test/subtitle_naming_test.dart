import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/models.dart';
import 'package:myiptv_pro/data/subtitles.dart';

void main() {
  group('release year from provider metadata', () {
    test('reads Xtream releasedate and Stalker year values', () {
      expect(parseMediaYear('2014-11-07'), 2014);
      expect(parseMediaYear('2014'), 2014);
      expect(parseMediaYear(2014), 2014);
      expect(parseMediaYear('07/11/2019'), 2019);
    });

    test('ignores missing or implausible values', () {
      expect(parseMediaYear(null), isNull);
      expect(parseMediaYear(''), isNull);
      expect(parseMediaYear('0'), isNull);
      expect(parseMediaYear('2200'), isNull);
    });

    test('MediaItem keeps the release year', () {
      const item = MediaItem(
        id: '1',
        name: 'Interstellar',
        url: 'http://example/1.mp4',
        year: 2014,
      );
      expect(item.year, 2014);
    });
  });

  group('subtitle file naming', () {
    test('uses the configured language code and the full movie name', () {
      expect(
        SubtitleService.subtitleFileName(
          title: 'Interstellar',
          language: 'ar',
        ),
        'AR-Interstellar.srt',
      );
      expect(
        SubtitleService.subtitleFileName(
          title: 'Le Fabuleux Destin d’Amélie Poulain',
          language: 'fr',
          extension: '.srt',
        ),
        'FR-Le Fabuleux Destin d’Amélie Poulain.srt',
      );
    });

    test('removes characters that are unsafe in file names', () {
      expect(
        SubtitleService.subtitleFileName(
          title: 'Movie: Part 1 / Final',
          language: 'ar',
        ),
        'AR-Movie Part 1 Final.srt',
      );
    });
  });
}
