import 'dart:convert';
import 'dart:typed_data';

import '../crypto/fuin_crypto.dart';

class KeyfileException implements Exception {
  const KeyfileException(this.message, {this.code = 'keyfile_error'});

  final String message;
  final String code;

  @override
  String toString() => message;
}

class ParsedKeyfile {
  const ParsedKeyfile({
    required this.keyBytes,
    required this.hashHint,
    required this.format,
  });

  final Uint8List keyBytes;
  final String hashHint;
  final String format;
}

class GeneratedKeyfile {
  const GeneratedKeyfile({
    required this.xml,
    required this.keyBytes,
    required this.hashHint,
  });

  final String xml;
  final Uint8List keyBytes;
  final String hashHint;
}

/// KeePass KeyFile v2.0 (`.keyx`) generator, parser & Fuin vault key mixer.
///
/// Exact 1:1 parity with Desktop `services/importers/keyfileService.js`.
/// Supported formats (bounded at 64 KB, XXE-proof):
///   1. KeePass XML v2.0 (`.keyx`) — 32-byte hex `<Data Hash="AABBCCDD">`
///   2. KeePass XML v1.0 (`.key`)  — base64 32-byte `<Data>`
///   3. Raw 32-byte binary keyfile
///   4. 64-char ASCII hex keyfile
///   5. Arbitrary binary/text keyfile (SHA-256 fallback)
class KeyfileService {
  KeyfileService._();

  static const int maxKeyfileBytes = 65536;
  static const String keyfileSecretPrefix = 'fuin-kf1:';
  static const String keyfileHmacDomain = 'fuin-keyfile-v1:';

  static final RegExp _xxeRe = RegExp(
    r'<!\s*(DOCTYPE|ENTITY)\b',
    caseSensitive: false,
  );
  static final RegExp _keyFileTagRe = RegExp(
    r'<KeyFile\b',
    caseSensitive: false,
  );
  static final RegExp _dataTagRe = RegExp(
    r'<Data(\s[^>]*)?>([\s\S]*?)</Data>',
    caseSensitive: false,
  );
  static final RegExp _hashAttrRe = RegExp(
    r'''\bHash\s*=\s*["']([0-9a-fA-F]{8})["']''',
    caseSensitive: false,
  );
  static final RegExp _hex64Re = RegExp(r'^[0-9a-fA-F]{64}$');
  static final RegExp _hashHintRe = RegExp(r'^[0-9a-fA-F]{8}$');
  static final RegExp _base64Re = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');

  static bool isValidHashHint(String? value) {
    return value != null && _hashHintRe.hasMatch(value);
  }

  static Future<String> computeHashHint(Uint8List keyBytes) async {
    final digest = await FuinCrypto.sha256Bytes(keyBytes);
    try {
      return FuinCrypto.bytesToHex(digest.sublist(0, 4)).toUpperCase();
    } finally {
      FuinCrypto.zeroize(digest);
    }
  }

  static String _formatHexGroups(String hexUpper) {
    final clean = hexUpper.trim();
    final lines = <String>[];
    for (var i = 0; i < clean.length; i += 16) {
      final end = (i + 16 < clean.length) ? i + 16 : clean.length;
      final chunk = clean.substring(i, end);
      final spaced = chunk.length > 8
          ? '${chunk.substring(0, 8)} ${chunk.substring(8)}'
          : chunk;
      lines.add('      $spaced');
    }
    return lines.join('\n');
  }

  /// Generates a fresh standard KeePass XML v2.0 (`.keyx`) keyfile.
  static Future<GeneratedKeyfile> generateKeyxXml() async {
    final keyBytes = FuinCrypto.randomBytes(32);
    final hashHint = await computeHashHint(keyBytes);
    final hexUpper = FuinCrypto.bytesToHex(keyBytes).toUpperCase();
    final xml = <String>[
      '<?xml version="1.0" encoding="utf-8"?>',
      '<KeyFile>',
      '  <Meta>',
      '    <Version>2.0</Version>',
      '  </Meta>',
      '  <Key>',
      '    <Data Hash="$hashHint">',
      _formatHexGroups(hexUpper),
      '    </Data>',
      '  </Key>',
      '</KeyFile>',
      '',
    ].join('\n');

    return GeneratedKeyfile(xml: xml, keyBytes: keyBytes, hashHint: hashHint);
  }

