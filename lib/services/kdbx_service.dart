import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../crypto/fuin_argon2.dart';
import '../crypto/fuin_crypto.dart';
import '../models/vault_entry.dart';
import 'attachment_service.dart';

class KdbxException implements Exception {
  const KdbxException(this.message, {this.code = 'kdbx_error'});

  final String message;
  final String code;

  @override
  String toString() => message;
}

class _BinaryCollector {
  final List<Uint8List> buffers = <Uint8List>[];
  final Map<String, int> _hashToIdx = <String, int>{};
  int _totalBytes = 0;

  Future<int?> register(VaultAttachment att) async {
    final dataRaw = att.data;
    if (dataRaw is! String) return null;
    final cleanB64 = dataRaw.replaceAll(RegExp(r'\s+'), '');
    final decodedLen = AttachmentService.decodedBase64ByteLength(cleanB64);
    if (decodedLen <= 0 || decodedLen > AttachmentService.maxAttachmentBytes) {
      return null;
    }
    Uint8List raw;
    try {
      raw = Uint8List.fromList(base64Decode(cleanB64));
    } catch (_) {
      return null;
    }
    if (raw.isEmpty || raw.length > AttachmentService.maxAttachmentBytes) {
      FuinCrypto.zeroize(raw);
      return null;
    }
    final digest = await FuinCrypto.sha256Bytes(raw);
    String sha;
    try {
      sha = FuinCrypto.bytesToHex(digest);
    } finally {
      FuinCrypto.zeroize(digest);
    }
    if (_hashToIdx.containsKey(sha)) {
      FuinCrypto.zeroize(raw);
      return _hashToIdx[sha];
    }
    if (_totalBytes + raw.length > AttachmentService.maxVaultAttachmentBytes) {
      FuinCrypto.zeroize(raw);
      return null;
    }
    final idx = buffers.length;
    buffers.add(raw);
    _hashToIdx[sha] = idx;
    _totalBytes += raw.length;
    return idx;
  }

  void zeroAll() {
    for (final b in buffers) {
      FuinCrypto.zeroize(b);
    }
    buffers.clear();
  }
}

class _XmlNode {
  _XmlNode(this.tag, this.attrs);

  final String tag;
  final Map<String, String> attrs;
  final List<_XmlNode> children = <_XmlNode>[];
  final StringBuffer textBuf = StringBuffer();
  bool wasProtected = false;

  String get text => textBuf.toString();
  set text(String v) {
    textBuf
      ..clear()
      ..write(v);
  }
}

class _InnerRandomStream {
  _InnerRandomStream._({
    required this.streamId,
    required this.key,
    required this.nonce,
  });

  static const int streamNone = 0;
  static const int streamSalsa20 = 2;
  static const int streamChacha20 = 3;

  static const List<int> _salsa20Iv = <int>[
    0xe8, 0x30, 0x09, 0x4b, 0x97, 0x20, 0x5d, 0x2a,
  ];

  final int streamId;
  final Uint8List? key;
  final Uint8List? nonce;
  int _counter = 0;
  final Uint8List _block = Uint8List(64);
  int _pos = 64;

  static Future<_InnerRandomStream> create(
    int streamId,
    Uint8List? keyMaterial,
  ) async {
    if (streamId == streamNone) {
      return _InnerRandomStream._(streamId: streamId, key: null, nonce: null);
    }
    if (keyMaterial == null || keyMaterial.isEmpty) {
      throw const KdbxException('Missing KDBX inner stream key');
    }
    if (streamId == streamChacha20) {
      final hash = await Sha512().hash(keyMaterial);
      final h = Uint8List.fromList(hash.bytes);
      final k = Uint8List.fromList(h.sublist(0, 32));
      final n = Uint8List.fromList(h.sublist(32, 44));
      FuinCrypto.zeroize(h);
      return _InnerRandomStream._(streamId: streamId, key: k, nonce: n);
    }
    if (streamId == streamSalsa20) {
      final k = await FuinCrypto.sha256Bytes(keyMaterial);
      return _InnerRandomStream._(
        streamId: streamId,
        key: k,
        nonce: Uint8List.fromList(_salsa20Iv),
      );
    }
    throw KdbxException('Unsupported KDBX inner stream ID: $streamId');
  }

  void _refill() {
    if (streamId == streamChacha20) {
      KdbxService._chacha20Block(key!, _counter, nonce!, _block);
    } else if (streamId == streamSalsa20) {
      KdbxService._salsa20Block(key!, _counter, nonce!, _block);
    }
    _counter++;
    _pos = 0;
  }

  Uint8List xorBytes(Uint8List input) {
    if (input.isEmpty) return Uint8List(0);
    if (streamId == streamNone) return Uint8List.fromList(input);
    final out = Uint8List(input.length);
    for (var i = 0; i < input.length; i++) {
      if (_pos >= 64) _refill();
      out[i] = input[i] ^ _block[_pos++];
    }
    return out;
  }

  void destroy() {
    FuinCrypto.zeroize(key);
    FuinCrypto.zeroize(nonce);
    FuinCrypto.zeroize(_block);
  }
}

/// Pure-Dart bidirectional KeePass 2.x (KDBX 4.0) engine matching Desktop & RN `kdbxMobileService.js`.
/// Supports Argon2id/Argon2d via native `FuinArgon2`, ChaCha20 & AES-256-CBC outer ciphers,
/// GZip compression, HMAC-SHA256 1 MiB block authentication, and full Fuin record fidelity.
class KdbxService {
  KdbxService._();

  static const int _kdbxSig1 = 0x9aa2d903;
  static const int _kdbxSig2 = 0xb54bfb67;
  static const int _maxKdbxBytes = 20 * 1024 * 1024;
  static const int _maxXmlDepth = 64;
  static const int _maxXmlNodes = 250000;
  static const int _blockSize = 1024 * 1024;
  static const int _epochOffsetSec = 62135596800;

  static const String _cipherChacha20Hex = 'd6038a2b8b6f4cb5a524339a31dbb59a';
  static const String _cipherAes256CbcHex = '31c1f2e6bf714350be5805216afc5aff';
  static const String _kdfArgon2idHex = '9e298b1956db4773b23dfc3ec6f0a1e6';
  static const String _kdfArgon2dHex = 'ef636ddf8c29444b91f7a9a403e30a0c';

  static const int _outerEnd = 0;
  static const int _outerCipherId = 2;
  static const int _outerCompression = 3;
  static const int _outerMasterSeed = 4;
  static const int _outerIv = 7;
  static const int _outerKdf = 11;

  static const int _innerEnd = 0;
  static const int _innerStreamId = 1;
  static const int _innerStreamKey = 2;
  static const int _innerBinary = 3;

  static const int _vdEnd = 0x00;
  static const int _vdUint32 = 0x04;
  static const int _vdUint64 = 0x05;
  static const int _vdBool = 0x08;
  static const int _vdInt32 = 0x0c;
  static const int _vdInt64 = 0x0d;
  static const int _vdString = 0x18;
  static const int _vdByteArray = 0x42;

  static const Set<String> _reservedStringKeys = <String>{
    'Title',
    'UserName',
    'Password',
    'URL',
    'Notes',
    'otp',
    'TOTP Seed',
    'TimeOtp-Secret-Base32',
    'TimeOtp-Period',
    'TimeOtp-Length',
    'FuinType',
    'FuinCardholderName',
    'FuinCardNumber',
    'FuinCardExpiry',
    'FuinCardCvv',
    'FuinCardPin',
    'FuinCardBrand',
    'FuinCardLastFour',
    'FuinSecureNote',
    'FuinSshAlgorithm',
    'FuinSshKeyType',
    'FuinSshPublicKey',
    'FuinSshPrivateKey',
    'FuinSshFingerprint',
    'FuinPasskeyRpId',
    'FuinPasskeyRpName',
    'FuinPasskeyCredentialId',
    'FuinPasskeyUserHandle',
    'FuinPasskeyUserName',
    'FuinPasskeyAlg',
    'FuinPasskeySignCount',
    'FuinPasskeyPublicKeySpki',
    'FuinPasskeyPrivateKey',
    'FuinFavorite',
  };

  static final Sha512 _sha512 = Sha512();
  static final Hmac _hmacSha256 = Hmac.sha256();
  static final AesCbc _aesCbc =
      AesCbc.with256bits(macAlgorithm: MacAlgorithm.empty);

  static bool looksLikeKdbx(Uint8List bytes) {
    if (bytes.length < 12) return false;
    final bd = ByteData.sublistView(bytes);
    return bd.getUint32(0, Endian.little) == _kdbxSig1 &&
        bd.getUint32(4, Endian.little) == _kdbxSig2;
  }

