import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuin_mobile/services/one_pux_importer.dart';
import 'package:fuin_mobile/services/totp_engine.dart';
import 'package:fuin_mobile/services/vault_importer.dart';

Uint8List _buildTestZip(
  List<({
    String name,
    Uint8List data,
    int method,
    bool encrypted,
    bool dataDescriptor,
    bool corruptCrc,
  })> entries,
) {
  final localParts = BytesBuilder(copy: false);
  final centralParts = BytesBuilder(copy: false);
  var offset = 0;

  for (final e in entries) {
    final nameBytes = Uint8List.fromList(utf8.encode(e.name));
    final payload = e.method == 8
        ? Uint8List.fromList(ZLibEncoder(raw: true).convert(e.data))
        : e.data;
    final realCrc = OnePuxImporter.crc32(e.data);
    final cdCrc = e.corruptCrc ? (realCrc ^ 0xffffffff) & 0xffffffff : realCrc;
    var flags = 0x0800;
    if (e.encrypted) flags |= 0x01;
    if (e.dataDescriptor) flags |= 0x08;

    final lfh = ByteData(30);
    lfh.setUint32(0, 0x04034b50, Endian.little);
    lfh.setUint16(4, 20, Endian.little);
    lfh.setUint16(6, flags, Endian.little);
    lfh.setUint16(8, e.method, Endian.little);
    lfh.setUint32(14, e.dataDescriptor ? 0 : cdCrc, Endian.little);
    lfh.setUint32(18, e.dataDescriptor ? 0 : payload.length, Endian.little);
    lfh.setUint32(22, e.dataDescriptor ? 0 : e.data.length, Endian.little);
    lfh.setUint16(26, nameBytes.length, Endian.little);

    localParts.add(lfh.buffer.asUint8List());
    localParts.add(nameBytes);
    localParts.add(payload);
    var localLen = 30 + nameBytes.length + payload.length;

    if (e.dataDescriptor) {
      final dd = ByteData(16);
      dd.setUint32(0, 0x08074b50, Endian.little);
      dd.setUint32(4, cdCrc, Endian.little);
      dd.setUint32(8, payload.length, Endian.little);
      dd.setUint32(12, e.data.length, Endian.little);
      localParts.add(dd.buffer.asUint8List());
      localLen += 16;
    }

    final cdh = ByteData(46);
    cdh.setUint32(0, 0x02014b50, Endian.little);
    cdh.setUint16(4, 20, Endian.little);
    cdh.setUint16(6, 20, Endian.little);
    cdh.setUint16(8, flags, Endian.little);
    cdh.setUint16(10, e.method, Endian.little);
    cdh.setUint32(16, cdCrc, Endian.little);
    cdh.setUint32(20, payload.length, Endian.little);
    cdh.setUint32(24, e.data.length, Endian.little);
    cdh.setUint16(28, nameBytes.length, Endian.little);
    cdh.setUint32(42, offset, Endian.little);

    centralParts.add(cdh.buffer.asUint8List());
    centralParts.add(nameBytes);
    offset += localLen;
  }

  final cdBytes = centralParts.toBytes();
  final eocd = ByteData(22);
  eocd.setUint32(0, 0x06054b50, Endian.little);
  eocd.setUint16(8, entries.length, Endian.little);
  eocd.setUint16(10, entries.length, Endian.little);
  eocd.setUint32(12, cdBytes.length, Endian.little);
  eocd.setUint32(16, offset, Endian.little);

  final out = BytesBuilder(copy: false);
  out.add(localParts.toBytes());
  out.add(cdBytes);
  out.add(eocd.buffer.asUint8List());
  return out.toBytes();
}

