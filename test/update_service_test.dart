import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/update_service.dart';

void main() {
  group('Direct Android updates', () {
    const url = 'https://github.com/seyedebrahim0211-oss/PayamYar/releases/download/v5.1.2/PayamYar-5.1.2.apk';
    final asset = <String, dynamic>{
      'name': 'PayamYar-5.1.2.apk', 'browser_download_url': url,
      'digest': 'sha256:${'a' * 64}', 'size': 100000000, 'state': 'uploaded',
    };
    final data = <String, dynamic>{
      'tag_name': 'v5.1.2', 'draft': false, 'prerelease': false,
      'assets': [asset],
    };
    test('newer GitHub version beats stale site and never downgrades', () {
      const site = ReleaseInfo(version: '5.1.1', available: true,
          url: 'https://honarmardomi.ir/file.apk', notes: '');
      final newer = UpdateService.githubRelease(data, '5.1.0')!;
      expect(UpdateService.trusted(newer.url), isTrue);
      expect(newer.sha256, 'a' * 64);
      expect(UpdateService.preferred(site, newer), same(newer));
      expect(UpdateService.preferred(site, null), same(site));
      expect(UpdateService.preferred(site, site), same(site));
      expect(UpdateService.githubRelease(data, '5.1.2')!.available, isFalse);
      expect(UpdateService.githubRelease(data, '5.1.3')!.available, isFalse);
    });
    test('rejects unofficial links, preview releases and corrupt metadata', () {
      for (final bad in [url.replaceFirst('0211', '1234'),
        url.replaceFirst('v5.1.2', 'v5.1.1'), '$url?x', '$url.evil']) {
        expect(UpdateService.trusted(bad), isFalse);
      }
      for (final patch in [
        {'prerelease': true}, {'draft': true}, {'tag_name': 'v5.1.2-beta'},
        {'assets': [{...asset, 'digest': 'sha256:abc'}]},
        {'assets': [{...asset, 'size': 0}]},
        {'assets': [{...asset, 'name': 'PayamYar-Myket-5.1.2.apk'}]},
      ]) {
        expect(UpdateService.githubRelease({...data, ...patch}, '5.1.1'), isNull);
      }
    });
  });

  test('rejects incomplete and non-hexadecimal release SHA-256', () {
    expect(UpdateService.validDigest(''), isFalse);
    expect(UpdateService.validDigest('a' * 63), isFalse);
    expect(UpdateService.validDigest('g' * 64), isFalse);
    expect(UpdateService.validDigest('f' * 64), isTrue);
    expect(UpdateService.validDigest('A' * 64), isTrue);
  });

  group('Official website update URL validation', () {
    test('accepts an APK hosted by honarmardomi.ir over HTTPS', () {
      expect(UpdateService.trusted('https://honarmardomi.ir/wp-content/uploads/payamyar-releases/PayamYar-1.4.2.apk'), isTrue);
    });
    test('accepts ZIP file served directly from the official host', () {
      expect(UpdateService.trusted('https://www.honarmardomi.ir/wp-content/uploads/payamyar-releases/PayamYar-1.4.2.zip'), isTrue);
    });
    test('rejects GitHub or external hosting', () {
      expect(UpdateService.trusted('https://github.com/example/PayamYar.apk'), isFalse);
      expect(UpdateService.trusted('https://honarmardomi.ir.evil.example/update.apk'), isFalse);
      expect(UpdateService.trusted('http://honarmardomi.ir/app.apk'), isFalse);
    });
    test('rejects links disguised as files and nonstandard ports', () {
      expect(UpdateService.trusted('https://honarmardomi.ir/update.html'), isFalse);
      expect(UpdateService.trusted('https://honarmardomi.ir:8080/app.apk'), isFalse);
      expect(UpdateService.trusted('https://user:pass@honarmardomi.ir/app.apk'), isFalse);
    });
  });

  group('Release metadata helpers', () {
    test('formats sizes in Persian', () {
      expect(formatBytes(0), '');
      expect(formatBytes(512 * 1024), '۵۱۲ کیلوبایت');
      expect(formatBytes(25 * 1024 * 1024 + 300 * 1024), '۲۵٫۳ مگابایت');
    });
    test('compares semantic versions numerically', () {
      expect(UpdateService.compareVersions('1.6.10', '1.6.9'), greaterThan(0));
      expect(UpdateService.compareVersions('1.6.1+20', '1.6.1'), 0);
      expect(UpdateService.compareVersions('1.5.0', '1.6.0'), lessThan(0));
    });
    test('size label is empty when the site does not report a size', () {
      const info = ReleaseInfo(version: '1.6.1', available: true, url: '', notes: '');
      expect(info.sizeLabel, '');
    });
  });
}