  static Future<Uint8List> _hmac(Uint8List key, List<int> data) async {
    final mac = await _hmacSha256.calculateMac(data, secretKey: SecretKey(key));
    return Uint8List.fromList(mac.bytes);
  }

  static Uint8List _u32le(int v) {
    final b = Uint8List(4);
    ByteData.sublistView(b).setUint32(0, v & 0xffffffff, Endian.little);
    return b;
  }

  static Uint8List _u64le(int v) {
    final b = Uint8List(8);
    ByteData.sublistView(b).setUint64(0, v, Endian.little);
    return b;
  }

  static int _rotl32(int v, int c) =>
      ((v << c) & 0xffffffff) | ((v & 0xffffffff) >> (32 - c));

  static int _readU32le(Uint8List buf, int offset) =>
      buf[offset] |
      (buf[offset + 1] << 8) |
      (buf[offset + 2] << 16) |
      (buf[offset + 3] << 24);

  static void _writeU32le(Uint8List buf, int offset, int val) {
    buf[offset] = val & 0xff;
    buf[offset + 1] = (val >> 8) & 0xff;
    buf[offset + 2] = (val >> 16) & 0xff;
    buf[offset + 3] = (val >> 24) & 0xff;
  }

  static void _chacha20Block(
    Uint8List key,
    int counter,
    Uint8List nonce12,
    Uint8List outBlock,
  ) {
    final s = Uint32List(16);
    final x = Uint32List(16);
    s[0] = 0x61707865;
    s[1] = 0x3320646e;
    s[2] = 0x79622d32;
    s[3] = 0x6b206574;
    for (var i = 0; i < 8; i++) {
      s[4 + i] = _readU32le(key, i * 4);
    }
    s[12] = counter & 0xffffffff;
    s[13] = _readU32le(nonce12, 0);
    s[14] = _readU32le(nonce12, 4);
    s[15] = _readU32le(nonce12, 8);
    x.setAll(0, s);

    void qr(int a, int b, int c, int d) {
      x[a] = (x[a] + x[b]) & 0xffffffff;
      x[d] = _rotl32(x[d] ^ x[a], 16);
      x[c] = (x[c] + x[d]) & 0xffffffff;
      x[b] = _rotl32(x[b] ^ x[c], 12);
      x[a] = (x[a] + x[b]) & 0xffffffff;
      x[d] = _rotl32(x[d] ^ x[a], 8);
      x[c] = (x[c] + x[d]) & 0xffffffff;
      x[b] = _rotl32(x[b] ^ x[c], 7);
    }

    for (var r = 0; r < 10; r++) {
      qr(0, 4, 8, 12);
      qr(1, 5, 9, 13);
      qr(2, 6, 10, 14);
      qr(3, 7, 11, 15);
      qr(0, 5, 10, 15);
      qr(1, 6, 11, 12);
      qr(2, 7, 8, 13);
      qr(3, 4, 9, 14);
    }
    for (var k = 0; k < 16; k++) {
      _writeU32le(outBlock, k * 4, (x[k] + s[k]) & 0xffffffff);
    }
  }

  static void _salsa20Block(
    Uint8List key,
    int counter,
    Uint8List nonce8,
    Uint8List outBlock,
  ) {
    final s = Uint32List(16);
    final x = Uint32List(16);
    s[0] = 0x61707865;
    s[1] = _readU32le(key, 0);
    s[2] = _readU32le(key, 4);
    s[3] = _readU32le(key, 8);
    s[4] = _readU32le(key, 12);
    s[5] = 0x3320646e;
    s[6] = _readU32le(nonce8, 0);
    s[7] = _readU32le(nonce8, 4);
    s[8] = counter & 0xffffffff;
    s[9] = 0;
    s[10] = 0x79622d32;
    s[11] = _readU32le(key, 16);
    s[12] = _readU32le(key, 20);
    s[13] = _readU32le(key, 24);
    s[14] = _readU32le(key, 28);
    s[15] = 0x6b206574;
    x.setAll(0, s);

    void sr(int a, int b, int c, int d) {
      x[b] ^= _rotl32((x[a] + x[d]) & 0xffffffff, 7);
      x[c] ^= _rotl32((x[b] + x[a]) & 0xffffffff, 9);
      x[d] ^= _rotl32((x[c] + x[b]) & 0xffffffff, 13);
      x[a] ^= _rotl32((x[d] + x[c]) & 0xffffffff, 18);
    }

    for (var r = 0; r < 10; r++) {
      sr(0, 4, 8, 12);
      sr(5, 9, 13, 1);
      sr(10, 14, 2, 6);
      sr(15, 3, 7, 11);
      sr(0, 1, 2, 3);
      sr(5, 6, 7, 4);
      sr(10, 11, 8, 9);
      sr(15, 12, 13, 14);
    }
    for (var k = 0; k < 16; k++) {
      _writeU32le(outBlock, k * 4, (x[k] + s[k]) & 0xffffffff);
    }
  }

  static Uint8List _chacha20Xor(
    Uint8List key,
    Uint8List nonce12,
    Uint8List input,
  ) {
    final out = Uint8List(input.length);
    final block = Uint8List(64);
    var counter = 0;
    for (var pos = 0; pos < input.length; pos += 64) {
      _chacha20Block(key, counter++, nonce12, block);
      final end = min(pos + 64, input.length);
      for (var i = pos; i < end; i++) {
        out[i] = input[i] ^ block[i - pos];
      }
    }
    FuinCrypto.zeroize(block);
    return out;
  }

  static Map<String, Object?> _readVariantDictionary(Uint8List buf) {
    if (buf.length < 3) throw const KdbxException('Malformed VariantDictionary');
    final bd = ByteData.sublistView(buf);
    final version = bd.getUint16(0, Endian.little);
    if ((version & 0xff00) != 0x0100) {
      throw const KdbxException('Unsupported VariantDictionary version');
    }
    var off = 2;
    final map = <String, Object?>{};
    while (off < buf.length) {
      final type = buf[off++];
      if (type == _vdEnd) return map;
      if (off + 4 > buf.length) {
        throw const KdbxException('Truncated VariantDictionary');
      }
      final nameLen = bd.getUint32(off, Endian.little);
      off += 4;
      if (nameLen > 1024 || off + nameLen + 4 > buf.length) {
        throw const KdbxException('Invalid VariantDictionary key length');
      }
      final name = utf8.decode(buf.sublist(off, off + nameLen));
      off += nameLen;
      final valLen = bd.getUint32(off, Endian.little);
      off += 4;
      if (valLen > _maxKdbxBytes || off + valLen > buf.length) {
        throw const KdbxException('Invalid VariantDictionary value length');
      }
      final raw = buf.sublist(off, off + valLen);
      off += valLen;
      final valBd = ByteData.sublistView(raw);
      Object? val;
      switch (type) {
        case _vdUint32:
          val = valBd.getUint32(0, Endian.little);
          break;
        case _vdInt32:
          val = valBd.getInt32(0, Endian.little);
          break;
        case _vdUint64:
          val = valBd.getUint64(0, Endian.little);
          break;
        case _vdInt64:
          val = valBd.getInt64(0, Endian.little);
          break;
        case _vdBool:
          val = raw.isNotEmpty && raw[0] != 0;
          break;
        case _vdString:
          val = utf8.decode(raw);
          break;
        case _vdByteArray:
          val = raw;
          break;
        default:
          val = raw;
      }
      map[name] = val;
    }
    throw const KdbxException('Unterminated VariantDictionary');
  }

  static Uint8List _writeVariantDictionary(
    List<(String, int, Object)> entries,
  ) {
    final bb = BytesBuilder(copy: false)
      ..add(<int>[0x00, 0x01]); // v1.0
    for (final (name, type, value) in entries) {
      final nameBytes = utf8.encode(name);
      Uint8List valBytes;
      if (type == _vdUint32) {
        valBytes = _u32le(value as int);
      } else if (type == _vdUint64) {
        valBytes = _u64le(value as int);
      } else if (type == _vdByteArray) {
        valBytes = value as Uint8List;
      } else if (type == _vdString) {
        valBytes = Uint8List.fromList(utf8.encode(value as String));
      } else if (type == _vdBool) {
        valBytes = Uint8List.fromList(<int>[(value as bool) ? 1 : 0]);
      } else {
        throw KdbxException('Unsupported VariantDictionary write type: $type');
      }
      bb
        ..addByte(type)
        ..add(_u32le(nameBytes.length))
        ..add(nameBytes)
        ..add(_u32le(valBytes.length))
        ..add(valBytes);
    }
    bb.addByte(_vdEnd);
    return bb.takeBytes();
  }

