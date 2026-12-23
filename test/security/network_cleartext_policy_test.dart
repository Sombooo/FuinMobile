import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Security Policy — Cleartext Network Guard & Android Hardening', () {
    test('No Dart file outside lan_sync_service.dart opens http:// connections', () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue);

      final allowedUrlCheckFiles = <String>{
        'lib/models/vault_entry.dart',
        'lib/services/autofill_merge.dart',
      };

      final violations = <String>[];
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final rel = entity.path.replaceAll('\\', '/');
        if (rel == 'lib/services/lan_sync_service.dart') continue;

        final lines = entity.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          final trimmed = line.trim();
          if (trimmed.startsWith('//') || trimmed.startsWith('*')) continue;
          if (line.contains('http://')) {
            // Passive detection of insecure entry URLs is permitted only in allowlisted validators
            final isPassiveCheck = allowedUrlCheckFiles.contains(rel) &&
                (line.contains("startsWith('http://')") ||
                    line.contains('RegExp'));
            if (!isPassiveCheck) {
              violations.add('$rel:${i + 1}: $trimmed');
            }
          }
        }
      }

      expect(
        violations,
        isEmpty,
        reason: 'Unexpected http:// references outside LAN sync: $violations',
      );
    });

    test('Update & Breach services strictly enforce HTTPS origins', () {
      final updateSrc = File('lib/services/update_service.dart').readAsStringSync();
      final breachSrc = File('lib/services/breach_service.dart').readAsStringSync();

      expect(updateSrc.contains('https://api.github.com/repos/Sombooo/FuinMobile/releases'), isTrue);
      expect(updateSrc.contains("parsed.scheme != 'https'"), isTrue);
      expect(breachSrc.contains('https://api.pwnedpasswords.com'), isTrue);
    });

    test('AndroidManifest, XML rules, and all 4 sensitive Activities enforce backup/cleartext/overlay/screen hardening', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest.contains('android:allowBackup="false"'), isTrue);
      expect(manifest.contains('android:fullBackupContent="false"'), isTrue);
      expect(manifest.contains('android:dataExtractionRules="@xml/data_extraction_rules"'), isTrue);
      expect(manifest.contains('android:usesCleartextTraffic="false"'), isTrue);
      expect(manifest.contains('android:networkSecurityConfig="@xml/network_security_config"'), isTrue);
      expect(manifest.contains('android:memtagMode="async"'), isTrue);
      expect(manifest.contains('android.permission.HIDE_OVERLAY_WINDOWS'), isTrue);

      final nscFile = File('android/app/src/main/res/xml/network_security_config.xml');
      expect(nscFile.existsSync(), isTrue);
      final nsc = nscFile.readAsStringSync();
      expect(nsc.contains('cleartextTrafficPermitted="false"'), isTrue);
      expect(nsc.contains('<certificates src="system"'), isTrue);

      final derFile = File('android/app/src/main/res/xml/data_extraction_rules.xml');
      expect(derFile.existsSync(), isTrue);
      final der = derFile.readAsStringSync();
      expect(der.contains('<cloud-backup>'), isTrue);
      expect(der.contains('<device-transfer>'), isTrue);
      expect(der.contains('<exclude domain="root"'), isTrue);

      const ktBase = 'android/app/src/main/kotlin/com/sombooosteam/fuin';
      for (final activity in <String>[
        '$ktBase/MainActivity.kt',
        '$ktBase/AutofillAuthActivity.kt',
        '$ktBase/FuinPasskeyActivity.kt',
        '$ktBase/FuinQrScannerActivity.kt',
      ]) {
        final src = File(activity).readAsStringSync();
        expect(
          src.contains('WindowManager.LayoutParams.FLAG_SECURE'),
          isTrue,
          reason: '$activity must enforce FLAG_SECURE',
        );
        expect(
          src.contains('window.setHideOverlayWindows(true)'),
          isTrue,
          reason: '$activity must enforce setHideOverlayWindows(true)',
        );
      }

      final mainSrc = File('$ktBase/MainActivity.kt').readAsStringSync();
      expect(mainSrc.contains('Intent.ACTION_SCREEN_OFF'), isTrue);
      expect(mainSrc.contains('AutofillSecureStore.clearSession'), isTrue);
      expect(mainSrc.contains('com.sombooosteam.fuin/lifecycle'), isTrue);
      expect(mainSrc.contains('BiometricPrompt.CryptoObject'), isTrue);
      expect(mainSrc.contains('BIOMETRIC_STRONG'), isTrue);
      expect(mainSrc.contains('DEVICE_CREDENTIAL'), isFalse);

      final bioKsFile = File('$ktBase/FuinBiometricKeyStore.kt');
      expect(bioKsFile.existsSync(), isTrue);
      final bioKsSrc = bioKsFile.readAsStringSync();
      expect(bioKsSrc.contains('BIOMETRIC_STRONG'), isTrue);
      expect(bioKsSrc.contains('FEATURE_STRONGBOX_KEYSTORE'), isTrue);
      expect(bioKsSrc.contains('SECURITY_LEVEL_STRONGBOX'), isTrue);
      expect(bioKsSrc.contains('SECURITY_LEVEL_TRUSTED_ENVIRONMENT'), isTrue);
      expect(bioKsSrc.contains('setInvalidatedByBiometricEnrollment(true)'), isTrue);
      expect(bioKsSrc.contains('setUnlockedDeviceRequired(true)'), isTrue);
      expect(bioKsSrc.contains('AUTH_BIOMETRIC_STRONG'), isTrue);
      expect(bioKsSrc.contains('BOOT_COUNT'), isTrue);
      expect(bioKsSrc.contains('DEVICE_CREDENTIAL'), isFalse);

      final afStoreSrc = File('$ktBase/AutofillSecureStore.kt').readAsStringSync();
      expect(afStoreSrc.contains('FuinBiometricKeyStore.buildAuthBoundKeySpec'), isTrue);
      expect(afStoreSrc.contains('FuinBiometricKeyStore.inspectKeySecurityLevel'), isTrue);
    });
  });
}
