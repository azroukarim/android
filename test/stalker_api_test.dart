import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/models.dart';
import 'package:myiptv_pro/data/stalker_api.dart';

void main() {
  late HttpServer server;
  late String base;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}/c/';
    server.listen((request) async {
      final uri = request.uri;
      final q = uri.queryParameters;
      final action = q['action'] ?? '';
      final type = q['type'] ?? '';
      dynamic js;
      if (type == 'stb' && action == 'handshake') {
        request.response.cookies.add(Cookie('token', 'tok-123'));
        js = {'token': 'tok-123'};
      } else if (type == 'stb' && action == 'get_profile') {
        expect(request.cookies.any((c) => c.name == 'token'), isTrue);
        expect(
          request.headers.value('cookie'),
          contains('mac=00:1A:79:12:34:56'),
        );
        js = {
          'id': '42',
          'auth': 1,
          'name': 'Box',
          'end_date': '2027-10-10 23:59:59',
        };
      } else if (type == 'account_info') {
        js = {'end_date': '2027-10-10 23:59:59'};
      } else if (type == 'itv' && action == 'get_genres') {
        js = [
          {'id': '*', 'title': 'All'},
          {'id': '1', 'title': 'News'},
          {'id': '2', 'title': 'Sports'},
        ];
      } else if (type == 'itv' && action == 'get_all_channels') {
        js = {
          'total_items': 3,
          'data': [
            {
              'id': '10',
              'name': 'News One',
              'number': '1',
              'tv_genre_id': '1',
              'cmd': 'ffmpeg http://127.0.0.1:${server.port}/live/10',
              'logo': '/logos/10.png',
            },
            {
              'id': '11',
              'name': 'News Two',
              'number': '2',
              'tv_genre_id': '1',
              'cmd': 'ffmpeg http://127.0.0.1:${server.port}/live/11',
            },
            {
              'id': '20',
              'name': 'Sport One',
              'number': '3',
              'tv_genre_id': '2',
              'cmd': 'ffmpeg http://127.0.0.1:${server.port}/live/20',
            },
          ],
        };
      } else if (type == 'itv' && action == 'get_short_epg') {
        final now = DateTime.now();
        js = {
          'data': [
            {
              'name': 'Evening news',
              'descr': 'Headlines',
              'start_timestamp':
                  '${now.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch ~/ 1000}',
              'stop_timestamp':
                  '${now.add(const Duration(minutes: 20)).millisecondsSinceEpoch ~/ 1000}',
            },
          ],
        };
      } else if (type == 'series' && action == 'get_categories') {
        js = [
          {'id': '7', 'title': 'Shows'},
        ];
      } else if (type == 'series' && action == 'get_ordered_list') {
        if (q['movie_id'] != null) {
          if ((q['season_id'] ?? '0') == '0') {
            js = {
              'total_items': 1,
              'data': [
                {'id': '1', 'name': 'Season 1', 'season_number': '1'},
              ],
            };
          } else {
            js = {
              'total_items': 1,
              'data': [
                {
                  'id': '300',
                  'name': 'Pilot',
                  'season_number': '1',
                  'series_number': '1',
                  'season_id': '1',
                  'cmd': 'ffmpeg http://127.0.0.1:${server.port}/series/300',
                  'screenshot_uri': '/posters/300.jpg',
                },
              ],
            };
          }
        } else {
          js = {
            'total_items': 1,
            'data': [
              {
                'id': '200',
                'name': 'Show A',
                'screenshot_uri': '/posters/200.jpg',
              },
            ],
          };
        }
      } else if (type == 'vod' && action == 'get_categories') {
        js = [
          {'id': '5', 'title': 'Movies'},
        ];
      } else if (type == 'vod' && action == 'get_ordered_list') {
        js = {
          'total_items': 2,
          'data': [
            {
              'id': '100',
              'name': 'Film A',
              'cmd': 'ffmpeg http://127.0.0.1:${server.port}/vod/100',
              'screenshot_uri': '/posters/100.jpg',
              'rating_imdb': '7.4',
            },
            {
              'id': '101',
              'name': 'Film B',
              'cmd': 'ffmpeg http://127.0.0.1:${server.port}/vod/101',
              'screenshot_uri': 'http://img.example/101.jpg',
            },
          ],
        };
      } else if (action == 'create_link') {
        if (type == 'itv') {
          // Some real portals return a live link with an empty `stream`.
          js = {
            'cmd':
                'ffmpeg http://127.0.0.1:${server.port}/play/live.php?'
                'mac=00:1A:79:12:34:56&stream=&extension=ts&play_token=broken',
          };
        } else {
          js = {
            'cmd':
                'ffmpeg http://127.0.0.1:${server.port}/play/${q['cmd']?.hashCode}',
          };
        }
      } else {
        js = {};
      }
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'js': js}));
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test('normalises portal and MAC', () {
    expect(
      StalkerApi.normalizePortal('192.168.0.8:8080'),
      'http://192.168.0.8:8080/c/',
    );
    expect(
      StalkerApi.normalizePortal('http://host:8080/c/'),
      'http://host:8080/c/',
    );
    expect(
      StalkerApi.normalizePortal('https://host/stalker_portal/c'),
      'https://host/stalker_portal/c/',
    );
    expect(StalkerApi.normalizeMac('00-1a-79-12-34-56'), '00:1A:79:12:34:56');
    expect(StalkerApi.isValidMac('001A79123456'), isTrue);
    expect(StalkerApi.isValidMac('00:1A'), isFalse);
  });

  test('connects, lists channels, resolves links and EPG', () async {
    final api = StalkerApi(base, '00:1A:79:12:34:56');
    await api.connect();
    expect(await api.accountExpiry(), '10/10/2027');

    final live = await api.categories(MediaKind.live);
    expect(live.map((e) => e.id), ['*', '1', '2']);
    expect(live.first.count, 3);
    expect(live[1].count, 2);

    final all = await api.items(MediaKind.live, '*');
    expect(all.length, 3);

    final news = await api.items(MediaKind.live, '1');
    expect(news.length, 2);
    expect(news.first.name, 'News One');
    expect(news.first.logo, endsWith('/logos/10.png'));
    expect(StalkerApi.isStalkerUrl(news.first.url), isTrue);
    // The mock portal answers create_link with `stream=` empty: the app must
    // fall back to the working cmd URL from get_all_channels.
    expect(await api.createLink(news.first.url), contains('/live/10'));
    expect(await api.createLink(news.first.url), contains('/live/10'));

    final epg = await api.shortEpg('10');
    expect(epg.length, 1);
    expect(epg.first.title, 'Evening news');
    expect(epg.first.nowPlaying, isTrue);
  });

  test('lists VOD pages with posters and playable links', () async {
    final api = StalkerApi(base, '00:1A:79:12:34:56');
    final cats = await api.categories(MediaKind.movie);
    expect(cats.single.name, 'Movies');
    final movies = await api.items(MediaKind.movie, '5', limit: 90);
    expect(movies.length, 2);
    expect(movies.first.logo, endsWith('/posters/100.jpg'));
    expect(movies.first.rating, 7.4);
    expect(await api.createLink(movies.first.url), contains('/play/'));
  });

  test('lists series and resolves episodes', () async {
    final api = StalkerApi(base, '00:1A:79:12:34:56');
    final cats = await api.categories(MediaKind.series);
    expect(cats.single.name, 'Shows');
    final series = await api.items(MediaKind.series, '7');
    expect(series.length, 1);
    expect(series.first.name, 'Show A');
    final episodes = await api.episodes(series.first);
    expect(episodes.length, 1);
    expect(episodes.first.name, contains('S01E01'));
    expect(await api.createLink(episodes.first.url), contains('/play/'));
  });
}
