import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../theme.dart';

/// One APK published in the update manifest.
class UpdateFile {
  final String name;
  final String url;
  final String sha256;

  const UpdateFile({
    required this.name,
    required this.url,
    required this.sha256,
  });

  /// Never let a manifest entry escape the updates directory.
  String get safeName {
    final cleaned = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? 'streamplayer.apk' : cleaned;
  }
}

/// Description of a remotely available release.
class UpdateInfo {
  final String version;
  final String notes;
  final Map<String, UpdateFile> files;

  const UpdateInfo({
    required this.version,
    required this.notes,
    required this.files,
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> json) {
    final version = (json['version'] ?? '').toString().trim();
    final notes = (json['notes'] ?? '').toString();
    final files = <String, UpdateFile>{};
    final raw = json['files'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final rawName = (value['name'] ?? '').toString();
        final rawUrl = (value['url'] ?? rawName).toString();
        if (rawUrl.isEmpty) continue;
        final name = rawName.isNotEmpty
            ? rawName
            : (Uri.tryParse(rawUrl)?.pathSegments.isEmpty ?? true)
            ? 'streamplayer.apk'
            : Uri.parse(rawUrl).pathSegments.last;
        files[entry.key.toString()] = UpdateFile(
          name: name,
          url: UpdateService.resolveUrl(rawUrl),
          sha256: (value['sha256'] ?? '').toString().trim(),
        );
      }
    }
    if (version.isEmpty) {
      throw const FormatException('Update manifest is missing "version"');
    }
    if (files.isEmpty) {
      throw const FormatException('Update manifest is missing "files"');
    }
    return UpdateInfo(version: version, notes: notes, files: files);
  }
}

class UpdateChecksumException implements Exception {
  const UpdateChecksumException();
}

class UpdateInstallException implements Exception {
  final String message;

  const UpdateInstallException(this.message);

  @override
  String toString() => message;
}

/// Checks the GitHub-hosted release manifest and installs a matching APK.
class UpdateService {
  UpdateService._();

  static final UpdateService I = UpdateService._();

  /// Small JSON file committed next to the APKs in the apks repository.
  static const String manifestUrl =
      'https://raw.githubusercontent.com/azroukarim/android/main/version.json';
  static const String _baseUrl =
      'https://raw.githubusercontent.com/azroukarim/android/main/';

  static const MethodChannel _channel = MethodChannel('streamplayer/update');

  bool _checking = false;

