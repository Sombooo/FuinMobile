import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'fuin_argon2.dart';
import 'vault_format_v2.dart';

class FuinBackupEnvelope {
  const FuinBackupEnvelope({required this.ciphertext, this.kdf});

  final String ciphertext;
  final String? kdf;
}

class FuinCrypto {
  FuinCrypto._();

  static const int saltBytes = 32;
  static const int ivBytes = 12;
  static const int tagBytes = 16;
  static const int headerBytes = saltBytes + ivBytes + tagBytes; // 60 bytes
  static const String mobileKdfId = 'argon2id-64m-3t-1p';
  static const int maxLocalVaultB64Length = 26843545;
  static const int maxBackupB64Length = 26843545;

  static final Random _secureRandom = Random.secure();
  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Sha256 _sha256 = Sha256();
  static final Hmac _hmacSha256 = Hmac.sha256();

  static Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _secureRandom.nextInt(256);
    }
    return out;
  }

  static void zeroize(Uint8List? bytes) {
    if (bytes == null || bytes.isEmpty) return;
    bytes.fillRange(0, bytes.length, 0);
  }

  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static String bytesToHex(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write((b & 0xff).toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static Uint8List hexToBytes(String hex) {
    final clean = hex.trim();
    if (clean.length.isOdd) {
      throw const FormatException('Odd hex length');
    }
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static Future<Uint8List> sha256Bytes(List<int> data) async {
    final digest = await _sha256.hash(data);
    return Uint8List.fromList(digest.bytes);
  }

  static Future<String> sha256Hex(String input) async {
    final bytes = utf8.encode(input);
    final digest = await _sha256.hash(bytes);
    return bytesToHex(digest.bytes);
  }

  static Future<Uint8List> hmacSha256(
    Uint8List key,
    List<int> message,
  ) async {
    final mac = await _hmacSha256.calculateMac(
      message,
      secretKey: SecretKey(key),
    );
    return Uint8List.fromList(mac.bytes);
  }

  static Future<String> encryptLocalVaultBytes(
    String vaultJsonString,
    Uint8List passwordBytes,
  ) async {
    final salt = randomBytes(saltBytes);
    final iv = randomBytes(ivBytes);
    Uint8List? localKey;
    Uint8List? plainBytes;

    try {
      localKey = await FuinArgon2.deriveKeyRaw(
        passwordBytes,
        salt,
        FuinArgon2Params.mobileLocal,
      );
      plainBytes = Uint8List.fromList(utf8.encode(vaultJsonString));

      final secretBox = await _aesGcm.encrypt(
        plainBytes,
        secretKey: SecretKey(localKey),
        nonce: iv,
      );

      final packet = Uint8List(
        headerBytes + secretBox.cipherText.length,
      );
      packet.setRange(0, saltBytes, salt);
      packet.setRange(saltBytes, saltBytes + ivBytes, iv);
      packet.setRange(saltBytes + ivBytes, headerBytes, secretBox.mac.bytes);
      packet.setRange(headerBytes, packet.length, secretBox.cipherText);
      return base64Encode(packet);
    } finally {
      zeroize(localKey);
      zeroize(plainBytes);
      zeroize(salt);
      zeroize(iv);
    }
  }

  static Future<String> encryptLocalVault(
    String vaultJsonString,
    String password,
  ) async {
    final pwdBytes = Uint8List.fromList(utf8.encode(password));
    try {
      return await encryptLocalVaultBytes(vaultJsonString, pwdBytes);
    } finally {
      zeroize(pwdBytes);
    }
  }

  static Future<String> decryptPacketWithParamsBytes(
    String b64Packet,
    Uint8List passwordBytes,
    FuinArgon2Params params,
  ) async {
    if (b64Packet.length < 80 || b64Packet.length > maxBackupB64Length) {
      throw const FormatException('Invalid vault packet size');
    }

    Uint8List? payload;
    Uint8List? localKey;
    Uint8List? decryptedBytes;

    try {
      payload = Uint8List.fromList(base64Decode(b64Packet));
      if (payload.length < headerBytes) {
        throw const FormatException('Invalid decoded packet length');
      }

      final salt = Uint8List.sublistView(payload, 0, saltBytes);
      final iv = Uint8List.sublistView(payload, saltBytes, saltBytes + ivBytes);
      final tag = Uint8List.sublistView(payload, saltBytes + ivBytes, headerBytes);
      final ciphertext = Uint8List.sublistView(payload, headerBytes);

      localKey = await FuinArgon2.deriveKeyRaw(passwordBytes, salt, params);

      final secretBox = SecretBox(
        ciphertext,
        nonce: iv,
        mac: Mac(tag),
      );
      final decrypted = await _aesGcm.decrypt(
        secretBox,
        secretKey: SecretKey(localKey),
      );
      decryptedBytes = Uint8List.fromList(decrypted);
      return utf8.decode(decryptedBytes);
    } finally {
      zeroize(localKey);
      zeroize(payload);
      zeroize(decryptedBytes);
    }
  }

  static Future<String> decryptPacketWithParams(
    String b64Packet,
    String password,
    FuinArgon2Params params,
  ) async {
    final pwdBytes = Uint8List.fromList(utf8.encode(password));
    try {
      return await decryptPacketWithParamsBytes(b64Packet, pwdBytes, params);
    } finally {
      zeroize(pwdBytes);
    }
  }

  static Future<String> decryptLocalVaultBytes(
    String b64Packet,
    Uint8List passwordBytes,
  ) {
    if (VaultFormatV2.isVaultV2Envelope(b64Packet)) {
      return VaultFormatV2.decryptEnvelopeBytes(b64Packet, passwordBytes);
    }
    if (b64Packet.length > maxLocalVaultB64Length) {
      throw const FormatException('Invalid local vault packet size');
    }
    return decryptPacketWithParamsBytes(
      b64Packet,
      passwordBytes,
      FuinArgon2Params.mobileLocal,
    );
  }

  static Future<String> decryptLocalVault(String b64Packet, String password) {
    if (VaultFormatV2.isVaultV2Envelope(b64Packet)) {
      final pwdBytes = Uint8List.fromList(utf8.encode(password));
      return VaultFormatV2.decryptEnvelopeBytes(b64Packet, pwdBytes)
          .whenComplete(() => zeroize(pwdBytes));
    }
    if (b64Packet.length > maxLocalVaultB64Length) {
      throw const FormatException('Invalid local vault packet size');
    }
    return decryptPacketWithParams(
      b64Packet,
      password,
      FuinArgon2Params.mobileLocal,
    );
  }

  static FuinBackupEnvelope extractFuinBackupEnvelope(String rawContent) {
    final trimmed = rawContent.trim();
    var ciphertext = '';
    String? kdf;

    if (trimmed.startsWith('{') || trimmed.startsWith('"')) {
      final decoded = jsonDecode(trimmed);
      if (decoded is String) {
        ciphertext = decoded;
      } else if (decoded is Map) {
        if (decoded['ciphertext'] is String) {
          ciphertext = decoded['ciphertext'] as String;
          if (decoded['kdf'] is String) {
            kdf = decoded['kdf'] as String;
          }
        } else if (decoded['data'] is String && decoded['iv'] == null) {
          ciphertext = decoded['data'] as String;
        }
      }
    } else {
      ciphertext = trimmed;
    }

    if (ciphertext.length < 80) {
      throw const FormatException('invalid-fuin-format');
    }

    return FuinBackupEnvelope(ciphertext: ciphertext, kdf: kdf);
  }

  static Future<String> encryptFuinBackupEnvelopeBytes(
    String vaultJsonString,
    Uint8List passwordBytes,
  ) async {
    final ciphertext =
        await encryptLocalVaultBytes(vaultJsonString, passwordBytes);
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert(<String, dynamic>{
      'format': 'fuin-encrypted-backup',
      'version': 1,
      'kdf': mobileKdfId,
      'exportedAt': DateTime.now().millisecondsSinceEpoch,
      'ciphertext': ciphertext,
    });
  }

  static Future<String> encryptFuinBackupEnvelope(
    String vaultJsonString,
    String password,
  ) async {
    final pwdBytes = Uint8List.fromList(utf8.encode(password));
    try {
      return await encryptFuinBackupEnvelopeBytes(vaultJsonString, pwdBytes);
    } finally {
      zeroize(pwdBytes);
    }
  }

  static Future<String> decryptFuinBackup(
    String rawOrCiphertext,
    String password, {
    String? knownKdf,
  }) async {
    final trimmed = rawOrCiphertext.trim();
    if (VaultFormatV2.isVaultV2Envelope(trimmed)) {
      final pwdBytes = Uint8List.fromList(utf8.encode(password));
      try {
        return await VaultFormatV2.decryptEnvelopeBytes(trimmed, pwdBytes);
      } finally {
        zeroize(pwdBytes);
      }
    }
    var ciphertext = rawOrCiphertext;
    var kdf = knownKdf;
    if (kdf == null && trimmed.startsWith('{')) {
      final extracted = extractFuinBackupEnvelope(rawOrCiphertext);
      ciphertext = extracted.ciphertext;
      kdf = extracted.kdf;
      if (VaultFormatV2.isVaultV2Envelope(ciphertext)) {
        final pwdBytes = Uint8List.fromList(utf8.encode(password));
        try {
          return await VaultFormatV2.decryptEnvelopeBytes(ciphertext, pwdBytes);
        } finally {
          zeroize(pwdBytes);
        }
      }
    }
    final params = kdf == mobileKdfId
        ? FuinArgon2Params.mobileLocal
        : FuinArgon2Params.desktopVault;
    return decryptPacketWithParams(ciphertext, password, params);
  }
}
