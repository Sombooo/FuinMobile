import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fuin_mobile/app.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/i18n/fuin_i18n.dart';
import 'package:fuin_mobile/models/vault_entry.dart';
import 'package:fuin_mobile/state/vault_controller.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';
import 'package:fuin_mobile/theme/fuin_theme.dart';
import 'package:fuin_mobile/ui/widgets/fuin_dialogs.dart';
import 'package:fuin_mobile/ui/widgets/fuin_toast.dart';

void main() {
  group('Phase 7 — Toast Replacement, Dialog Centering & Compact Filter Bar', () {
    testWidgets(
      'FuinToastHost displays back-to-back toasts without wiping the second message',
      (WidgetTester tester) async {
        final theme = FuinTheme.build(FuinColors.dark, Brightness.dark);
        late BuildContext capturedCtx;

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: FuinToastHost(
              child: Builder(
                builder: (BuildContext ctx) {
                  capturedCtx = ctx;
                  return const Scaffold(body: SizedBox.expand());
                },
              ),
            ),
          ),
        );

        FuinToastHost.show(capturedCtx, 'Checking for updates...');
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Checking for updates...'), findsOneWidget);

        // Immediately replace visible toast (simulates checkForUpdate() completing)
        FuinToastHost.show(
          capturedCtx,
          'You are on the latest version (v1.0.0-beta.15).',
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          find.text('You are on the latest version (v1.0.0-beta.15).'),
          findsOneWidget,
        );
        expect(find.text('Checking for updates...'), findsNothing);

        // Let the 3-second auto-dismiss timer + exit animation finish cleanly
        await tester.pump(const Duration(seconds: 4));
        expect(
          find.text('You are on the latest version (v1.0.0-beta.15).'),
          findsNothing,
        );
      },
    );

    testWidgets(
      'showFuinConfirmDialog centers wrapped confirm/cancel labels in TR and EN',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final pair in <(String, String)>[
          ('İptal', 'Yeni Anahtar Oluştur'),
          ('Cancel', 'Generate New Key'),
          ('İptal', 'İzin Ayarını Aç'),
          ('Cancel', 'Open Permission Settings'),
        ]) {
          final cancelLabel = pair.$1;
          final confirmLabel = pair.$2;
          late BuildContext capturedCtx;

          await tester.pumpWidget(
            MaterialApp(
              theme: FuinTheme.build(FuinColors.dark, Brightness.dark),
              home: Builder(
                builder: (BuildContext ctx) {
                  capturedCtx = ctx;
                  return const Scaffold(body: SizedBox.expand());
                },
              ),
            ),
          );

          final future = showFuinConfirmDialog(
            context: capturedCtx,
            title: 'Confirm',
            message: 'Old recovery key will stop working.',
            confirmLabel: confirmLabel,
            cancelLabel: cancelLabel,
          );
          await tester.pumpAndSettle();

          final confirmText = tester.widget<Text>(find.text(confirmLabel));
          final cancelText = tester.widget<Text>(find.text(cancelLabel));
          expect(confirmText.textAlign, TextAlign.center);
          expect(confirmText.maxLines, 1);
          expect(cancelText.textAlign, TextAlign.center);
          expect(cancelText.maxLines, 1);
          expect(
            tester.getSize(find.byType(OutlinedButton)).height,
            tester.getSize(find.byType(FilledButton)).height,
          );

          await tester.tap(find.text(cancelLabel));
          await tester.pumpAndSettle();
          expect(await future, isFalse);
        }
      },
    );

    testWidgets(
      'Selecting Geliştirici / Araçlar keeps clear, Favoriler and Çöp Kutusu visible on 360dp width',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        final tempDir = Directory.systemTemp.createTempSync('fuin_phase7_ui_');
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
          await controller.createVault('Phase7Master#2026!');
          await controller.saveEntry(
            const VaultEntry(
              id: 'dev-1',
              site: 'GitHub Token',
              username: 'sombo',
              password: 'Strong#DevPassword1',
              category: 'Geliştirici / Araçlar',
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

        final trashBefore = tester.getRect(find.text('Çöp Kutusu'));

        await tester.tap(find.byKey(const Key('vault_filter_picker_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('filter_tile_Geliştirici / Araçlar')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('vault_filter_picker_btn')), findsOneWidget);
        expect(find.byKey(const Key('vault_filter_clear_btn')), findsOneWidget);
        expect(find.text('Favoriler'), findsOneWidget);
        expect(find.text('Çöp Kutusu'), findsOneWidget);

        // Verify selecting long "Geliştirici / Araçlar" does not push Trash further right
        // than the default filter bar and keeps the picker pill tightly bounded.
        final trashAfter = tester.getRect(find.text('Çöp Kutusu'));
        final pickerSize = tester.getSize(find.byKey(const Key('vault_filter_picker_btn')));
        expect(trashAfter.right, lessThanOrEqualTo(trashBefore.right + 4.0));
        expect(pickerSize.width, lessThanOrEqualTo(150.0));
      },
    );

    testWidgets(
      'Turkish locale uppercase preserves İ/I across fuinUpperCase and Settings screen',
      (WidgetTester tester) async {
        expect(fuinUpperCase('Uygulama Dili', FuinLang.tr), 'UYGULAMA DİLİ');
        expect(fuinUpperCase('Otomatik Kilitleme', FuinLang.tr), 'OTOMATİK KİLİTLEME');
        expect(fuinUpperCase('Geliştirici / Araçlar', FuinLang.tr), 'GELİŞTİRİCİ / ARAÇLAR');
        expect(fuinUpperCase('Kayıt Türleri', FuinLang.tr), 'KAYIT TÜRLERİ');
        expect(fuinUpperCase('Application Language', FuinLang.en), 'APPLICATION LANGUAGE');

        tester.view.physicalSize = const Size(400, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tempDir = Directory.systemTemp.createTempSync('fuin_phase7_tr_');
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
          await controller.createVault('Phase7Turkish#2026!');
        });

        await tester.pumpWidget(
          FuinApp(
            themeController: themeController,
            i18nController: i18nController,
            vaultController: controller,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Ayarlar'));
        await tester.pumpAndSettle();

        expect(find.text('UYGULAMA DİLİ'), findsOneWidget);
        expect(find.text('OTOMATİK KİLİTLEME'), findsOneWidget);
        expect(find.text('UYGULAMA DILI'), findsNothing);
        expect(find.text('OTOMATIK KILITLEME'), findsNothing);
      },
    );
  });
}
