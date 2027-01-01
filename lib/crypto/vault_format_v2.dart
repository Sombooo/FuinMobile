import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'fuin_argon2.dart';
import 'fuin_crypto.dart';

class VaultV2KdfParams {
  const VaultV2KdfParams({
    required this.m,
    required this.t,
    required this.p,
    required this.saltB64,
    required this.saltBytes,
  });

  final int m;
  final int t;
  final int p;
  final String saltB64;
  final Uint8List saltBytes;

  FuinArgon2Params toArgon2Params() => FuinArgon2Params(
        memoryKiB: m,
        iterations: t,
        parallelism: p,
        hashLength: VaultFormatV2.dekLength,
      );
}

class VaultV2Block {
  const VaultV2Block({
    required this.iv,
    required this.tag,
    required this.ct,
  });

  final Uint8List iv;
  final Uint8List tag;
  final Uint8List ct;
}

class VaultV2Envelope {
  const VaultV2Envelope({
    required this.kdf,
    required this.keyfile,
    required this.wrap,
    required this.payload,
  });

  final VaultV2KdfParams kdf;
  final bool keyfile;
  final VaultV2Block wrap;
  final VaultV2Block payload;
}

class VaultV2CalibrationResult {
  const VaultV2CalibrationResult({
    required this.m,
    required this.t,
    required this.p,
    required this.targetMs,
    required this.measuredMs,
  });

  final int m;
  final int t;
  final int p;
  final int targetMs;
  final int measuredMs;
}

class VaultFormatV2 {
  VaultFormatV2._();

  static const String formatId = 'fuin-vault-v2';
  static const int formatVersion = 2;

  static const int minMemoryKiB = 65536; // 64 MiB floor
  static const int maxMemoryKiB = 1048576; // 1 GiB cap
  static const int minTimeCost = 3;
  static const int maxTimeCost = 20;
  static const int minParallelism = 1;
  static const int maxParallelism = 8;

  static const int minTargetMs = 500;
  static const int maxTargetMs = 10000;

  static const int saltLength = 32;
  static const int dekLength = 32;
  static const int ivLength = 12;
  static const int tagLength = 16;
  static const int maxEnvelopeChars = 50 * 1024 * 1024;

  static final AesGcm _aesGcm = AesGcm.with256bits();