  static Uint8List _tlv(int fieldId, Uint8List data) {
    return (BytesBuilder(copy: false)
          ..addByte(fieldId)
          ..add(_u32le(data.length))
          ..add(data))
        .takeBytes();
  }

  static Future<Uint8List> _deriveTransformedKey(
    Uint8List compositeKey,
    Map<String, Object?> kdfParams,
  ) async {
    final uuid = kdfParams[r'$UUID'];
    if (uuid is! Uint8List || uuid.length != 16) {
      throw const KdbxException('Missing KDBX KDF UUID');
    }
    final uuidHex = FuinCrypto.bytesToHex(uuid);
    FuinArgon2Type? type;
    if (uuidHex == _kdfArgon2idHex) type = FuinArgon2Type.argon2id;
    if (uuidHex == _kdfArgon2dHex) type = FuinArgon2Type.argon2d;
    if (type == null) {
      throw const KdbxException(
        'Desteklenmeyen KDBX KDF algoritması (Argon2id/Argon2d gerekli).',
      );
    }

    final salt = kdfParams['S'];
    final memBytes = (kdfParams['M'] as int?) ?? 0;
    final iterations = (kdfParams['I'] as int?) ?? 0;
    final parallelism = (kdfParams['P'] as int?) ?? 1;
    final version = (kdfParams['V'] as int?) ?? 19;

    if (salt is! Uint8List || salt.length < 8 || salt.length > 128) {
      throw const KdbxException('Invalid KDBX Argon2 salt');
    }
    if (memBytes < 8192 || memBytes > 1073741824) {
      throw const KdbxException('Argon2 memory parameter out of safe bounds');
    }
    if (iterations < 1 || iterations > 100) {
      throw const KdbxException('Argon2 iterations out of bounds');
    }
    if (parallelism < 1 || parallelism > 16) {
      throw const KdbxException('Argon2 parallelism out of bounds');
    }
    if (version != 19) {
      throw KdbxException('Unsupported Argon2 version: $version');
    }

    return FuinArgon2.deriveKeyRaw(
      compositeKey,
      salt,
      FuinArgon2Params(
        memoryKiB: memBytes ~/ 1024,
        iterations: iterations,
        parallelism: parallelism,
      ),
      type: type,
    );
  }

  // ── XML Safe Parser & Writer ──

