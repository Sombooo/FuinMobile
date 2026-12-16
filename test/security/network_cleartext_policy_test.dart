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

    test('AndroidManifest disables backup and all 4 sensitive Activities enforce FLAG_SECURE', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest.contains('android:allowBackup="false"'), isTrue);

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
      }
    });
  });
}
