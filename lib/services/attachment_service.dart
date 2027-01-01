import 'dart:convert';
import 'dart:typed_data';

import '../crypto/fuin_crypto.dart';

class VaultAttachment {
  const VaultAttachment({
    required this.id,
    required this.name,
    required this.mime,
    required this.size,
    required this.sha256,
    required this.addedAt,
    required this.data,
  });

  factory VaultAttachment.fromJson(Map<String, dynamic> json) {
    return VaultAttachment(
      id: (json['id'] ?? '').toString(),
      name: AttachmentService.sanitizeName(json['name']),
      mime: AttachmentService.sanitizeMime(
        json['mime'],
        AttachmentService.sanitizeName(json['name']),
      ),
      size: (json['size'] as num?)?.toInt() ?? 0,
      sha256: (json['sha256'] ?? '').toString(),
      addedAt: (json['addedAt'] as num?)?.toInt() ?? 0,
      data: json['data'] ?? '',
    );
  }

  final String id;
  final String name;
  final String mime;
  final int size;
  final String sha256;
  final int addedAt;
  final dynamic data; // Base64 String on disk; AES-GCM Map in unlocked RAM.

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'mime': mime,
        'size': size,
        'sha256': sha256,
        'addedAt': addedAt,
        'data': data,
      };
}

class AttachmentException implements Exception {
  const AttachmentException(this.message, {this.code = 'attachment_error'});

  final String message;
  final String code;

  @override
  String toString() => message;
}

/// Shared encrypted file attachment rules & sanitizer.
///
/// Exact 1:1 parity with Desktop `services/attachmentService.js`:
///   - Max single attachment: 512 KB (524,288 bytes)
///   - Max attachments per entry: 5
///   - Max total attachments per vault: 8 MB (8,388,608 bytes)
class AttachmentService {
  AttachmentService._();

  static const int maxAttachmentBytes = 512 * 1024;
  static const int maxAttachmentsPerEntry = 5;
  static const int maxVaultAttachmentBytes = 8 * 1024 * 1024;
  static const int maxAttachmentNameLen = 128;

  static final RegExp _controlCharsRe =
      RegExp(r'[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]');
  static final RegExp _winReservedNameRe = RegExp(
    r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
    caseSensitive: false,
  );
  static final RegExp _multiDotRe = RegExp(r'\.\.+');
  static final RegExp _leadingDotsRe = RegExp(r'^\.+');
  static final RegExp _base64Re = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');
  static final RegExp _sha256Re = RegExp(r'^[0-9a-fA-F]{64}$');
  static final RegExp _mimeRe = RegExp(
    r'^[a-z0-9!#$&^_.+-]+\/[a-z0-9!#$&^_.+-]+$',
  );
  static const Set<String> _forbiddenKeys = <String>{
    '__proto__',
    'constructor',
    'prototype',
  };

  static const Map<String, String> _extMimeMap = <String, String>{
    '.txt': 'text/plain',
    '.md': 'text/markdown',
    '.pdf': 'application/pdf',
    '.png': 'image/png',
    '.jpg': 'image/jpeg',
    '.jpeg': 'image/jpeg',
    '.webp': 'image/webp',
    '.gif': 'image/gif',
    '.json': 'application/json',
    '.csv': 'text/csv',
    '.xml': 'application/xml',
    '.key': 'application/octet-stream',
    '.keyx': 'application/octet-stream',
    '.pem': 'application/x-pem-file',
    '.pub': 'text/plain',
    '.asc': 'application/pgp-keys',
    '.gpg': 'application/pgp-encrypted',
    '.p12': 'application/x-pkcs12',
    '.pfx': 'application/x-pkcs12',
    '.crt': 'application/x-x509-ca-cert',
    '.cer': 'application/x-x509-ca-cert',
    '.zip': 'application/zip',
    '.7z': 'application/x-7z-compressed',
    '.tar': 'application/x-tar',
    '.gz': 'application/gzip',
  };

  static String formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(bytes < 10240 ? 1 : 0)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  static String sanitizeName(Object? raw) {
    var s = raw is String ? raw : 'attachment.bin';
    s = s.replaceAll('\\', '/');
    final slashIdx = s.lastIndexOf('/');
    if (slashIdx >= 0) {
      s = s.substring(slashIdx + 1);
    }
    s = s
        .replaceAll(_controlCharsRe, '')
        .replaceAll(_multiDotRe, '.')
        .trim()
        .replaceFirst(_leadingDotsRe, '');
    if (s.isEmpty) return 'attachment.bin';
    if (_winReservedNameRe.hasMatch(s)) s = '_$s';
    if (s.length > maxAttachmentNameLen) {
      final dot = s.lastIndexOf('.');
      var ext = dot > 0 ? s.substring(dot) : '';
      if (ext.length > 16) ext = ext.substring(0, 16);
      final stemMax = (maxAttachmentNameLen - ext.length).clamp(1, maxAttachmentNameLen);
      final stem = s.substring(0, dot > 0 ? dot : s.length);
      s = '${stem.length > stemMax ? stem.substring(0, stemMax) : stem}$ext';
    }
    return s;
  }

