import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../crypto/fuin_crypto.dart';

class GeneratedSshKeyPair {
  const GeneratedSshKeyPair({
    required this.algorithm,
    required this.keyType,
    required this.publicKey,
    required this.privateKeyPem,
    required this.fingerprint,
  });

  final String algorithm;
  final String keyType;
  final String publicKey;
  final String privateKeyPem;
  final String fingerprint;
}

class ParsedSshPublicKey {
  const ParsedSshPublicKey({
    required this.keyType,
    required this.algorithm,
    required this.fingerprint,
    required this.comment,
  });

  final String keyType;
  final String algorithm;
  final String fingerprint;
  final String comment;
}

/// Ed25519 SSH key generator & OpenSSH public key fingerprint parser
/// matching Fuin Desktop (`sshKeyEngine.js`) and RN (`sshKeyMobileService.js`).
class SshKeyService {
  SshKeyService._();

  static final Ed25519 _ed25519 = Ed25519();
  static final Sha256 _sha256 = Sha256();

  static const Set<String> _allowedKeyTypes = <String>{
    'ssh-ed25519',
    'ecdsa-sha2-nistp256',
    'ecdsa-sha2-nistp384',
    'ecdsa-sha2-nistp521',
    'ssh-rsa',
    'sk-ssh-ed25519@openssh.com',
    'sk-ecdsa-sha2-nistp256@openssh.com',
  };

  /// PKCS#8 DER prefix for an Ed25519 32-byte seed per RFC 8410.
  static const List<int> _ed25519Pkcs8Prefix = <int>[
    0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06,
    0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20,
  ];

  static Uint8List _encodeSshString(List<int> data) {
    final out = Uint8List(4 + data.length);
    ByteData.sublistView(out).setUint32(0, data.length, Endian.big);
    out.setAll(4, data);
    return out;
  }

  static String _wrapPem(String derB64) {
    final sb = StringBuffer()..writeln('-----BEGIN PRIVATE KEY-----');
    for (var i = 0; i < derB64.length; i += 64) {
      final end = (i + 64).clamp(0, derB64.length);
      sb.writeln(derB64.substring(i, end));
    }
    sb.write('-----END PRIVATE KEY-----');
    return sb.toString();
  }

  static String _sanitizeComment(String comment) {
    final clean = comment
        .replaceAll(RegExp(r'[\r\n\u0000-\u001f\u007f]'), ' ')
        .trim();
    if (clean.isEmpty) return 'fuin';
    return clean.length > 96 ? clean.substring(0, 96) : clean;
  }

  static Future<String> computeFingerprint(List<int> publicKeyBlob) async {
    final digest = await _sha256.hash(publicKeyBlob);
    final b64 = base64Encode(digest.bytes).replaceAll('=', '');
    return 'SHA256:$b64';
  }

  static Future<GeneratedSshKeyPair> generateEd25519({
    String comment = 'fuin',
  }) async {
    final keyPair = await _ed25519.newKeyPair();
    final seed = Uint8List.fromList(await keyPair.extractPrivateKeyBytes());
    final pubKey = await keyPair.extractPublicKey();
    final pubBytes = Uint8List.fromList(pubKey.bytes);

    try {
      const keyType = 'ssh-ed25519';
      final blob = Uint8List.fromList(<int>[
        ..._encodeSshString(utf8.encode(keyType)),
        ..._encodeSshString(pubBytes),
      ]);

      final authorizedKey =
          '$keyType ${base64Encode(blob)} ${_sanitizeComment(comment)}';
      final fingerprint = await computeFingerprint(blob);

      final pkcs8Der = Uint8List.fromList(<int>[
        ..._ed25519Pkcs8Prefix,
        ...seed,
      ]);
      final privateKeyPem = _wrapPem(base64Encode(pkcs8Der));
      FuinCrypto.zeroize(pkcs8Der);

      return GeneratedSshKeyPair(
        algorithm: 'ed25519',
        keyType: keyType,
        publicKey: authorizedKey,
        privateKeyPem: privateKeyPem,
        fingerprint: fingerprint,
      );
    } finally {
      FuinCrypto.zeroize(seed);
      FuinCrypto.zeroize(pubBytes);
    }
  }

  static Future<ParsedSshPublicKey?> parsePublicKeyLine(String rawText) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return null;
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length < 2) return null;
    final keyType = parts[0];
    final b64 = parts[1];
    if (!_allowedKeyTypes.contains(keyType)) return null;
    if (!RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(b64)) return null;

    try {
      final blob = base64Decode(b64);
      final fingerprint = await computeFingerprint(blob);
      final algorithm = switch (keyType) {
        'ssh-ed25519' || 'sk-ssh-ed25519@openssh.com' => 'ed25519',
        'ecdsa-sha2-nistp256' ||
        'sk-ecdsa-sha2-nistp256@openssh.com' =>
          'ecdsa-p256',
        'ecdsa-sha2-nistp384' => 'ecdsa-p384',
        'ecdsa-sha2-nistp521' => 'ecdsa-p521',
        'ssh-rsa' => 'rsa',
        _ => keyType,
      };
      return ParsedSshPublicKey(
        keyType: keyType,
        algorithm: algorithm,
        fingerprint: fingerprint,
        comment: parts.length > 2 ? parts.sublist(2).join(' ') : '',
      );
    } catch (_) {
      return null;
    }
  }
}
