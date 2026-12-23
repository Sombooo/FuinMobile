import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';

class PickedFileResult {
  const PickedFileResult({
    required this.name,
    required this.content,
    this.bytes,
  });

  final String name;
  final String content;
  final Uint8List? bytes;

  Uint8List get resolvedBytes =>
      bytes ?? Uint8List.fromList(utf8.encode(content));
}

enum FuinBiometricUnlockStatus {
  ok,
  cancelled,
  rebootRequired,
  invalidated,
  unavailable,
  error,
}

class FuinBiometricStatus {
  const FuinBiometricStatus({
    required this.available,
    required this.enrolled,
    required this.securityLevel,
    required this.rebootRequired,
  });

  const FuinBiometricStatus.unavailable()
      : available = false,
        enrolled = false,
        securityLevel = 'none',
        rebootRequired = false;

  final bool available;
  final bool enrolled;
  final String securityLevel;
  final bool rebootRequired;
}

class FuinBiometricEnrollResult {
  const FuinBiometricEnrollResult({
    required this.ok,
    required this.securityLevel,
    required this.status,
  });

  final bool ok;
  final String securityLevel;
  final String status;
}

class FuinBiometricUnlockResult {
  const FuinBiometricUnlockResult({
    required this.status,
    this.secretBytes,
  });

  final FuinBiometricUnlockStatus status;
  final Uint8List? secretBytes;
}

abstract class FuinBiometricBridge {
  Future<bool> isAvailable();

  Future<FuinBiometricStatus> getStatus();

  Future<FuinBiometricEnrollResult> enrollSecret({
    required String title,
    String subtitle = '',
    required String negativeButton,
    required Uint8List secretBytes,
  });

  Future<FuinBiometricUnlockResult> unlockSecret({
    required String title,
    String subtitle = '',
    required String negativeButton,
  });

  Future<bool> clearSecret();

  Future<bool> markManualUnlock();
}

class NativeFuinBiometricBridge implements FuinBiometricBridge {
  const NativeFuinBiometricBridge();

  @override
  Future<bool> isAvailable() => FuinNativeBridge.isBiometricAvailable();

  @override
  Future<FuinBiometricStatus> getStatus() =>
      FuinNativeBridge.getBiometricStatus();

  @override
  Future<FuinBiometricEnrollResult> enrollSecret({
    required String title,
    String subtitle = '',
    required String negativeButton,
    required Uint8List secretBytes,
  }) =>
      FuinNativeBridge.enrollBiometricSecret(
        title: title,
        subtitle: subtitle,
        negativeButton: negativeButton,
        secretBytes: secretBytes,
      );

  @override
  Future<FuinBiometricUnlockResult> unlockSecret({
    required String title,
    String subtitle = '',
    required String negativeButton,
  }) =>
      FuinNativeBridge.unlockBiometricSecret(
        title: title,
        subtitle: subtitle,
        negativeButton: negativeButton,
      );

  @override
  Future<bool> clearSecret() => FuinNativeBridge.clearBiometricSecret();

  @override
  Future<bool> markManualUnlock() => FuinNativeBridge.markManualUnlock();
}

/// Typed MethodChannel wrapper bridging Flutter to the native Android Kotlin plugins
/// (AutofillService, Android 14+ CredentialProviderService, OS sensitive clipboard,
/// BiometricPrompt, Offline CameraX+ZXing QR scanner, and SAF file picker/saver).
/// Safely no-ops / returns defaults on non-Android hosts and widget tests.
class FuinNativeBridge {
  FuinNativeBridge._();

  static const MethodChannel _autofill =
      MethodChannel('com.sombooosteam.fuin/autofill');
  static const MethodChannel _clipboard =
      MethodChannel('com.sombooosteam.fuin/clipboard');
  static const MethodChannel _biometric =
      MethodChannel('com.sombooosteam.fuin/biometric');
  static const MethodChannel _qr = MethodChannel('com.sombooosteam.fuin/qr');
  static const MethodChannel _file =
      MethodChannel('com.sombooosteam.fuin/file');
  static const MethodChannel _updater =
      MethodChannel('com.sombooosteam.fuin/updater');
  static const MethodChannel _lifecycle =
      MethodChannel('com.sombooosteam.fuin/lifecycle');