  static String guessMimeFromFilename(String name) {
    final clean = sanitizeName(name);
    final dot = clean.lastIndexOf('.');
    if (dot <= 0) return 'application/octet-stream';
    final ext = clean.substring(dot).toLowerCase();
    return _extMimeMap[ext] ?? 'application/octet-stream';
  }

  static String sanitizeMime(Object? raw, String name) {
    if (raw is String) {
      final clean = raw.replaceAll(_controlCharsRe, '').trim().toLowerCase();
      if (_mimeRe.hasMatch(clean) && clean.length <= 80) {
        return clean;
      }
    }
    return guessMimeFromFilename(name);
  }

  static int decodedBase64ByteLength(Object? raw) {
    if (raw is! String) return -1;
    final clean = raw.replaceAll(RegExp(r'\s+'), '');
    if (clean.isEmpty || clean.length % 4 != 0 || !_base64Re.hasMatch(clean)) {
      return -1;
    }
    var pad = 0;
    if (clean.endsWith('==')) {
      pad = 2;
    } else if (clean.endsWith('=')) {
      pad = 1;
    }
    return (clean.length ~/ 4) * 3 - pad;
  }

  static Future<bool> verifySha256Hex(
    Uint8List bytes,
    String? expectedHex,
  ) async {
    if (expectedHex == null || expectedHex.isEmpty) {
      return true;
    }
    if (!_sha256Re.hasMatch(expectedHex)) {
      return false;
    }
    final actual = await FuinCrypto.sha256Bytes(bytes);
    try {
      final actualHex = FuinCrypto.bytesToHex(actual);
      return FuinCrypto.constantTimeEquals(
        ascii.encode(actualHex),
        ascii.encode(expectedHex.toLowerCase()),
      );
    } finally {
      FuinCrypto.zeroize(actual);
    }
  }

  static Future<VaultAttachment> buildFromBytes(
    String rawName,
    Uint8List bytes, {
    String? id,
    String? mime,
    int? addedAt,
  }) async {
    if (bytes.isEmpty) {
      throw const AttachmentException('Boş dosya eklenemez.', code: 'empty');
    }
    if (bytes.length > maxAttachmentBytes) {
      throw const AttachmentException(
        'Dosya çok büyük (en fazla 512 KB).',
        code: 'too_large',
      );
    }
    final cleanName = sanitizeName(rawName);
    final cleanMime = sanitizeMime(mime, cleanName);
    final digest = await FuinCrypto.sha256Bytes(bytes);
    String shaHex;
    try {
      shaHex = FuinCrypto.bytesToHex(digest);
    } finally {
      FuinCrypto.zeroize(digest);
    }
    final cleanId = (id != null && id.trim().isNotEmpty)
        ? id.replaceAll(_controlCharsRe, '').trim().substring(
              0,
              id.trim().length > 64 ? 64 : id.trim().length,
            )
        : FuinCrypto.bytesToHex(FuinCrypto.randomBytes(12));
    return VaultAttachment(
      id: cleanId,
      name: cleanName,
      mime: cleanMime,
      size: bytes.length,
      sha256: shaHex,
      addedAt: (addedAt != null && addedAt > 0)
          ? addedAt
          : DateTime.now().millisecondsSinceEpoch,
      data: base64Encode(bytes),
    );
  }

