import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fuin_mobile/app.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/i18n/fuin_i18n.dart';
import 'package:fuin_mobile/models/vault_entry.dart';
import 'package:fuin_mobile/motion/fuin_motion.dart';
import 'package:fuin_mobile/services/kdbx_service.dart';
import 'package:fuin_mobile/services/ssh_key_service.dart';
import 'package:fuin_mobile/services/vault_importer.dart';
import 'package:fuin_mobile/state/vault_controller.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';
import 'package:fuin_mobile/theme/fuin_theme.dart';

void main() {
  group('Phase 5 — KDBX 4.0, Ed25519 SSH & Proton Pass Unit Tests', () {
    test('KdbxService KDBX 4.0 bidirectional export/import preserves multi-type entries & metadata', () async {
      final original = <VaultEntry>[
        const VaultEntry(
          id: 'k1',
          type: 'login',
          site: 'GitHub',
          username: 'kadir@example.com',
          password: 'S3cure!KdbxPassword#1',
          url: 'https://github.com/login',
          totp: 'JBSWY3DPEHPK3PXP',
          notes: 'Work VCS & <xml> "escaped" notes',
          category: 'Geliştirici',
          fav: true,
          tags: <String>['dev', 'work'],
          customFields: <VaultCustomField>[
            VaultCustomField(label: 'Recovery Email', value: 'alt@example.com', hidden: false),
            VaultCustomField(label: 'API Secret', value: 'tok_live_987', hidden: true),
          ],
        ),
        const VaultEntry(
          id: 'k2',
          type: 'ssh_key',
          site: 'prod-server',
          sshPublicKey: 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMockKey fuin',
          sshPrivateKey: '-----BEGIN PRIVATE KEY-----\nMC4CAQAwBQYDK2VwBCIEINMock\n-----END PRIVATE KEY-----',
          sshFingerprint: 'SHA256:MockFp1234',
          category: 'Sunucu',
          tags: <String>['infra'],
        ),
        const VaultEntry(
          id: 'k3',
          type: 'card',
          site: 'Main Card',
          cardholderName: 'KADIR TEST',
          cardNumber: '4111111111111111',
          cardExpiry: '12/29',
          cardCvv: '777',
          category: 'Finans',
        ),
        const VaultEntry(
          id: 'k4',
          type: 'note',
          site: 'Seed Backup Note',
          secureNote: 'Offline secure note body.',
          category: 'Kişisel',
        ),
      ];

      final kdbxBytes = await KdbxService.exportKdbx4(
        original,
        'MasterKdbx!2026',
        memoryBytes: 64 * 1024,
        iterations: 1,
      );

      expect(KdbxService.looksLikeKdbx(kdbxBytes), isTrue);

      await expectLater(
        () => KdbxService.importKdbx4(kdbxBytes, 'WrongPassword'),
        throwsA(isA<KdbxException>()),
      );

      final imported = await KdbxService.importKdbx4(kdbxBytes, 'MasterKdbx!2026');
      expect(imported.length, 4);

      final login = imported.firstWhere((e) => e.site == 'GitHub');
      expect(login.type, 'login');
      expect(login.username, 'kadir@example.com');
      expect(login.password, 'S3cure!KdbxPassword#1');
      expect(login.url, 'https://github.com/login');
      expect(login.totp, 'JBSWY3DPEHPK3PXP');
      expect(login.notes, 'Work VCS & <xml> "escaped" notes');
      expect(login.fav, isTrue);
      expect(login.tags, containsAll(<String>['dev', 'work']));
      expect(
        login.customFields.any((cf) => cf.label == 'API Secret' && cf.value == 'tok_live_987'),
        isTrue,
      );

      final ssh = imported.firstWhere((e) => e.site == 'prod-server');
      expect(ssh.type, 'ssh_key');
      expect(ssh.sshFingerprint, 'SHA256:MockFp1234');
      expect(ssh.sshPublicKey, contains('ssh-ed25519'));
      expect(ssh.sshPrivateKey, contains('BEGIN PRIVATE KEY'));

      final card = imported.firstWhere((e) => e.site == 'Main Card');
      expect(card.type, 'card');
      expect(card.cardNumber, '4111111111111111');
      expect(card.cardCvv, '777');

      final note = imported.firstWhere((e) => e.site == 'Seed Backup Note');
      expect(note.type, 'note');
      expect(note.secureNote, 'Offline secure note body.');
    });

    test('SshKeyService generates valid Ed25519 key pair with matching SHA256 fingerprint', () async {
      final pair = await SshKeyService.generateEd25519(comment: 'prod-eu@fuin');
      expect(pair.algorithm, 'ed25519');
      expect(pair.keyType, 'ssh-ed25519');
      expect(pair.publicKey, startsWith('ssh-ed25519 '));
      expect(pair.publicKey, endsWith(' prod-eu@fuin'));
      expect(pair.privateKeyPem, startsWith('-----BEGIN PRIVATE KEY-----'));
      expect(pair.privateKeyPem, contains('-----END PRIVATE KEY-----'));
      expect(pair.fingerprint, startsWith('SHA256:'));

      final parsed = await SshKeyService.parsePublicKeyLine(pair.publicKey);
      expect(parsed, isNotNull);
      expect(parsed!.algorithm, 'ed25519');
      expect(parsed.fingerprint, pair.fingerprint);
      expect(parsed.comment, 'prod-eu@fuin');
    });

    test('VaultImporter supports Proton Pass JSON and CSV exports', () {
      final protonJson = jsonEncode(<String, dynamic>{
        'encrypted': false,
        'vaults': <String, dynamic>{
          'v1': <String, dynamic>{
            'name': 'Finans',
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'pinned': true,
                'data': <String, dynamic>{
                  'type': 'login',
                  'metadata': <String, dynamic>{'name': 'Proton Bank', 'note': 'Backup PIN 99'},
                  'content': <String, dynamic>{
                    'itemEmail': 'kadir@proton.me',
                    'password': 'Proton#Login99',
                    'urls': <String>['https://bank.proton.example'],
                    'totpUri': 'otpauth://totp/Bank?secret=JBSWY3DPEHPK3PXP',
                  },
                },
              },
              <String, dynamic>{
                'data': <String, dynamic>{
                  'type': 'note',
                  'metadata': <String, dynamic>{'name': 'Safe Note', 'note': 'Offline text'},
                  'content': <String, dynamic>{},
                },
              },
            ],
          },
        },
      });

      expect(VaultImporter.detectFormat(protonJson), 'proton_pass_json');
      final jsonRes = VaultImporter.importFromText(protonJson);
      expect(jsonRes.entries.length, 2);
      expect(jsonRes.entries.first.site, 'Proton Bank');
      expect(jsonRes.entries.first.username, 'kadir@proton.me');
      expect(jsonRes.entries.first.category, 'Finans');
      expect(jsonRes.entries.first.fav, isTrue);

      const protonCsv =
          'type,name,url,email,username,password,note,totp,vault\n'
          'login,Cloud Host,https://cloud.example,ops@example.com,,Cloud#Pass123,Root access,,Sunucu\n';
      expect(VaultImporter.detectFormat(protonCsv), 'proton_pass_csv');
      final csvRes = VaultImporter.importFromText(protonCsv);
      expect(csvRes.entries.length, 1);
      expect(csvRes.entries.first.username, 'ops@example.com');
      expect(csvRes.entries.first.category, 'Sunucu');
    });
  });

  group('Phase 5 — Recovery Guard, Typed SIFIRLA Wipe, SSH/Tags UX & What\'s New Widget Tests', () {
    testWidgets(
      'EntryEditSheet tags hint & Ed25519 generator, Recovery confirm guard, typed SIFIRLA wipe, What\'s New & KDBX button',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        final tempDir = Directory.systemTemp.createTempSync('fuin_phase5_ui_');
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
          await controller.createVault('Phase5Master#2026!');
        });

        await tester.pumpWidget(
          FuinApp(
            themeController: themeController,
            i18nController: i18nController,
            vaultController: controller,
          ),
        );
        await tester.pumpAndSettle();

        // 1. EntryEditSheet -> Tags hint, TOTP QR button & SSH key generation
        await tester.tap(find.byIcon(Icons.add));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('entry_edit_totp_qr_btn')), findsOneWidget);
        expect(find.text('ör. iş, banka, kişisel'), findsOneWidget);

        await tester.tap(find.text('SSH'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextField, 'ör. github.com'),
          'deploy-server',
        );
        await tester.tap(find.byKey(const Key('entry_edit_ssh_generate_btn')));
        await tester.pumpAndSettle();

        expect(find.textContaining('SHA256:'), findsOneWidget);
        expect(find.textContaining('ssh-ed25519 '), findsOneWidget);

        await tester.tap(find.text('Kaydet'));
        final deadlineSave = DateTime.now().add(const Duration(seconds: 20));
        while (DateTime.now().isBefore(deadlineSave)) {
          await tester.pump(const Duration(milliseconds: 16));
          if (find.byKey(const Key('entry_edit_ssh_generate_btn')).evaluate().isEmpty) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
        }
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('entry_edit_ssh_generate_btn')), findsNothing);
        expect(
          controller.entries.any((e) => e.isSshKey && e.site == 'deploy-server'),
          isTrue,
        );

        // 2. Tools -> Import/Export shows KeePass (.kdbx) Export button
        await tester.tap(find.text('Araçlar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('İçe / Dışa Aktar'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('import_export_kdbx_export_btn')),
          findsOneWidget,
        );
        await tester.tap(find.byIcon(Icons.close).last);
        await tester.pumpAndSettle();

        // 3. Settings -> Recovery Key confirmation guard (Cancel must keep recovery key unchanged)
        await tester.tap(find.text('Ayarlar'));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('settings_recovery_key_card')),
          250,
          scrollable: find.byType(Scrollable).last,
        );
        final recoveryBefore = await tester.runAsync(() => store.read('recovery_key_hash'));
        await tester.tap(find.byKey(const Key('settings_recovery_key_card')));
        await tester.pumpAndSettle();
        expect(find.text('Yeni Kurtarma Anahtarı Oluşturulsun mu?'), findsOneWidget);
        await tester.tap(find.text('İptal'));
        await tester.pumpAndSettle();
        final recoveryAfterCancel = await tester.runAsync(() => store.read('recovery_key_hash'));
        expect(recoveryAfterCancel, recoveryBefore);

        // 4. Settings -> What's New sheet opens at ~78% viewport height
        await tester.scrollUntilVisible(
          find.byKey(const Key('settings_whats_new_card')),
          250,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(find.byKey(const Key('settings_whats_new_card')));
        await tester.pumpAndSettle();
        expect(find.text('Neler Yeni?'), findsAtLeastNWidgets(1));
        expect(
          find.descendant(
            of: find.byType(FuinSheetFrame),
            matching: find.text('v1.0.0-beta.15'),
          ),
          findsOneWidget,
        );
        final sheetBox = tester.getSize(find.byType(FuinSheetFrame));
        expect(sheetBox.height / 915.0, closeTo(0.78, 0.04));
        await tester.tap(find.byIcon(Icons.close).last);
        await tester.pumpAndSettle();

        // 5. Settings -> Wipe Vault requires typing `SIFIRLA`
        await tester.scrollUntilVisible(
          find.byKey(const Key('settings_wipe_vault_card')),
          250,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(find.byKey(const Key('settings_wipe_vault_card')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('wipe_vault_confirm_input')),
          'YANLIS',
        );
        await tester.tap(find.byKey(const Key('wipe_vault_confirm_submit')));
        await tester.pumpAndSettle();
        expect(controller.hasVault, isTrue);

        await tester.enterText(
          find.byKey(const Key('wipe_vault_confirm_input')),
          'SIFIRLA',
        );
        await tester.tap(find.byKey(const Key('wipe_vault_confirm_submit')));
        final deadlineWipe = DateTime.now().add(const Duration(seconds: 10));
        while (DateTime.now().isBefore(deadlineWipe) && controller.hasVault) {
          await tester.pump(const Duration(milliseconds: 16));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
        }
        await tester.pumpAndSettle();
        expect(controller.hasVault, isFalse);
      },
    );
  });
}
