import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fuin_mobile/app.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/crypto/session_security.dart';
import 'package:fuin_mobile/i18n/fuin_i18n.dart';
import 'package:fuin_mobile/models/vault_entry.dart';
import 'package:fuin_mobile/motion/fuin_motion.dart';
import 'package:fuin_mobile/services/card_formatter.dart';
import 'package:fuin_mobile/services/category_helper.dart';
import 'package:fuin_mobile/services/password_generator.dart';
import 'package:fuin_mobile/services/totp_engine.dart';
import 'package:fuin_mobile/services/vault_health.dart';
import 'package:fuin_mobile/state/vault_controller.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';
import 'package:fuin_mobile/theme/fuin_theme.dart';
import 'package:fuin_mobile/ui/widgets/vault_entry_card.dart';

void main() {
  group('Phase 2 — Pure Domain Services', () {
    test('PasswordGenerator produces unbiased diverse passwords and accurate strength', () {
      final res = PasswordGenerator.generate(
        length: 24,
        includeUpper: true,
        includeLower: true,
        includeDigits: true,
        includeSymbols: true,
        excludeSimilar: true,
      );
      expect(res.password.length, 24);
      expect(RegExp(r'[A-Z]').hasMatch(res.password), isTrue);
      expect(RegExp(r'[a-z]').hasMatch(res.password), isTrue);
      expect(RegExp(r'[0-9]').hasMatch(res.password), isTrue);
      expect(res.strength.score, greaterThanOrEqualTo(3));
      expect(RegExp(r'[il1Lo0O]').hasMatch(res.password), isFalse);

      final weak = PasswordGenerator.calculateStrength('123456');
      expect(weak.score, 0);
    });

    test('TotpEngine conforms to RFC 6238 KAT vector and parses otpauth URIs', () async {
      // RFC 6238 Appendix B test secret ASCII "12345678901234567890" -> Base32 GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ
      const secretB32 = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
      const uri =
          'otpauth://totp/Fuin:alice@example.com?secret=$secretB32&issuer=Fuin&digits=8&period=30&algorithm=SHA1';
      final parsed = TotpEngine.parseOtpAuthUri(uri);
      expect(parsed.valid, isTrue);
      expect(parsed.issuer, 'Fuin');
      expect(parsed.account, 'alice@example.com');
      expect(parsed.digits, 8);

      // RFC 6238 t = 59s -> 94287082
      final code = await TotpEngine.generateTotp(uri, timestampMs: 59000);
      expect(code.valid, isTrue);
      expect(code.token, '94287082');
    });

    test('CardFormatter detects TROY, VISA, AMEX and formats numbers and expiry', () {
      final troy = CardFormatter.formatCardNumber('9792123456789012');
      expect(troy.brandInfo?.brand, 'troy');
      expect(troy.formatted, '9792 1234 5678 9012');

      final amex = CardFormatter.formatCardNumber('378282246310005');
      expect(amex.brandInfo?.brand, 'amex');
      expect(amex.formatted, '3782 822463 10005');

      expect(CardFormatter.formatExpiry('928'), '09/28');
      expect(CardFormatter.formatExpiry('1929'), '12/29');
    });

    test('CategoryHelper canonicalizes TR and EN aliases consistently', () {
      expect(CategoryHelper.canonicalize('Finance'), 'Finans');
      expect(CategoryHelper.canonicalize('Developer / Tools'), 'Geliştirici / Araçlar');
      expect(CategoryHelper.isSameCategory('Social Media', 'Sosyal Medya'), isTrue);
      expect(
        CategoryHelper.getLabel('Finans', (k) => FuinStrings.en[k] ?? k),
        'Finance',
      );
    });

    test('VaultHealthAnalyzer detects weak and reused login passwords with peer map', () async {
      final session = FuinSessionSecurity()..initSessionKey();
      final protected = await session.protectEntries(<Map<String, dynamic>>[
        const VaultEntry(id: '1', site: 'alpha.com', password: 'abc').toMap(),
        const VaultEntry(id: '2', site: 'beta.com', password: 'Strong!Shared#Password123').toMap(),
        const VaultEntry(id: '3', site: 'gamma.com', password: 'Strong!Shared#Password123').toMap(),
      ]);
      final entries = protected.map(VaultEntry.fromMap).toList();
      final metrics = await VaultHealthAnalyzer.analyze(entries, session);

      expect(metrics.weakEntries.map((e) => e.id), <String>['1']);
      expect(metrics.reusedEntries.map((e) => e.id).toSet(), <String>{'2', '3'});
      expect(metrics.dupPeersById['2'], <String>['gamma.com']);
      expect(metrics.uniqueIssueCount, 3);
      session.clearSessionKey();
    });

    test('VaultHealthAnalyzer uses normalized proportional score with http:// parity', () async {
      final session = FuinSessionSecurity()..initSessionKey();
      final rawEntries = <Map<String, dynamic>>[
        for (var i = 0; i < 105; i++)
          VaultEntry(
            id: 's$i',
            site: 'strong$i.com',
            password: 'Strong!Unique#Pass${i}XyZ9',
          ).toMap(),
        for (var i = 0; i < 6; i++)
          VaultEntry(id: 'w$i', site: 'weak$i.com', password: 'pw$i!').toMap(),
        for (var i = 0; i < 6; i++)
          VaultEntry(
            id: 'r$i',
            site: 'reused$i.com',
            password: 'Strong!Shared#Password123',
          ).toMap(),
      ];
      final protected = await session.protectEntries(rawEntries);
      final metrics = await VaultHealthAnalyzer.analyze(
        protected.map(VaultEntry.fromMap).toList(),
        session,
      );
      expect(metrics.totalLogins, 117);
      expect(metrics.weakEntries.length, 6);
      expect(metrics.reusedEntries.length, 6);
      expect(metrics.score, 95);

      final withHttp = await session.protectEntries(<Map<String, dynamic>>[
        for (var i = 0; i < 10; i++)
          VaultEntry(
            id: 'h$i',
            site: 'site$i.com',
            url: i == 0 ? 'http://legacy.example' : 'https://site$i.com',
            password: 'Strong!Unique#Pass${i}AbC9',
          ).toMap(),
      ]);
      final httpMetrics = await VaultHealthAnalyzer.analyze(
        withHttp.map(VaultEntry.fromMap).toList(),
        session,
      );
      expect(httpMetrics.httpEntries.length, 1);
      expect(httpMetrics.uniqueIssueCount, 1);
      expect(httpMetrics.score, 98);
      session.clearSessionKey();
    });
  });

  group('Phase 2 — End-to-End Vault Flow & Uniform 78% Sheet Widget Test', () {
    Future<void> pumpUntilFound(
      WidgetTester tester,
      Finder finder, {
      Duration timeout = const Duration(seconds: 30),
    }) async {
      final deadline = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 16));
        if (finder.evaluate().isNotEmpty) {
          await tester.pump(const Duration(milliseconds: 50));
          return;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      throw TestFailure('Timed out waiting for $finder');
    }

    Future<void> pumpUntilGone(
      WidgetTester tester,
      Finder finder, {
      Duration timeout = const Duration(seconds: 30),
    }) async {
      final deadline = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 16));
        if (finder.evaluate().isEmpty) {
          await tester.pump(const Duration(milliseconds: 50));
          return;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      throw TestFailure('Timed out waiting for $finder to disappear');
    }

    testWidgets('Create vault -> add Login & Card -> uniform 78% detail sheet height -> lock', (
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

      final tempDir = Directory.systemTemp.createTempSync('fuin_phase2_e2e_');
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

      await tester.runAsync(() => controller.init());

      await tester.pumpWidget(
        FuinApp(
          themeController: themeController,
          i18nController: i18nController,
          vaultController: controller,
        ),
      );
      await pumpUntilFound(
        tester,
        find.byKey(const Key('lock_primary_submit_btn')),
      );

      // 1. Create Vault (runs real Isolate Argon2id + File I/O)
      await tester.enterText(find.byKey(const Key('lock_master_pw_field')), 'FuinPhase2#2026!');
      await tester.enterText(find.byKey(const Key('lock_confirm_pw_field')), 'FuinPhase2#2026!');
      await tester.tap(find.byKey(const Key('lock_primary_submit_btn')));
      await pumpUntilFound(tester, find.text('Kurtarma Anahtarınız'));

      // Close one-time Recovery Key modal
      await tester.tap(find.text('KAPAT'));
      await pumpUntilFound(tester, find.byKey(const Key('vault_add_fab')));

      // Landed on Vault ("Kasam")
      expect(find.text('Kasam'), findsAtLeastNWidgets(1));

      final sheetTextFields = find.descendant(
        of: find.byType(FuinSheetFrame),
        matching: find.byType(TextField),
      );

      // 2. Add a Login entry
      await tester.tap(find.byKey(const Key('vault_add_fab')));
      await pumpUntilFound(tester, find.byKey(const Key('edit_sheet_save_btn')));
      await tester.enterText(sheetTextFields.at(0), 'github.com');
      await tester.enterText(sheetTextFields.at(1), 'sombo@example.com');
      await tester.enterText(find.byKey(const Key('edit_sheet_password_field')), 'Str0ng#GitHub2026!');
      await tester.tap(find.byKey(const Key('edit_sheet_save_btn')));
      await pumpUntilGone(tester, find.byType(FuinSheetFrame));
      expect(find.text('github.com'), findsOneWidget);

      // 3. Add a Card entry
      await tester.tap(find.byKey(const Key('vault_add_fab')));
      await pumpUntilFound(tester, find.text('Kart'));
      await tester.tap(find.text('Kart'));
      await tester.pump();
      await tester.enterText(sheetTextFields.at(0), 'Banka');
      await tester.tap(find.byKey(const Key('edit_sheet_save_btn')));
      await pumpUntilGone(tester, find.byType(FuinSheetFrame));
      expect(find.text('Banka'), findsOneWidget);

      expect(find.byType(VaultEntryCard), findsNWidgets(2));

      // Assert vertical gap between cards (>= 12px)
      final card1Box = tester.getRect(find.byType(VaultEntryCard).at(0));
      final card2Box = tester.getRect(find.byType(VaultEntryCard).at(1));
      expect((card2Box.top - card1Box.bottom).abs(), closeTo(12.0, 1.0));

      final screenHeight = tester.getSize(find.byType(Scaffold).first).height;

      // 4. Open Login Detail Sheet & record height
      await tester.tap(find.text('github.com'));
      await pumpUntilFound(tester, find.byType(FuinSheetFrame));
      final loginSheetHeight = tester.getSize(find.byType(FuinSheetFrame)).height;
      expect(loginSheetHeight, closeTo(screenHeight * 0.78, 1.0));
      await tester.tap(find.byIcon(Icons.close).last);
      await tester.pumpAndSettle();

      // 5. Open Card Detail Sheet & assert IDENTICAL height
      await tester.tap(find.text('Banka'));
      await pumpUntilFound(tester, find.byType(FuinSheetFrame));
      final cardSheetHeight = tester.getSize(find.byType(FuinSheetFrame)).height;
      expect(cardSheetHeight, closeTo(loginSheetHeight, 0.5));
      await tester.tap(find.byIcon(Icons.close).last);
      await tester.pumpAndSettle();

      // 6. Lock back to LockScreen
      await tester.tap(find.text('Kilitle'));
      await pumpUntilFound(tester, find.text('Kasam Kilitli'));
      expect(find.text('Kasam Kilitli'), findsOneWidget);
    });
  });
}
