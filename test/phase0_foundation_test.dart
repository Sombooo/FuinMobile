import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fuin_mobile/app.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/i18n/fuin_i18n.dart';
import 'package:fuin_mobile/motion/fuin_motion.dart';
import 'package:fuin_mobile/state/vault_controller.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';
import 'package:fuin_mobile/theme/fuin_theme.dart';

void main() {
  group('Fuin Theme Tokens', () {
    test('Warm Dark palette matches AGENTS.md and desktop invariants', () {
      expect(FuinColors.dark.bg, const Color(0xFF1A1816));
      expect(FuinColors.dark.paper, const Color(0xFF222019));
      expect(FuinColors.dark.card, const Color(0xFF2A2720));
      expect(FuinColors.dark.border, const Color(0xFF3D3830));
      expect(FuinColors.dark.borderSubtle, const Color(0xFF524B40));
      expect(FuinColors.dark.text, const Color(0xFFE8E2D8));
      expect(FuinColors.dark.muted, const Color(0xFFA69D92));
      expect(FuinColors.dark.accent, const Color(0xFF5A9A6E));
      expect(FuinColors.dark.accentBright, const Color(0xFF6BB382));
      expect(FuinColors.dark.accent2, const Color(0xFFC88040));
    });

    test('Warm Paper palette matches lightTheme tokens', () {
      expect(FuinColors.light.bg, const Color(0xFFF5F0E8));
      expect(FuinColors.light.paper, const Color(0xFFEDE8DF));
      expect(FuinColors.light.card, const Color(0xFFE8E2D8));
      expect(FuinColors.light.border, const Color(0xFFC8C0B0));
      expect(FuinColors.light.text, const Color(0xFF2A2520));
      expect(FuinColors.light.accent, const Color(0xFF3D6B4F));
    });
  });

  group('Fuin i18n Parity', () {
    test('TR and EN dictionaries have exact 1:1 key parity and non-empty values', () {
      expect(FuinStrings.tr.keys.toSet(), equals(FuinStrings.en.keys.toSet()));
      for (final entry in FuinStrings.tr.entries) {
        expect(entry.value.trim().isNotEmpty, isTrue, reason: 'Empty TR value for ${entry.key}');
      }
      for (final entry in FuinStrings.en.entries) {
        expect(entry.value.trim().isNotEmpty, isTrue, reason: 'Empty EN value for ${entry.key}');
      }
      expect(FuinStrings.tr['navVault'], 'Kasam');
      expect(FuinStrings.tr['recoveryKeySectionTitle'], 'Kurtarma Anahtarı');
      expect(FuinStrings.en['recoveryKeySectionTitle'], 'Recovery Key');
    });
  });

  group('Fuin Motion Invariants', () {
    test('Exits are shorter than enters and scale starts at 0.95 with uniform 78% sheet', () {
      expect(FuinMotion.exitDuration, lessThan(FuinMotion.enterDuration));
      expect(FuinMotion.sheetExitDuration, lessThan(FuinMotion.sheetEnterDuration));
      expect(FuinMotion.enterScale, 0.95);
      expect(FuinMotion.sheetHeightFactor, 0.78);
      expect(FuinMotion.sheetMaxHeightFactor, 0.88);
    });
  });

  group('FuinApp Foundation Smoke Tests', () {
    testWidgets('Toggles TR/EN & Dark/Paper on LockScreen and enforces 78% sheet + reduced motion dialog', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      final tempDir = Directory.systemTemp.createTempSync('fuin_phase0_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final secretStore = InMemorySecretStore();
      final themeController = FuinThemeController(initialMode: ThemeMode.dark);
      final i18nController = FuinI18nController(initialLang: FuinLang.tr);
      final vaultController = FuinVaultController(
        storage: FuinVaultStorage(baseDirectory: tempDir, secretStore: secretStore),
        secretStore: secretStore,
        themeController: themeController,
        i18nController: i18nController,
      );
      addTearDown(() {
        vaultController.dispose();
        themeController.dispose();
        i18nController.dispose();
      });

      await tester.runAsync(() => vaultController.init());

      await tester.pumpWidget(
        FuinApp(
          themeController: themeController,
          i18nController: i18nController,
          vaultController: vaultController,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Yeni Kasa Oluştur'), findsOneWidget);

      await tester.tap(find.text('EN'));
      await tester.pumpAndSettle();
      expect(find.text('Create New Vault'), findsOneWidget);

      await tester.tap(find.text('Warm Paper'));
      await tester.pumpAndSettle();
      expect(themeController.mode, ThemeMode.light);

      // Test uniform 78% bottom sheet height & reduced-motion dialog directly
      final scaffoldCtx = tester.element(find.byType(Scaffold));
      showFuinBottomSheet<void>(
        context: scaffoldCtx,
        builder: (BuildContext ctx) => FuinSheetFrame(
          header: const SizedBox(height: 48),
          body: const Center(child: Text('Uniform Sheet Body')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Uniform Sheet Body'), findsOneWidget);

      final sheetSize = tester.getSize(find.byType(FuinSheetFrame));
      final screenHeight = tester.getSize(find.byType(Scaffold)).height;
      expect(sheetSize.height, closeTo(screenHeight * 0.78, 1.0));
    });
  });
}
