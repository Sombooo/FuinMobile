import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:fuin_mobile/crypto/fuin_argon2.dart';
import 'package:fuin_mobile/crypto/fuin_crypto.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/crypto/session_security.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';

void main() {
  const desktopPassword = 'fuin-master-pass-!2026';
  const desktopSaltHex =
      '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff';
  const desktopMobileKdfHex =
      '2290a6b3e54e30d7d486a9107d6254a4cd84318aed5c1c319e30d3747eec46ec';
  const desktopDesktopKdfHex =
      '71963af42a558a039bd728fcc6d7a9d4730b68e5c1fc8fc8b83c0eb4e2be5fdb';
  const desktopSyncV2KdfHex =
      '8ab22658b9a2016854dc70c3d0bac820796ba263adf8cfd73a4ad3e106cca996';
  const desktopArgon2dHex =
      '331822fda0c7270a110128bd0d0e866bfa708adc0d815dba028a6f7f56d2cdec';
  const desktopVaultJson =
      '{"type":"fuin/vault","categories":["Genel"],"entries":[{"id":"e1","site":"example.com","password":"s3cr3t!Password"}]}';
  const desktopMobB64 =
      'ABEiM0RVZneImaq7zN3u/wARIjNEVWZ3iJmqu8zd7v+hoqOkpaanqKmqq6xgarHgxS/6o8FP2IPsrzE8Ca22NFsVEqwum6C1VHzk+T4Stu0Z0Ri+wvvf07o+/upfVD8FYlcEh8OcMU9Z55vJ8oJRImpHx+wheal1BC/4wt854cbvLzywzxxainuJD3h+6Apz0BANCA4hrHH65k4eJQkE+qeFrqj4/t2PIjgGgLy72tX2OA==';
  const desktopBackupEnvelope =
      '{"format":"fuin-encrypted-backup","version":1,"kdf":"argon2id-128m-4t-1p","exportedAt":1734190000000,"ciphertext":"ABEiM0RVZneImaq7zN3u/wARIjNEVWZ3iJmqu8zd7v+hoqOkpaanqKmqq6yrD4rWXqQO92N7aGMkt8NDOrM7b0W5kr0RvjQ5/AlN4z/h+q63+0ej9aKNv0cOj/Oqgo25gNu/7aAx+T3VkO69dYQI69qI7If2eE+57rqpmn99htWo4sS6D7gZ2x94553G3238/1QwC52Pts++RbBrpr3ThactfPgdK5u+ZNHcT0sEedN7ZA=="}';

  group('Phase 1 — Native C FFI Argon2 & Desktop KAT Parity', () {
    test('Native Argon2 library loads cleanly and matches Desktop Node Argon2id & Argon2d vectors', () async {
      expect(FuinArgon2.isNativeAvailable, isTrue);

      final salt = FuinCrypto.hexToBytes(desktopSaltHex);

      final kMobile = await FuinArgon2.deriveKey(
        desktopPassword,
        salt,
        FuinArgon2Params.mobileLocal,
      );
      expect(FuinCrypto.bytesToHex(kMobile), desktopMobileKdfHex);

      final kDesktop = await FuinArgon2.deriveKey(
        desktopPassword,
        salt,
        FuinArgon2Params.desktopVault,
      );
      expect(FuinCrypto.bytesToHex(kDesktop), desktopDesktopKdfHex);

      final kSync = await FuinArgon2.deriveKey(
        desktopPassword,
        salt,
        FuinArgon2Params.syncV2,
      );
      expect(FuinCrypto.bytesToHex(kSync), desktopSyncV2KdfHex);

      final kArgon2d = await FuinArgon2.deriveKeyRaw(
        salt,
        salt,
        const FuinArgon2Params(memoryKiB: 8192, iterations: 2, parallelism: 1),
        type: FuinArgon2Type.argon2d,
      );
      expect(FuinCrypto.bytesToHex(kArgon2d), desktopArgon2dHex);
    });
  });

  group('Phase 1 — Vault Wire Format & Desktop Interop', () {
    test('Decrypts real Desktop-encrypted mobile vault and 128m-4t-1p .fuin backup', () async {
      final mobDecrypted = await FuinCrypto.decryptLocalVault(
        desktopMobB64,
        desktopPassword,
      );
      expect(mobDecrypted, desktopVaultJson);

      final deskDecrypted = await FuinCrypto.decryptFuinBackup(
        desktopBackupEnvelope,
        desktopPassword,
      );
      expect(deskDecrypted, desktopVaultJson);
    });

    test('Round-trips encryptLocalVault, backup envelope, and rejects tampering or wrong password', () async {
      const sampleJson = '{"type":"fuin/vault","entries":[{"id":"1","site":"fuin.dev","password":"alpha"}]}';
      final b64 = await FuinCrypto.encryptLocalVault(sampleJson, 'Secret#2026');
      final raw = base64Decode(b64);
      expect(raw.length, greaterThan(FuinCrypto.headerBytes));

      expect(await FuinCrypto.decryptLocalVault(b64, 'Secret#2026'), sampleJson);

      final envelope = await FuinCrypto.encryptFuinBackupEnvelope(
        sampleJson,
        'Secret#2026',
      );
      final parsed = jsonDecode(envelope) as Map<String, dynamic>;
      expect(parsed['format'], 'fuin-encrypted-backup');
      expect(parsed['kdf'], FuinCrypto.mobileKdfId);
      expect(await FuinCrypto.decryptFuinBackup(envelope, 'Secret#2026'), sampleJson);

      // Wrong password fails MAC check
      await expectLater(
        () => FuinCrypto.decryptLocalVault(b64, 'Wrong#Password'),
        throwsA(anything),
      );

      // Tampered ciphertext/tag byte fails MAC check
      final tampered = Uint8List.fromList(raw);
      tampered[tampered.length - 1] ^= 0x01;
      await expectLater(
        () => FuinCrypto.decryptLocalVault(base64Encode(tampered), 'Secret#2026'),
        throwsA(anything),
      );

      // Oversize / undersize rejection
      await expectLater(
        () => FuinCrypto.decryptLocalVault('short', 'Secret#2026'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => FuinCrypto.extractFuinBackupEnvelope('{"ciphertext":"abc"}'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('Phase 1 — SessionSecurity RAM Protection', () {
    test('Encrypts all 8 secret fields, history passwords, and hidden customFields in RAM', () async {
      final session = FuinSessionSecurity();
      session.initSessionKey();
      expect(session.isSessionActive, isTrue);

      final entries = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'e1',
          'site': 'github.com',
          'password': 'ghp_secretValue123',
          'totp': 'JBSWY3DPEHPK3PXP',
          'cardNumber': '4111111111111111',
          'cardCvv': '999',
          'cardPin': '4321',
          'secureNote': 'top secret note',
          'sshPrivateKey': '-----BEGIN OPENSSH PRIVATE KEY-----',
          'passkeyPrivateKey': 'cose-priv-hex',
          'history': <Map<String, dynamic>>[
            <String, dynamic>{'password': 'oldPassword1', 'date': 1700000000000},
          ],
          'tags': <String>['#Work', 'work', ' Dev ', ''],
          'customFields': <Map<String, dynamic>>[
            <String, dynamic>{'label': 'PIN', 'value': '007', 'hidden': true},
            <String, dynamic>{'label': 'Region', 'value': 'eu-central', 'hidden': false},
            <String, dynamic>{'label': '__proto__', 'value': 'bad', 'hidden': true},
          ],
        },
      ];

      final protected = await session.protectEntries(entries);
      final p0 = protected.first;

      for (final f in FuinSessionSecurity.secretFields) {
        expect(FuinSessionSecurity.isEncryptedBlob(p0[f]), isTrue, reason: '$f must be encrypted in RAM');
      }
      expect(FuinSessionSecurity.isEncryptedBlob((p0['history'] as List).first['password']), isTrue);
      expect(p0['tags'], <String>['Work', 'Dev']);

      final cf = p0['customFields'] as List<Map<String, dynamic>>;
      expect(cf.length, 2); // __proto__ stripped
      expect(FuinSessionSecurity.isEncryptedBlob(cf[0]['value']), isTrue);
      expect(cf[1]['value'], 'eu-central');

      final unprotected = await session.unprotectEntries(protected);
      final u0 = unprotected.first;
      expect(u0['password'], 'ghp_secretValue123');
      expect(u0['totp'], 'JBSWY3DPEHPK3PXP');
      expect(u0['cardCvv'], '999');
      expect(u0['sshPrivateKey'], '-----BEGIN OPENSSH PRIVATE KEY-----');
      expect((u0['history'] as List).first['password'], 'oldPassword1');
      expect((u0['customFields'] as List).first['value'], '007');

      session.clearSessionKey();
      expect(session.isSessionActive, isFalse);
      expect(await session.memDecrypt(p0['password']), '');
    });
  });

  group('Phase 1 — Recovery Key Service', () {
    test('Generates 128-bit formatted key, seals in SecureStore, rotates & recovers', () async {
      final store = InMemorySecretStore();
      final recovery = FuinRecoveryService(secretStore: store);

      expect(await recovery.hasStoredRecoveryKey(), isFalse);
      final noneResult = await recovery.verifyAndRecoverPassword('0000-0000-0000-0000-0000-0000-0000-0000');
      expect(noneResult.ok, isFalse);
      expect(noneResult.reason, FuinRecoveryFailureReason.none);

      // Seed legacy keys to verify cleanup
      await store.write(FuinRecoveryService.legacyCodeKey, 'OLD-CODE');
      await store.write(FuinRecoveryService.legacyPassKey, 'old-pass');

      final key1 = await recovery.createAndStoreRecoveryKey('Master!123');
      expect(RegExp(r'^([0-9A-F]{4}-){7}[0-9A-F]{4}$').hasMatch(key1), isTrue);
      expect(await recovery.hasStoredRecoveryKey(), isTrue);
      expect(await store.read(FuinRecoveryService.legacyCodeKey), isNull);
      expect(await store.read(FuinRecoveryService.legacyPassKey), isNull);

      // Plaintext password must never be stored directly
      expect(store.snapshot.values.any((v) => v.contains('Master!123')), isFalse);

      // Case-insensitive recovery works
      final okRes = await recovery.verifyAndRecoverPassword('  ${key1.toLowerCase()}  ');
      expect(okRes.ok, isTrue);
      expect(okRes.password, 'Master!123');

      // Wrong key rejected
      final badRes = await recovery.verifyAndRecoverPassword('FFFF-FFFF-FFFF-FFFF-FFFF-FFFF-FFFF-FFFF');
      expect(badRes.ok, isFalse);
      expect(badRes.reason, FuinRecoveryFailureReason.invalid);

      // Rotation invalidates old key
      final key2 = await recovery.createAndStoreRecoveryKey('Master!New456');
      expect((await recovery.verifyAndRecoverPassword(key1)).ok, isFalse);
      final rotRes = await recovery.verifyAndRecoverPassword(key2);
      expect(rotRes.ok, isTrue);
      expect(rotRes.password, 'Master!New456');
    });
  });

  group('Phase 1 — Atomic Storage, Rolling Backups & Wipe', () {
    test('Handles atomic save/load, max 15 backups, path traversal guard, and clearVault()', () async {
      final tempDir = await Directory.systemTemp.createTemp('fuin_flutter_storage_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final store = InMemorySecretStore();
      final storage = FuinVaultStorage(baseDirectory: tempDir, secretStore: store);

      expect(await storage.loadVault(), isNull);

      await storage.saveVault('ciphertext-v1', isNewVault: true);
      expect(await storage.loadVault(), 'ciphertext-v1');

      await storage.saveVault('ciphertext-v2');
      expect(await storage.loadVault(), 'ciphertext-v2');
      expect(File('${tempDir.path}/fuin.enc.bak').existsSync(), isFalse);

      for (var i = 1; i <= 18; i++) {
        await storage.saveVaultBackup('bak-$i', timestampMs: 1700000000000 + i);
      }
      final backups = await storage.getVaultBackups();
      expect(backups.length, FuinVaultStorage.maxBackups);
      expect(backups.first.fileName, 'fuin-backup-1700000000018.enc');
      expect(backups.last.fileName, 'fuin-backup-1700000000004.enc');

      // Blocks path traversal
      expect(await storage.restoreVaultBackup('../fuin.enc'), isFalse);

      // Restores valid backup
      expect(await storage.restoreVaultBackup(backups.last.fileName), isTrue);
      expect(await storage.loadVault(), 'bak-4');

      // Sync state persistence
      await storage.setSyncState(
        const FuinSyncState(
          generation: 7,
          snapshotHash: 'abcdef',
          sessionId: 'sess-1',
          timestamp: 123456,
          hasLocalEdits: true,
        ),
      );
      final syncState = await storage.getSyncState();
      expect(syncState.generation, 7);
      expect(syncState.hasLocalEdits, isTrue);

      await storage.saveSalt('deadbeef');
      expect(await storage.loadSalt(), 'deadbeef');

      await storage.clearVault();
      expect(await storage.loadVault(), isNull);
      expect(await storage.loadSalt(), isNull);
      expect(await storage.getVaultBackups(), isEmpty);
      expect((await storage.getSyncState()).generation, 0);
    });
  });
}