  static String _stripUtf8Bom(String text) {
    if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) {
      return text.substring(1);
    }
    return text;
  }

  static String? _extractXmlTagText(String xml, String tagName) {
    final re = RegExp(
      '<$tagName(?:\\s[^>]*)?>([\\s\\S]*?)</$tagName>',
      caseSensitive: false,
    );
    final m = re.firstMatch(xml);
    return m?.group(1);
  }

  static Future<ParsedKeyfile> _parseXmlKeyfile(String xmlText) async {
    if (_xxeRe.hasMatch(xmlText)) {
      throw const KeyfileException(
        'Unsafe XML declaration rejected in keyfile (XXE protection)',
        code: 'xxe_rejected',
      );
    }

    final version = (_extractXmlTagText(xmlText, 'Version') ?? '').trim();
    final dataMatch = _dataTagRe.firstMatch(xmlText);
    if (dataMatch == null) {
      throw const KeyfileException(
        'Malformed XML keyfile: missing <Data> element',
        code: 'malformed_xml',
      );
    }
    final attrs = dataMatch.group(1) ?? '';
    final body = (dataMatch.group(2) ?? '').replaceAll(RegExp(r'\s+'), '');

    if (version.startsWith('2')) {
      final hashMatch = _hashAttrRe.firstMatch(attrs);
      if (hashMatch == null) {
        throw const KeyfileException(
          'Malformed .keyx (v2.0): missing 8-char Hash attribute on <Data>',
          code: 'missing_hash',
        );
      }
      if (!_hex64Re.hasMatch(body)) {
        throw const KeyfileException(
          'Malformed .keyx (v2.0): <Data> must contain 64 hex characters',
          code: 'invalid_data',
        );
      }
      final keyBytes = FuinCrypto.hexToBytes(body);
      final actualHint = await computeHashHint(keyBytes);
      final expectedHint = hashMatch.group(1)!.toUpperCase();
      final actualBytes = ascii.encode(actualHint);
      final expectedBytes = ascii.encode(expectedHint);
      if (!FuinCrypto.constantTimeEquals(actualBytes, expectedBytes)) {
        FuinCrypto.zeroize(keyBytes);
        throw const KeyfileException(
          'Corrupted .keyx file: SHA-256 Hash prefix mismatch',
          code: 'hash_mismatch',
        );
      }
      return ParsedKeyfile(
        keyBytes: keyBytes,
        hashHint: actualHint,
        format: 'xml-v2',
      );
    }

    if (version.startsWith('1') || (version.isEmpty && body.isNotEmpty)) {
      if (!_base64Re.hasMatch(body)) {
        throw const KeyfileException(
          'Malformed XML keyfile (v1.0): invalid base64 <Data>',
          code: 'invalid_data',
        );
      }
      Uint8List keyBytes;
      try {
        keyBytes = Uint8List.fromList(base64Decode(body));
      } catch (_) {
        throw const KeyfileException(
          'Malformed XML keyfile (v1.0): invalid base64 <Data>',
          code: 'invalid_data',
        );
      }
      if (keyBytes.length != 32) {
        FuinCrypto.zeroize(keyBytes);
        throw const KeyfileException(
          'Malformed XML keyfile (v1.0): decoded key must be 32 bytes',
          code: 'invalid_data',
        );
      }
      final hint = await computeHashHint(keyBytes);
      return ParsedKeyfile(
        keyBytes: keyBytes,
        hashHint: hint,
        format: 'xml-v1',
      );
    }

    throw KeyfileException(
      'Unsupported XML keyfile version: ${version.isEmpty ? 'unknown' : version}',
      code: 'unsupported_version',
    );
  }

  /// Parses raw keyfile bytes into a verified 32-byte key buffer.
  static Future<ParsedKeyfile> parseKeyfileBytes(Uint8List input) async {
    if (input.isEmpty) {
      throw const KeyfileException('Keyfile is empty', code: 'empty');
    }
    if (input.length > maxKeyfileBytes) {
      throw const KeyfileException(
        'Keyfile exceeds maximum size limit (65536 bytes)',
        code: 'too_large',
      );
    }

    if (input.length == 32) {
      final keyBytes = Uint8List.fromList(input);
      final hint = await computeHashHint(keyBytes);
      return ParsedKeyfile(
        keyBytes: keyBytes,
        hashHint: hint,
        format: 'raw-32',
      );
    }

    final text = _stripUtf8Bom(utf8.decode(input, allowMalformed: true));
    final trimmed = text.trim();

    if (trimmed.startsWith('<') && _keyFileTagRe.hasMatch(trimmed)) {
      return _parseXmlKeyfile(trimmed);
    }
    if (trimmed.startsWith('<') && _xxeRe.hasMatch(trimmed)) {
      throw const KeyfileException(
        'Unsafe XML declaration rejected in keyfile (XXE protection)',
        code: 'xxe_rejected',
      );
    }

    if (_hex64Re.hasMatch(trimmed)) {
      final keyBytes = FuinCrypto.hexToBytes(trimmed);
      final hint = await computeHashHint(keyBytes);
      return ParsedKeyfile(
        keyBytes: keyBytes,
        hashHint: hint,
        format: 'hex-64',
      );
    }

    final keyBytes = await FuinCrypto.sha256Bytes(input);
    final hint = await computeHashHint(keyBytes);
    return ParsedKeyfile(
      keyBytes: keyBytes,
      hashHint: hint,
      format: 'hashed',
    );
  }

  /// Combines master password UTF-8 bytes with a verified 32-byte keyfile into
  /// the deterministic domain-separated ASCII secret fed into Argon2id:
  ///   `"fuin-kf1:" + lowercase_hex(HMAC-SHA256(keyBytes32, "fuin-keyfile-v1:" || passwordBytes))`
  ///
  /// Caller must call `FuinCrypto.zeroize` on the returned buffer.
  static Future<Uint8List> combineMasterAndKeyfileBytes(
    Uint8List passwordBytes,
    Uint8List keyBytes32,
  ) async {
    if (passwordBytes.isEmpty || passwordBytes.length > 4096) {
      throw const KeyfileException(
        'Invalid password for keyfile combination',
        code: 'invalid_password',
      );
    }
    if (keyBytes32.length != 32) {
      throw const KeyfileException(
        'Keyfile bytes must be exactly 32 bytes',
        code: 'invalid_keyfile',
      );
    }

    final domainBytes = utf8.encode(keyfileHmacDomain);
    final msg = Uint8List(domainBytes.length + passwordBytes.length);
    msg.setRange(0, domainBytes.length, domainBytes);
    msg.setRange(domainBytes.length, msg.length, passwordBytes);
    Uint8List? mac;
    try {
      mac = await FuinCrypto.hmacSha256(keyBytes32, msg);
      final combined = '$keyfileSecretPrefix${FuinCrypto.bytesToHex(mac)}';
      return Uint8List.fromList(ascii.encode(combined));
    } finally {
      FuinCrypto.zeroize(msg);
      FuinCrypto.zeroize(mac);
    }
  }

  /// String convenience wrapper matching Desktop `combineMasterAndKeyfile`.
  static Future<String> combineMasterAndKeyfile(
    String password,
    Uint8List keyBytes32,
  ) async {
    if (password.isEmpty || password.length > 1024) {
      throw const KeyfileException(
        'Invalid password for keyfile combination',
        code: 'invalid_password',
      );
    }
    final pwBytes = Uint8List.fromList(utf8.encode(password));
    Uint8List? outBytes;
    try {
      outBytes = await combineMasterAndKeyfileBytes(pwBytes, keyBytes32);
      return ascii.decode(outBytes);
    } finally {
      FuinCrypto.zeroize(pwBytes);
      FuinCrypto.zeroize(outBytes);
    }
  }
}
