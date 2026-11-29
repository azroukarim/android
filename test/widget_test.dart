import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/models.dart';

void main() {
  test('media kind labels and parsing', () {
    expect(MediaKind.live.label, 'En direct');
    expect(MediaKind.movie.label, 'Films');
    expect(MediaKind.series.label, 'Séries');
    expect(MediaKindX.fromKey('movie'), MediaKind.movie);
    expect(MediaKindX.fromKey('unknown'), MediaKind.live);
  });

  test('parses provider durations (seconds and HH:MM:SS)', () {
    expect(parseMediaDuration(8804), const Duration(seconds: 8804));
    expect(parseMediaDuration('8804'), const Duration(seconds: 8804));
    expect(
      parseMediaDuration('02:26:44'),
      const Duration(hours: 2, minutes: 26, seconds: 44),
    );
    expect(parseMediaDuration('41:18'), const Duration(minutes: 41, seconds: 18));
    expect(parseMediaDuration(0), isNull);
    expect(parseMediaDuration(''), isNull);
    expect(parseMediaDuration(null), isNull);
  });
}
