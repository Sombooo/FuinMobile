import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'native_bridge.dart';

class FuinUpdateRelease {
  const FuinUpdateRelease({
    required this.version,
    required this.tagName,
    required this.apkUrl,
    required this.apkName,
    required this.apkSize,
    required this.expectedSha256,
    this.publishedAt,
  });

  final String version;
  final String tagName;
  final String apkUrl;
  final String apkName;
  final int apkSize;
  final String expectedSha256;
  final String? publishedAt;
}

class FuinUpdateCheckResult {
  const FuinUpdateCheckResult({
    required this.supported,
    required this.currentVersion,
    required this.hasUpdate,
    this.update,
  });

  final bool supported;
  final String currentVersion;
  final bool hasUpdate;
  final FuinUpdateRelease? update;
}

/// Pure version comparison, GitHub Release URL allowlisting, and native APK self-updater
/// matching RN `updateCore.js` and `updateService.js` invariants.
class FuinUpdateService {
  FuinUpdateService._();

  static const String githubMobileReleasesUrl =
      'https://api.github.com/repos/Sombooo/FuinMobile/releases';
  static const String trustedRepoPathPrefix =
      '/Sombooo/FuinMobile/releases/download/';
  static const String fallbackAppVersion = '1.0.0-beta.15';

  static String normalizeVersion(String? v) {
    return (v ?? '').trim().replaceFirst(RegExp(r'^v', caseSensitive: false), '');
  }

  static bool isNewerVersion(String? latest, String? current) {
    final l = normalizeVersion(latest);
    final c = normalizeVersion(current);
    if (l.isEmpty || c.isEmpty || l == c) return false;

    final lSplit = l.split('-');
    final cSplit = c.split('-');
    final lCore = lSplit[0];
    final cCore = cSplit[0];
    final lPre = lSplit.length > 1 ? lSplit.sublist(1).join('-') : '';
    final cPre = cSplit.length > 1 ? cSplit.sublist(1).join('-') : '';

    final lParts = lCore.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final cParts = cCore.split('.').map((x) => int.tryParse(x) ?? 0).toList();

    for (var i = 0; i < 3; i++) {
      final lp = i < lParts.length ? lParts[i] : 0;
      final cp = i < cParts.length ? cParts[i] : 0;
      if (lp > cp) return true;
      if (lp < cp) return false;
    }

    if (lPre.isEmpty && cPre.isNotEmpty) return true;
    if (lPre.isNotEmpty && cPre.isEmpty) return false;

    if (lPre.isNotEmpty && cPre.isNotEmpty) {
      final lPreParts = lPre.split('.');
      final cPreParts = cPre.split('.');
      final maxLen = math.max(lPreParts.length, cPreParts.length);
      for (var i = 0; i < maxLen; i++) {
        if (i >= lPreParts.length) return false;
        if (i >= cPreParts.length) return true;
        final lp = lPreParts[i];
        final cp = cPreParts[i];
        final ln = int.tryParse(lp);
        final cn = int.tryParse(cp);
        if (ln != null && cn != null) {
          if (ln > cn) return true;
          if (ln < cn) return false;
        } else {
          final cmp = lp.compareTo(cp);
          if (cmp > 0) return true;
          if (cmp < 0) return false;
        }
      }
    }
    return false;
  }

