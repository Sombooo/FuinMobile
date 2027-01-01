import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'fuin_crypto.dart';

/// Ephemeral RAM-level AES-256-GCM protection for sensitive entry secrets while
/// the vault is unlocked. Matches `src/services/sessionSecurity.js` semantics.
class FuinSessionSecurity {
  static const List<String> secretFields = <String>[
    'password',
    'totp',
    'cardNumber',
    'cardCvv',
    'cardPin',
    'secureNote',
    'sshPrivateKey',
    'passkeyPrivateKey',
  ];

  static final RegExp _controlCharsRe = RegExp(r'[\u0000-\u001f\u007f]');
  static final RegExp _leadingHashesRe = RegExp(r'^#+');
  static final AesGcm _aesGcm = AesGcm.with256bits();

  Uint8List? _sessionKey;

  bool get isSessionActive => _sessionKey != null && _sessionKey!.length == 32;

  void initSessionKey() {
    clearSessionKey();
    _sessionKey = FuinCrypto.randomBytes(32);
  }

  void clearSessionKey() {
    FuinCrypto.zeroize(_sessionKey);
    _sessionKey = null;
  }

  static bool isEncryptedBlob(dynamic value) {
    return value is Map &&
        value['iv'] is String &&
        value['tag'] is String &&
        value['data'] is String;
  }

  Future<dynamic> memEncrypt(dynamic value) async {
    if (value == null || value == '') return '';
    if (value is Map) {
      if (isEncryptedBlob(value)) {
        if (_sessionKey != null) {
          final plain = await memDecrypt(value);
          if (plain.isEmpty) return '';
          value = plain;
        } else {
          return Map<String, dynamic>.from(value);
        }
      } else {
        return '';
      }
    }

    if (_sessionKey == null) return value.toString();

    final str = value.toString();
    final iv = FuinCrypto.randomBytes(12);
    final plainBytes = Uint8List.fromList(utf8.encode(str));

    try {
      final box = await _aesGcm.encrypt(
        plainBytes,
        secretKey: SecretKey(_sessionKey!),
        nonce: iv,
      );
      return <String, String>{
        'iv': FuinCrypto.bytesToHex(iv),
        'tag': FuinCrypto.bytesToHex(box.mac.bytes),
        'data': FuinCrypto.bytesToHex(box.cipherText),
      };
    } finally {
      FuinCrypto.zeroize(plainBytes);
      FuinCrypto.zeroize(iv);
    }
  }

  Future<String> memDecrypt(dynamic encObj) async {
    if (encObj == null) return '';
    if (encObj is String) return encObj;
    if (_sessionKey == null || !isEncryptedBlob(encObj)) return '';

    Uint8List? decBuf;
    try {
      final map = encObj as Map;
      final iv = FuinCrypto.hexToBytes(map['iv'] as String);
      final tag = FuinCrypto.hexToBytes(map['tag'] as String);
      final ciphertext = FuinCrypto.hexToBytes(map['data'] as String);

      final clear = await _aesGcm.decrypt(
        SecretBox(ciphertext, nonce: iv, mac: Mac(tag)),
        secretKey: SecretKey(_sessionKey!),
      );
      decBuf = Uint8List.fromList(clear);
      return utf8.decode(decBuf);
    } catch (_) {
      return '';
    } finally {
      FuinCrypto.zeroize(decBuf);
    }
  }

  static List<String> normalizeTags(dynamic raw) {
    final Iterable<dynamic> list;
    if (raw is List) {
      list = raw;
    } else if (raw is String) {
      list = raw.split(RegExp(r'[,;]'));
    } else {
      return <String>[];
    }

    final seen = <String>{};
    final out = <String>[];
    for (final item in list) {
      if (item is! String) continue;
      var cleaned = item
          .replaceFirst(_leadingHashesRe, '')
          .replaceAll(_controlCharsRe, '')
          .trim();
      if (cleaned.length > 32) {
        cleaned = cleaned.substring(0, 32);
      }
      if (cleaned.isEmpty) continue;
      final lower = cleaned.toLowerCase();
      if (seen.contains(lower)) continue;
      seen.add(lower);
      out.add(cleaned);
      if (out.length >= 15) break;
    }
    return out;
  }

  static List<Map<String, dynamic>> normalizeCustomFields(dynamic raw) {
    if (raw is! List) return <Map<String, dynamic>>[];
    final out = <Map<String, dynamic>>[];
    for (final f in raw) {
      if (f is! Map) continue;
      var label = f['label'] is String
          ? (f['label'] as String).replaceAll(_controlCharsRe, '').trim()
          : '';
      if (label.length > 64) {
        label = label.substring(0, 64);
      }
      if (label.isEmpty ||
          label == '__proto__' ||
          label == 'constructor' ||
          label == 'prototype') {
        continue;
      }
      final hidden = f['hidden'] == true;
      final val = f['value'] ?? '';
      out.add(<String, dynamic>{
        'label': label,
        'value': val,
        'hidden': hidden,
      });
      if (out.length >= 20) break;
    }
    return out;
  }