Map<String, dynamic> _sampleExportData() => <String, dynamic>{
      'accounts': <Map<String, dynamic>>[
        <String, dynamic>{
          'attrs': <String, dynamic>{'uuid': 'acc-1', 'name': 'Personal'},
          'vaults': <Map<String, dynamic>>[
            <String, dynamic>{
              'attrs': <String, dynamic>{'uuid': 'v-1', 'name': 'Work'},
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'uuid': 'i-login',
                  'categoryUuid': '001',
                  'state': 'active',
                  'favIndex': 1,
                  'createdAt': 1700000000,
                  'updatedAt': 1700001000,
                  'overview': <String, dynamic>{
                    'title': 'GitHub',
                    'url': 'https://github.com/login',
                    'tags': <String>['dev', 'critical'],
                  },
                  'details': <String, dynamic>{
                    'notesPlain': 'Work GitHub',
                    'loginFields': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'designation': 'username',
                        'value': 'alice-dev',
                        'fieldType': 'T',
                      },
                      <String, dynamic>{
                        'designation': 'password',
                        'value': '  Spaced!Pw99  ',
                        'fieldType': 'P',
                      },
                    ],
                    'passwordHistory': <Map<String, dynamic>>[
                      for (var i = 1; i <= 6; i++)
                        <String, dynamic>{
                          'value': 'old$i',
                          'time': 1690000000 + i,
                        },
                    ],
                    'sections': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'title': 'Extra',
                        'fields': <Map<String, dynamic>>[
                          <String, dynamic>{
                            'id': 'otp',
                            'title': 'OTP',
                            'value': <String, dynamic>{
                              'totp':
                                  'otpauth://totp/GitHub:alice?secret=JBSWY3DPEHPK3PXP',
                            },
                          },
                          <String, dynamic>{
                            'id': 'pin',
                            'title': 'Support PIN',
                            'value': <String, dynamic>{'concealed': '9876'},
                          },
                          <String, dynamic>{
                            'id': 'doc',
                            'title': 'Recovery',
                            'value': <String, dynamic>{
                              'file': <String, dynamic>{
                                'documentId': 'docSmall',
                                'fileName': 'recovery.txt',
                              },
                            },
                          },
                        ],
                      },
                    ],
                  },
                },
                <String, dynamic>{
                  'uuid': 'i-card',
                  'categoryUuid': '002',
                  'state': 'active',
                  'overview': <String, dynamic>{'title': 'Corp Card'},
                  'details': <String, dynamic>{
                    'sections': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'title': 'Card',
                        'fields': <Map<String, dynamic>>[
                          <String, dynamic>{
                            'id': 'cardholder',
                            'title': 'cardholder name',
                            'value': <String, dynamic>{'string': 'Alice Dev'},
                          },
                          <String, dynamic>{
                            'id': 'ccnum',
                            'title': 'number',
                            'value': <String, dynamic>{
                              'creditCardNumber': '5412 3456 7890 1234',
                            },
                          },
                          <String, dynamic>{
                            'id': 'expiry',
                            'title': 'expiry date',
                            'value': <String, dynamic>{'monthYear': 202812},
                          },
                          <String, dynamic>{
                            'id': 'cvv',
                            'title': 'verification number',
                            'value': <String, dynamic>{'concealed': '456'},
                          },
                          <String, dynamic>{
                            'id': 'type',
                            'title': 'type',
                            'value': <String, dynamic>{'creditCardType': 'mc'},
                          },
                        ],
                      },
                    ],
                  },
                },
                <String, dynamic>{
                  'uuid': 'i-note',
                  'categoryUuid': '003',
                  'state': 'active',
                  'overview': <String, dynamic>{'title': 'Wi-Fi Info'},
                  'details': <String, dynamic>{'notesPlain': 'WarmDark2026'},
                },
                <String, dynamic>{
                  'uuid': 'i-trashed',
                  'categoryUuid': '001',
                  'state': 'trashed',
                  'overview': <String, dynamic>{'title': 'Deleted'},
                  'details': <String, dynamic>{
                    'loginFields': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'designation': 'password',
                        'value': 'gone',
                      },
                    ],
                  },
                },
              ],
            },
          ],
        },
      ],
    };