  static Map<String, dynamic>? normalizeAttachmentMap(Object? raw) {
    if (raw is! Map) return null;
    final safe = <String, dynamic>{};
    for (final kv in raw.entries) {
      final k = kv.key.toString();
      if (!_forbiddenKeys.contains(k)) {
        safe[k] = kv.value;
      }
    }
    final dataRaw = safe['data'];
    if (dataRaw is! String) return null;
    final cleanB64 = dataRaw.replaceAll(RegExp(r'\s+'), '');
    final decodedLen = decodedBase64ByteLength(cleanB64);
    if (decodedLen <= 0 || decodedLen > maxAttachmentBytes) return null;
    Uint8List decoded;
    try {
      decoded = Uint8List.fromList(base64Decode(cleanB64));
    } catch (_) {
      return null;
    }
    try {
      if (decoded.isEmpty || decoded.length > maxAttachmentBytes) return null;
      final name = sanitizeName(safe['name']);
      final mime = sanitizeMime(safe['mime'], name);
      final rawSha = safe['sha256'];
      String sha = '';
      if (rawSha != null && rawSha != '') {
        if (rawSha is! String || !_sha256Re.hasMatch(rawSha)) {
          return null; // Reject malformed non-empty SHA-256 claim
        }
        sha = rawSha.toLowerCase();
      }
      final rawId = safe['id'];
      var id = rawId is String
          ? rawId.replaceAll(_controlCharsRe, '').trim()
          : '';
      if (id.length > 64) id = id.substring(0, 64);
      if (id.isEmpty) {
        id = sha.isNotEmpty
            ? sha.substring(0, 16)
            : FuinCrypto.bytesToHex(FuinCrypto.randomBytes(8));
      }
      final addedAtNum = safe['addedAt'] is num
          ? (safe['addedAt'] as num).toInt()
          : 0;
      return <String, dynamic>{
        'id': id,
        'name': name,
        'mime': mime,
        'size': decoded.length,
        'sha256': sha,
        'addedAt': addedAtNum > 0 ? addedAtNum : 0,
        'data': cleanB64,
      };
    } finally {
      FuinCrypto.zeroize(decoded);
    }
  }

  static List<Map<String, dynamic>> normalizeAttachments(Object? rawList) {
    if (rawList is! List) return <Map<String, dynamic>>[];
    final out = <Map<String, dynamic>>[];
    final seenIds = <String>{};
    for (final item in rawList) {
      if (out.length >= maxAttachmentsPerEntry) break;
      final norm = normalizeAttachmentMap(item);
      if (norm == null) continue;
      final id = norm['id'] as String;
      if (!seenIds.add(id)) continue;
      out.add(norm);
    }
    return out;
  }

  static int computeVaultAttachmentBytes(
    Iterable<Map<String, dynamic>> entries, {
    String? excludeEntryId,
  }) {
    var total = 0;
    for (final e in entries) {
      if (e['isDeleted'] == true) continue;
      if (excludeEntryId != null && e['id'] == excludeEntryId) continue;
      final atts = e['attachments'];
      if (atts is! List) continue;
      for (final a in atts) {
        if (a is Map && a['size'] is num && (a['size'] as num) > 0) {
          total += (a['size'] as num).toInt();
        }
      }
    }
    return total;
  }

  /// Verifies decoded attachment bytes against SHA-256 asynchronously for
  /// every entry (dropping tampered mismatches and computing missing hashes).
  static Future<List<Map<String, dynamic>>> sanitizeEntryAttachmentsAsync(
    List<Map<String, dynamic>> entries,
  ) async {
    final out = <Map<String, dynamic>>[];
    for (final entry in entries) {
      final rawAtts = entry['attachments'];
      if (rawAtts is! List) {
        out.add(entry);
        continue;
      }
      final cleanAtts = <Map<String, dynamic>>[];
      final seenIds = <String>{};
      for (final raw in rawAtts) {
        if (cleanAtts.length >= maxAttachmentsPerEntry) break;
        final norm = normalizeAttachmentMap(raw);
        if (norm == null) continue;
        final id = norm['id'] as String;
        if (seenIds.contains(id)) continue;
        Uint8List? bytes;
        Uint8List? digest;
        try {
          bytes = Uint8List.fromList(base64Decode(norm['data'] as String));
          digest = await FuinCrypto.sha256Bytes(bytes);
          final actualSha = FuinCrypto.bytesToHex(digest);
          final claimedSha = norm['sha256'] as String;
          if (claimedSha.isNotEmpty &&
              !FuinCrypto.constantTimeEquals(
                ascii.encode(actualSha),
                ascii.encode(claimedSha.toLowerCase()),
              )) {
            continue; // Reject tampered attachment claim
          }
          norm['sha256'] = actualSha;
          seenIds.add(id);
          cleanAtts.add(norm);
        } catch (_) {
          continue;
        } finally {
          FuinCrypto.zeroize(bytes);
          FuinCrypto.zeroize(digest);
        }
      }
      final copy = Map<String, dynamic>.from(entry);
      if (cleanAtts.isNotEmpty) {
        copy['attachments'] = cleanAtts;
      } else {
        copy.remove('attachments');
      }
      out.add(copy);
    }
    return out;
  }

  static String signatureList(Object? rawList) {
    if (rawList is! List) return '[]';
    final sigs = <String>[];
    for (final item in rawList) {
      if (item is Map) {
        sigs.add(
          '${item['id'] ?? ''}|${item['name'] ?? ''}|${item['size'] ?? 0}|${item['sha256'] ?? ''}',
        );
      }
    }
    return jsonEncode(sigs);
  }
}