  dynamic _scrubLegacyArtifact(String field, dynamic val) {
    return field != 'password' && val == '[object Object]' ? '' : val;
  }

  Future<Map<String, dynamic>> _transformRecordSecrets(
    Map<String, dynamic> record,
    Future<dynamic> Function(dynamic) fn, {
    required bool isHistory,
  }) async {
    final updated = <String, dynamic>{};
    for (final field in secretFields) {
      final alwaysInclude =
          (field == 'password' && !isHistory) ||
          (field == 'totp' && !isHistory) ||
          (isHistory && field == 'password');
      if (alwaysInclude || record.containsKey(field)) {
        final raw = record[field];
        final preClean = raw is String ? _scrubLegacyArtifact(field, raw) : raw;
        final transformed = await fn(preClean);
        updated[field] = transformed is String
            ? _scrubLegacyArtifact(field, transformed)
            : transformed;
      }
    }
    return updated;
  }

  Future<List<Map<String, dynamic>>> _transformCustomFields(
    dynamic fields,
    Future<dynamic> Function(dynamic) fn,
  ) async {
    final clean = normalizeCustomFields(fields);
    final result = <Map<String, dynamic>>[];
    for (final f in clean) {
      if (f['hidden'] != true) {
        final rawVal = f['value'];
        final plain = rawVal is String
            ? rawVal
            : (rawVal != null && rawVal != '' ? await memDecrypt(rawVal) : '');
        result.add(<String, dynamic>{
          'label': f['label'],
          'value': plain,
          'hidden': false,
        });
      } else {
        final raw = f['value'] is String
            ? _scrubLegacyArtifact('password', f['value'])
            : f['value'];
        result.add(<String, dynamic>{
          'label': f['label'],
          'value': await fn(raw),
          'hidden': true,
        });
      }
    }
    return result;
  }

  Future<List<Map<String, dynamic>>> _transformAttachments(
    dynamic raw,
    Future<dynamic> Function(dynamic) fn,
  ) async {
    if (raw is! List) return <Map<String, dynamic>>[];
    final out = <Map<String, dynamic>>[];
    for (final item in raw.take(5)) {
      if (item is! Map) continue;
      final dataRaw = item['data'];
      if (dataRaw == null || dataRaw == '') continue;
      final converted = await fn(dataRaw);
      if (converted == null || converted == '') continue;
      out.add(<String, dynamic>{
        'id': (item['id'] ?? '').toString(),
        'name': (item['name'] ?? 'attachment.bin').toString(),
        'mime': (item['mime'] ?? 'application/octet-stream').toString(),
        'size': (item['size'] as num?)?.toInt() ?? 0,
        'sha256': (item['sha256'] ?? '').toString(),
        'addedAt': (item['addedAt'] as num?)?.toInt() ?? 0,
        'data': converted,
      });
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> _transformEntries(
    List<Map<String, dynamic>> entries,
    Future<dynamic> Function(dynamic) fn,
  ) async {
    final out = <Map<String, dynamic>>[];
    for (final entry in entries) {
      final copy = Map<String, dynamic>.from(entry);
      final updatedSecrets = await _transformRecordSecrets(
        entry,
        fn,
        isHistory: false,
      );
      copy.addAll(updatedSecrets);

      if (entry['history'] is List) {
        final nextHistory = <Map<String, dynamic>>[];
        for (final h in entry['history'] as List) {
          if (h is Map) {
            final hMap = Map<String, dynamic>.from(h);
            hMap.addAll(
              await _transformRecordSecrets(hMap, fn, isHistory: true),
            );
            if (hMap['attachments'] is List) {
              hMap['attachments'] =
                  await _transformAttachments(hMap['attachments'], fn);
            }
            nextHistory.add(hMap);
          }
        }
        copy['history'] = nextHistory;
      } else {
        copy['history'] = <Map<String, dynamic>>[];
      }

      if (entry.containsKey('tags')) {
        copy['tags'] = normalizeTags(entry['tags']);
      }
      if (entry['customFields'] is List) {
        copy['customFields'] =
            await _transformCustomFields(entry['customFields'], fn);
      }
      if (entry['attachments'] is List) {
        copy['attachments'] =
            await _transformAttachments(entry['attachments'], fn);
      }

      out.add(copy);
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> protectEntries(
    List<Map<String, dynamic>> entries,
  ) {
    return _transformEntries(entries, memEncrypt);
  }

  Future<List<Map<String, dynamic>>> unprotectEntries(
    List<Map<String, dynamic>> entries,
  ) {
    return _transformEntries(entries, memDecrypt);
  }
}
