import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'sms_bridge.dart';

class ReleaseInfo {
  final String version;
  final bool available;
  final String url;
  final String notes;
  /// SHA-256 of the published file (APK or ZIP), never an APK extracted from the ZIP.
  final String sha256;
  /// Size in bytes of the published file, 0 when unknown.
  final int sizeBytes;
  const ReleaseInfo({
    required this.version,
    required this.available,
    required this.url,
    required this.notes,
    this.sha256 = '',
    this.sizeBytes = 0,
  });

  /// Human readable Persian size, e.g. «۲۴٫۳ مگابایت».
  String get sizeLabel => formatBytes(sizeBytes);
}

/// Formats a byte count for Persian UI; empty for unknown sizes.
String formatBytes(int bytes) {
  if (bytes <= 0) return '';
  const digits = '۰۱۲۳۴۵۶۷۸۹';
  String fa(String s) => s.split('').map((c) {
    final d = int.tryParse(c);
    return d == null ? (c == '.' ? '٫' : c) : digits[d];
  }).join();
  if (bytes < 1024 * 1024) return '${fa((bytes / 1024).toStringAsFixed(0))} کیلوبایت';
  return '${fa((bytes / (1024 * 1024)).toStringAsFixed(1))} مگابایت';
}

class UpdateService {
  // Marketplace editions must never offer sideloading an APK from the website.
  // The dedicated store builds are compiled with --dart-define=PAYAMYAR_STORE.
  static const distributionStore = String.fromEnvironment('PAYAMYAR_STORE');
  static const isStoreBuild = distributionStore == 'bazaar' || distributionStore == 'myket';

  // Primary release source for direct installs.
  static final _endpoint = Uri.parse('https://honarmardomi.ir/wp-json/payamyar/v1/release');
  /// Release identity is verified against the APK's real signing certificate,
  /// not a value in private storage. Preview builds cannot opt into official updates.
  static Future<Map<String, dynamic>> _readManifest() async {
    final headers = <String, String>{'Cache-Control': 'no-cache'};
    if (Platform.isAndroid) {
      try {
        final signer = await SmsBridge.signingFingerprint();
        if (validDigest(signer)) headers['X-PayamYar-Signer'] = signer;
      } catch (_) {
        // Older builds without the bridge receive no update, rather than
        // bypassing signer checks via an unauthenticated legacy manifest.
      }
    }
    final response = await http.get(_endpoint, headers: headers)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw const HttpException('Official PayamYar release endpoint unavailable');
    }
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  static Future<ReleaseInfo> check() async {
    if (isStoreBuild) {
      // Marketplace updates are delivered through the corresponding store,
      // not via a site-hosted APK or Android's package installer.
      return const ReleaseInfo(version: '', available: false, url: '',
          notes: 'به‌روزرسانی نسخهٔ فروشگاهی از بازار یا مایکت انجام می‌شود.');
    }
    final current = (await PackageInfo.fromPlatform()).version;
    if (!Platform.isAndroid) return _site(current);

    // Start both reads together. An old but reachable site can lag a release.
    final mirror = _github(current);
    ReleaseInfo site;
    try {
      site = await _site(current);
    } catch (_) {
      final fallback = await mirror;
      if (fallback != null) return fallback;
      rethrow;
    }
    return preferred(site, await mirror);
  }

  static ReleaseInfo preferred(ReleaseInfo site, ReleaseInfo? mirror) {
    if (mirror == null || !mirror.available) return site;
    if (!site.available || compareVersions(mirror.version, site.version) > 0) {
      return mirror;
    }
    return site;
  }

  static const _repo = 'seyedebrahim0211-oss/PayamYar';
  static const _official =
      'A82C3ACB328F3D6DE57D60297F8E2DCBD7384AAAE5172B5FBEEC38B3E31BBE0F';
  static final _stable = RegExp(r'^v([0-9]+\.[0-9]+\.[0-9]+)
    final version = manifest['version'] as String? ?? '';
    final published = manifest['published'] == true;
    final url = Platform.isAndroid
        ? manifest['android_url'] as String? ?? ''
        : Platform.isWindows
            ? manifest['windows_url'] as String? ?? ''
            : '';
    final digest = manifest['sha256'] as String? ?? '';
    final size = (manifest['size_bytes'] as num?)?.toInt() ?? 0;
    final minimumSupported = manifest['minimum_supported_version'] as String? ?? '1.0.0';
    final compatible = _compareVersions(current, minimumSupported) >= 0;
    final isNewer = _compareVersions(version, current) > 0;
    if (url.isNotEmpty && !_siteUrl(url)) {
      throw const FormatException('Invalid update URL');
    }
    if (published && url.isNotEmpty && !validDigest(digest)) {
      throw const FormatException('Missing or invalid official release checksum');
    }
    return ReleaseInfo(
      version: version,
      available: published && compatible && isNewer && url.isNotEmpty,
      url: published && compatible && isNewer ? url : '',
      notes: manifest['notes'] as String? ?? '',
      sha256: published && compatible && isNewer ? digest.toLowerCase() : '',
      sizeBytes: size > 0 && size <= 140 * 1024 * 1024 ? size : 0,
    );
  }

  /// A published release must include a 64-character hexadecimal SHA-256.
  static bool validDigest(String value) {
    if (value.length != 64) return false;
    for (final code in value.codeUnits) {
      final hex = (code >= 48 && code <= 57) ||
          (code >= 65 && code <= 70) || (code >= 97 && code <= 102);
      if (!hex) return false;
    }
    return true;
  }

  static int compareVersions(String a, String b) => _compareVersions(a, b);

