import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/repository.dart';

void main() {
  test('bouquet selection survives a JSON round trip', () {
    const playlist = PlaylistConfig(
      id: 'p1',
      type: 'xtream',
      name: 'Test',
      visibleCategories: {
        'live': ['1', '2'],
        'movie': <String>[],
        'series': ['9'],
      },
    );

    final decoded = PlaylistConfig.fromJson(playlist.toJson());

    expect(decoded.visibleCategories['live'], ['1', '2']);
    expect(decoded.visibleCategories['movie'], isEmpty);
    expect(decoded.visibleCategories['series'], ['9']);
  });

  test('playlists saved before the feature keep every bouquet visible', () {
    final decoded = PlaylistConfig.fromJson({
      'id': 'p1',
      'type': 'stalker',
      'url': 'http://portal/c/',
      'mac': '00:1A:79:00:00:01',
    });

    expect(decoded.visibleCategories, isEmpty);
  });

  test('copyWith without a selection keeps the saved selection', () {
    const playlist = PlaylistConfig(
      id: 'p1',
      type: 'xtream',
      visibleCategories: {
        'live': ['7'],
      },
    );

    final updated = playlist.copyWith(name: 'Renamed');

    expect(updated.name, 'Renamed');
    expect(updated.visibleCategories, playlist.visibleCategories);
  });
}
