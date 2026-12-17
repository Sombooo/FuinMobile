import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fuin_mobile/app.dart';
import 'package:fuin_mobile/crypto/fuin_crypto.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/i18n/fuin_i18n.dart';
import 'package:fuin_mobile/models/vault_entry.dart';
import 'package:fuin_mobile/motion/fuin_motion.dart';
import 'package:fuin_mobile/services/autofill_merge.dart';
import 'package:fuin_mobile/services/lan_sync_service.dart';
import 'package:fuin_mobile/services/sync_merge.dart';
import 'package:fuin_mobile/services/vault_importer.dart';
import 'package:fuin_mobile/state/vault_controller.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';
import 'package:fuin_mobile/theme/fuin_theme.dart';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  group('Phase 3 — Two-Way Deterministic Sync Merge', () {
    test('Preserves local, adds remote, resolves LWW conflicts to history, supports tombstones & tie-breaker', () {
      const now = 1700000000000;
      final local = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'only-local',
          'site': 'local.com',
          'username': 'a',
          'password': 'p1',
          'updatedAt': now - 5000,
        },
        <String, dynamic>{
          'id': 'conflict-1',
          'site': 'github.com',
          'username': 'sombo',
          'password': 'old-password',
          'updatedAt': now - 2000,
        },
        <String, dynamic>{
          'id': 'del-resurrect',
          'site': 'deleted.org',
          'username': 'u',
          'password': 'pw',
          'isDeleted': true,
          'deletedAt': now - 3000,
          'updatedAt': now - 3000,
        },
        <String, dynamic>{
          'id': 'semantic-id-local',
          'site': 'https://www.amazon.com/',
          'username': 'User@Mail.COM',
          'password': 'v1',
          'updatedAt': now - 10000,
        },
      ];

      final remote = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'only-remote',
          'site': 'remote.io',
          'username': 'b',
          'password': 'p2',
          'updatedAt': now - 4000,
        },
        <String, dynamic>{
          'id': 'conflict-1',
          'site': 'github.com',
          'username': 'sombo',
          'password': 'new-password',
          'updatedAt': now - 1000,
        },
        <String, dynamic>{
          'id': 'del-resurrect',
          'site': 'deleted.org',
          'username': 'u',
          'password': 'pw-restored',
          'isDeleted': false,
          'deletedAt': null,
          'updatedAt': now - 500,
        },
        <String, dynamic>{
          'id': 'semantic-id-different',
          'site': 'amazon.com',
          'username': 'user@mail.com',
          'password': 'v2',
          'updatedAt': now - 1000,
        },
      ];

      final res = SyncMergeEngine.mergeVaultEntries(
        local,
        remote,
        nowMs: now,
      );

      expect(res.stats.total, 5);
      expect(res.stats.addedFromLocal, 1);
      expect(res.stats.addedFromRemote, 1);
      expect(res.stats.conflictsResolved, 3);

      final conflict =
          res.mergedEntries.firstWhere((e) => e['id'] == 'conflict-1');
      expect(conflict['password'], 'new-password');
      expect((conflict['history'] as List).length, 1);
      expect((conflict['history'] as List).first['password'], 'old-password');

      final resurrected =
          res.mergedEntries.firstWhere((e) => e['id'] == 'del-resurrect');
      expect(resurrected['isDeleted'], isFalse);
      expect(resurrected['password'], 'pw-restored');

      final semantic = res.mergedEntries
          .firstWhere((e) => e['id'] == 'semantic-id-local');
      expect(semantic['password'], 'v2');
    });
  });

  group('Phase 3 — LAN P2P Sync Security, Wire Framing & Live Desktop Parity', () {
    test('RFC1918 / URL SSRF validation & QR parsing reject unsafe targets', () {
      expect(FuinLanSyncService.isRFC1918OrLoopback('192.168.1.42'), isTrue);
      expect(FuinLanSyncService.isRFC1918OrLoopback('10.0.0.5'), isTrue);
      expect(FuinLanSyncService.isRFC1918OrLoopback('172.16.0.10'), isTrue);
      expect(FuinLanSyncService.isRFC1918OrLoopback('127.0.0.1'), isTrue);

      expect(FuinLanSyncService.isRFC1918OrLoopback('8.8.8.8'), isFalse);
      expect(FuinLanSyncService.isRFC1918OrLoopback('172.32.0.1'), isFalse);
      expect(FuinLanSyncService.isRFC1918OrLoopback('010.0.0.1'), isFalse);
      expect(FuinLanSyncService.isRFC1918OrLoopback('evil.com'), isFalse);

      expect(
        () => FuinLanSyncService.buildLanTargetUrl('8.8.8.8', 8765, '/sync'),
        throwsA(isA<LanSyncException>()),
      );
      expect(
        () => FuinLanSyncService.buildLanTargetUrl('192.168.1.2', 80, '/sync'),
        throwsA(isA<LanSyncException>()),
      );
      expect(
        () => FuinLanSyncService.buildLanTargetUrl(
          '192.168.1.2',
          8765,
          '/admin',
        ),
        throwsA(isA<LanSyncException>()),
      );

      final keyHex = 'a' * 64;
      final parsedUri = FuinLanSyncService.parsePairingQr(
        'fuin://pair?id=desktop-1&key=$keyHex&port=9123&ips=8.8.8.8,192.168.1.20',
      );
      expect(parsedUri, isNotNull);
      expect(parsedUri!.deviceId, 'desktop-1');
      expect(parsedUri.port, 9123);
      expect(parsedUri.addresses, <String>['192.168.1.20']);

      final badUri = FuinLanSyncService.parsePairingQr(
        'fuin://pair?id=desktop-1&key=$keyHex&port=9123&ips=8.8.8.8',
      );
      expect(badUri, isNull);
    });

    test('Live bidirectional Desktop Node (sync-lan.js) <-> Flutter XChaCha20-Poly1305 parity', () async {
      final desktopSyncFile = File('../Fuin/sync-lan.js');
      if (!desktopSyncFile.existsSync()) {
        return; // Desktop repo absent in CI sandbox
      }

      final pairKeyBytes = FuinCrypto.randomBytes(32);
      final pairKeyHex = FuinCrypto.bytesToHex(pairKeyBytes);
      final fromFlutter = await FuinLanSyncService.encryptLanPayload(
        <String, dynamic>{
          'protocol': 'fuin-lan-v1',
          'direction': 'request',
          'msg': 'hello-from-flutter',
        },
        pairKeyBytes,
      );

      final nodeScript = r'''
const sl = require(process.argv[1]);
const pairKeyHex = process.argv[2];
const packetJson = process.argv[3];
const keyBuf = Buffer.from(pairKeyHex, 'hex');
const decrypted = sl.decryptLanPayload(JSON.parse(packetJson), keyBuf);
const response = sl.encryptLanPayload({
  protocol: 'fuin-lan-v1',
  direction: 'response',
  from: 'desktop-node',
  echo: decrypted.msg,
}, keyBuf);
process.stdout.write(JSON.stringify(response));
''';

      final proc = await Process.run(
        'node',
        <String>[
          '-e',
          nodeScript,
          desktopSyncFile.absolute.path,
          pairKeyHex,
          jsonEncode(fromFlutter),
        ],
      );
      expect(proc.exitCode, 0, reason: 'Node stderr: ${proc.stderr}');

      final fromDesktop =
          Map<String, dynamic>.from(jsonDecode(proc.stdout as String) as Map);
      final decryptedOnFlutter = await FuinLanSyncService.decryptLanPayload(
        fromDesktop,
        pairKeyBytes,
      );
      expect(decryptedOnFlutter['from'], 'desktop-node');
      expect(decryptedOnFlutter['echo'], 'hello-from-flutter');
    });

    test('E2E local loopback /pair + /sync handshake with replay & reflection guard', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
      final pairKeyBytes = FuinCrypto.randomBytes(32);
      final pairKeyHex = FuinCrypto.bytesToHex(pairKeyBytes);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));

      var reflectAttackMode = false;
      Map<String, dynamic>? replayCachedResponse;

      server.listen((HttpRequest req) async {
        final bodyStr = await utf8.decoder.bind(req).join();
        final reqJson = Map<String, dynamic>.from(jsonDecode(bodyStr) as Map);

        if (req.uri.path == '/pair') {
          final clear = await FuinLanSyncService.decryptLanPayload(
            reqJson,
            pairKeyBytes,
          );
          expect(clear['action'], 'pair');
          final ack = await FuinLanSyncService.encryptLanPayload(
            <String, dynamic>{
              'action': 'pair-ack',
              'direction': 'response',
              'requestNonce': reqJson['nonce'],
            },
            pairKeyBytes,
          );
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(ack));
          await req.response.close();
          return;
        }

        if (req.uri.path == '/sync') {
          if (reflectAttackMode) {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(<String, dynamic>{
                  'nonce': reqJson['nonce'],
                  'ciphertext': reqJson['ciphertext'],
                }),
              );
            await req.response.close();
            return;
          }

          if (replayCachedResponse != null) {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(jsonEncode(replayCachedResponse));
            await req.response.close();
            return;
          }

          final clear = await FuinLanSyncService.decryptLanPayload(
            reqJson,
            pairKeyBytes,
          );
          expect(clear['direction'], 'request');
          final respPacket = await FuinLanSyncService.encryptLanPayload(
            <String, dynamic>{
              'protocol': 'fuin-lan-v1',
              'direction': 'response',
              'requestNonce': reqJson['nonce'],
              'timestamp': DateTime.now().millisecondsSinceEpoch,
              'entries': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'desktop-e1',
                  'type': 'login',
                  'site': 'desktop-added.org',
                  'username': 'duser',
                  'password': 'dpass#1234',
                  'updatedAt': DateTime.now().millisecondsSinceEpoch,
                },
              ],
            },
            pairKeyBytes,
          );
          replayCachedResponse = respPacket;
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(respPacket));
          await req.response.close();
        }
      });

      final tempDir = Directory.systemTemp.createTempSync('fuin_phase3_sync_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final store = InMemorySecretStore();
      final controller = FuinVaultController(
        storage: FuinVaultStorage(baseDirectory: tempDir, secretStore: store),
        secretStore: store,
      );
      addTearDown(controller.dispose);

      await controller.createVault('MasterPhase3#2026!');

      // 1. Pair with loopback server QR
      final qrJson = jsonEncode(<String, dynamic>{
        'protocol': 'fuin-lan-v1',
        'deviceId': 'desktop-test',
        'pairKey': pairKeyHex,
        'port': server.port,
        'addresses': <String>['127.0.0.1'],
      });
      final paired = await controller.pairWithQr(qrJson);
      expect(paired, isNotNull);
      expect(paired!.deviceId, 'desktop-test');

      // 2. Two-way sync adds desktop entry
      final stats = await controller.syncWithDesktopLan();
      expect(stats.addedFromRemote, 1);
      expect(
        controller.entries.any((e) => e.site == 'desktop-added.org'),
        isTrue,
      );

      // 3. Replaying exact same response nonce must be blocked!
      await expectLater(
        controller.syncWithDesktopLan(),
        throwsA(isA<LanSyncException>()),
      );

      // 4. Reflection attack (echoing client nonce/ciphertext) must be blocked!
      replayCachedResponse = null;
      reflectAttackMode = true;
      await expectLater(
        controller.syncWithDesktopLan(),
        throwsA(isA<LanSyncException>()),
      );
      }, _RealHttpOverrides());
    });
  });

  group('Phase 3 — VaultImporter & AutofillMerge', () {
    test('Parses Chrome CSV & Bitwarden JSON, deduplicates duplicates, rejects encrypted Bitwarden', () {
      const chromeCsv =
          '\uFEFFname,url,username,password,note\n'
          'GitHub,https://github.com,sombo,Secret#1,"multi\nline"\n'
          'GitHub,https://github.com,sombo,Secret#1,"dup"\n';

      final csvRes = VaultImporter.importFromText(chromeCsv);
      expect(csvRes.format, 'chrome_csv');
      expect(csvRes.entries.length, 1);
      expect(csvRes.skippedCount, 1);
      expect(csvRes.entries.first.notes, 'multi\nline');

      const bwEncrypted = '{"encrypted": true, "items": []}';
      expect(
        () => VaultImporter.importFromText(bwEncrypted),
        throwsA(isA<VaultImportException>()),
      );

      const bwJson =
          '{"folders":[{"id":"f1","name":"İş"}],"items":[{"type":1,"name":"GitLab","folderId":"f1","login":{"username":"k","password":"pw1","uris":[{"uri":"https://gitlab.com"}]}}]}';
      final jsonRes = VaultImporter.importFromText(bwJson);
      expect(jsonRes.format, 'bitwarden_json');
      expect(jsonRes.entries.single.category, 'İş');
    });

    test('AutofillMerge extracts domains safely and merges pending saves', () {
      expect(
        AutofillMerge.extractNormalizedDomain('https://google.com:443@evil.com/login'),
        'evil.com',
      );
      expect(
        AutofillMerge.areDomainsEquivalent('accounts.github.com', 'https://github.com'),
        isTrue,
      );
      expect(
        AutofillMerge.areDomainsEquivalent('alice.github.io', 'bob.github.io'),
        isFalse,
      );

      final existing = <VaultEntry>[
        const VaultEntry(
          id: 'e1',
          site: 'github.com',
          username: 'sombo',
          password: 'old',
          url: 'https://github.com',
        ),
      ];
      final res = AutofillMerge.mergePendingSaves(
        existing,
        <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'save-1',
            'url': 'https://gist.github.com/login',
            'username': 'sombo',
            'password': 'new-pw',
          },
          <String, dynamic>{
            'id': 'save-2',
            'site': 'Example',
            'url': 'https://example.org',
            'username': 'alice',
            'password': 'pw2',
          },
        ],
      );
      expect(res.changed, isTrue);
      expect(res.acknowledgedIds, <String>['save-1', 'save-2']);
      expect(res.entries.length, 2);
      final updatedGithub = res.entries.firstWhere((e) => e.id == 'e1');
      expect(updatedGithub.password, 'new-pw');
      expect(updatedGithub.history.first.password, 'old');
    });

    testWidgets('Tools tab opens uniform 78% LAN Sync & Import/Export sheets', (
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

      final tempDir = Directory.systemTemp.createTempSync('fuin_phase3_ui_');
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
        await controller.createVault('Phase3UiTest#2026!');
      });

      await tester.pumpWidget(
        FuinApp(
          themeController: themeController,
          i18nController: i18nController,
          vaultController: controller,
        ),
      );
      await tester.pumpAndSettle();

      // Sync tab sits directly on the bottom navigation bar.
      await tester.tap(find.text('Eşitle'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('lan_scan_qr_btn')), findsOneWidget);

      await tester.tap(find.text('Araçlar'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('İçe / Dışa Aktar'));
      await tester.pumpAndSettle();
      expect(find.text('.fuin Dosyası Kaydet'), findsOneWidget);
      final ieHeight = tester.getSize(find.byType(FuinSheetFrame)).height;
      expect(ieHeight, closeTo(915.0 * 0.78, 1.0));
    });
  });
}
