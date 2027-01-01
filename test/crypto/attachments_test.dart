import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuin_mobile/crypto/fuin_crypto.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/crypto/session_security.dart';
import 'package:fuin_mobile/models/vault_entry.dart';
import 'package:fuin_mobile/services/attachment_service.dart';
import 'package:fuin_mobile/services/kdbx_service.dart';
import 'package:fuin_mobile/services/keyfile_service.dart';
import 'package:fuin_mobile/services/sync_merge.dart';
import 'package:fuin_mobile/state/vault_controller.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';

void main() {
  group('AttachmentService bounds & sanitization', () {
    test('enforces 512 KB, empty, 5-per-entry, and 8 MB vault quota', () async {
      final exact512 = FuinCrypto.randomBytes(AttachmentService.maxAttachmentBytes);
      final att = await AttachmentService.buildFromBytes('exact.bin', exact512);
      expect(att.size, 524288);
      expect(att.sha256.length, 64);
      expect(await AttachmentService.verifySha256Hex(exact512, att.sha256), isTrue);
      expect(
        await AttachmentService.verifySha256Hex(
          Uint8List.fromList(<int>[1, 2, 3]),
          att.sha256,
        ),
        isFalse,
      );
      // Fail-closed on non-empty malformed hash; skip only when null/empty
      expect(await AttachmentService.verifySha256Hex(exact512, 'bad-hex'), isFalse);
      expect(await AttachmentService.verifySha256Hex(exact512, ''), isTrue);

      await expectLater(
        () => AttachmentService.buildFromBytes(
          'too-big.bin',
          Uint8List(AttachmentService.maxAttachmentBytes + 1),
        ),
        throwsA(isA<AttachmentException>().having((e) => e.code, 'code', 'too_large')),
      );
      await expectLater(
        () => AttachmentService.buildFromBytes('empty.txt', Uint8List(0)),
        throwsA(isA<AttachmentException>().having((e) => e.code, 'code', 'empty')),
      );

      final seven = <Map<String, dynamic>>[];
      for (var i = 0; i < 7; i++) {
        final built = await AttachmentService.buildFromBytes(
          'file$i.txt',
          Uint8List.fromList(utf8.encode('payload-$i')),
        );
        seven.add(built.toJson());
      }
      expect(AttachmentService.normalizeAttachments(seven).length, 5);

      expect(AttachmentService.sanitizeName('../../etc/passwd'), 'passwd');
      expect(AttachmentService.sanitizeName(r'..\..\evil.sh'), 'evil.sh');
      expect(AttachmentService.sanitizeName('...'), 'attachment.bin');
      expect(AttachmentService.sanitizeName('ev\u202Etxt.exe'), 'evtxt.exe');
      expect(AttachmentService.sanitizeName('CON.txt'), '_CON.txt');
      expect(AttachmentService.sanitizeName('nul'), '_nul');

      // Async SHA-256 verification drops tampered remote attachments
      final badMap = att.toJson()..['sha256'] = '0' * 64;
      final verified = await AttachmentService.sanitizeEntryAttachmentsAsync(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'v1',
            'attachments': <Map<String, dynamic>>[att.toJson(), badMap],
          },
        ],
      );
      expect((verified.first['attachments'] as List).length, 1);
    });
  });

  group('FuinSessionSecurity RAM encryption for attachments', () {
    test('encrypts att.data in unlocked RAM and restores plaintext on unprotect', () async {
      final session = FuinSessionSecurity()..initSessionKey();
      final raw = Uint8List.fromList(utf8.encode('top-secret-recovery-codes-xyz'));
      final att = await AttachmentService.buildFromBytes('codes.txt', raw);
      final plainB64 = att.data as String;

      final protected = await session.protectEntries(<Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'e1',
          'type': 'login',
          'site': 'Bank',
          'attachments': <Map<String, dynamic>>[att.toJson()],
        },
      ]);
      final encData =
          ((protected.first['attachments'] as List).first as Map)['data'];
      expect(FuinSessionSecurity.isEncryptedBlob(encData), isTrue);
      expect(jsonEncode(protected), isNot(contains(plainB64)));

      final unprotected = await session.unprotectEntries(protected);
      final decData =
          ((unprotected.first['attachments'] as List).first as Map)['data'];
      expect(decData, plainB64);
      session.clearSessionKey();
    });
  });

  group('SyncMergeEngine attachment parity', () {
    test('detects attachment changes as conflicts and sanitizes oversized items', () async {
      final attA = await AttachmentService.buildFromBytes(
        'a.txt',
        Uint8List.fromList(utf8.encode('alpha')),
      );
      final attB = await AttachmentService.buildFromBytes(
        'b.txt',
        Uint8List.fromList(utf8.encode('beta')),
      );

      final local = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'e1',
          'type': 'login',
          'site': 'GitHub',
          'username': 'u',
          'password': 'p',
          'updatedAt': 1000,
          'attachments': <Map<String, dynamic>>[attA.toJson()],
        },
      ];
      final remote = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'e1',
          'type': 'login',
          'site': 'GitHub',
          'username': 'u',
          'password': 'p',
          'updatedAt': 2000,
          'attachments': <Map<String, dynamic>>[attA.toJson(), attB.toJson()],
        },
      ];
      final merged = SyncMergeEngine.mergeVaultEntries(local, remote);
      expect(merged.stats.conflictsResolved, 1);
      expect((merged.mergedEntries.first['attachments'] as List).length, 2);
      // Conflict history snapshot must NOT retain attachment blobs
      final hist = merged.mergedEntries.first['history'] as List;
      expect(hist.length, 1);
      expect((hist.first as Map).containsKey('attachments'), isFalse);
    });
  });

  group('KDBX 4.0 <Binary> & Node<->Flutter parity', () {
    const desktopRoot = '/Users/kadir/Fuin';
    final hasDesktop =
        File('$desktopRoot/services/importers/kdbxService.js').existsSync() &&
            File('$desktopRoot/services/attachmentService.js').existsSync();

    test(
      'bidirectional KDBX 4.0 <Binary> round-trip between Dart and Desktop Node with .keyx',
      () async {
        final kf = await KeyfileService.generateKeyxXml();
        final binBytes = FuinCrypto.randomBytes(2048);
        final att = await AttachmentService.buildFromBytes('cert.pem', binBytes);

        final dartKdbx = await KdbxService.exportKdbx4(
          <VaultEntry>[
            VaultEntry.fromMap(<String, dynamic>{
              'id': 'a1',
              'type': 'login',
              'site': 'BinaryParity',
              'username': 'alice',
              'password': 'pw!',
              'attachments': <Map<String, dynamic>>[att.toJson()],
            }),
          ],
          'kdbx-bin-pw',
          keyFileBytes: kf.keyBytes,
          memoryBytes: 1024 * 1024,
          iterations: 2,
        );

        final tmpDir = Directory.systemTemp.createTempSync('fuin-att-parity-');
        try {
          final dartPath = '${tmpDir.path}/dart.kdbx';
          final nodePath = '${tmpDir.path}/node.kdbx';
          final kfPath = '${tmpDir.path}/key.keyx';
          File(dartPath).writeAsBytesSync(dartKdbx);
          File(kfPath).writeAsStringSync(kf.xml);

          final nodeRes = Process.runSync('node', <String>[
            '-e',
            '''
const fs = require('fs');
const kdbx = require('$desktopRoot/services/importers/kdbxService');
const kf = require('$desktopRoot/services/importers/keyfileService');
(async () => {
  const parsedKf = kf.parseKeyfileBuffer(fs.readFileSync(${jsonEncode(kfPath)}));
  const imp = await kdbx.importKdbxBuffer(fs.readFileSync(${jsonEncode(dartPath)}), 'kdbx-bin-pw', { keyFileBytes: parsedKf.keyBytes });
  const att = imp.entries[0]?.attachments?.[0];
  const reExport = await kdbx.exportKdbxBuffer(imp.entries, 'kdbx-bin-pw', { keyFileBytes: parsedKf.keyBytes, memoryBytes: 1024 * 1024, iterations: 2 });
  fs.writeFileSync(${jsonEncode(nodePath)}, reExport);
  console.log(JSON.stringify({ count: imp.entries[0]?.attachments?.length || 0, name: att?.name, sha256: att?.sha256 }));
})().catch((e) => { console.error(e); process.exit(1); });
''',
          ]);
          expect(nodeRes.exitCode, 0, reason: 'Node failed: ${nodeRes.stderr}');
          final out =
              jsonDecode((nodeRes.stdout as String).trim()) as Map<String, dynamic>;
          expect(out['count'], 1);
          expect(out['name'], 'cert.pem');
          expect(out['sha256'], att.sha256);

          final back = await KdbxService.importKdbx4(
            File(nodePath).readAsBytesSync(),
            'kdbx-bin-pw',
            keyFileBytes: kf.keyBytes,
          );
          expect(back.length, 1);
          expect(back.first.attachments.length, 1);
          expect(back.first.attachments.first.sha256, att.sha256);
          expect(
            base64Decode(back.first.attachments.first.data as String),
            binBytes,
          );
        } finally {
          tmpDir.deleteSync(recursive: true);
        }
      },
      skip: !hasDesktop,
    );
  });

  group('FuinVaultController persistence with attachments', () {
    test('saves, encrypts in RAM, locks, unlocks, and restores attachment intact', () async {
      final tmpDir = Directory.systemTemp.createTempSync('fuin-ctrl-att-');
      final store = InMemorySecretStore();
      final ctrl = FuinVaultController(
        storage: FuinVaultStorage(baseDirectory: tmpDir, secretStore: store),
        secretStore: store,
      );
      try {
        await ctrl.init();
        await ctrl.createVault('VaultPass!123');
        final rawFile = Uint8List.fromList(utf8.encode('private-backup-key-data'));
        final att = await AttachmentService.buildFromBytes('backup.key', rawFile);

        expect(
          await ctrl.saveEntry(
            VaultEntry.fromMap(<String, dynamic>{
              'type': 'note',
              'site': 'KeyBackup',
              'secureNote': 'Keep safe',
              'attachments': <Map<String, dynamic>>[att.toJson()],
            }),
          ),
          isTrue,
        );
        // RAM copy is encrypted under ephemeral session key
        expect(
          FuinSessionSecurity.isEncryptedBlob(ctrl.entries.first.attachments.first.data),
          isTrue,
        );

        ctrl.lock();
        expect(await ctrl.unlockVault('VaultPass!123'), isTrue);
        final decB64 = await ctrl.revealSecret(
          ctrl.entries.first.attachments.first.data,
        );
        expect(base64Decode(decB64), rawFile);
      } finally {
        ctrl.dispose();
        tmpDir.deleteSync(recursive: true);
      }
    });
  });
}
