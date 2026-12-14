import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fuin_mobile/app.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/i18n/fuin_i18n.dart';
import 'package:fuin_mobile/models/vault_entry.dart';
import 'package:fuin_mobile/services/breach_service.dart';
import 'package:fuin_mobile/services/update_service.dart';
import 'package:fuin_mobile/state/vault_controller.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';
import 'package:fuin_mobile/theme/fuin_theme.dart';

void main() {
  group('Phase 4 — Breach Check & Self-Updater Unit Tests', () {
    test('BreachCheckService SHA-1 k-Anonymity hash and range parsing', () async {
      final hash = await BreachCheckService.sha1HexUpper('password');
      expect(hash, '5BAA61E4C9B93F3F0682250B6CF8331B7EE68FD8');
      final prefix = hash.substring(0, 5);
      final suffix = hash.substring(5);
      expect(prefix, '5BAA6');

      final sampleResponse =
          '0018A45C4D1DEF81644B54AB7F969B88D65:1\n'
          '$suffix:9545824\n'
          'FFFFF45C4D1DEF81644B54AB7F969B88D65:0\n';

      expect(BreachCheckService.parseRangeResponse(sampleResponse, suffix), 9545824);
      expect(
        BreachCheckService.parseRangeResponse(
          sampleResponse,
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        ),
        0,
      );
    });

    test('FuinUpdateService semver, trusted URL allowlist & fail-closed SHA-256', () {
      expect(FuinUpdateService.isNewerVersion('v1.0.0-beta.15', '1.0.0-beta.14'), isTrue);
      expect(FuinUpdateService.isNewerVersion('1.0.0', '1.0.0-beta.14'), isTrue);
      expect(FuinUpdateService.isNewerVersion('1.0.0-beta.14', '1.0.0'), isFalse);
      expect(FuinUpdateService.isNewerVersion('1.0.0-beta.13', '1.0.0-beta.14'), isFalse);

      expect(
        FuinUpdateService.isTrustedApkAssetUrl(
          'https://github.com/Sombooo/FuinMobile/releases/download/v1.0.0-beta.15/fuin.apk',
        ),
        isTrue,
      );
      expect(
        FuinUpdateService.isTrustedApkAssetUrl(
          'https://evil.com/Sombooo/FuinMobile/releases/download/v1.0/fuin.apk',
        ),
        isFalse,
      );
      expect(
        FuinUpdateService.isTrustedApkAssetUrl(
          'http://github.com/Sombooo/FuinMobile/releases/download/v1.0/fuin.apk',
        ),
        isFalse,
      );

      final sha = 'a' * 64;
      final selected = FuinUpdateService.selectLatestApkRelease(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'tag_name': 'v1.0.0-beta.15',
            'draft': false,
            'body': 'SHA256: $sha',
            'assets': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'fuin-beta.15.apk',
                'browser_download_url':
                    'https://github.com/Sombooo/FuinMobile/releases/download/v1.0.0-beta.15/fuin-beta.15.apk',
                'size': 20000000,
              },
            ],
          },
        ],
        '1.0.0-beta.14',
      );
      expect(selected, isNotNull);
      expect(selected!.expectedSha256, sha);

      // Missing SHA-256 -> fail closed (null)
      final noSha = FuinUpdateService.selectLatestApkRelease(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'tag_name': 'v1.0.0-beta.16',
            'draft': false,
            'body': 'No checksum here',
            'assets': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'fuin-beta.16.apk',
                'browser_download_url':
                    'https://github.com/Sombooo/FuinMobile/releases/download/v1.0.0-beta.16/fuin-beta.16.apk',
              },
            ],
          },
        ],
        '1.0.0-beta.14',
      );
      expect(noSha, isNull);
    });
  });

  group('Phase 4 — Visual, Language, Tag Filter, Health Breach UI & Layout Polish', () {
    testWidgets(
      'LockScreen shows FUIN hex logo, Settings single-row AutoLock & EN/Turkish labels, Tags filter, Health breach button, Support card',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        final tempDir = Directory.systemTemp.createTempSync('fuin_phase4_ui_');
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final store = InMemorySecretStore();
        final themeController = FuinThemeController(initialMode: ThemeMode.dark);
        final i18nController = FuinI18nController(initialLang: FuinLang.tr);
        final controller = FuinVaultController(
          storage: FuinVaultStorage(baseDirectory: tempDir, secretStore: store),
          secretStore: store,
          themeController: themeController,
          i18nController: i18nController,
        );
        addTearDown(() {
          controller.dispose();
          themeController.dispose();
          i18nController.dispose();
        });

        await tester.runAsync(() async {
          await controller.init();
          await controller.createVault('Phase4Polish#2026!');
          await controller.saveEntry(
            const VaultEntry(
              id: 't1',
              site: 'work-portal.com',
              username: 'a',
              password: 'Strong#Password1',
              tags: <String>['work'],
            ),
          );
          await controller.saveEntry(
            const VaultEntry(
              id: 't2',
              site: 'mybank.com',
              username: 'b',
              password: 'Strong#Password2',
              tags: <String>['finance'],
            ),
          );
          controller.lock();
        });

        await tester.pumpWidget(
          FuinApp(
            themeController: themeController,
            i18nController: i18nController,
            vaultController: controller,
          ),
        );
        await tester.pumpAndSettle();

        // 1. Verify original FUIN hexagon brand header on LockScreen
        expect(find.text('FUIN'), findsOneWidget);
        expect(find.text('QUIETLY SECURE'), findsOneWidget);

        // Unlock vault
        await tester.runAsync(() => controller.unlockVault('Phase4Polish#2026!'));
        await tester.pumpAndSettle();

        // 2. `#` in search triggers dynamic tag suggestions & filters cleanly (no permanent tag bar)
        expect(find.byKey(const Key('vault_tag_filter_bar')), findsNothing);
        expect(find.byKey(const Key('vault_hash_tag_suggestions')), findsNothing);
        await tester.enterText(
          find.byKey(const Key('vault_search_field')),
          '#',
        );
        await tester.pumpAndSettle();
        final tagSug = find.byKey(const Key('vault_hash_tag_suggestions'));
        expect(tagSug, findsOneWidget);
        final workPill = find.descendant(of: tagSug, matching: find.text('#work'));
        final financePill = find.descendant(of: tagSug, matching: find.text('#finance'));
        expect(workPill, findsOneWidget);
        expect(financePill, findsOneWidget);
        await tester.tap(workPill);
        await tester.pumpAndSettle();
        expect(find.text('work-portal.com'), findsOneWidget);
        expect(find.text('mybank.com'), findsNothing);
        await tester.enterText(
          find.byKey(const Key('vault_search_field')),
          '',
        );
        await tester.pumpAndSettle();
        expect(find.text('mybank.com'), findsOneWidget);

        // 3. Tools -> Health Sheet displays opt-in Data Breach Check button
        await tester.tap(find.text('Araçlar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Güvenlik Raporu'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('health_run_breach_btn')), findsOneWidget);
        await tester.tap(find.byIcon(Icons.close).last);
        await tester.pumpAndSettle();

        // 4. Settings -> switch to EN, verify 'Turkish' (NOT 'Türkçe'), single-row AutoLock, Updater & Support
        await tester.tap(find.text('Ayarlar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('İngilizce'));
        await tester.pumpAndSettle();

        expect(find.text('Turkish'), findsOneWidget);
        expect(find.text('English'), findsOneWidget);
        expect(find.text('Türkçe'), findsNothing);

        // Assert all 5 Auto-Lock pills share the same horizontal row (equal Y center)
        final yNow = tester.getCenter(find.text('Now')).dy;
        final y30 = tester.getCenter(find.text('30m')).dy;
        expect((yNow - y30).abs(), lessThan(1.0));

        // Scroll to verify Update Checker & Support Fuin cards
        await tester.scrollUntilVisible(
          find.byKey(const Key('settings_support_fuin_card')),
          250,
          scrollable: find.byType(Scrollable).last,
        );
        expect(find.byKey(const Key('settings_update_card')), findsOneWidget);
        expect(find.byKey(const Key('settings_support_fuin_card')), findsOneWidget);
        expect(find.text('Support Fuin'), findsOneWidget);
      },
    );
  });
}