void main() {
  test('OnePuxImporter parses STORE, DEFLATE, data-descriptor, cards, notes, TOTP, history, and attachments', () async {
    final attBytes = Uint8List.fromList(utf8.encode('recovery-code-12345'));
    final zip = _buildTestZip([
      (
        name: 'export.attributes',
        data: Uint8List.fromList(utf8.encode('{"version":3}')),
        method: 0,
        encrypted: false,
        dataDescriptor: false,
        corruptCrc: false,
      ),
      (
        name: 'export.data',
        data: Uint8List.fromList(utf8.encode(jsonEncode(_sampleExportData()))),
        method: 8,
        encrypted: false,
        dataDescriptor: true,
        corruptCrc: false,
      ),
      (
        name: 'files/docSmall___recovery.txt',
        data: attBytes,
        method: 8,
        encrypted: false,
        dataDescriptor: true,
        corruptCrc: false,
      ),
    ]);

    expect(OnePuxImporter.looksLikeZip(zip), isTrue);
    final res = await OnePuxImporter.importFromBytes(zip);
    expect(res.format, '1password_1pux');
    expect(res.entries.length, 3);
    expect(res.skippedCount, 1);

    final login = res.entries.firstWhere((e) => e.site == 'GitHub');
    expect(login.username, 'alice-dev');
    expect(login.password, '  Spaced!Pw99  ');
    expect(login.fav, isTrue);
    expect(login.category, 'Work');
    expect(login.history.length, 5);
    expect(login.history.first.password, 'old6');
    expect(login.customFields.first.label, 'Support PIN');
    expect(login.customFields.first.hidden, isTrue);
    expect(login.attachments.length, 1);
    expect(login.attachments.first.name, 'recovery.txt');

    final card = res.entries.firstWhere((e) => e.site == 'Corp Card');
    expect(card.isCard, isTrue);
    expect(card.cardExpiry, '12/28');
    expect(card.cardBrand, 'Mastercard');
    expect(card.cardLastFour, '1234');

    final note = res.entries.firstWhere((e) => e.site == 'Wi-Fi Info');
    expect(note.isNote, isTrue);
    expect(note.secureNote, 'WarmDark2026');

    final dup = await OnePuxImporter.importFromBytes(
      zip,
      existingEntries: res.entries,
    );
    expect(dup.entries, isEmpty);
  });

  test('OnePuxImporter rejects encrypted, traversal, and corrupt-CRC archives', () async {
    final encZip = _buildTestZip([
      (
        name: 'export.data',
        data: Uint8List.fromList(utf8.encode('{}')),
        method: 0,
        encrypted: true,
        dataDescriptor: false,
        corruptCrc: false,
      ),
    ]);
    await expectLater(
      () => OnePuxImporter.importFromBytes(encZip),
      throwsA(isA<VaultImportException>()),
    );

    final travZip = _buildTestZip([
      (
        name: '../export.data',
        data: Uint8List.fromList(utf8.encode('{}')),
        method: 0,
        encrypted: false,
        dataDescriptor: false,
        corruptCrc: false,
      ),
    ]);
    await expectLater(
      () => OnePuxImporter.importFromBytes(travZip),
      throwsA(isA<VaultImportException>()),
    );

    final badCrc = _buildTestZip([
      (
        name: 'export.data',
        data: Uint8List.fromList(utf8.encode('{"accounts":[]}')),
        method: 0,
        encrypted: false,
        dataDescriptor: false,
        corruptCrc: true,
      ),
    ]);
    await expectLater(
      () => OnePuxImporter.importFromBytes(badCrc),
      throwsA(isA<VaultImportException>()),
    );

    final bigData = Uint8List(4096);
    final bombZip = _buildTestZip([
      (
        name: 'export.data',
        data: bigData,
        method: 8,
        encrypted: false,
        dataDescriptor: false,
        corruptCrc: false,
      ),
    ]);
    await expectLater(
      () => OnePuxImporter.importFromBytes(bombZip, maxExportBytes: 256),
      throwsA(isA<VaultImportException>()),
    );

    final dupZip = _buildTestZip([
      (
        name: 'export.data',
        data: Uint8List.fromList(utf8.encode('{"accounts":[]}')),
        method: 0,
        encrypted: false,
        dataDescriptor: false,
        corruptCrc: false,
      ),
      (
        name: 'export.data',
        data: Uint8List.fromList(utf8.encode('{"accounts":[]}')),
        method: 0,
        encrypted: false,
        dataDescriptor: false,
        corruptCrc: false,
      ),
    ]);
    await expectLater(
      () => OnePuxImporter.importFromBytes(dupZip),
      throwsA(isA<VaultImportException>()),
    );
  });

  test('VaultImporter detects Apple Passwords CSV and parses label-less otpauth:// URI', () {
    const csv = 'Title,URL,Username,Password,Notes,OTPAuth\r\n'
        'GitHub,https://github.com,alice,  MacPass!99  ,Work,otpauth://totp?secret=JBSWY3DPEHPK3PXP&algorithm=SHA1&digits=6&period=30\r\n';
    expect(VaultImporter.detectFormat(csv), 'apple_passwords_csv');
    final res = VaultImporter.importFromText(csv);
    expect(res.format, 'apple_passwords_csv');
    expect(res.entries.length, 1);
    expect(res.entries.first.password, '  MacPass!99  ');
    final otp = TotpEngine.parseOtpAuthUri(res.entries.first.totp);
    expect(otp.valid, isTrue);
    expect(otp.secret, 'JBSWY3DPEHPK3PXP');

    const op8 = 'Title,Url,Username,Password,OTPAuth,Favorite,Archived,Tags,Notes\r\n'
        'GitLab,https://gitlab.com,dev,Pw!1,,true,false,work,note\r\n';
    expect(VaultImporter.detectFormat(op8), '1password_csv');
  });

  test('VaultImporter detects raw 1password_1pux_json export.data', () {
    final raw = jsonEncode(_sampleExportData());
    expect(VaultImporter.detectFormat(raw), '1password_1pux_json');
  });
}