  /// Strictly enforces official HTTPS GitHub Releases asset path without credentials.
  static bool isTrustedApkAssetUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return false;
    final parsed = Uri.tryParse(rawUrl.trim());
    if (parsed == null) return false;
    if (parsed.scheme != 'https') return false;
    if (parsed.userInfo.isNotEmpty) return false;
    if (parsed.host != 'github.com') return false;
    if (!parsed.path.startsWith(trustedRepoPathPrefix)) return false;
    if (!parsed.path.toLowerCase().endsWith('.apk')) return false;
    return true;
  }

  static String? extractExpectedSha256(
    Map<String, dynamic>? apkAsset,
    String? releaseBody,
  ) {
    final rawDigest = apkAsset?['digest']?.toString().trim().toLowerCase() ?? '';
    if (rawDigest.isNotEmpty) {
      final clean = rawDigest.startsWith('sha256:')
          ? rawDigest.substring(7).trim()
          : rawDigest;
      if (RegExp(r'^[0-9a-f]{64}$').hasMatch(clean)) {
        return clean;
      }
    }

    if (releaseBody != null && releaseBody.trim().isNotEmpty) {
      final assetName = apkAsset?['name']?.toString().trim() ?? '';
      for (final line in releaseBody.split(RegExp(r'\r?\n'))) {
        if (assetName.isNotEmpty && line.contains(assetName)) {
          final m = RegExp(r'\b([0-9a-fA-F]{64})\b').firstMatch(line);
          if (m != null && m.group(1) != null) {
            return m.group(1)!.toLowerCase();
          }
        }
      }
      final genericMatch =
          RegExp(r'sha-?256\s*[:=]\s*`?([0-9a-fA-F]{64})`?', caseSensitive: false)
              .firstMatch(releaseBody);
      if (genericMatch != null && genericMatch.group(1) != null) {
        return genericMatch.group(1)!.toLowerCase();
      }
    }

    return null;
  }

  static FuinUpdateRelease? selectLatestApkRelease(
    List<dynamic> releases,
    String currentVersion,
  ) {
    for (final rawRel in releases) {
      if (rawRel is! Map) continue;
      final rel = Map<String, dynamic>.from(rawRel);
      if (rel['draft'] == true) continue;
      final tag = (rel['tag_name']?.toString() ?? '').trim();
      if (tag.isEmpty || !isNewerVersion(tag, currentVersion)) continue;

      final assets = rel['assets'];
      if (assets is! List) continue;

      Map<String, dynamic>? apkAsset;
      for (final rawAsset in assets) {
        if (rawAsset is! Map) continue;
        final a = Map<String, dynamic>.from(rawAsset);
        final name = a['name']?.toString() ?? '';
        final dlUrl = a['browser_download_url']?.toString() ?? '';
        if (name.toLowerCase().endsWith('.apk') && isTrustedApkAssetUrl(dlUrl)) {
          apkAsset = a;
          break;
        }
      }
      if (apkAsset == null) continue;

      final expectedSha256 =
          extractExpectedSha256(apkAsset, rel['body']?.toString());
      if (expectedSha256 == null) continue; // Fail-closed without SHA-256

      final rawSize = apkAsset['size'];
      final apkSize = rawSize is num && rawSize > 0 ? rawSize.toInt() : 0;

      return FuinUpdateRelease(
        version: normalizeVersion(tag),
        tagName: tag,
        apkUrl: Uri.parse(apkAsset['browser_download_url'].toString().trim())
            .toString(),
        apkName: apkAsset['name'].toString(),
        apkSize: apkSize,
        expectedSha256: expectedSha256,
        publishedAt: rel['published_at']?.toString(),
      );
    }
    return null;
  }

  static Future<String> getInstalledVersion() async {
    final info = await FuinNativeBridge.getAppVersionInfo();
    final raw = info?['versionName']?.toString();
    return (raw != null && raw.isNotEmpty)
        ? normalizeVersion(raw)
        : fallbackAppVersion;
  }

  static Future<FuinUpdateCheckResult> checkForUpdate({
    HttpClient Function()? httpClientFactory,
  }) async {
    final currentVersion = await getInstalledVersion();
    if (!FuinNativeBridge.isAndroid && httpClientFactory == null) {
      return FuinUpdateCheckResult(
        supported: false,
        currentVersion: currentVersion,
        hasUpdate: false,
      );
    }

    final client = (httpClientFactory ??
            () => HttpClient()
              ..connectionTimeout = const Duration(milliseconds: 8000))();
    try {
      final uri = Uri.parse(githubMobileReleasesUrl);
      final req =
          await client.getUrl(uri).timeout(const Duration(milliseconds: 8000));
      req.followRedirects = false;
      req.headers.set('Accept', 'application/vnd.github+json');
      req.headers.set('User-Agent', 'FuinMobile');

      final res =
          await req.close().timeout(const Duration(milliseconds: 8000));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('HTTP_${res.statusCode}', uri: uri);
      }
      final body = await utf8.decoder
          .bind(res)
          .join()
          .timeout(const Duration(milliseconds: 8000));
      final decoded = jsonDecode(body);
      if (decoded is! List) {
        return FuinUpdateCheckResult(
          supported: true,
          currentVersion: currentVersion,
          hasUpdate: false,
        );
      }

      final latest = selectLatestApkRelease(decoded, currentVersion);
      return FuinUpdateCheckResult(
        supported: true,
        currentVersion: currentVersion,
        hasUpdate: latest != null,
        update: latest,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads APK over HTTPS into scoped `cacheDir/fuin_updates/`, verifies SHA-256,
  /// APK package name, signing certificate continuity, and anti-downgrade versionCode natively.
  static Future<String> downloadAndVerifyUpdate(
    FuinUpdateRelease update, {
    void Function(int percent)? onProgress,
  }) async {
    if (!FuinNativeBridge.isAndroid) {
      throw UnsupportedError('UNSUPPORTED_PLATFORM');
    }
    if (!isTrustedApkAssetUrl(update.apkUrl)) {
      throw const FormatException('UNTRUSTED_APK_URL');
    }
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(update.expectedSha256)) {
      throw const FormatException('APK_SHA256_REQUIRED');
    }

    final targetPath = await FuinNativeBridge.getUpdateTargetFilePath();
    if (targetPath == null || targetPath.isEmpty) {
      throw StateError('UPDATE_TARGET_UNAVAILABLE');
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    IOSink? sink;
    try {
      // GitHub release downloads redirect 302 to objects.githubusercontent.com CDN.
      final req = await client.getUrl(Uri.parse(update.apkUrl));
      req.followRedirects = true;
      req.maxRedirects = 4;
      req.headers.set('User-Agent', 'FuinMobile');
      final res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        await FuinNativeBridge.cleanupUpdateCache();
        throw HttpException('DOWNLOAD_HTTP_${res.statusCode}');
      }

      final finalUri = res.redirects.isNotEmpty
          ? res.redirects.last.location
          : Uri.parse(update.apkUrl);
      if (finalUri.scheme != 'https' ||
          !(finalUri.host == 'github.com' ||
              finalUri.host.endsWith('.githubusercontent.com'))) {
        await FuinNativeBridge.cleanupUpdateCache();
        throw const FormatException('UNTRUSTED_REDIRECT_ORIGIN');
      }

      final total = res.contentLength > 0 ? res.contentLength : update.apkSize;
      var received = 0;
      var lastEmit = 0;

      final targetFile = File(targetPath);
      sink = targetFile.openWrite();
      await for (final chunk in res) {
        sink.add(chunk);
        received += chunk.length;
        if (onProgress != null && total > 0) {
          final now = DateTime.now().millisecondsSinceEpoch;
          final pct = ((received / total) * 100).round().clamp(0, 100);
          if (pct == 100 || now - lastEmit >= 120) {
            lastEmit = now;
            onProgress(pct);
          }
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      final verification = await FuinNativeBridge.verifyDownloadedApk(
        filePath: targetPath,
        expectedSha256: update.expectedSha256,
      );
      if (verification == null || verification['verified'] != true) {
        await FuinNativeBridge.cleanupUpdateCache();
        throw StateError('APK_VERIFICATION_FAILED');
      }
      return verification['path']?.toString() ?? targetPath;
    } catch (e) {
      await sink?.close();
      await FuinNativeBridge.cleanupUpdateCache();
      rethrow;
    } finally {
      client.close(force: true);
    }
  }
}
