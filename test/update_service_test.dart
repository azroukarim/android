import 'package:flutter_test/flutter_test.dart';
import 'package:myiptv_pro/data/update_service.dart';

void main() {
  test('compares release versions numerically', () {
    expect(UpdateService.compareVersions('5.3.64', '5.3.63'), 1);
    expect(UpdateService.compareVersions('5.3.63', '5.4.0'), -1);
    expect(UpdateService.compareVersions('5.3.64+594', '5.3.64'), 0);
    expect(UpdateService.isNewer('5.3.64', '5.3.63'), isTrue);
    expect(UpdateService.isNewer('5.3.63', '5.3.63'), isFalse);
  });

  test('normalizes the ABIs reported by Android', () {
    expect(UpdateService.normalizeAbi('arm64-v8a'), 'arm64-v8a');
    expect(UpdateService.normalizeAbi('aarch64'), 'arm64-v8a');
    expect(UpdateService.normalizeAbi('armeabi-v7a'), 'armeabi-v7a');
    expect(UpdateService.normalizeAbi('x86_64'), 'x86_64');
  });

  test('parses the GitHub update manifest', () {
    final info = UpdateInfo.fromJson({
      'version': '5.3.64',
      'notes': 'Update',
      'files': {
        'arm64-v8a': {
          'name': 'Streamplayer_v5.3.64_arm64.apk',
          'sha256': 'abc',
        },
      },
    });
    expect(info.version, '5.3.64');
    expect(info.files['arm64-v8a']!.sha256, 'abc');
    expect(
      info.files['arm64-v8a']!.url,
      'https://raw.githubusercontent.com/azroukarim/android/main/'
      'Streamplayer_v5.3.64_arm64.apk',
    );
  });

  test('keeps downloaded file names inside the updates directory', () {
    const file = UpdateFile(
      name: '../../evil.apk',
      url: 'https://example.com/evil.apk',
      sha256: '',
    );
    expect(file.safeName, '.._.._evil.apk');
    expect(file.safeName.contains('/'), isFalse);
    expect(file.safeName.contains(r'\'), isFalse);
  });

  test('rejects malformed manifest hashes', () {
    const valid = '4521344feb46025eee2076c9fbbcdee467a20fd9264e3db1ea37ec3ea2a0a8d0';
    expect(UpdateService.isValidSha256(valid), isTrue);
    expect(UpdateService.isValidSha256(valid.toUpperCase()), isTrue);
    expect(UpdateService.isValidSha256(' $valid '), isTrue);
    // A stray extra character used to block every update.
    expect(UpdateService.isValidSha256('${valid}0'), isFalse);
    expect(UpdateService.isValidSha256(valid.substring(0, 63)), isFalse);
    expect(UpdateService.isValidSha256('abc'), isFalse);
    expect(UpdateService.isValidSha256(''), isFalse);
  });
}
