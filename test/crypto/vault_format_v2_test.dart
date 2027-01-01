import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuin_mobile/crypto/fuin_crypto.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/crypto/vault_format_v2.dart';
import 'package:fuin_mobile/models/vault_entry.dart';
import 'package:fuin_mobile/state/vault_controller.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';

void main() {
  group('VaultFormatV2', () {
    test('canonical AAD matches Desktop specification byte-for-byte', () {
      final salt = Uint8List.fromList(List<int>.generate(32, (i) => i));
      final saltB64 = base64Encode(salt);
      final kdf = VaultV2KdfParams(
        m: 131072,
        t: 4,
        p: 1,
        saltB64: saltB64,
        saltBytes: salt,
      );
      final aad = utf8.decode(VaultFormatV2.buildAad(kdf, keyfile: false));
      expect(
        aad,
        'FUIN-VAULT-V2|argon2id|m=131072|t=4|p=1|kf=0|salt=$saltB64',
      );
      final aadKf = utf8.decode(VaultFormatV2.buildAad(kdf, keyfile: true));
      expect(
        aadKf,
        'FUIN-VAULT-V2|argon2id|m=131072|t=4|p=1|kf=1|salt=$saltB64',
      );
    });

    test('roundtrip encrypt/decrypt and tamper rejection', () async {
      final pw = Uint8List.fromList(utf8.encode('correct-horse-battery-staple'));
      const plaintext = '{"type":"fuin/vault","entries":[{"id":"1","site":"example.com"}]}';

      final env = await VaultFormatV2.createEnvelopeBytes(
        plaintext,
        pw,
        m: VaultFormatV2.minMemoryKiB,
        t: VaultFormatV2.minTimeCost,
        p: 1,
      );
      expect(VaultFormatV2.isVaultV2Envelope(env), isTrue);

      final decrypted = await VaultFormatV2.decryptEnvelopeBytes(env, pw);
      expect(decrypted, plaintext);

      // Backup helper auto-detects v2 envelopes
      final viaBackup = await FuinCrypto.decryptFuinBackup(env, 'correct-horse-battery-staple');
      expect(viaBackup, plaintext);

      // Tampering KDF header parameter (t: 3 -> 4) must fail AAD check
      final map = jsonDecode(env) as Map<String, dynamic>;
      (map['kdf'] as Map<String, dynamic>)['t'] = 4;
      expect(
        () => VaultFormatV2.decryptEnvelopeBytes(jsonEncode(map), pw),
        throwsA(anything),
      );
    });

    test('rejects KDF parameters below floor or above cap', () {
      expect(
        () => VaultFormatV2.validateKdfBounds(32768, 3, 1),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => VaultFormatV2.validateKdfBounds(2 * 1024 * 1024, 3, 1),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => VaultFormatV2.validateKdfBounds(65536, 2, 1),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => VaultFormatV2.validateKdfBounds(65536, 25, 1),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => VaultFormatV2.validateKdfBounds(65536, 3, 9),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects wrong keyfile flag requirement', () async {
      final pw = Uint8List.fromList(utf8.encode('pw-with-keyfile'));
      final env = await VaultFormatV2.createEnvelopeBytes(
        '{"type":"fuin/vault","entries":[]}',
        pw,
        keyfile: true,
      );
      expect(
        () => VaultFormatV2.decryptEnvelopeBytes(env, pw, hasKeyfile: false),
        throwsA(isA<FormatException>()),
      );
    });

    test('VaultController calibrateArgon2id & applyArgon2idKdf upgrade lifecycle', () async {
      final tmpDir = Directory.systemTemp.createTempSync('fuin-ctrl-kdf-');
      final store = InMemorySecretStore();
      final storage = FuinVaultStorage(baseDirectory: tmpDir, secretStore: store);
      final ctrl = FuinVaultController(storage: storage, secretStore: store);

      try {
        await ctrl.init();
        await ctrl.createVault('MasterPass!2027');
        expect(ctrl.vaultFormat, 'v1');

        final cal = await ctrl.calibrateArgon2id(targetMs: 500);
        expect(cal.m, greaterThanOrEqualTo(VaultFormatV2.minMemoryKiB));
        expect(cal.m, lessThanOrEqualTo(VaultFormatV2.maxMemoryKiB));
        expect(cal.t, greaterThanOrEqualTo(VaultFormatV2.minTimeCost));
        expect(cal.t, lessThanOrEqualTo(VaultFormatV2.maxTimeCost));

        // Wrong password must fail and leave vault format unchanged
        final bad = await ctrl.applyArgon2idKdf(
          currentPassword: 'WrongPassword!',
          memoryKiB: VaultFormatV2.minMemoryKiB,
          iterations: VaultFormatV2.minTimeCost,
          parallelism: 1,
        );
        expect(bad, isFalse);
        expect(ctrl.vaultFormat, 'v1');

        // Valid password upgrades vault on disk to v2
        final ok = await ctrl.applyArgon2idKdf(
          currentPassword: 'MasterPass!2027',
          memoryKiB: VaultFormatV2.minMemoryKiB,
          iterations: VaultFormatV2.minTimeCost,
          parallelism: 1,
        );
        expect(ok, isTrue);
        expect(ctrl.vaultFormat, 'v2');
        final onDisk = await storage.loadVault();
        expect(onDisk != null && VaultFormatV2.isVaultV2Envelope(onDisk), isTrue);

        // Subsequent save preserves v2 format
        await ctrl.saveEntry(VaultEntry.fromMap(<String, dynamic>{
          'id': 'entry-v2-1',
          'type': 'login',
          'site': 'example.org',
          'username': 'alice',
          'password': 'secret-value-42',
        }));
        final afterEdit = await storage.loadVault();
        expect(afterEdit != null && VaultFormatV2.isVaultV2Envelope(afterEdit), isTrue);

        // Lock & unlock populates v2 params from envelope
        ctrl.lock();
        expect(ctrl.vaultFormat, 'v1');
        final unlocked = await ctrl.unlockVault('MasterPass!2027');
        expect(unlocked, isTrue);
        expect(ctrl.vaultFormat, 'v2');
        expect(ctrl.activeKdfMemoryKiB, VaultFormatV2.minMemoryKiB);
        expect(ctrl.activeKdfIterations, VaultFormatV2.minTimeCost);
        expect(ctrl.entries.length, 1);
      } finally {
        ctrl.dispose();
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      }
    });
  });
}
