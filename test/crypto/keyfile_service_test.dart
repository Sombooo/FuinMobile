import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuin_mobile/crypto/fuin_crypto.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/models/vault_entry.dart';
import 'package:fuin_mobile/services/kdbx_service.dart';
import 'package:fuin_mobile/services/keyfile_service.dart';
import 'package:fuin_mobile/services/native_bridge.dart';
import 'package:fuin_mobile/state/vault_controller.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';

class _TestBiometricBridge implements FuinBiometricBridge {
  bool available = true;
  bool enrolled = false;
  int clearCalls = 0;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<FuinBiometricStatus> getStatus() async => FuinBiometricStatus(
        available: available,
        enrolled: enrolled,
        securityLevel: enrolled ? 'strongbox' : 'none',
        rebootRequired: false,
      );

  @override
  Future<FuinBiometricEnrollResult> enrollSecret({
    required String title,
    String subtitle = '',
    required String negativeButton,
    required Uint8List secretBytes,
  }) async {
    enrolled = true;
    return const FuinBiometricEnrollResult(
      ok: true,
      securityLevel: 'strongbox',
      status: 'ok',
    );
  }

  @override
  Future<FuinBiometricUnlockResult> unlockSecret({
    required String title,
    String subtitle = '',
    required String negativeButton,
  }) async {
    return const FuinBiometricUnlockResult(
      status: FuinBiometricUnlockStatus.cancelled,
    );
  }

  @override
  Future<bool> clearSecret() async {
    clearCalls += 1;
    enrolled = false;
    return true;
  }

  @override
  Future<bool> markManualUnlock() async => true;
}

