import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fuin_mobile/app.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/i18n/fuin_i18n.dart';
import 'package:fuin_mobile/models/vault_entry.dart';
import 'package:fuin_mobile/services/sync_merge.dart';
import 'package:fuin_mobile/state/vault_controller.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';
import 'package:fuin_mobile/theme/fuin_theme.dart';

void main() {
  group('Phase 6 — Sync Dedup & Multi-Type Convergence Tests', () {
    test('VaultEntry syncs Desktop note field and preserves notes/note parity', () {
      final entry = VaultEntry.fromMap(<String, dynamic>{
        'id': 'desktop-1',
        'site': 'github.com',
        'username': 'alice',
        'password': 'pw',
        'note': 'Desktop note value',
      });
      expect(entry.notes, 'Desktop note value');
      final exported = entry.toMap();
      expect(exported['notes'], 'Desktop note value');
      expect(exported['note'], 'Desktop note value');
    });

    test('SyncMergeEngine deduplicates all types, converges IDs when preferRemoteId=true, and collapses existing duplicates', () {
      final local = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'mob-login-nouser',
          'type': 'login',
          'site': 'https://pin.example.com/',
          'username': '',
          'password': 'PinPassword!1',
          'updatedAt': 1000,
        },
        <String, dynamic>{
          'id': 'mob-card',
          'type': 'card',
          'site': 'Main Visa',
          'cardNumber': '4111 1111 1111 1111',
          'updatedAt': 1000,
        },
        <String, dynamic>{
          'id': 'mob-note',
          'type': 'note',
          'site': 'WiFi',
          'secureNote': 'wpa2-secret',
          'updatedAt': 1000,
        },
        <String, dynamic>{
          'id': 'mob-ssh',
          'type': 'ssh_key',
          'site': 'prod-vm',
          'sshFingerprint': 'SHA256:AbcDef',
          'updatedAt': 1000,
        },
        <String, dynamic>{
          'id': 'mob-pk',
          'type': 'passkey',
          'site': 'webauthn.io',
          'passkeyCredentialId': 'cred-xyz',
          'updatedAt': 1000,
        },
        // Pre-existing duplicate on local side
        <String, dynamic>{
          'id': 'mob-dup-1',
          'type': 'login',
          'site': 'github.com',
          'username': 'kadir',
          'password': 'old',
          'updatedAt': 900,
        },
      ];

      final remote = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'desk-login-nouser',
          'type': 'login',
          'site': 'pin.example.com',
          'username': '',
          'password': 'PinPassword!1',
          'updatedAt': 1000,
        },
        <String, dynamic>{
          'id': 'desk-card',
          'type': 'card',
          'site': 'Main Visa',
          'cardNumber': '4111111111111111',
          'updatedAt': 1000,
        },
        <String, dynamic>{
          'id': 'desk-note',
          'type': 'note',
          'site': 'WiFi',
          'secureNote': 'wpa2-secret',
          'note': 'wpa2-secret',
          'updatedAt': 1000,
        },
        <String, dynamic>{
          'id': 'desk-ssh',
          'type': 'ssh_key',
          'site': 'prod-vm',
          'sshFingerprint': 'SHA256:AbcDef',
          'updatedAt': 1000,
        },
        <String, dynamic>{
          'id': 'desk-pk',
          'type': 'passkey',
          'site': 'webauthn.io',
          'passkeyCredentialId': 'cred-xyz',
          'updatedAt': 1000,
        },
        <String, dynamic>{
          'id': 'desk-dup-winner',
          'type': 'login',
          'site': 'github.com',
          'username': 'KADIR',
          'password': 'new',
          'updatedAt': 2000,
        },
      ];

      final firstPass = SyncMergeEngine.mergeVaultEntries(
        local,
        remote,
        nowMs: 3000,
        preferRemoteId: true,
      );

      expect(firstPass.mergedEntries.length, 6);
      expect(
        firstPass.mergedEntries.any((e) => e['id'] == 'desk-card'),
        isTrue,
      );
      expect(
        firstPass.mergedEntries.any((e) => e['id'] == 'mob-card'),
        isFalse,
      );
      final gh = firstPass.mergedEntries.firstWhere((e) => e['site'] == 'github.com');
      expect(gh['password'], 'new');

      // Re-syncing the merged result against Desktop must remain idempotent (0 duplicates)
      final secondPass = SyncMergeEngine.mergeVaultEntries(
        firstPass.mergedEntries,
        remote,
        nowMs: 3500,
        preferRemoteId: true,
      );
      expect(secondPass.mergedEntries.length, 6);
    });
  });

  group('Phase 6 — Bottom Nav Sync Tab, 2-Col Category Picker & ActionCard Badge Layout', () {
    testWidgets(
      '4-tab nav opens Sync tab, Category picker filters Alisveris cleanly, and narrow ActionCard badge sits beside title above subtitle',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        final tempDir = Directory.systemTemp.createTempSync('fuin_phase6_ui_');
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
          await controller.createVault('Phase6Master#2026!');
          await controller.saveEntry(
            const VaultEntry(
              id: 's1',
              site: 'ShopSite',
              username: 'shop@example.com',
              password: 'Strong#Password1',
              category: 'Alışveriş',
            ),
          );
          await controller.saveEntry(
            const VaultEntry(
              id: 'b1',
              site: 'BankSite',
              username: 'bank@example.com',
              password: 'Strong#Password2',
              category: 'Finans',
            ),
          );
        });

        await tester.pumpWidget(
          FuinApp(
            themeController: themeController,
            i18nController: i18nController,
            vaultController: controller,
          ),
        );
        await tester.pumpAndSettle();

        // 1. Compact filter bar (no leading Hepsi pill) + 2-column Category/Type picker modal
        expect(find.text('Hepsi'), findsNothing);
        expect(find.byKey(const Key('vault_filter_picker_btn')), findsOneWidget);
        expect(find.text('ShopSite'), findsOneWidget);
        expect(find.text('BankSite'), findsOneWidget);

        await tester.tap(find.byKey(const Key('vault_filter_picker_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vault_filter_picker_sheet')), findsOneWidget);
        expect(find.byKey(const Key('filter_tile_cat_all')), findsOneWidget);

        await tester.tap(find.byKey(const Key('filter_tile_Alışveriş')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('vault_filter_picker_sheet')), findsNothing);
        expect(find.text('ShopSite'), findsOneWidget);
        expect(find.text('BankSite'), findsNothing);
        expect(find.byKey(const Key('vault_filter_clear_btn')), findsOneWidget);

        await tester.tap(find.byKey(const Key('vault_filter_clear_btn')));
        await tester.pumpAndSettle();
        expect(find.text('BankSite'), findsOneWidget);

        // 2. 4-tab Bottom Nav -> tapping 'Eşitle' directly shows LAN Sync panel
        await tester.tap(find.byKey(const Key('nav_tab_sync')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('lan_scan_qr_btn')), findsOneWidget);

        // 3. Switch to EN and verify ActionCard badge never overlaps subtitle
        await tester.tap(find.text('Ayarlar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('İngilizce'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Tools'));
        await tester.pumpAndSettle();

        final badgeFinder = find.text('0 issues');
        final subtitleFinder =
            find.text('Weak and reused passwords in your vault');
        expect(badgeFinder, findsOneWidget);
        expect(subtitleFinder, findsOneWidget);

        final badgeRect = tester.getRect(badgeFinder);
        final subRect = tester.getRect(subtitleFinder);
        expect(subRect.top, greaterThanOrEqualTo(badgeRect.bottom - 2.0));
      },
    );
  });
}
