import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/models.dart';
import 'package:myiptv_pro/data/player_engine.dart';
import 'package:myiptv_pro/data/subtitles.dart';
import 'package:myiptv_pro/data/xtream_api.dart';

void main() {
  test('parses provider movie ids without confusing ratings for ids', () {
    expect(parseImdbId('tt816692'), 816692);
    expect(parseImdbId(816692), 816692);
    expect(parseImdbId('https://www.imdb.com/title/tt157336/'), 157336);
    expect(parseImdbId('8.6'), isNull);
    expect(parseImdbId(8.6), isNull);
    expect(parseTmdbId('157336'), 157336);
  });

  test('extracts the movie title from a channel-prefixed VOD name', () {
    final candidates = SubtitleService.titleCandidates(
      const MediaItem(
        id: '1',
        name: 'HBO - Zombieland: Double Tap - 4K',
        url: '',
      ),
      MediaKind.movie,
      'MAX 4K MULTI',
    );
    expect(candidates, contains('Zombieland: Double Tap'));
    expect(candidates.first, 'Zombieland: Double Tap');
  });

  test('tries the clean title before the channel-prefixed one', () {
    final candidates = SubtitleService.titleCandidates(
      const MediaItem(
        id: '3',
        name: 'FR -4K Street Fighter (2026)',
        url: '',
      ),
      MediaKind.movie,
      '',
    );
    expect(candidates.first, 'Street Fighter');
    expect(candidates.last, 'FR -4K Street Fighter (2026)');
  });

  test('strips a language tag without a dash', () {
    final candidates = SubtitleService.titleCandidates(
      const MediaItem(
        id: '5',
        name: '[FR] Scream 7 (2026)',
        url: '',
      ),
      MediaKind.movie,
      '|VOD-FR| FILMS 4K UHD',
    );
    expect(candidates.first, 'Scream 7');
    expect(candidates.last, '[FR] Scream 7 (2026)');
  });

  test('does not strip a real title that starts with FR', () {
    final candidates = SubtitleService.titleCandidates(
      const MediaItem(id: '6', name: 'Free Guy (2021)', url: ''),
      MediaKind.movie,
      '',
    );
    expect(candidates.first, 'Free Guy');
  });

  test('keeps the raw panel name as a final fallback', () {
    final candidates = SubtitleService.titleCandidates(
      const MediaItem(
        id: '4',
        name: 'FR -4K Malfaisante (2026)',
        url: '',
      ),
      MediaKind.movie,
      '',
    );
    expect(candidates.last, 'FR -4K Malfaisante (2026)');
  });

  test('prefers a subtitle whose last cue matches the movie duration', () {
    final close = Uint8List.fromList(
      utf8.encode(
        '1\n00:00:20,000 --> 00:00:22,000\nمرحبا\n\n'
        '2\n01:34:50,000 --> 01:34:54,000\nشكرا\n',
      ),
    );
    final long = Uint8List.fromList(
      utf8.encode(
        '1\n00:00:20,000 --> 00:00:22,000\nمرحبا\n\n'
        '2\n01:39:00,000 --> 01:39:02,000\nشكرا\n',
      ),
    );
    expect(
      SubtitleService.subtitleTimingScore(close, 5695),
      greaterThan(SubtitleService.subtitleTimingScore(long, 5695)),
    );
  });

  test('finds titles translated between languages and colon subtitles', () {
    expect(
      SubtitleService.subtitleFuzzyScore(
        'Apocalypse Z Nouveau Monde',
        'Apocalipsis Z Nuevo mundo',
      ),
      greaterThanOrEqualTo(55),
    );
    expect(
      SubtitleService.subtitleFuzzyScore(
        'Apocalypse Z Nouveau Monde',
        'The Last Apocalypse 2026',
      ),
      0,
    );
    expect(
      SubtitleService.titleCandidates(
        const MediaItem(
          id: '2',
          name: 'FR -4K Apocalypse Z : Nouveau Monde (2026)',
          url: '',
        ),
        MediaKind.movie,
        '',
      ),
      contains('Apocalypse Z'),
    );
  });

  test('reports the first and last subtitle cues', () {
    final bytes = Uint8List.fromList(
      utf8.encode(
        '1\n00:00:20,000 --> 00:00:22,000\nمرحبا\n\n'
        '2\n01:34:50,000 --> 01:34:54,000\nشكرا\n',
      ),
    );
    final range = SubtitleService.subtitleCueRange(bytes);
    expect(range, isNotNull);
    expect(range!.first, 20);
    expect(range.last, 5694);
  });

  test('never lets duration override an exact title match', () {
    expect(
      SubtitleService.combinedSubtitleScore(110, -7),
      greaterThan(SubtitleService.combinedSubtitleScore(60, 100)),
    );
  });

  test('shows only the subtitle file name in the track menu', () {
    expect(
      cleanSubtitleTrackTitle(
        'Track 15 - [myiptv_pro/cache/subtitles/AR-Zombieland Double Tap]',
      ),
      'Track 15 - [AR-Zombieland Double Tap]',
    );
    expect(
      cleanSubtitleTrackTitle(
        r'C:\cache\subtitles\AR-Interstellar.srt',
      ),
      '[AR-Interstellar]',
    );
    expect(cleanSubtitleTrackTitle('Track 4 - [Czech]'), 'Track 4 - [Czech]');
  });

  test('scores exact and close releases, rejects unrelated movies', () {
    expect(
      SubtitleService.subtitleTitleScore(
        'Interstellar',
        'Interstellar.2014.1080p.BluRay.mora',
      ),
      greaterThan(80),
    );
    expect(
      SubtitleService.subtitleTitleScore(
        'The Dark Knight',
        'Dark.Knight.2008.1080p.BluRay',
      ),
      greaterThan(70),
    );
    expect(
      SubtitleService.subtitleTitleScore(
        'The Dark Knight',
        'Dark.Shadows.2012.1080p.BluRay',
      ),
      lessThan(0),
    );
    expect(
      SubtitleService.subtitleTitleScore('Interstellar', 'Inception.2010'),
      lessThan(0),
    );
  });

  test('reads TMDb id from Xtream VOD stream top-level tmdb field', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode([
          {
            'num': 1,
            'name': 'FR -4K Apocalypse Z : Nouveau Monde (2026)',
            'stream_type': 'movie',
            'stream_id': 2126354,
            'tmdb': '1507696',
            'category_id': '495',
            'container_extension': 'mkv',
          },
        ]),
      );
      await request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';
    final api = XtreamApi(base, 'user', 'pass');
    final items = await api.items(MediaKind.movie, '495');
    expect(items, hasLength(1));
    expect(items.first.tmdbId, 1507696);
    // OpenSubtitles indexes this movie under IMDb 37522541 with the same
    // TMDb id, so the search can now filter by id and avoid "The Last
    // Apocalypse" (a different 2026 movie sharing one title word).
    expect(items.first.imdbId, isNull);
  });
}