  static int _compareVersions(String a, String b) {
    List<int> parse(String value) => value.split('+').first.split('.')
        .map((part) => int.tryParse(part) ?? 0).toList();
    final x = parse(a), y = parse(b);
    for (var i = 0; i < 3; i++) {
      final left = i < x.length ? x[i] : 0;
      final right = i < y.length ? y[i] : 0;
      if (left != right) return left.compareTo(right);
    }
    return 0;
  }

  static bool trusted(String url) {
    if (_siteUrl(url)) return true;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.pathSegments.length != 6) return false;
    final version = _stable.firstMatch(uri.pathSegments[4])?.group(1);
    return version != null && url == _apk(version);
  }

  static bool _siteUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' ||
        (uri.host != 'honarmardomi.ir' && uri.host != 'www.honarmardomi.ir') ||
        uri.userInfo.isNotEmpty || uri.hasFragment || (uri.hasPort && uri.port != 443)) {
      return false;
    }
    return uri.path.toLowerCase().endsWith('.apk') || uri.path.toLowerCase().endsWith('.zip');
  }

  static Future<bool> openDownload(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
});
  static String _apk(String version) =>
      'https://github.com/$_repo/releases/download/v$version/PayamYar-$version.apk';

  static Future<ReleaseInfo?> _github(String current) async {
    try {
      final signer = await SmsBridge.signingFingerprint();
      if (signer.toUpperCase() != _official) return null;
      final response = await http.get(
        Uri.https('api.github.com', '/repos/$_repo/releases/latest'),
        headers: const {'Accept': 'application/vnd.github+json',
          'User-Agent': 'PayamYar-Android'},
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      return githubRelease(jsonDecode(utf8.decode(response.bodyBytes))
          as Map<String, dynamic>, current);
    } catch (_) {
      // GitHub may be offline or rate limited. Keep the site result.
      return null;
    }
  }

  static ReleaseInfo? githubRelease(Map<String, dynamic> data, String current) {
    if (data['draft'] != false || data['prerelease'] != false) return null;
    final version = _stable.firstMatch(data['tag_name'].toString())?.group(1);
    final assets = data['assets'];
    if (version == null || assets is! List) return null;
    final url = _apk(version);
    for (final asset in assets) {
      if (asset is! Map || asset['name'] != 'PayamYar-$version.apk' ||
          asset['browser_download_url'] != url || asset['state'] != 'uploaded') {
        continue;
      }
      final digest = asset['digest'];
      final size = asset['size'];
      if (digest is! String || !digest.startsWith('sha256:') ||
          !validDigest(digest.substring(7)) ||
          size is! int || size <= 0 || size > 140 * 1024 * 1024) return null;
      final newer = compareVersions(version, current) > 0;
      final notes = (data['body'] ?? '').toString().split('\n\n').first;
      return ReleaseInfo(version: version, available: newer,
          url: newer ? url : '', notes: notes,
          sha256: newer ? digest.substring(7).toLowerCase() : '', sizeBytes: size);
    }
    return null;
  }

  static Future<ReleaseInfo> _site(String current) async {
    final manifest = await _readManifest();
    final version = manifest['version'] as String? ?? '';
    final published = manifest['published'] == true;
    final url = Platform.isAndroid
        ? manifest['android_url'] as String? ?? ''
        : Platform.isWindows
            ? manifest['windows_url'] as String? ?? ''
            : '';
    final digest = manifest['sha256'] as String? ?? '';
    final size = (manifest['size_bytes'] as num?)?.toInt() ?? 0;
    final minimumSupported = manifest['minimum_supported_version'] as String? ?? '1.0.0';
    final compatible = _compareVersions(current, minimumSupported) >= 0;
    final isNewer = _compareVersions(version, current) > 0;
    if (url.isNotEmpty && !trusted(url)) {
      throw const FormatException('Invalid update URL');
    }
    if (published && url.isNotEmpty && !validDigest(digest)) {
      throw const FormatException('Missing or invalid official release checksum');
    }
    return ReleaseInfo(
      version: version,
      available: published && compatible && isNewer && url.isNotEmpty,
      url: published && compatible && isNewer ? url : '',
      notes: manifest['notes'] as String? ?? '',
      sha256: published && compatible && isNewer ? digest.toLowerCase() : '',
      sizeBytes: size > 0 && size <= 140 * 1024 * 1024 ? size : 0,
    );
  }

  /// A published release must include a 64-character hexadecimal SHA-256.
  static bool validDigest(String value) {
    if (value.length != 64) return false;
    for (final code in value.codeUnits) {
      final hex = (code >= 48 && code <= 57) ||
          (code >= 65 && code <= 70) || (code >= 97 && code <= 102);
      if (!hex) return false;
    }
    return true;
  }

  static int compareVersions(String a, String b) => _compareVersions(a, b);

  static int _compareVersions(String a, String b) {
    List<int> parse(String value) => value.split('+').first.split('.')
        .map((part) => int.tryParse(part) ?? 0).toList();
    final x = parse(a), y = parse(b);
    for (var i = 0; i < 3; i++) {
      final left = i < x.length ? x[i] : 0;
      final right = i < y.length ? y[i] : 0;
      if (left != right) return left.compareTo(right);
    }
    return 0;
  }

  /// Official HTTPS APK/ZIP hosted on honarmardomi.ir only.
  static bool trusted(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' ||
        (uri.host != 'honarmardomi.ir' && uri.host != 'www.honarmardomi.ir') ||
        uri.userInfo.isNotEmpty || uri.hasFragment || (uri.hasPort && uri.port != 443)) {
      return false;
    }
    return uri.path.toLowerCase().endsWith('.apk') || uri.path.toLowerCase().endsWith('.zip');
  }

  static Future<bool> openDownload(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
