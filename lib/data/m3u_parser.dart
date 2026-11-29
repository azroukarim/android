import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

class M3uParseResult {
  final String itemsPath;
  final String categoriesPath;
  final int live;
  final int movie;
  final int series;

  const M3uParseResult({
    required this.itemsPath,
    required this.categoriesPath,
    required this.live,
    required this.movie,
    required this.series,
  });

  int get total => live + movie + series;
}

/// Parses an M3U file in a background isolate.
///
/// The playlist is never fully loaded in memory: it is streamed line by line
/// and written to two compact TSV files that are later inserted into SQLite
/// in small batches.
Future<M3uParseResult> parseM3uFile(String inputPath, String outputDir) {
  return Isolate.run(() => _parse(inputPath, outputDir));
}

Future<M3uParseResult> _parse(String inputPath, String outputDir) async {
  final itemsPath = '$outputDir/items.tsv';
  final categoriesPath = '$outputDir/categories.tsv';

  final items = File(itemsPath).openWrite();
  final categories = <String>{};
  var live = 0;
  var movie = 0;
  var series = 0;
  var counter = 0;

  String? name;
  String? logo;
  String? group;

  String clean(String value) => value.replaceAll(RegExp(r'[\t\r\n]+'), ' ').trim();

  await for (final rawLine
      in File(inputPath).openRead().transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter())) {
    var line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('\uFEFF')) line = line.substring(1).trim();

    if (line.startsWith('#EXTINF')) {
      group = _attr(line, 'group-title') ?? group;
      logo = _attr(line, 'tvg-logo') ?? '';
      name = _attr(line, 'tvg-name');
      final comma = line.lastIndexOf(',');
      if (comma >= 0) {
        final display = line.substring(comma + 1).trim();
        if (display.isNotEmpty) name = display;
      }
      continue;
    }

    if (line.startsWith('#EXTGRP:')) {
      group = line.substring(8).trim();
      continue;
    }

    if (line.startsWith('#')) continue;

    if (name == null || name.isEmpty) continue;

    final kind = _kindForUrl(line);
    final category = (group == null || group.isEmpty) ? 'Uncategorized' : group;
    counter++;
    categories.add('$kind\t${clean(category)}');
    items.writeln('$kind\t${clean(category)}\t$counter\t${clean(name)}\t${clean(logo ?? '')}\t${clean(line)}');
    if (kind == 'live') {
      live++;
    } else if (kind == 'movie') {
      movie++;
    } else {
      series++;
    }
    name = null;
    logo = null;
  }

  await items.flush();
  await items.close();

  final catFile = File(categoriesPath).openWrite();
  for (final c in categories) {
    catFile.writeln(c);
  }
  await catFile.flush();
  await catFile.close();

  return M3uParseResult(
    itemsPath: itemsPath,
    categoriesPath: categoriesPath,
    live: live,
    movie: movie,
    series: series,
  );
}

String? _attr(String line, String key) {
  final match = RegExp('$key="([^"]*)"').firstMatch(line);
  return match?.group(1);
}

String _kindForUrl(String url) {
  final lower = url.toLowerCase();
  if (lower.contains('/movie/') || lower.contains('/vod/')) return 'movie';
  if (lower.contains('/series/')) return 'series';
  return 'live';
}