  static bool get isAndroid => Platform.isAndroid;

  static int _activeNativeModalCount = 0;

  static bool get isNativeModalActive => _activeNativeModalCount > 0;

  static Future<T> _runWithNativeModalGuard<T>(
    Future<T> Function() action,
  ) async {
    _activeNativeModalCount += 1;
    try {
      return await action();
    } finally {
      _activeNativeModalCount = math.max(0, _activeNativeModalCount - 1);
    }
  }

  static void setOnScreenOffHandler(VoidCallback? handler) {
    if (handler == null) {
      _lifecycle.setMethodCallHandler(null);
      return;
    }
    _lifecycle.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'onScreenOff') {
        handler();
      }
    });
  }

  // ── Clipboard ──

  static Future<bool> copySensitive(
    String text, {
    int durationMs = 30000,
    bool isSensitive = true,
  }) async {
    if (!isAndroid) return false;
    try {
      final res = await _clipboard.invokeMethod<bool>('copySensitive', <String, dynamic>{
        'text': text,
        'durationMs': durationMs,
        'isSensitive': isSensitive,
      });
      return res == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> clearClipboardNow() async {
    if (!isAndroid) return false;
    try {
      final res = await _clipboard.invokeMethod<bool>('clearNow');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> clearClipboardIfExpired() async {
    if (!isAndroid) return false;
    try {
      final res = await _clipboard.invokeMethod<bool>('clearIfExpired');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  // ── BiometricPrompt (Class 3 BIOMETRIC_STRONG + Keystore CryptoObject) ──

  static Future<bool> isBiometricAvailable() async {
    if (!isAndroid) return false;
    try {
      final res = await _biometric.invokeMethod<bool>('isAvailable');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  static Future<FuinBiometricStatus> getBiometricStatus() async {
    if (!isAndroid) return const FuinBiometricStatus.unavailable();
    try {
      final map = await _biometric.invokeMapMethod<String, dynamic>('getStatus');
      if (map == null) return const FuinBiometricStatus.unavailable();
      return FuinBiometricStatus(
        available: map['available'] == true,
        enrolled: map['enrolled'] == true,
        securityLevel: map['securityLevel']?.toString() ?? 'none',
        rebootRequired: map['rebootRequired'] == true,
      );
    } catch (_) {
      return const FuinBiometricStatus.unavailable();
    }
  }

  static Future<FuinBiometricEnrollResult> enrollBiometricSecret({
    required String title,
    String subtitle = '',
    required String negativeButton,
    required Uint8List secretBytes,
  }) async {
    if (!isAndroid) {
      return const FuinBiometricEnrollResult(
        ok: false,
        securityLevel: 'none',
        status: 'unavailable',
      );
    }
    return _runWithNativeModalGuard(() async {
      final copy = Uint8List.fromList(secretBytes);
      try {
        final map = await _biometric.invokeMapMethod<String, dynamic>(
          'enrollSecret',
          <String, dynamic>{
            'title': title,
            'subtitle': subtitle,
            'negativeButton': negativeButton,
            'secretBytes': copy,
          },
        );
        if (map == null) {
          return const FuinBiometricEnrollResult(
            ok: false,
            securityLevel: 'none',
            status: 'error',
          );
        }
        return FuinBiometricEnrollResult(
          ok: map['ok'] == true,
          securityLevel: map['securityLevel']?.toString() ?? 'none',
          status: map['status']?.toString() ?? 'error',
        );
      } catch (_) {
        return const FuinBiometricEnrollResult(
          ok: false,
          securityLevel: 'none',
          status: 'error',
        );
      } finally {
        copy.fillRange(0, copy.length, 0);
      }
    });
  }

  static Future<FuinBiometricUnlockResult> unlockBiometricSecret({
    required String title,
    String subtitle = '',
    required String negativeButton,
  }) async {
    if (!isAndroid) {
      return const FuinBiometricUnlockResult(
        status: FuinBiometricUnlockStatus.unavailable,
      );
    }
    return _runWithNativeModalGuard(() async {
      try {
        final map = await _biometric.invokeMapMethod<String, dynamic>(
          'unlockSecret',
          <String, dynamic>{
            'title': title,
            'subtitle': subtitle,
            'negativeButton': negativeButton,
          },
        );
        if (map == null) {
          return const FuinBiometricUnlockResult(
            status: FuinBiometricUnlockStatus.error,
          );
        }
        final rawStatus = map['status']?.toString() ?? 'error';
        final status = switch (rawStatus) {
          'ok' => FuinBiometricUnlockStatus.ok,
          'cancelled' => FuinBiometricUnlockStatus.cancelled,
          'reboot_required' => FuinBiometricUnlockStatus.rebootRequired,
          'invalidated' => FuinBiometricUnlockStatus.invalidated,
          'unavailable' => FuinBiometricUnlockStatus.unavailable,
          _ => FuinBiometricUnlockStatus.error,
        };
        final rawBytes = map['secretBytes'];
        Uint8List? bytes;
        if (rawBytes is Uint8List) {
          bytes = rawBytes;
        } else if (rawBytes is List<int>) {
          bytes = Uint8List.fromList(rawBytes);
        }
        return FuinBiometricUnlockResult(status: status, secretBytes: bytes);
      } catch (_) {
        return const FuinBiometricUnlockResult(
          status: FuinBiometricUnlockStatus.error,
        );
      }
    });
  }

  static Future<bool> clearBiometricSecret() async {
    if (!isAndroid) return false;
    try {
      return (await _biometric.invokeMethod<bool>('clearSecret')) == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> markManualUnlock() async {
    if (!isAndroid) return false;
    try {
      return (await _biometric.invokeMethod<bool>('markManualUnlock')) == true;
    } catch (_) {
      return false;
    }
  }

  // ── Android Autofill & Passkey Service ──

  static Future<bool> isAutofillEnabled() async {
    if (!isAndroid) return false;
    try {
      return (await _autofill.invokeMethod<bool>('isAutofillEnabled')) == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isPasskeyProviderEnabled() async {
    if (!isAndroid) return false;
    try {
      return (await _autofill.invokeMethod<bool>('isPasskeyProviderEnabled')) ==
          true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> prepareBiometricKey() async {
    if (!isAndroid) return false;
    try {
      return (await _autofill.invokeMethod<bool>('prepareBiometricKey')) ==
          true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openAutofillSettings() async {
    if (!isAndroid) return false;
    try {
      return (await _autofill.invokeMethod<bool>('openAutofillSettings')) ==
          true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> syncAutofillVaultWithPasskeys(
    List<Map<String, dynamic>> autofillEntries,
    List<Map<String, dynamic>> passkeyEntries, {
    int timeoutMs = 60000,
  }) async {
    if (!isAndroid) return false;
    try {
      final res = await _autofill.invokeMethod<bool>(
        'syncAutofillVaultWithPasskeys',
        <String, dynamic>{
          'entriesJson': jsonEncode(autofillEntries),
          'passkeysJson': jsonEncode(passkeyEntries),
          'timeoutMs': timeoutMs,
        },
      );
      return res == true;
    } catch (_) {
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> peekPendingSaves() async {
    if (!isAndroid) return const <Map<String, dynamic>>[];
    try {
      final raw = await _autofill.invokeMethod<String>('peekPendingSaves');
      if (raw == null || raw.trim().isEmpty) {
        return const <Map<String, dynamic>>[];
      }
      final parsed = jsonDecode(raw);
      if (parsed is! List) return const <Map<String, dynamic>>[];
      return parsed
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  static Future<bool> ackPendingSaves(List<String> ids) async {
    if (!isAndroid || ids.isEmpty) return true;
    try {
      return (await _autofill.invokeMethod<bool>(
            'ackPendingSaves',
            <String, dynamic>{'consumedIdsJson': jsonEncode(ids)},
          )) ==
          true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> lockAutofillSession() async {
    if (!isAndroid) return false;
    try {
      return (await _autofill.invokeMethod<bool>('lockAutofillSession')) ==
          true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> clearAutofillVault() async {
    if (!isAndroid) return false;
    try {
      return (await _autofill.invokeMethod<bool>('clearAutofillVault')) == true;
    } catch (_) {
      return false;
    }
  }

  // ── Offline CameraX + ZXing QR Scanner ──

  static Future<String?> scanQr({
    String? title,
    String? hint,
  }) async {
    if (!isAndroid) return null;
    return _runWithNativeModalGuard(() async {
      try {
        return await _qr.invokeMethod<String>('scanQr', <String, dynamic>{
          'title': title,
          'hint': hint,
        });
      } catch (_) {
        return null;
      }
    });
  }

  // ── Android SAF File Picker & Saver ──

  static Future<PickedFileResult?> pickFile() async {
    if (!isAndroid) return null;
    return _runWithNativeModalGuard(() async {
      try {
        final map = await _file.invokeMapMethod<String, dynamic>('pickFile');
        if (map == null) return null;
        final name = map['name']?.toString() ?? 'import.txt';
        final content = map['content']?.toString() ?? '';
        final b64 = map['base64']?.toString();
        final bytes =
            (b64 != null && b64.isNotEmpty) ? base64Decode(b64) : null;
        return PickedFileResult(name: name, content: content, bytes: bytes);
      } catch (_) {
        return null;
      }
    });
  }

  static Future<bool> saveExportFile({
    required String fileName,
    required String content,
  }) async {
    if (!isAndroid) return false;
    return _runWithNativeModalGuard(() async {
      try {
        return (await _file.invokeMethod<bool>(
              'saveExportFile',
              <String, dynamic>{
                'fileName': fileName,
                'content': content,
              },
            )) ==
            true;
      } catch (_) {
        return false;
      }
    });
  }

  static Future<bool> saveExportBytes({
    required String fileName,
    required Uint8List bytes,
  }) async {
    if (!isAndroid) return false;
    return _runWithNativeModalGuard(() async {
      try {
        return (await _file.invokeMethod<bool>(
              'saveExportBytes',
              <String, dynamic>{
                'fileName': fileName,
                'bytes': bytes,
              },
            )) ==
            true;
      } catch (_) {
        return false;
      }
    });
  }

  static Future<bool> openExternalUrl(String url) async {
    if (!url.trim().startsWith('https://')) return false;
    if (!isAndroid) return false;
    try {
      return (await _file.invokeMethod<bool>(
            'openExternalUrl',
            <String, dynamic>{'url': url.trim()},
          )) ==
          true;
    } catch (_) {
      return false;
    }
  }

  // ── Verified Native APK Self-Updater ──

  static Future<Map<String, dynamic>?> getAppVersionInfo() async {
    if (!isAndroid) return null;
    try {
      final res =
          await _updater.invokeMapMethod<String, dynamic>('getAppVersionInfo');
      return res;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> getUpdateTargetFilePath() async {
    if (!isAndroid) return null;
    try {
      return await _updater.invokeMethod<String>('getUpdateTargetFilePath');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> canInstallPackages() async {
    if (!isAndroid) return false;
    try {
      return (await _updater.invokeMethod<bool>('canInstallPackages')) == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openInstallPermissionSettings() async {
    if (!isAndroid) return false;
    try {
      return (await _updater
              .invokeMethod<bool>('openInstallPermissionSettings')) ==
          true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> cleanupUpdateCache() async {
    if (!isAndroid) return false;
    try {
      return (await _updater.invokeMethod<bool>('cleanupUpdateCache')) == true;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, dynamic>?> verifyDownloadedApk({
    required String filePath,
    required String expectedSha256,
  }) async {
    if (!isAndroid) return null;
    return _updater.invokeMapMethod<String, dynamic>(
      'verifyDownloadedApk',
      <String, dynamic>{
        'filePath': filePath,
        'expectedSha256': expectedSha256,
      },
    );
  }

  static Future<bool> installVerifiedApk(String filePath) async {
    if (!isAndroid) return false;
    return (await _updater.invokeMethod<bool>(
          'installVerifiedApk',
          <String, dynamic>{'filePath': filePath},
        )) ==
        true;
  }
}