  static bool isVaultV2Envelope(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) return false;
    if (trimmed.length > maxEnvelopeChars) return false;
    try {
      final decoded = jsonDecode(trimmed);
      return decoded is Map &&
          decoded['format'] == formatId &&
          decoded['version'] == formatVersion;
    } catch (_) {
      return false;
    }
  }

  static void validateKdfBounds(int m, int t, int p) {
    if (m < minMemoryKiB || m > maxMemoryKiB) {
      throw FormatException(
        'Invalid Argon2id memoryCost (m=$m); allowed [$minMemoryKiB, $maxMemoryKiB]',
      );
    }
    if (t < minTimeCost || t > maxTimeCost) {
      throw FormatException(
        'Invalid Argon2id timeCost (t=$t); allowed [$minTimeCost, $maxTimeCost]',
      );
    }
    if (p < minParallelism || p > maxParallelism) {
      throw FormatException(
        'Invalid Argon2id parallelism (p=$p); allowed [$minParallelism, $maxParallelism]',
      );
    }
  }

  static Uint8List _decodeStrictBase64(dynamic raw, int? expectedLen, String label) {
    if (raw is! String || raw.isEmpty) {
      throw FormatException('Invalid base64 for $label');
    }
    final bytes = Uint8List.fromList(base64Decode(raw));
    if (expectedLen != null && bytes.length != expectedLen) {
      throw FormatException(
        'Invalid byte length for $label: ${bytes.length} (expected $expectedLen)',
      );
    }
    if (base64Encode(bytes) != raw) {
      throw FormatException('Non-canonical base64 for $label');
    }
    return bytes;
  }

  static VaultV2Envelope parseEnvelope(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.length > maxEnvelopeChars) {
      throw const FormatException('Invalid Vault v2 envelope size');
    }
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid Vault v2 envelope root');
    }
    if (decoded['format'] != formatId || decoded['version'] != formatVersion) {
      throw const FormatException('Unsupported Vault v2 format or version');
    }
    final keyfile = decoded['keyfile'];
    if (keyfile is! bool) {
      throw const FormatException('Invalid Vault v2 keyfile flag');
    }
    final kdfRaw = decoded['kdf'];
    if (kdfRaw is! Map<String, dynamic>) {
      throw const FormatException('Invalid Vault v2 kdf block');
    }
    if (kdfRaw['alg'] != 'argon2id') {
      throw FormatException('Unsupported KDF algorithm: ${kdfRaw['alg']}');
    }
    final m = kdfRaw['m'];
    final t = kdfRaw['t'];
    final p = kdfRaw['p'];
    if (m is! int || t is! int || p is! int) {
      throw const FormatException('KDF parameters must be integers');
    }
    validateKdfBounds(m, t, p);
    final saltBytes = _decodeStrictBase64(kdfRaw['salt'], saltLength, 'kdf.salt');
    final saltB64 = base64Encode(saltBytes);

    final wrapRaw = decoded['wrap'];
    final payloadRaw = decoded['payload'];
    if (wrapRaw is! Map<String, dynamic> || payloadRaw is! Map<String, dynamic>) {
      throw const FormatException('Missing wrap or payload block');
    }
    final wrap = VaultV2Block(
      iv: _decodeStrictBase64(wrapRaw['iv'], ivLength, 'wrap.iv'),
      tag: _decodeStrictBase64(wrapRaw['tag'], tagLength, 'wrap.tag'),
      ct: _decodeStrictBase64(wrapRaw['ct'], dekLength, 'wrap.ct'),
    );
    final payloadCt = _decodeStrictBase64(payloadRaw['ct'], null, 'payload.ct');
    if (payloadCt.isEmpty) {
      throw const FormatException('Empty payload ciphertext');
    }
    final payload = VaultV2Block(
      iv: _decodeStrictBase64(payloadRaw['iv'], ivLength, 'payload.iv'),
      tag: _decodeStrictBase64(payloadRaw['tag'], tagLength, 'payload.tag'),
      ct: payloadCt,
    );

    return VaultV2Envelope(
      kdf: VaultV2KdfParams(m: m, t: t, p: p, saltB64: saltB64, saltBytes: saltBytes),
      keyfile: keyfile,
      wrap: wrap,
      payload: payload,
    );
  }

  /// Exact canonical AAD string matching Desktop Node, fuin-decrypt.js, and fuin-decrypt.py
  static Uint8List buildAad(VaultV2KdfParams kdf, {required bool keyfile}) {
    validateKdfBounds(kdf.m, kdf.t, kdf.p);
    final kfBit = keyfile ? 1 : 0;
    final aadStr =
        'FUIN-VAULT-V2|argon2id|m=${kdf.m}|t=${kdf.t}|p=${kdf.p}|kf=$kfBit|salt=${kdf.saltB64}';
    return Uint8List.fromList(utf8.encode(aadStr));
  }

  static Future<String> createEnvelopeBytes(
    String plaintextJson,
    Uint8List passwordBytes, {
    int m = minMemoryKiB,
    int t = minTimeCost,
    int p = 1,
    bool keyfile = false,
  }) async {
    validateKdfBounds(m, t, p);
    final saltBytes = FuinCrypto.randomBytes(saltLength);
    final saltB64 = base64Encode(saltBytes);
    final kdf = VaultV2KdfParams(m: m, t: t, p: p, saltB64: saltB64, saltBytes: saltBytes);
    final aad = buildAad(kdf, keyfile: keyfile);
    final dek = FuinCrypto.randomBytes(dekLength);
    final wrapIv = FuinCrypto.randomBytes(ivLength);
    final payloadIv = FuinCrypto.randomBytes(ivLength);
    Uint8List? kek;
    Uint8List? plainBytes;

    try {
      kek = await FuinArgon2.deriveKeyRaw(passwordBytes, saltBytes, kdf.toArgon2Params());
      final wrapBox = await _aesGcm.encrypt(
        dek,
        secretKey: SecretKey(kek),
        nonce: wrapIv,
        aad: aad,
      );
      plainBytes = Uint8List.fromList(utf8.encode(plaintextJson));
      final payloadBox = await _aesGcm.encrypt(
        plainBytes,
        secretKey: SecretKey(dek),
        nonce: payloadIv,
        aad: aad,
      );

      return jsonEncode(<String, dynamic>{
        'format': formatId,
        'version': formatVersion,
        'kdf': <String, dynamic>{
          'alg': 'argon2id',
          'm': m,
          't': t,
          'p': p,
          'salt': saltB64,
        },
        'keyfile': keyfile,
        'wrap': <String, dynamic>{
          'iv': base64Encode(wrapIv),
          'tag': base64Encode(wrapBox.mac.bytes),
          'ct': base64Encode(wrapBox.cipherText),
        },
        'payload': <String, dynamic>{
          'iv': base64Encode(payloadIv),
          'tag': base64Encode(payloadBox.mac.bytes),
          'ct': base64Encode(payloadBox.cipherText),
        },
      });
    } finally {
      FuinCrypto.zeroize(kek);
      FuinCrypto.zeroize(dek);
      FuinCrypto.zeroize(plainBytes);
      FuinCrypto.zeroize(saltBytes);
      FuinCrypto.zeroize(wrapIv);
      FuinCrypto.zeroize(payloadIv);
    }
  }

  static Future<String> decryptEnvelopeBytes(
    String rawEnvelope,
    Uint8List passwordBytes, {
    bool hasKeyfile = false,
  }) async {
    final env = parseEnvelope(rawEnvelope);
    if (env.keyfile && !hasKeyfile) {
      throw const FormatException('KEYFILE_REQUIRED');
    }
    final aad = buildAad(env.kdf, keyfile: env.keyfile);
    Uint8List? kek;
    Uint8List? dek;
    Uint8List? plainBytes;
    List<int>? dekRaw;
    List<int>? ptRaw;

    try {
      kek = await FuinArgon2.deriveKeyRaw(
        passwordBytes,
        env.kdf.saltBytes,
        env.kdf.toArgon2Params(),
      );
      dekRaw = await _aesGcm.decrypt(
        SecretBox(env.wrap.ct, nonce: env.wrap.iv, mac: Mac(env.wrap.tag)),
        secretKey: SecretKey(kek),
        aad: aad,
      );
      dek = Uint8List.fromList(dekRaw);
      ptRaw = await _aesGcm.decrypt(
        SecretBox(env.payload.ct, nonce: env.payload.iv, mac: Mac(env.payload.tag)),
        secretKey: SecretKey(dek),
        aad: aad,
      );
      plainBytes = Uint8List.fromList(ptRaw);
      return utf8.decode(plainBytes);
    } finally {
      if (dekRaw is Uint8List) {
        FuinCrypto.zeroize(dekRaw);
      } else if (dekRaw != null) {
        try { dekRaw.fillRange(0, dekRaw.length, 0); } catch (_) {}
      }
      if (ptRaw is Uint8List) {
        FuinCrypto.zeroize(ptRaw);
      } else if (ptRaw != null) {
        try { ptRaw.fillRange(0, ptRaw.length, 0); } catch (_) {}
      }
      FuinCrypto.zeroize(kek);
      FuinCrypto.zeroize(dek);
      FuinCrypto.zeroize(plainBytes);
    }
  }

  static Future<VaultV2CalibrationResult> calibrateArgon2idTarget({
    int targetMs = 1000,
  }) async {
    final clamped = targetMs.clamp(minTargetMs, maxTargetMs);
    final probePw = Uint8List.fromList(utf8.encode('fuin-kdf-calibration-probe'));
    final probeSalt = FuinCrypto.randomBytes(saltLength);

    Future<int> bench(int m, int t, int p) async {
      final sw = Stopwatch()..start();
      final out = await FuinArgon2.deriveKeyRaw(
        probePw,
        probeSalt,
        FuinArgon2Params(memoryKiB: m, iterations: t, parallelism: p, hashLength: dekLength),
      );
      sw.stop();
      FuinCrypto.zeroize(out);
      return sw.elapsedMilliseconds.clamp(1, 600000);
    }

    try {
      const p = 1;
      const baseM = minMemoryKiB;
      const baseT = minTimeCost;
      final baseMs = await bench(baseM, baseT, p);
      final msPerMiBT = baseMs / ((baseM / 1024) * baseT);

      const memTiers = [65536, 131072, 262144, 524288];
      var bestM = baseM;
      var bestT = baseT;
      var bestDiff = double.infinity;

      for (final m in memTiers) {
        final estT = (clamped / (msPerMiBT * (m / 1024))).round();
        if (estT < minTimeCost) continue;
        final t = estT.clamp(minTimeCost, maxTimeCost);
        final estMs = msPerMiBT * (m / 1024) * t;
        final diff = (estMs - clamped).abs();
        if (diff < bestDiff * 0.9 ||
            (m > bestM && estMs <= clamped * 1.15 && estMs >= clamped * 0.75)) {
          bestM = m;
          bestT = t;
          bestDiff = diff;
        }
      }

      var measured = await bench(bestM, bestT, p);
      if (measured > clamped * 1.35 && bestT > minTimeCost) {
        final adjT = (bestT * (clamped / measured)).round().clamp(minTimeCost, maxTimeCost);
        if (adjT != bestT) {
          bestT = adjT;
          measured = await bench(bestM, bestT, p);
        }
      } else if (measured < clamped * 0.65 && bestT < maxTimeCost) {
        final adjT = (bestT * (clamped / measured)).round().clamp(minTimeCost, maxTimeCost);
        if (adjT != bestT) {
          bestT = adjT;
          measured = await bench(bestM, bestT, p);
        }
      }

      return VaultV2CalibrationResult(
        m: bestM,
        t: bestT,
        p: p,
        targetMs: clamped,
        measuredMs: measured,
      );
    } finally {
      FuinCrypto.zeroize(probePw);
      FuinCrypto.zeroize(probeSalt);
    }
  }
}