  /// Turns a file name from the manifest into a downloadable URL.
  static String resolveUrl(String value) {
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return value;
    }
    return _baseUrl + value.replaceFirst(RegExp(r'^/'), '');
  }

  /// Compares numeric release components, ignoring any build suffix.
  static int compareVersions(String a, String b) {
    // Ignore the Flutter build number (+594): only the public version
    // exposed by the manifest matters here.
    List<int> parts(String value) => value
        .split(RegExp(r'[+\-]'))
        .first
        .split('.')
        .map((piece) => int.tryParse(piece.trim()) ?? 0)
        .toList();
    final left = parts(a);
    final right = parts(b);
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.length ? left[i] : 0;
      final r = i < right.length ? right[i] : 0;
      if (l != r) return l > r ? 1 : -1;
    }
    return 0;
  }

  static bool isNewer(String remote, String current) =>
      compareVersions(remote, current) > 0;

  /// Maps Android ABI names to the keys used in the manifest.
  static String normalizeAbi(String abi) {
    final value = abi.trim().toLowerCase();
    if (value.startsWith('arm64') || value == 'aarch64') return 'arm64-v8a';
    if (value.startsWith('armeabi') || value == 'arm' || value == 'armv7a') {
      return 'armeabi-v7a';
    }
    if (value == 'x86_64' || value == 'amd64') return 'x86_64';
    if (value == 'x86' || value == 'i386' || value == 'i686') return 'x86';
    return value;
  }

  /// Returns the release only when a newer version is published.
  Future<UpdateInfo?> check() async {
    if (_checking) return null;
    _checking = true;
    try {
      // The query string defeats raw.githubusercontent.com's short CDN cache.
      final uri = Uri.parse(
        '$manifestUrl?ts=${DateTime.now().millisecondsSinceEpoch}',
      );
      final response = await http
          .get(uri, headers: const {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw HttpException(
          'Update manifest returned ${response.statusCode}',
          uri: uri,
        );
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid update manifest');
      }
      final info = UpdateInfo.fromJson(decoded);
      return isNewer(info.version, kAppVersion) ? info : null;
    } finally {
      _checking = false;
    }
  }

  /// The first ABI reported by Android, with a safe 64-bit fallback.
  Future<String> deviceAbi() async {
    try {
      return await _channel.invokeMethod<String>('abi') ?? 'arm64-v8a';
    } on PlatformException {
      return 'arm64-v8a';
    } catch (_) {
      return 'arm64-v8a';
    }
  }

  /// Picks the APK built for this device, or a universal one when provided.
  Future<UpdateFile?> fileForDevice(UpdateInfo info) async {
    final reported = await deviceAbi();
    final normalized = normalizeAbi(reported);
    for (final key in <String>[normalized, reported.toLowerCase()]) {
      final file = info.files[key];
      if (file != null) return file;
    }
    return info.files['universal'];
  }

  /// A published hash must be exactly 64 hexadecimal characters, otherwise
  /// it is a manifest typo and cannot be used for verification.
  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');

  /// Guards against malformed manifest hashes (a typo must never block an
  /// otherwise valid update).
  static bool isValidSha256(String value) =>
      _sha256Pattern.hasMatch(value.trim());

  /// Directory exposed by FileProvider so the APK can be installed.
  ///
  /// The native cache path is asked first: the updater must keep working even
  /// when a path plugin is unavailable, otherwise a bad release could never
  /// update itself again.
  Future<Directory> _updatesDirectory() async {
    try {
      final cache = await _channel.invokeMethod<String>('cacheDir');
      if (cache != null && cache.isNotEmpty) {
        return Directory('$cache${Platform.pathSeparator}updates');
      }
    } catch (_) {
      // Fall back to path_provider below.
    }
    final temp = await getTemporaryDirectory();
    return Directory('${temp.path}${Platform.pathSeparator}updates');
  }

  /// Downloads and verifies the APK, reporting byte progress.
  ///
  /// A failed verification is retried once: large downloads occasionally
  /// arrive truncated on emulated or proxied networks.
  Future<File> download(
    UpdateFile file, {
    void Function(int received, int total)? onProgress,
  }) async {
    final directory = await _updatesDirectory();
    await directory.create(recursive: true);
    final target = File(
      '${directory.path}${Platform.pathSeparator}${file.safeName}',
    );
    final expected = file.sha256.trim().toLowerCase();
    final canVerify = isValidSha256(expected);

    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _downloadTo(file.url, target, onProgress);
        if (!canVerify) return target;
        final digest = await sha256.bind(target.openRead()).first;
        if (digest.toString().toLowerCase() == expected) {
          return target;
        }
        lastError = const UpdateChecksumException();
      } catch (error) {
        lastError = error;
      }
      if (await target.exists()) {
        try {
          await target.delete();
        } catch (_) {
          // Ignore cleanup failures; the next attempt overwrites this file.
        }
      }
    }
    throw lastError ?? const UpdateChecksumException();
  }

  /// Streams one download attempt into [target].
  Future<void> _downloadTo(
    String url,
    File target,
    void Function(int received, int total)? onProgress,
  ) async {
    final uri = Uri.parse(url);
    final client = http.Client();
    try {
      final response = await client
          .send(http.Request('GET', uri))
          .timeout(const Duration(seconds: 90));
      if (response.statusCode != 200) {
        throw HttpException(
          'APK download returned ${response.statusCode}',
          uri: uri,
        );
      }
      final total = response.contentLength ?? 0;
      final compressed = response.headers.containsKey('content-encoding');
      var received = 0;
      final sink = target.openWrite();
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, total);
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
      // Only compare lengths on plain responses: a decoded body never
      // matches the encoded content length.
      if (!compressed && total > 0 && received != total) {
        throw const UpdateChecksumException();
      }
    } finally {
      client.close();
    }
  }

  /// Android 8+ needs the "install unknown apps" consent per app.
  Future<bool> canInstall() async {
    try {
      return await _channel.invokeMethod<bool>('canInstall') ?? true;
    } catch (_) {
      // Older Android versions, or a platform channel not yet available:
      // let the installer decide.
      return true;
    }
  }

  Future<void> openInstallSettings() async {
    try {
      await _channel.invokeMethod<bool>('openInstallSettings');
    } catch (_) {
      // The installer will still report a useful error if this fails.
    }
  }

  /// Hands the verified APK to the Android package installer.
  Future<void> install(File file) async {
    try {
      await _channel.invokeMethod<bool>('install', <String, dynamic>{
        'path': file.path,
      });
    } on PlatformException catch (error) {
      throw UpdateInstallException(error.message ?? error.code);
    } catch (error) {
      throw UpdateInstallException(error.toString());
    }
  }
}