  static String _decodeEntities(String s) {
    return s
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
      final cp = int.tryParse(m.group(1)!, radix: 16) ?? 0xFFFD;
      return String.fromCharCode(cp > 0x10FFFF ? 0xFFFD : cp);
    }).replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final cp = int.tryParse(m.group(1)!) ?? 0xFFFD;
      return String.fromCharCode(cp > 0x10FFFF ? 0xFFFD : cp);
    }).replaceAll('&amp;', '&');
  }

  static String _escapeXml(String s) {
    return s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  static _XmlNode _parseXmlSafe(String xml) {
    if (xml.trim().isEmpty) throw const KdbxException('Empty KDBX XML');
    if (RegExp(r'<!(?:DOCTYPE|ENTITY)\b', caseSensitive: false).hasMatch(xml)) {
      throw const KdbxException('Rejected unsafe DOCTYPE/ENTITY XML');
    }

    final root = _XmlNode('#root', <String, String>{});
    final stack = <_XmlNode>[root];
    var idx = 0;
    var nodeCount = 0;
    final len = xml.length;
    final attrRe = RegExp(r'''([A-Za-z_:][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''');

    while (idx < len) {
      final lt = xml.indexOf('<', idx);
      if (lt == -1) {
        if (idx < len && stack.length > 1) {
          stack.last.textBuf.write(_decodeEntities(xml.substring(idx)));
        }
        break;
      }
      if (lt > idx && stack.length > 1) {
        stack.last.textBuf.write(_decodeEntities(xml.substring(idx, lt)));
      }
      if (xml.startsWith('<?', lt)) {
        final end = xml.indexOf('?>', lt + 2);
        if (end == -1) throw const KdbxException('Unterminated XML PI');
        idx = end + 2;
        continue;
      }
      if (xml.startsWith('<!--', lt)) {
        final end = xml.indexOf('-->', lt + 4);
        if (end == -1) throw const KdbxException('Unterminated XML comment');
        idx = end + 3;
        continue;
      }
      if (xml.startsWith('<![CDATA[', lt)) {
        final end = xml.indexOf(']]>', lt + 9);
        if (end == -1) throw const KdbxException('Unterminated CDATA');
        if (stack.length > 1) stack.last.textBuf.write(xml.substring(lt + 9, end));
        idx = end + 3;
        continue;
      }
      final gt = xml.indexOf('>', lt + 1);
      if (gt == -1) throw const KdbxException('Unterminated XML tag');
      final rawTag = xml.substring(lt + 1, gt).trim();
      if (rawTag.isEmpty) throw const KdbxException('Empty XML tag');

      if (rawTag.startsWith('/')) {
        final closeName = rawTag.substring(1).trim();
        final top = stack.removeLast();
        if (top.tag != closeName) throw const KdbxException('Mismatched XML tag');
        idx = gt + 1;
        continue;
      }

      final selfClosing = rawTag.endsWith('/');
      final body =
          selfClosing ? rawTag.substring(0, rawTag.length - 1).trim() : rawTag;
      final spaceIdx = body.indexOf(RegExp(r'\s'));
      final tagName = spaceIdx == -1 ? body : body.substring(0, spaceIdx);
      final attrPart = spaceIdx == -1 ? '' : body.substring(spaceIdx + 1);

      nodeCount++;
      if (nodeCount > _maxXmlNodes) {
        throw const KdbxException('XML exceeds maximum node count');
      }

      final attrs = <String, String>{};
      for (final m in attrRe.allMatches(attrPart)) {
        final key = m.group(1)!;
        if (key == '__proto__' || key == 'constructor' || key == 'prototype') {
          continue;
        }
        attrs[key] = _decodeEntities(m.group(2) ?? m.group(3) ?? '');
      }

      final node = _XmlNode(tagName, attrs);
      stack.last.children.add(node);
      if (!selfClosing) {
        if (stack.length >= _maxXmlDepth) {
          throw const KdbxException('XML exceeds maximum depth');
        }
        stack.add(node);
      }
      idx = gt + 1;
    }

    if (stack.length != 1) throw const KdbxException('Unclosed XML tags');
    for (final child in root.children) {
      if (child.tag == 'KeePassFile') return child;
    }
    throw const KdbxException('Missing <KeePassFile> element');
  }

  static void _decryptProtectedNodes(
    _XmlNode node,
    _InnerRandomStream innerStream,
  ) {
    if (node.tag == 'Value' &&
        (node.attrs['Protected']?.toLowerCase() == 'true')) {
      node.wasProtected = true;
      final b64 = node.text.trim();
      if (b64.isNotEmpty) {
        final enc = base64Decode(b64);
        final dec = innerStream.xorBytes(Uint8List.fromList(enc));
        node.text = utf8.decode(dec, allowMalformed: true);
        FuinCrypto.zeroize(dec);
      } else {
        node.text = '';
      }
    }
    for (final child in node.children) {
      _decryptProtectedNodes(child, innerStream);
    }
  }

  static _XmlNode? _childNode(_XmlNode? parent, String tag) {
    if (parent == null) return null;
    for (final c in parent.children) {
      if (c.tag == tag) return c;
    }
    return null;
  }

  static String _childText(_XmlNode? parent, String tag) =>
      _childNode(parent, tag)?.text ?? '';

  static int _decodeKdbxTime(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return 0;
    if (RegExp(r'^\d{4}-\d{2}-\d{2}T').hasMatch(s)) {
      return DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0;
    }
    try {
      final b = base64Decode(s);
      if (b.length < 8) return 0;
      final kdbxSec = ByteData.sublistView(Uint8List.fromList(b))
          .getInt64(0, Endian.little);
      final unixMs = (kdbxSec - _epochOffsetSec) * 1000;
      return unixMs > 0 ? unixMs : 0;
    } catch (_) {
      return 0;
    }
  }

  static String _encodeKdbxTime(int ms) {
    final sec = (ms > 0 ? ms : DateTime.now().millisecondsSinceEpoch) ~/ 1000;
    final b = Uint8List(8);
    ByteData.sublistView(b).setInt64(0, sec + _epochOffsetSec, Endian.little);
    return base64Encode(b);
  }

  static VaultEntry _parseEntryNode(
    _XmlNode entryNode,
    String categoryName,
  ) {
    final fields = <String, String>{};
    final customFields = <VaultCustomField>[];

    for (final child in entryNode.children) {
      if (child.tag != 'String') continue;
      final key = _childText(child, 'Key').trim();
      if (key.isEmpty) continue;
      final valNode = _childNode(child, 'Value');
      final val = valNode?.text ?? '';
      fields[key] = val;
      if (!_reservedStringKeys.contains(key) && customFields.length < 20) {
        final isProt = valNode != null &&
            (valNode.wasProtected ||
                valNode.attrs['Protected']?.toLowerCase() == 'true');
        final cleanLabel = key.length > 64 ? key.substring(0, 64) : key;
        customFields.add(
          VaultCustomField(label: cleanLabel, value: val, hidden: isProt),
        );
      }
    }

    final rawTags = _childText(entryNode, 'Tags');
    final tags = rawTags
        .split(RegExp(r'[,;\n]+'))
        .map((s) => s.replaceFirst(RegExp(r'^#+'), '').trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .take(15)
        .toList();

    final timesNode = _childNode(entryNode, 'Times');
    final now = DateTime.now().millisecondsSinceEpoch;
    final created = _decodeKdbxTime(_childText(timesNode, 'CreationTime'));
    final updated = _decodeKdbxTime(
      _childText(timesNode, 'LastModificationTime'),
    );
    final finalCreated = created > 0 ? created : now;
    final finalUpdated = updated > 0 ? updated : finalCreated;

    var id = FuinCrypto.bytesToHex(FuinCrypto.randomBytes(12));
    final uuidB64 = _childText(entryNode, 'UUID').trim();
    if (uuidB64.isNotEmpty) {
      try {
        final ub = base64Decode(uuidB64);
        if (ub.length == 16) {
          final h = FuinCrypto.bytesToHex(ub);
          id =
              '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
        }
      } catch (_) {}
    }

    final fuinType = fields['FuinType'] ?? 'login';
    final title = fields['Title'] ?? '';
    final notes = fields['Notes'] ?? '';
    final category = categoryName.isNotEmpty ? categoryName : 'Diğer';
    final isFav = fields['FuinFavorite']?.toLowerCase() == 'true';

    var totp = (fields['otp'] ?? fields['TOTP Seed'] ?? '').trim();
    if (totp.isEmpty && (fields['TimeOtp-Secret-Base32']?.trim().isNotEmpty == true)) {
      final secret = fields['TimeOtp-Secret-Base32']!.trim();
      final period = int.tryParse(fields['TimeOtp-Period'] ?? '30') ?? 30;
      final digits = int.tryParse(fields['TimeOtp-Length'] ?? '6') ?? 6;
      final lbl = Uri.encodeComponent(title.isNotEmpty ? title : 'Fuin');
      totp =
          'otpauth://totp/$lbl?secret=${Uri.encodeComponent(secret)}&digits=$digits&period=$period';
    }

    final history = <VaultPasswordHistoryItem>[];
    final histNode = _childNode(entryNode, 'History');
    if (histNode != null) {
      for (final he in histNode.children) {
        if (he.tag != 'Entry') continue;
        String hPw = '';
        for (final s in he.children) {
          if (s.tag == 'String' && _childText(s, 'Key').trim() == 'Password') {
            hPw = _childText(s, 'Value');
          }
        }
        final hDate =
            _decodeKdbxTime(_childText(_childNode(he, 'Times'), 'LastModificationTime'));
        if (hPw.isNotEmpty) {
          history.add(
            VaultPasswordHistoryItem(
              password: hPw,
              date: hDate > 0 ? hDate : finalCreated,
            ),
          );
        }
      }
    }
    final trimmedHistory =
        history.length > 5 ? history.sublist(history.length - 5) : history;

    if (fuinType == 'card') {
      final numVal = fields['FuinCardNumber'] ?? fields['Password'] ?? '';
      final digits = numVal.replaceAll(RegExp(r'\D'), '');
      final last4 = fields['FuinCardLastFour']?.trim().isNotEmpty == true
          ? fields['FuinCardLastFour']!.trim()
          : (digits.length >= 4 ? digits.substring(digits.length - 4) : '');
      return VaultEntry(
        id: id,
        type: 'card',
        site: title.isNotEmpty ? title : 'Kart',
        notes: notes,
        category: category,
        created: finalCreated,
        updated: finalUpdated,
        updatedAt: finalUpdated,
        cardholderName: fields['FuinCardholderName'] ?? fields['UserName'] ?? '',
        cardNumber: numVal,
        cardExpiry: fields['FuinCardExpiry'] ?? '',
        cardCvv: fields['FuinCardCvv'] ?? '',
        cardPin: fields['FuinCardPin'] ?? '',
        cardBrand: (fields['FuinCardBrand'] ?? '').toLowerCase(),
        cardLastFour: last4,
        fav: isFav,
        tags: tags,
        customFields: customFields,
      );
    }

    if (fuinType == 'note') {
      return VaultEntry(
        id: id,
        type: 'note',
        site: title.isNotEmpty ? title : 'Not',
        notes: notes,
        secureNote: fields['FuinSecureNote'] ?? notes,
        category: category,
        created: finalCreated,
        updated: finalUpdated,
        updatedAt: finalUpdated,
        fav: isFav,
        tags: tags,
        customFields: customFields,
      );
    }

    if (fuinType == 'ssh_key') {
      return VaultEntry(
        id: id,
        type: 'ssh_key',
        site: title.isNotEmpty ? title : 'SSH Key',
        username: fields['FuinSshKeyType'] ?? fields['UserName'] ?? '',
        notes: notes,
        category: category,
        created: finalCreated,
        updated: finalUpdated,
        updatedAt: finalUpdated,
        sshKeyType: fields['FuinSshKeyType'] ?? 'ssh-ed25519',
        sshPublicKey: fields['FuinSshPublicKey'] ?? '',
        sshPrivateKey: fields['FuinSshPrivateKey'] ?? '',
        sshFingerprint: fields['FuinSshFingerprint'] ?? '',
        fav: isFav,
        tags: tags,
        customFields: customFields,
        extra: <String, dynamic>{
          if (fields['FuinSshAlgorithm'] != null)
            'sshAlgorithm': fields['FuinSshAlgorithm']!,
        },
      );
    }

    if (fuinType == 'passkey') {
      return VaultEntry(
        id: id,
        type: 'passkey',
        site: title.isNotEmpty ? title : (fields['FuinPasskeyRpId'] ?? 'Passkey'),
        username: fields['FuinPasskeyUserName'] ?? fields['UserName'] ?? '',
        url: fields['URL'] ?? '',
        notes: notes,
        category: category,
        created: finalCreated,
        updated: finalUpdated,
        updatedAt: finalUpdated,
        passkeyRpId: fields['FuinPasskeyRpId'] ?? '',
        passkeyUserName:
            fields['FuinPasskeyUserName'] ?? fields['UserName'] ?? '',
        passkeyAlg: int.tryParse(fields['FuinPasskeyAlg'] ?? '-7') ?? -7,
        passkeySignCount:
            int.tryParse(fields['FuinPasskeySignCount'] ?? '0') ?? 0,
        fav: isFav,
        tags: tags,
        customFields: customFields,
        extra: <String, dynamic>{
          if (fields['FuinPasskeyRpName'] != null)
            'passkeyRpName': fields['FuinPasskeyRpName']!,
          if (fields['FuinPasskeyCredentialId'] != null)
            'passkeyCredentialId': fields['FuinPasskeyCredentialId']!,
          if (fields['FuinPasskeyUserHandle'] != null)
            'passkeyUserHandle': fields['FuinPasskeyUserHandle']!,
          if (fields['FuinPasskeyPublicKeySpki'] != null)
            'passkeyPublicKeySpki': fields['FuinPasskeyPublicKeySpki']!,
          if (fields['FuinPasskeyPrivateKey'] != null)
            'passkeyPrivateKey': fields['FuinPasskeyPrivateKey']!,
        },
      );
    }

    var derivedTitle = title;
    final urlVal = fields['URL'] ?? '';
    if (derivedTitle.isEmpty && urlVal.isNotEmpty) {
      derivedTitle = Uri.tryParse(urlVal)?.host ?? urlVal;
    }

    return VaultEntry(
      id: id,
      type: 'login',
      site: derivedTitle,
      username: fields['UserName'] ?? '',
      password: fields['Password'] ?? '',
      url: urlVal,
      notes: notes,
      totp: totp,
      category: category,
      created: finalCreated,
      updated: finalUpdated,
      updatedAt: finalUpdated,
      fav: isFav,
      history: trimmedHistory,
      tags: tags,
      customFields: customFields,
    );
  }

  static Future<List<VaultAttachment>> _parseEntryBinaries(
    _XmlNode entryNode,
    List<Uint8List?> innerBinaries,
    List<int> importedBytesBox,
  ) async {
    if (innerBinaries.isEmpty) return const <VaultAttachment>[];
    final out = <VaultAttachment>[];
    final seenRefs = <int>{};
    for (final child in entryNode.children) {
      if (child.tag != 'Binary') continue;
      if (out.length >= AttachmentService.maxAttachmentsPerEntry) break;
      final keyName = _childText(child, 'Key').trim();
      final valNode = _childNode(child, 'Value');
      if (valNode == null) continue;
      final refRaw = (valNode.attrs['Ref'] ?? '').trim();
      final refIdx = int.tryParse(refRaw);
      if (refIdx == null || refIdx < 0 || refIdx >= innerBinaries.length) {
        continue;
      }
      if (seenRefs.contains(refIdx)) continue;
      final bin = innerBinaries[refIdx];
      if (bin == null ||
          bin.isEmpty ||
          bin.length > AttachmentService.maxAttachmentBytes) {
        continue;
      }
      if (importedBytesBox[0] + bin.length >
          AttachmentService.maxVaultAttachmentBytes) {
        continue;
      }
      try {
        out.add(
          await AttachmentService.buildFromBytes(
            keyName.isEmpty ? 'attachment.bin' : keyName,
            bin,
          ),
        );
        seenRefs.add(refIdx);
        importedBytesBox[0] += bin.length;
      } catch (_) {}
    }
    return out;
  }

  static Future<void> _collectEntriesFromGroup(
    _XmlNode groupNode,
    List<String> pathParts,
    String recycleBinHex,
    List<VaultEntry> out,
    List<Uint8List?> innerBinaries,
    List<int> importedBytesBox,
  ) async {
    var gHex = '';
    final uuidRaw = _childText(groupNode, 'UUID').trim();
    if (uuidRaw.isNotEmpty) {
      try {
        gHex = FuinCrypto.bytesToHex(base64Decode(uuidRaw));
      } catch (_) {}
    }
    if (recycleBinHex.isNotEmpty && gHex == recycleBinHex) return;

    final gName = _childText(groupNode, 'Name').trim();
    final isRoot = pathParts.isEmpty;
    final nextPath = isRoot ? <String>[''] : <String>[...pathParts, gName];
    final category = nextPath.skip(1).where((s) => s.isNotEmpty).join(' / ');

    for (final child in groupNode.children) {
      if (child.tag == 'Entry') {
        var e = _parseEntryNode(child, category.isNotEmpty ? category : 'Diğer');
        final parsedAtts = await _parseEntryBinaries(
          child,
          innerBinaries,
          importedBytesBox,
        );
        if (parsedAtts.isNotEmpty) {
          e = e.copyWith(attachments: parsedAtts);
        }
        final hasData = e.site.isNotEmpty ||
            e.username.isNotEmpty ||
            (e.password?.toString().isNotEmpty == true) ||
            e.url.isNotEmpty ||
            e.notes.isNotEmpty ||
            e.cardNumber.isNotEmpty ||
            e.secureNote.isNotEmpty ||
            e.sshPublicKey.isNotEmpty ||
            e.sshPrivateKey.isNotEmpty ||
            parsedAtts.isNotEmpty;
        if (hasData) out.add(e);
      } else if (child.tag == 'Group') {
        await _collectEntriesFromGroup(
          child,
          nextPath,
          recycleBinHex,
          out,
          innerBinaries,
          importedBytesBox,
        );
      }
    }
  }

  static Future<Uint8List> _computeCompositeKey(
    String password,
    Uint8List? keyFileBytes,
  ) async {
    final hasPassword = password.isNotEmpty;
    final hasKeyFile = keyFileBytes != null && keyFileBytes.length == 32;
    if (!hasPassword && !hasKeyFile) {
      throw const KdbxException(
        'KDBX için parola veya 32 baytlık anahtar dosyası gereklidir.',
      );
    }
    if (password.length > 1024) {
      throw const KdbxException('Geçersiz KDBX parolası.');
    }

    Uint8List? pwBuf;
    Uint8List? pwSha;
    Uint8List? combined;
    try {
      if (hasPassword && hasKeyFile) {
        pwBuf = Uint8List.fromList(utf8.encode(password));
        pwSha = await FuinCrypto.sha256Bytes(pwBuf);
        combined = Uint8List(pwSha.length + keyFileBytes.length);
        combined.setRange(0, pwSha.length, pwSha);
        combined.setRange(pwSha.length, combined.length, keyFileBytes);
        return await FuinCrypto.sha256Bytes(combined);
      }
      if (hasPassword) {
        pwBuf = Uint8List.fromList(utf8.encode(password));
        pwSha = await FuinCrypto.sha256Bytes(pwBuf);
        return await FuinCrypto.sha256Bytes(pwSha);
      }
      return await FuinCrypto.sha256Bytes(keyFileBytes!);
    } finally {
      FuinCrypto.zeroize(pwBuf);
      FuinCrypto.zeroize(pwSha);
      FuinCrypto.zeroize(combined);
    }
  }

  /// Decrypts and parses a KDBX 4.0 `.kdbx` file into plaintext `VaultEntry` objects.
  static Future<List<VaultEntry>> importKdbx4(
    Uint8List buf,
    String password, {
    Uint8List? keyFileBytes,
  }) async {
    if (buf.length < 16) {
      throw const KdbxException('Geçersiz KDBX dosyası.');
    }
    if (buf.length > _maxKdbxBytes) {
      throw const KdbxException('KDBX dosyası 20 MB sınırını aşıyor.');
    }
    if (keyFileBytes != null && keyFileBytes.length != 32) {
      throw const KdbxException('Geçersiz anahtar dosyası boyutu.');
    }
    if ((password.isEmpty && keyFileBytes == null) || password.length > 1024) {
      throw const KdbxException('Geçersiz KDBX parolası.');
    }

    final bd = ByteData.sublistView(buf);
    if (!looksLikeKdbx(buf)) {
      throw const KdbxException('Geçerli bir KeePass (.kdbx) dosyası değil.');
    }
    final minor = bd.getUint16(8, Endian.little);
    final major = bd.getUint16(10, Endian.little);
    if (major != 4) {
      throw KdbxException(
        'Yalnızca KDBX 4.x dosyaları desteklenir (algılanan: $major.$minor).',
        code: 'unsupported_version',
      );
    }

    var off = 12;
    Uint8List? cipherId;
    var compressionFlags = 0;
    Uint8List? masterSeed;
    Uint8List? encryptionIv;
    Map<String, Object?>? kdfParams;

    while (true) {
      if (off + 5 > buf.length) {
        throw const KdbxException('Truncated KDBX header');
      }
      final fieldId = buf[off];
      final size = bd.getUint32(off + 1, Endian.little);
      off += 5;
      if (size > _maxKdbxBytes || off + size > buf.length) {
        throw const KdbxException('Invalid KDBX header field size');
      }
      final data = buf.sublist(off, off + size);
      off += size;
      if (fieldId == _outerEnd) {
        break;
      } else if (fieldId == _outerCipherId) {
        cipherId = data;
      } else if (fieldId == _outerCompression) {
        compressionFlags =
            ByteData.sublistView(data).getUint32(0, Endian.little);
      } else if (fieldId == _outerMasterSeed) {
        masterSeed = data;
      } else if (fieldId == _outerIv) {
        encryptionIv = data;
      } else if (fieldId == _outerKdf) {
        kdfParams = _readVariantDictionary(data);
      }
    }

    final outerHeaderBytes = buf.sublist(0, off);
    if (off + 64 > buf.length) {
      throw const KdbxException('Missing KDBX header hashes');
    }
    final expectedSha = buf.sublist(off, off + 32);
    final expectedHmac = buf.sublist(off + 32, off + 64);
    off += 64;

    final actualSha = await FuinCrypto.sha256Bytes(outerHeaderBytes);
    if (!FuinCrypto.constantTimeEquals(actualSha, expectedSha)) {
      throw const KdbxException('KDBX başlık özeti eşleşmedi.');
    }
    if (cipherId == null ||
        masterSeed == null ||
        masterSeed.length != 32 ||
        encryptionIv == null ||
        kdfParams == null) {
      throw const KdbxException('Eksik KDBX 4.0 başlık alanları.');
    }
    if (compressionFlags != 0 && compressionFlags != 1) {
      throw const KdbxException('Desteklenmeyen KDBX sıkıştırma bayrağı.');
    }

    Uint8List? compositeKey;
    Uint8List? transformedKey;
    Uint8List? masterKey;
    Uint8List? hmacKeyBase;
    Uint8List? headerHmacKey;
    Uint8List? decryptedPayload;
    Uint8List? plainData;
    Uint8List? streamKey;
    _InnerRandomStream? innerStream;

    try {
      compositeKey = await _computeCompositeKey(password, keyFileBytes);

      transformedKey = await _deriveTransformedKey(compositeKey, kdfParams);
      masterKey = await FuinCrypto.sha256Bytes(
        <int>[...masterSeed, ...transformedKey],
      );
      hmacKeyBase = Uint8List.fromList(
        (await _sha512.hash(<int>[...masterSeed, ...transformedKey, 0x01]))
            .bytes,
      );
      headerHmacKey = Uint8List.fromList(
        (await _sha512.hash(<int>[...Uint8List(8)..fillRange(0, 8, 0xff), ...hmacKeyBase]))
            .bytes,
      );

      final actualHmac = await _hmac(headerHmacKey, outerHeaderBytes);
      if (!FuinCrypto.constantTimeEquals(actualHmac, expectedHmac)) {
        throw const KdbxException(
          'KDBX parolası yanlış veya dosya bozuk.',
          code: 'wrong_password',
        );
      }

      final encryptedChunks = BytesBuilder(copy: false);
      var totalEncLen = 0;
      var blockIdx = 0;
      var terminated = false;

      while (off < buf.length) {
        if (off + 36 > buf.length) {
          throw const KdbxException('Truncated KDBX HMAC block');
        }
        final bHmac = buf.sublist(off, off + 32);
        final bLen = bd.getUint32(off + 32, Endian.little);
        off += 36;
        if (bLen > _maxKdbxBytes || off + bLen > buf.length) {
          throw const KdbxException('Invalid KDBX HMAC block size');
        }
        final bData = buf.sublist(off, off + bLen);
        off += bLen;

        final bKey = Uint8List.fromList(
          (await _sha512.hash(<int>[..._u64le(blockIdx), ...hmacKeyBase])).bytes,
        );
        final expBHmac = await _hmac(
          bKey,
          <int>[..._u64le(blockIdx), ..._u32le(bLen), ...bData],
        );
        FuinCrypto.zeroize(bKey);
        if (!FuinCrypto.constantTimeEquals(expBHmac, bHmac)) {
          throw const KdbxException('KDBX blok HMAC doğrulaması başarısız.');
        }

        if (bLen == 0) {
          terminated = true;
          break;
        }
        totalEncLen += bLen;
        if (totalEncLen > _maxKdbxBytes) {
          throw const KdbxException('KDBX verisi 20 MB sınırını aşıyor.');
        }
        encryptedChunks.add(bData);
        blockIdx++;
      }
      if (!terminated) {
        throw const KdbxException('Missing KDBX terminating block');
      }

      final encryptedPayload = encryptedChunks.takeBytes();
      final cipherHex = FuinCrypto.bytesToHex(cipherId);
      if (cipherHex == _cipherChacha20Hex) {
        if (encryptionIv.length != 12) {
          throw const KdbxException('Invalid ChaCha20 IV length');
        }
        decryptedPayload = _chacha20Xor(masterKey, encryptionIv, encryptedPayload);
      } else if (cipherHex == _cipherAes256CbcHex) {
        if (encryptionIv.length != 16) {
          throw const KdbxException('Invalid AES-256-CBC IV length');
        }
        final decBytes = await _aesCbc.decrypt(
          SecretBox(encryptedPayload, nonce: encryptionIv, mac: Mac.empty),
          secretKey: SecretKey(masterKey),
        );
        decryptedPayload = Uint8List.fromList(decBytes);
      } else {
        throw const KdbxException('Desteklenmeyen KDBX şifreleme algoritması.');
      }

      if (compressionFlags == 1) {
        plainData = Uint8List.fromList(gzip.decode(decryptedPayload));
      } else {
        plainData = decryptedPayload;
      }

      var innerOff = 0;
      var streamId = _InnerRandomStream.streamNone;
      final innerBinaries = <Uint8List?>[];
      var totalInnerBinaryBytes = 0;
      final innerBd = ByteData.sublistView(plainData);
      while (true) {
        if (innerOff + 5 > plainData.length) {
          throw const KdbxException('Truncated KDBX inner header');
        }
        final iType = plainData[innerOff];
        final iSize = innerBd.getUint32(innerOff + 1, Endian.little);
        innerOff += 5;
        if (iSize > _maxKdbxBytes || innerOff + iSize > plainData.length) {
          throw const KdbxException('Invalid KDBX inner header field');
        }
        final iData = plainData.sublist(innerOff, innerOff + iSize);
        innerOff += iSize;
        if (iType == _innerEnd) {
          break;
        } else if (iType == _innerStreamId) {
          streamId = ByteData.sublistView(iData).getUint32(0, Endian.little);
        } else if (iType == _innerStreamKey) {
          streamKey = iData;
        } else if (iType == _innerBinary) {
          if (iSize > 1) {
            final binLen = iSize - 1;
            if (binLen <= AttachmentService.maxAttachmentBytes &&
                totalInnerBinaryBytes + binLen <=
                    AttachmentService.maxVaultAttachmentBytes) {
              innerBinaries.add(Uint8List.fromList(iData.sublist(1)));
              totalInnerBinaryBytes += binLen;
            } else {
              innerBinaries.add(null);
            }
          } else {
            innerBinaries.add(null);
          }
        }
      }

      final xmlStr = utf8.decode(plainData.sublist(innerOff));
      final docEl = _parseXmlSafe(xmlStr);
      innerStream = await _InnerRandomStream.create(streamId, streamKey);
      _decryptProtectedNodes(docEl, innerStream);

      var recycleHex = '';
      final metaNode = _childNode(docEl, 'Meta');
      final rbRaw = _childText(metaNode, 'RecycleBinUUID').trim();
      if (rbRaw.isNotEmpty) {
        try {
          recycleHex = FuinCrypto.bytesToHex(base64Decode(rbRaw));
        } catch (_) {}
      }

      final topGroup = _childNode(_childNode(docEl, 'Root'), 'Group');
      final out = <VaultEntry>[];
      try {
        if (topGroup != null) {
          await _collectEntriesFromGroup(
            topGroup,
            const <String>[],
            recycleHex,
            out,
            innerBinaries,
            <int>[0],
          );
        }
      } finally {
        for (final b in innerBinaries) {
          FuinCrypto.zeroize(b);
        }
      }
      return out;
    } finally {
      FuinCrypto.zeroize(compositeKey);
      FuinCrypto.zeroize(transformedKey);
      FuinCrypto.zeroize(masterKey);
      FuinCrypto.zeroize(hmacKeyBase);
      FuinCrypto.zeroize(headerHmacKey);
      FuinCrypto.zeroize(decryptedPayload);
      if (plainData != null && !identical(plainData, decryptedPayload)) {
        FuinCrypto.zeroize(plainData);
      }
      FuinCrypto.zeroize(streamKey);
      innerStream?.destroy();
    }
  }

  static String _renderXmlField(
    String key,
    String value,
    bool isProtected,
    _InnerRandomStream innerStream, {
    String indent = '      ',
  }) {
    final safeKey = _escapeXml(key);
    if (isProtected && value.isNotEmpty) {
      final plainBytes = Uint8List.fromList(utf8.encode(value));
      final encBytes = innerStream.xorBytes(plainBytes);
      final b64 = base64Encode(encBytes);
      FuinCrypto.zeroize(plainBytes);
      return '$indent<String><Key>$safeKey</Key><Value ProtectInMemory="True" Protected="True">$b64</Value></String>\n';
    }
    if (isProtected) {
      return '$indent<String><Key>$safeKey</Key><Value ProtectInMemory="True" Protected="True" /></String>\n';
    }
    return '$indent<String><Key>$safeKey</Key><Value>${_escapeXml(value)}</Value></String>\n';
  }

  static Future<String> _renderEntryXml(
    VaultEntry e,
    _InnerRandomStream innerStream, {
    required _BinaryCollector binaryCollector,
  }) async {
    final uuidB64 = base64Encode(FuinCrypto.randomBytes(16));
    final created = e.created > 0 ? e.created : DateTime.now().millisecondsSinceEpoch;
    final updated = e.updatedAt > 0
        ? e.updatedAt
        : (e.updated > 0 ? e.updated : created);
    final sb = StringBuffer()
      ..writeln('      <Entry>')
      ..writeln('        <UUID>$uuidB64</UUID>')
      ..writeln('        <IconID>0</IconID>')
      ..writeln('        <Times>')
      ..writeln('          <CreationTime>${_encodeKdbxTime(created)}</CreationTime>')
      ..writeln('          <LastModificationTime>${_encodeKdbxTime(updated)}</LastModificationTime>')
      ..writeln('        </Times>');

    final tagsStr = e.tags.map((t) => t.trim()).where((t) => t.isNotEmpty).join('; ');
    if (tagsStr.isNotEmpty) {
      sb.writeln('        <Tags>${_escapeXml(tagsStr)}</Tags>');
    }

    final title = e.site.isNotEmpty ? e.site : (e.isCard ? 'Kart' : 'Fuin');
    sb.write(_renderXmlField('Title', title, false, innerStream, indent: '        '));
    if (e.fav) {
      sb.write(_renderXmlField('FuinFavorite', 'true', false, innerStream, indent: '        '));
    }

    if (e.isCard) {
      sb
        ..write(_renderXmlField('FuinType', 'card', false, innerStream, indent: '        '))
        ..write(_renderXmlField('UserName', e.cardholderName, false, innerStream, indent: '        '))
        ..write(_renderXmlField('Password', e.cardNumber, true, innerStream, indent: '        '))
        ..write(_renderXmlField('Notes', e.notes, false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinCardholderName', e.cardholderName, false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinCardNumber', e.cardNumber, true, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinCardExpiry', e.cardExpiry, false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinCardCvv', e.cardCvv, true, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinCardPin', e.cardPin, true, innerStream, indent: '        '));
      if (e.cardBrand.isNotEmpty) {
        sb.write(_renderXmlField('FuinCardBrand', e.cardBrand, false, innerStream, indent: '        '));
      }
      if (e.cardLastFour.isNotEmpty) {
        sb.write(_renderXmlField('FuinCardLastFour', e.cardLastFour, false, innerStream, indent: '        '));
      }
    } else if (e.isNote) {
      sb
        ..write(_renderXmlField('FuinType', 'note', false, innerStream, indent: '        '))
        ..write(_renderXmlField('Notes', e.notes.isNotEmpty ? e.notes : e.secureNote, false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinSecureNote', e.secureNote.isNotEmpty ? e.secureNote : e.notes, false, innerStream, indent: '        '));
    } else if (e.isSshKey) {
      sb
        ..write(_renderXmlField('FuinType', 'ssh_key', false, innerStream, indent: '        '))
        ..write(_renderXmlField('UserName', e.sshKeyType.isNotEmpty ? e.sshKeyType : 'ssh-ed25519', false, innerStream, indent: '        '))
        ..write(_renderXmlField('Notes', e.notes, false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinSshAlgorithm', e.extra['sshAlgorithm']?.toString() ?? 'ed25519', false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinSshKeyType', e.sshKeyType, false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinSshPublicKey', e.sshPublicKey, false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinSshPrivateKey', e.sshPrivateKey, true, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinSshFingerprint', e.sshFingerprint, false, innerStream, indent: '        '));
    } else if (e.isPasskey) {
      sb
        ..write(_renderXmlField('FuinType', 'passkey', false, innerStream, indent: '        '))
        ..write(_renderXmlField('UserName', e.passkeyUserName.isNotEmpty ? e.passkeyUserName : e.username, false, innerStream, indent: '        '))
        ..write(_renderXmlField('URL', e.url, false, innerStream, indent: '        '))
        ..write(_renderXmlField('Notes', e.notes, false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinPasskeyRpId', e.passkeyRpId, false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinPasskeyRpName', e.extra['passkeyRpName']?.toString() ?? title, false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinPasskeyCredentialId', e.extra['passkeyCredentialId']?.toString() ?? '', false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinPasskeyUserHandle', e.extra['passkeyUserHandle']?.toString() ?? '', false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinPasskeyUserName', e.passkeyUserName, false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinPasskeyAlg', '${e.passkeyAlg ?? -7}', false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinPasskeySignCount', '${e.passkeySignCount}', false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinPasskeyPublicKeySpki', e.extra['passkeyPublicKeySpki']?.toString() ?? '', false, innerStream, indent: '        '))
        ..write(_renderXmlField('FuinPasskeyPrivateKey', e.extra['passkeyPrivateKey']?.toString() ?? '', true, innerStream, indent: '        '));
    } else {
      sb
        ..write(_renderXmlField('UserName', e.username, false, innerStream, indent: '        '))
        ..write(_renderXmlField('Password', e.password?.toString() ?? '', true, innerStream, indent: '        '))
        ..write(_renderXmlField('URL', e.url, false, innerStream, indent: '        '))
        ..write(_renderXmlField('Notes', e.notes, false, innerStream, indent: '        '));
      if (e.totp.isNotEmpty) {
        sb.write(_renderXmlField('otp', e.totp, true, innerStream, indent: '        '));
      }
      if (e.history.isNotEmpty) {
        sb.writeln('        <History>');
        for (final rev in e.history.take(5)) {
          final revPw = rev.password?.toString() ?? '';
          if (revPw.isEmpty) continue;
          final revDate = rev.date > 0 ? rev.date : updated;
          sb
            ..writeln('          <Entry>')
            ..writeln('            <UUID>$uuidB64</UUID>')
            ..writeln('            <Times>')
            ..writeln('              <CreationTime>${_encodeKdbxTime(created)}</CreationTime>')
            ..writeln('              <LastModificationTime>${_encodeKdbxTime(revDate)}</LastModificationTime>')
            ..writeln('            </Times>')
            ..write(_renderXmlField('Title', title, false, innerStream, indent: '            '))
            ..write(_renderXmlField('UserName', e.username, false, innerStream, indent: '            '))
            ..write(_renderXmlField('Password', revPw, true, innerStream, indent: '            '))
            ..writeln('          </Entry>');
        }
        sb.writeln('        </History>');
      }
    }

    for (final cf in e.customFields.take(20)) {
      if (_reservedStringKeys.contains(cf.label) || cf.label.trim().isEmpty) {
        continue;
      }
      sb.write(
        _renderXmlField(
          cf.label.trim(),
          cf.value?.toString() ?? '',
          cf.hidden,
          innerStream,
          indent: '        ',
        ),
      );
    }

    for (final att in e.attachments.take(AttachmentService.maxAttachmentsPerEntry)) {
      final ref = await binaryCollector.register(att);
      if (ref != null) {
        final safeKey = AttachmentService.sanitizeName(att.name);
        sb.writeln(
          '        <Binary><Key>${_escapeXml(safeKey)}</Key><Value Ref="$ref" /></Binary>',
        );
      }
    }

    sb.writeln('      </Entry>');
    return sb.toString();
  }

  static Future<String> _buildKdbxXml(
    List<VaultEntry> entries,
    _InnerRandomStream innerStream,
    String dbName,
    _BinaryCollector binaryCollector,
  ) async {
    final grouped = <String, List<VaultEntry>>{};
    final rootEntries = <VaultEntry>[];

    for (final e in entries) {
      if (e.isDeleted) continue;
      final cat = e.category.trim();
      if (cat.isEmpty || cat == 'Genel' || cat == 'Diğer') {
        rootEntries.add(e);
      } else {
        grouped.putIfAbsent(cat, () => <VaultEntry>[]).add(e);
      }
    }

    final nowB64 = _encodeKdbxTime(DateTime.now().millisecondsSinceEpoch);
    final rootUuidB64 = base64Encode(FuinCrypto.randomBytes(16));
    final sb = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="utf-8" standalone="yes"?>')
      ..writeln('<KeePassFile>')
      ..writeln('  <Meta>')
      ..writeln('    <Generator>Fuin</Generator>')
      ..writeln('    <DatabaseName>${_escapeXml(dbName)}</DatabaseName>')
      ..writeln('    <DatabaseNameChanged>$nowB64</DatabaseNameChanged>')
      ..writeln('    <MemoryProtection>')
      ..writeln('      <ProtectTitle>False</ProtectTitle>')
      ..writeln('      <ProtectUserName>False</ProtectUserName>')
      ..writeln('      <ProtectPassword>True</ProtectPassword>')
      ..writeln('      <ProtectURL>False</ProtectURL>')
      ..writeln('      <ProtectNotes>False</ProtectNotes>')
      ..writeln('    </MemoryProtection>')
      ..writeln('    <RecycleBinEnabled>False</RecycleBinEnabled>')
      ..writeln('    <HistoryMaxItems>10</HistoryMaxItems>')
      ..writeln('  </Meta>')
      ..writeln('  <Root>')
      ..writeln('    <Group>')
      ..writeln('      <UUID>$rootUuidB64</UUID>')
      ..writeln('      <Name>Fuin</Name>')
      ..writeln('      <IconID>48</IconID>');

    for (final e in rootEntries) {
      sb.write(
        await _renderEntryXml(
          e,
          innerStream,
          binaryCollector: binaryCollector,
        ),
      );
    }
    for (final kv in grouped.entries) {
      final grpUuid = base64Encode(FuinCrypto.randomBytes(16));
      sb
        ..writeln('      <Group>')
        ..writeln('        <UUID>$grpUuid</UUID>')
        ..writeln('        <Name>${_escapeXml(kv.key)}</Name>');
      for (final e in kv.value) {
        sb.write(
          await _renderEntryXml(
            e,
            innerStream,
            binaryCollector: binaryCollector,
          ),
        );
      }
      sb.writeln('      </Group>');
    }

    sb
      ..writeln('    </Group>')
      ..writeln('  </Root>')
      ..writeln('</KeePassFile>');
    return sb.toString();
  }

  /// Exports decrypted vault entries into a standard KDBX 4.0 byte buffer
  /// (Argon2id + ChaCha20 + GZip + HMAC-SHA256 blocks) compatible with KeePassXC and Fuin Desktop/RN.
  static Future<Uint8List> exportKdbx4(
    List<VaultEntry> entries,
    String password, {
    Uint8List? keyFileBytes,
    String dbName = 'Fuin Vault',
    int memoryBytes = 64 * 1024 * 1024,
    int iterations = 3,
    int parallelism = 1,
  }) async {
    if (keyFileBytes != null && keyFileBytes.length != 32) {
      throw const KdbxException('Geçersiz anahtar dosyası boyutu.');
    }
    if ((password.isEmpty && keyFileBytes == null) || password.length > 1024) {
      throw const KdbxException('Geçersiz KDBX parolası.');
    }

    final kdfSalt = FuinCrypto.randomBytes(32);
    final masterSeed = FuinCrypto.randomBytes(32);
    final encryptionIv = FuinCrypto.randomBytes(12);
    final innerStreamKey = FuinCrypto.randomBytes(64);
    final argonUuid = FuinCrypto.hexToBytes(_kdfArgon2idHex);

    final kdfDict = _writeVariantDictionary(<(String, int, Object)>[
      (r'$UUID', _vdByteArray, argonUuid),
      ('S', _vdByteArray, kdfSalt),
      ('P', _vdUint32, parallelism),
      ('M', _vdUint64, memoryBytes),
      ('I', _vdUint64, iterations),
      ('V', _vdUint32, 19),
    ]);

    final preamble = Uint8List(12);
    final pBd = ByteData.sublistView(preamble);
    pBd.setUint32(0, _kdbxSig1, Endian.little);
    pBd.setUint32(4, _kdbxSig2, Endian.little);
    pBd.setUint16(8, 0, Endian.little);
    pBd.setUint16(10, 4, Endian.little);

    final outerHeaderBytes = (BytesBuilder(copy: false)
          ..add(preamble)
          ..add(_tlv(_outerCipherId, FuinCrypto.hexToBytes(_cipherChacha20Hex)))
          ..add(_tlv(_outerCompression, _u32le(1)))
          ..add(_tlv(_outerMasterSeed, masterSeed))
          ..add(_tlv(_outerIv, encryptionIv))
          ..add(_tlv(_outerKdf, kdfDict))
          ..add(
            _tlv(_outerEnd, Uint8List.fromList(<int>[0x0d, 0x0a, 0x0d, 0x0a])),
          ))
        .takeBytes();

    Uint8List? compositeKey;
    Uint8List? transformedKey;
    Uint8List? masterKey;
    Uint8List? hmacKeyBase;
    Uint8List? headerHmacKey;
    _InnerRandomStream? innerStream;

    try {
      compositeKey = await _computeCompositeKey(password, keyFileBytes);

      transformedKey = await FuinArgon2.deriveKeyRaw(
        compositeKey,
        kdfSalt,
        FuinArgon2Params(
          memoryKiB: memoryBytes ~/ 1024,
          iterations: iterations,
          parallelism: parallelism,
        ),
        type: FuinArgon2Type.argon2id,
      );

      masterKey = await FuinCrypto.sha256Bytes(
        <int>[...masterSeed, ...transformedKey],
      );
      hmacKeyBase = Uint8List.fromList(
        (await _sha512.hash(<int>[...masterSeed, ...transformedKey, 0x01]))
            .bytes,
      );
      headerHmacKey = Uint8List.fromList(
        (await _sha512.hash(<int>[...Uint8List(8)..fillRange(0, 8, 0xff), ...hmacKeyBase]))
            .bytes,
      );

      final headerSha = await FuinCrypto.sha256Bytes(outerHeaderBytes);
      final headerHmac = await _hmac(headerHmacKey, outerHeaderBytes);

      innerStream = await _InnerRandomStream.create(
        _InnerRandomStream.streamChacha20,
        innerStreamKey,
      );
      final binaryCollector = _BinaryCollector();
      late final List<int> xmlBytes;
      late final Uint8List innerHeader;
      try {
        xmlBytes = utf8.encode(
          await _buildKdbxXml(entries, innerStream, dbName, binaryCollector),
        );
        final innerBuilder = BytesBuilder(copy: false)
          ..add(_tlv(_innerStreamId, _u32le(_InnerRandomStream.streamChacha20)))
          ..add(_tlv(_innerStreamKey, innerStreamKey));
        for (final bin in binaryCollector.buffers) {
          final flagged = Uint8List(bin.length + 1);
          flagged[0] = 0x01;
          flagged.setRange(1, flagged.length, bin);
          innerBuilder.add(_tlv(_innerBinary, flagged));
          FuinCrypto.zeroize(flagged);
        }
        innerBuilder.add(_tlv(_innerEnd, Uint8List(0)));
        innerHeader = innerBuilder.takeBytes();
      } finally {
        binaryCollector.zeroAll();
      }

      final rawPayload = <int>[...innerHeader, ...xmlBytes];
      final compressedPayload = Uint8List.fromList(gzip.encode(rawPayload));
      final encryptedPayload =
          _chacha20Xor(masterKey, encryptionIv, compressedPayload);
      FuinCrypto.zeroize(compressedPayload);

      final out = BytesBuilder(copy: false)
        ..add(outerHeaderBytes)
        ..add(headerSha)
        ..add(headerHmac);

      var blockIdx = 0;
      for (var pos = 0; pos < encryptedPayload.length; pos += _blockSize) {
        final end = min(pos + _blockSize, encryptedPayload.length);
        final slice = Uint8List.sublistView(encryptedPayload, pos, end);
        final bKey = Uint8List.fromList(
          (await _sha512.hash(<int>[..._u64le(blockIdx), ...hmacKeyBase])).bytes,
        );
        final bHmac = await _hmac(
          bKey,
          <int>[..._u64le(blockIdx), ..._u32le(slice.length), ...slice],
        );
        FuinCrypto.zeroize(bKey);
        out
          ..add(bHmac)
          ..add(_u32le(slice.length))
          ..add(slice);
        blockIdx++;
      }

      final endKey = Uint8List.fromList(
        (await _sha512.hash(<int>[..._u64le(blockIdx), ...hmacKeyBase])).bytes,
      );
      final endHmac =
          await _hmac(endKey, <int>[..._u64le(blockIdx), ..._u32le(0)]);
      FuinCrypto.zeroize(endKey);
      out
        ..add(endHmac)
        ..add(_u32le(0));

      return out.takeBytes();
    } finally {
      FuinCrypto.zeroize(innerStreamKey);
      FuinCrypto.zeroize(compositeKey);
      FuinCrypto.zeroize(transformedKey);
      FuinCrypto.zeroize(masterKey);
      FuinCrypto.zeroize(hmacKeyBase);
      FuinCrypto.zeroize(headerHmacKey);
      innerStream?.destroy();
    }
  }
}
