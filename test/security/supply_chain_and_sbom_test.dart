import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Supply-Chain Security, Workflows & SBOM Parity', () {
    test('tool/generate_sbom.dart emits valid CycloneDX 1.5 and SPDX 2.3 SBOMs', () {
      final tmpDir = Directory.systemTemp.createTempSync('fuin-mobile-sbom-test-');
      try {
        final res = Process.runSync(
          'dart',
          <String>['run', 'tool/generate_sbom.dart', tmpDir.path],
        );
        expect(
          res.exitCode,
          0,
          reason: 'generate_sbom.dart failed: ${res.stdout}\n${res.stderr}',
        );

        final cdxFile = File('${tmpDir.path}/fuin-mobile-sbom.cdx.json');
        final spdxFile = File('${tmpDir.path}/fuin-mobile-sbom.spdx.json');
        expect(cdxFile.existsSync(), isTrue);
        expect(spdxFile.existsSync(), isTrue);

        final cdx = jsonDecode(cdxFile.readAsStringSync()) as Map<String, dynamic>;
        expect(cdx['bomFormat'], 'CycloneDX');
        expect(cdx['specVersion'], '1.5');
        expect(
          cdx['serialNumber'],
          matches(
            RegExp(
              r'^urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
            ),
          ),
        );
        final components = (cdx['components'] as List).cast<Map<String, dynamic>>();
        expect(components, isNotEmpty);

        final names = components.map((c) => c['name'] as String).toSet();
        expect(names.contains('cryptography'), isTrue);
        expect(names.contains('androidx.biometric:biometric'), isTrue);

        final spdx = jsonDecode(spdxFile.readAsStringSync()) as Map<String, dynamic>;
        expect(spdx['spdxVersion'], 'SPDX-2.3');
        expect(spdx['dataLicense'], 'CC0-1.0');
        final packages = (spdx['packages'] as List).cast<Map<String, dynamic>>();
        expect(packages.length, greaterThan(1));
      } finally {
        if (tmpDir.existsSync()) {
          tmpDir.deleteSync(recursive: true);
        }
      }
    });

    test('All GitHub Actions workflows enforce SHA pinning, persist-credentials: false, read-only defaults & zero keystore secrets', () {
      final wfDir = Directory('.github/workflows');
      expect(wfDir.existsSync(), isTrue);

      final wfFiles = wfDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.yml') || f.path.endsWith('.yaml'))
          .toList();
      expect(wfFiles.length, greaterThanOrEqualTo(4));

      final shaPinRegex = RegExp(r'^[A-Za-z0-9_.\-/]+@[0-9a-f]{40}$');
      final usesRegex = RegExp(r'uses:\s*([^\s#]+)');

      for (final file in wfFiles) {
        final content = file.readAsStringSync();
        final rel = file.path;

        // Every action reference must be pinned to a full 40-char lowercase hex commit SHA
        final matches = usesRegex.allMatches(content).toList();
        expect(matches, isNotEmpty, reason: '$rel must reference actions');
        for (final m in matches) {
          final ref = m.group(1)!;
          expect(
            shaPinRegex.hasMatch(ref),
            isTrue,
            reason: '$rel has unpinned action reference: $ref',
          );
        }

        // Every actions/checkout step must set persist-credentials: false
        final lines = file.readAsLinesSync();
        var checkoutCount = 0;
        for (var i = 0; i < lines.length; i++) {
          if (RegExp(r'uses:\s*actions/checkout@[0-9a-f]{40}').hasMatch(lines[i])) {
            checkoutCount++;
            final window = lines.skip(i + 1).take(4).join('\n');
            expect(
              window.contains('persist-credentials: false'),
              isTrue,
              reason: '$rel checkout step at line ${i + 1} must set persist-credentials: false',
            );
          }
        }
        expect(
          checkoutCount,
          greaterThan(0),
          reason: '$rel must use actions/checkout',
        );

        // Top-level permissions must be strictly read-only
        expect(
          RegExp(r'^permissions:\s*(read-all|\n\s+contents:\s*read\s*$)', multiLine: true)
              .hasMatch(content),
          isTrue,
          reason: '$rel must define minimal read-only top-level permissions',
        );

        // Enforce offline keystore policy: never reference ANDROID_KEYSTORE secrets in CI
        expect(
          content.contains('ANDROID_KEYSTORE'),
          isFalse,
          reason: '$rel must not reference ANDROID_KEYSTORE secrets (offline keystore invariant)',
        );
      }
    });

    test('Governance, CodeQL, Dependabot & OpenSSF Scorecard docs/configs exist', () {
      expect(File('.github/dependabot.yml').existsSync(), isTrue);
      expect(File('.github/codeql/codeql-config.yml').existsSync(), isTrue);
      expect(File('.github/workflows/scorecard.yml').existsSync(), isTrue);
      expect(File('.github/workflows/release.yml').existsSync(), isTrue);
      expect(File('CONTRIBUTING.md').existsSync(), isTrue);
      expect(File('VERIFYING_RELEASES.md').existsSync(), isTrue);

      final readme = File('README.md').readAsStringSync();
      expect(
        readme.contains('https://api.scorecard.dev/projects/github.com/Sombooo/FuinMobile/badge'),
        isTrue,
      );
      expect(readme.contains('VERIFYING_RELEASES.md'), isTrue);
      expect(readme.contains('CONTRIBUTING.md'), isTrue);
    });
  });
}