void main() {
  group('KeyfileService (.keyx) parser & generator', () {
    test('generateKeyxXml round-trips as xml-v2 with valid Hash', () async {
      final gen = await KeyfileService.generateKeyxXml();
      expect(gen.keyBytes.length, 32);
      expect(KeyfileService.isValidHashHint(gen.hashHint), isTrue);
      expect(gen.xml, contains('<Version>2.0</Version>'));
      expect(gen.xml, contains('Hash="${gen.hashHint}"'));

      final parsed = await KeyfileService.parseKeyfileBytes(
        Uint8List.fromList(utf8.encode(gen.xml)),
      );
      expect(parsed.format, 'xml-v2');
      expect(parsed.hashHint, gen.hashHint);
      expect(parsed.keyBytes, gen.keyBytes);
    });

    test('rejects tampered Hash attribute on xml-v2', () async {
      final gen = await KeyfileService.generateKeyxXml();
      final badHint = gen.hashHint.startsWith('A') ? 'BBBBBBBB' : 'AAAAAAAA';
      final tampered = gen.xml.replaceFirst(
        'Hash="${gen.hashHint}"',
        'Hash="$badHint"',
      );
      await expectLater(
        () => KeyfileService.parseKeyfileBytes(
          Uint8List.fromList(utf8.encode(tampered)),
        ),
        throwsA(
          isA<KeyfileException>().having((e) => e.code, 'code', 'hash_mismatch'),
        ),
      );
    });

    test('rejects XXE DOCTYPE and ENTITY declarations', () async {
      const xxe =
          '<?xml version="1.0"?><!DOCTYPE foo [<!ENTITY xxe "bar">]><KeyFile><Meta><Version>2.0</Version></Meta><Key><Data Hash="00000000">&xxe;</Data></Key></KeyFile>';
      await expectLater(
        () => KeyfileService.parseKeyfileBytes(
          Uint8List.fromList(utf8.encode(xxe)),
        ),
        throwsA(
          isA<KeyfileException>().having((e) => e.code, 'code', 'xxe_rejected'),
        ),
      );

      const xxeNonKey = '<!DOCTYPE x SYSTEM "http://example.com">';
      await expectLater(
        () => KeyfileService.parseKeyfileBytes(
          Uint8List.fromList(utf8.encode(xxeNonKey)),
        ),
        throwsA(
          isA<KeyfileException>().having((e) => e.code, 'code', 'xxe_rejected'),
        ),
      );
    });

    test('rejects empty and oversized (>64 KB) keyfiles', () async {
      await expectLater(
        () => KeyfileService.parseKeyfileBytes(Uint8List(0)),
        throwsA(isA<KeyfileException>().having((e) => e.code, 'code', 'empty')),
      );
      await expectLater(
        () => KeyfileService.parseKeyfileBytes(
          Uint8List(KeyfileService.maxKeyfileBytes + 1),
        ),
        throwsA(
          isA<KeyfileException>().having((e) => e.code, 'code', 'too_large'),
        ),
      );
    });

    test('parses xml-v1, raw-32, hex-64, and hashed fallback formats', () async {
      final raw = FuinCrypto.randomBytes(32);

      // xml-v1
      final v1Xml =
          '<KeyFile><Meta><Version>1.00</Version></Meta><Key><Data>${base64Encode(raw)}</Data></Key></KeyFile>';
      final pV1 = await KeyfileService.parseKeyfileBytes(
        Uint8List.fromList(utf8.encode(v1Xml)),
      );
      expect(pV1.format, 'xml-v1');
      expect(pV1.keyBytes, raw);

      // raw-32
      final pRaw = await KeyfileService.parseKeyfileBytes(raw);
      expect(pRaw.format, 'raw-32');
      expect(pRaw.keyBytes, raw);

      // hex-64 (with trailing newline)
      final hexStr = '${FuinCrypto.bytesToHex(raw)}\n';
      final pHex = await KeyfileService.parseKeyfileBytes(
        Uint8List.fromList(utf8.encode(hexStr)),
      );
      expect(pHex.format, 'hex-64');
      expect(pHex.keyBytes, raw);

      // arbitrary binary/text fallback (SHA-256)
      final arb = Uint8List.fromList(utf8.encode('legacy-keyfile-payload-12345'));
      final expectedSha = await FuinCrypto.sha256Bytes(arb);
      final pHashed = await KeyfileService.parseKeyfileBytes(arb);
      expect(pHashed.format, 'hashed');
      expect(pHashed.keyBytes, expectedSha);
    });
  });

  group('KdbxService KDBX 4.0 + .keyx', () {
    final sampleEntries = <VaultEntry>[
      VaultEntry.fromMap(<String, dynamic>{
        'id': 'kdbx-kf-1',
        'type': 'login',
        'site': 'GitHub',
        'username': 'kadir@example.com',
        'password': 'SuperSecret!Keyx#123',
        'url': 'https://github.com',
        'note': 'Keyfile test note',
      }),
    ];

    test('round-trips password+keyx, keyx-only, and password-only; rejects wrong keyx', () async {
      final kf1 = await KeyfileService.generateKeyxXml();
      final kf2 = await KeyfileService.generateKeyxXml();

      // (a) password + keyx
      final bytesBoth = await KdbxService.exportKdbx4(
        sampleEntries,
        'kdbx-pw-123',
        keyFileBytes: kf1.keyBytes,
        memoryBytes: 64 * 1024,
        iterations: 1,
      );
      final decBoth = await KdbxService.importKdbx4(
        bytesBoth,
        'kdbx-pw-123',
        keyFileBytes: kf1.keyBytes,
      );
      expect(decBoth.length, 1);
      expect(decBoth.first.password, 'SuperSecret!Keyx#123');

      // wrong keyx fails with wrong_password
      await expectLater(
        () => KdbxService.importKdbx4(
          bytesBoth,
          'kdbx-pw-123',
          keyFileBytes: kf2.keyBytes,
        ),
        throwsA(
          isA<KdbxException>().having((e) => e.code, 'code', 'wrong_password'),
        ),
      );

      // (b) keyx-only (empty password)
      final bytesKeyOnly = await KdbxService.exportKdbx4(
        sampleEntries,
        '',
        keyFileBytes: kf1.keyBytes,
        memoryBytes: 64 * 1024,
        iterations: 1,
      );
      final decKeyOnly = await KdbxService.importKdbx4(
        bytesKeyOnly,
        '',
        keyFileBytes: kf1.keyBytes,
      );
      expect(decKeyOnly.length, 1);
      expect(decKeyOnly.first.site, 'GitHub');

      // (c) password-only backwards compatibility
      final bytesPwOnly = await KdbxService.exportKdbx4(
        sampleEntries,
        'legacy-pw-456',
        memoryBytes: 64 * 1024,
        iterations: 1,
      );
      final decPwOnly = await KdbxService.importKdbx4(
        bytesPwOnly,
        'legacy-pw-456',
      );
      expect(decPwOnly.length, 1);
      expect(decPwOnly.first.username, 'kadir@example.com');
    });
  });

  group('Desktop Node <-> Flutter .keyx parity', () {
    const desktopRoot = '/Users/kadir/Fuin';
    final hasDesktop =
        File('$desktopRoot/services/importers/keyfileService.js').existsSync() &&
            File('$desktopRoot/services/importers/kdbxService.js').existsSync();

    test(
      'matches combineMasterAndKeyfile and bidirectional KDBX 4.0 + .keyx',
      () async {
        final gen = await KeyfileService.generateKeyxXml();
        const pw = 'CrossPlatform!Parola2026';
        final dartMixed =
            await KeyfileService.combineMasterAndKeyfile(pw, gen.keyBytes);
        expect(dartMixed.startsWith('fuin-kf1:'), isTrue);
        expect(dartMixed.length, 73);

        final tmpDir = Directory.systemTemp.createTempSync('fuin-keyx-parity-');
        try {
          final keyPath = '${tmpDir.path}/shared.keyx';
          final dartKdbxPath = '${tmpDir.path}/dart.kdbx';
          final nodeKdbxPath = '${tmpDir.path}/node.kdbx';
          File(keyPath).writeAsStringSync(gen.xml);

          final dartKdbx = await KdbxService.exportKdbx4(
            <VaultEntry>[
              VaultEntry.fromMap(<String, dynamic>{
                'id': 'p1',
                'type': 'login',
                'site': 'ParitySite',
                'username': 'alice',
                'password': 'DartToNodePassword!',
              }),
            ],
            pw,
            keyFileBytes: gen.keyBytes,
            memoryBytes: 1024 * 1024,
            iterations: 2,
          );
          File(dartKdbxPath).writeAsBytesSync(dartKdbx);

          final nodeRes = Process.runSync('node', <String>[
            '-e',
            '''
const fs = require('fs');
const kf = require('$desktopRoot/services/importers/keyfileService');
const kdbx = require('$desktopRoot/services/importers/kdbxService');
(async () => {
  const xmlBuf = fs.readFileSync(${jsonEncode(keyPath)});
  const parsed = kf.parseKeyfileBuffer(xmlBuf);
  const mixed = kf.combineMasterAndKeyfile(${jsonEncode(pw)}, parsed.keyBytes);
  const dartBuf = fs.readFileSync(${jsonEncode(dartKdbxPath)});
  const imported = await kdbx.importKdbxBuffer(dartBuf, ${jsonEncode(pw)}, { keyFileBytes: parsed.keyBytes });
  const exported = await kdbx.exportKdbxBuffer(
    [{ id: 'n1', type: 'login', site: 'NodeSite', username: 'bob', password: 'NodeToDartPassword!' }],
    ${jsonEncode(pw)},
    { keyFileBytes: parsed.keyBytes, memoryBytes: 1024 * 1024, iterations: 2 }
  );
  fs.writeFileSync(${jsonEncode(nodeKdbxPath)}, exported);
  console.log(JSON.stringify({ hashHint: parsed.hashHint, mixed, firstPw: imported.entries[0]?.password }));
})().catch((e) => { console.error(e); process.exit(1); });
''',
          ]);
          expect(
            nodeRes.exitCode,
            0,
            reason: 'Node parity script failed: ${nodeRes.stderr}',
          );
          final out =
              jsonDecode((nodeRes.stdout as String).trim()) as Map<String, dynamic>;
          expect(out['hashHint'], gen.hashHint);
          expect(out['mixed'], dartMixed);
          expect(out['firstPw'], 'DartToNodePassword!');

          final nodeBuf = File(nodeKdbxPath).readAsBytesSync();
          final dartImported = await KdbxService.importKdbx4(
            nodeBuf,
            pw,
            keyFileBytes: gen.keyBytes,
          );
          expect(dartImported.length, 1);
          expect(dartImported.first.site, 'NodeSite');
          expect(dartImported.first.password, 'NodeToDartPassword!');
        } finally {
          tmpDir.deleteSync(recursive: true);
        }
      },
      skip: !hasDesktop,
    );
  });

  group('FuinVaultController .keyx 2FA lifecycle', () {
    test('enable, wipe biometric, lock, require/mismatch, persist, changePw, disable', () async {
      final tmpDir = Directory.systemTemp.createTempSync('fuin-ctrl-keyx-');
      final store = InMemorySecretStore();
      final bio = _TestBiometricBridge();
      final storage = FuinVaultStorage(baseDirectory: tmpDir, secretStore: store);
      final ctrl = FuinVaultController(
        storage: storage,
        secretStore: store,
        biometricBridge: bio,
      );

      try {
        await ctrl.init();
        await ctrl.createVault('MasterPass!123');
        expect(
          await ctrl.setBiometricEnabled(
            true,
            promptTitle: 'Bio',
            promptSubtitle: 'Sub',
          ),
          isTrue,
        );
        expect(ctrl.biometricEnabled, isTrue);

        final gen = await KeyfileService.generateKeyxXml();
        final wrongGen = await KeyfileService.generateKeyxXml();

        // Enable .keyx 2FA
        final enRes = await ctrl.enableVaultKeyfile(
          currentPassword: 'MasterPass!123',
          keyfileBytes: gen.keyBytes,
          hashHint: gen.hashHint,
        );
        expect(enRes, 'ok');
        expect(ctrl.keyfileEnabled, isTrue);
        expect(ctrl.keyfileHashHint, gen.hashHint);
        expect(ctrl.biometricEnabled, isFalse);
        expect(bio.clearCalls, greaterThan(0));

        // Meta file persisted without secret key bytes
        final metaFile =
            File('${tmpDir.path}/${FuinVaultStorage.keyfileMetaFileName}');
        expect(metaFile.existsSync(), isTrue);
        final metaJson = metaFile.readAsStringSync();
        expect(metaJson, contains(gen.hashHint));
        expect(metaJson, isNot(contains(FuinCrypto.bytesToHex(gen.keyBytes))));

        // Biometric re-enable blocked while .keyx enabled
        expect(
          await ctrl.setBiometricEnabled(
            true,
            promptTitle: 'Bio',
            promptSubtitle: 'Sub',
          ),
          isFalse,
        );

        // Lock wipes keyfile memory; unlock without keyfile fails without lockout
        ctrl.lock();
        expect(await ctrl.unlockVault('MasterPass!123'), isFalse);
        expect(ctrl.lastUnlockErrorCode, 'keyfile_required');
        expect(ctrl.lockoutSecondsRemaining, 0);

        // Wrong keyfile rejected without lockout
        final wrongSel = await ctrl.selectPendingVaultKeyfile(
          bytes: Uint8List.fromList(utf8.encode(wrongGen.xml)),
          fileName: 'wrong.keyx',
        );
        expect(wrongSel, 'hash_mismatch');
        expect(ctrl.hasPendingKeyfile, isFalse);
        expect(ctrl.lockoutSecondsRemaining, 0);

        // Correct keyfile + password unlocks
        final okSel = await ctrl.selectPendingVaultKeyfile(
          bytes: Uint8List.fromList(utf8.encode(gen.xml)),
          fileName: 'vault.keyx',
        );
        expect(okSel, 'ok');
        expect(await ctrl.unlockVault('MasterPass!123'), isTrue);

        // Persist an entry while unlocked (keeps .keyx encryption)
        expect(
          await ctrl.saveEntry(
            VaultEntry.fromMap(<String, dynamic>{
              'type': 'login',
              'site': 'Example',
              'username': 'u',
              'password': 'p1',
            }),
          ),
          isTrue,
        );

        // Change master password while .keyx enabled
        final newRecovery = await ctrl.changeMasterPassword(
          'MasterPass!123',
          'NewMaster!456',
        );
        expect(newRecovery, isNotNull);

        // Lock and unlock with new password + .keyx
        ctrl.lock();
        expect(
          await ctrl.selectPendingVaultKeyfile(
            bytes: Uint8List.fromList(utf8.encode(gen.xml)),
            fileName: 'vault.keyx',
          ),
          'ok',
        );
        expect(await ctrl.unlockVault('NewMaster!456'), isTrue);
        expect(ctrl.entries.length, 1);

        // Disable .keyx -> back to password-only
        expect(
          await ctrl.disableVaultKeyfile(currentPassword: 'NewMaster!456'),
          'ok',
        );
        expect(ctrl.keyfileEnabled, isFalse);
        expect(metaFile.existsSync(), isFalse);

        ctrl.lock();
        expect(await ctrl.unlockVault('NewMaster!456'), isTrue);
        expect(ctrl.entries.length, 1);
      } finally {
        ctrl.dispose();
        tmpDir.deleteSync(recursive: true);
      }
    });
  });
}
