import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'fuin_argon2.dart';
import 'fuin_crypto.dart';

abstract class FuinSecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureSecretStore implements FuinSecretStore {
  FlutterSecureSecretStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(),
            );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class InMemorySecretStore implements FuinSecretStore {
  final Map<String, String> _data = <String, String>{};

  Map<String, String> get snapshot => Map<String, String>.unmodifiable(_data);

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }
}

class EncryptedRecoveryPayload {
  const EncryptedRecoveryPayload({
    required this.keyHashHex,
    required this.encryptedPassB64,
  });

  final String keyHashHex;
  final String encryptedPassB64;
}

enum FuinRecoveryFailureReason { none, invalid }

class FuinRecoveryResult {
  const FuinRecoveryResult._({
    required this.ok,
    this.password,
    this.reason,
  });

  const FuinRecoveryResult.success(String password)
      : this._(ok: true, password: password);

  const FuinRecoveryResult.failure(FuinRecoveryFailureReason reason)
      : this._(ok: false, reason: reason);

  final bool ok;
  final String? password;
  final FuinRecoveryFailureReason? reason;
}

class FuinRecoveryService {
  const FuinRecoveryService({required this.secretStore});

  static const String recoveryHashKey = 'fuin-recovery-code-hash';
  static const String recoveryDataKey = 'fuin-recovery-data';
  static const String legacyCodeKey = 'fuin-recovery-code';
  static const String legacyPassKey = 'fuin-recovery-pass';
  static const int keyEntropyBytes = 16;

  static final RegExp _sha256HexRe = RegExp(r'^[0-9a-fA-F]{64}$');
  static final AesGcm _aesGcm = AesGcm.with256bits();

  final FuinSecretStore secretStore;

  static String normalizeRecoveryKey(String rawKey) {
    return rawKey.trim().toUpperCase();
  }

  /// Generates 128-bit CSPRNG recovery key formatted as:
  /// XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX
  static String generateRecoveryKey({
    Uint8List Function(int length)? randomBytes,
  }) {
    final usingCustomRng = randomBytes != null;
    final bytes = usingCustomRng
        ? randomBytes(keyEntropyBytes)
        : FuinCrypto.randomBytes(keyEntropyBytes);

    if (bytes.length != keyEntropyBytes) {
      throw ArgumentError('Expected 16 random bytes for recovery key');
    }

    try {
      final hex = FuinCrypto.bytesToHex(bytes).toUpperCase();
      final groups = <String>[];
      for (var i = 0; i < hex.length; i += 4) {
        groups.add(hex.substring(i, i + 4));
      }
      return groups.join('-');
    } finally {
      if (!usingCustomRng) {
        FuinCrypto.zeroize(bytes);
      }
    }
  }

  static Future<EncryptedRecoveryPayload> encryptPasswordBytesForRecovery(
    Uint8List masterPasswordBytes,
    String rawRecoveryKey, {
    Uint8List Function(int length)? randomBytes,
  }) async {
    if (masterPasswordBytes.isEmpty) {
      throw ArgumentError('Master password is required');
    }
    final canonicalKey = normalizeRecoveryKey(rawRecoveryKey);
    if (canonicalKey.isEmpty) {
      throw ArgumentError('Recovery key is required');
    }

    final rng = randomBytes ?? FuinCrypto.randomBytes;
    final salt = rng(FuinCrypto.saltBytes);
    final iv = rng(FuinCrypto.ivBytes);
    Uint8List? derivedKey;
    Uint8List? plainCopy;

    try {
      derivedKey = await FuinArgon2.deriveKey(
        canonicalKey,
        salt,
        FuinArgon2Params.mobileLocal,
      );
      plainCopy = Uint8List.fromList(masterPasswordBytes);

      final box = await _aesGcm.encrypt(
        plainCopy,
        secretKey: SecretKey(derivedKey),
        nonce: iv,
      );

      final packet = Uint8List(FuinCrypto.headerBytes + box.cipherText.length);
      packet.setRange(0, FuinCrypto.saltBytes, salt);
      packet.setRange(
        FuinCrypto.saltBytes,
        FuinCrypto.saltBytes + FuinCrypto.ivBytes,
        iv,
      );
      packet.setRange(
        FuinCrypto.saltBytes + FuinCrypto.ivBytes,
        FuinCrypto.headerBytes,
        box.mac.bytes,
      );
      packet.setRange(FuinCrypto.headerBytes, packet.length, box.cipherText);

      final keyHashHex = await FuinCrypto.sha256Hex(canonicalKey);
      return EncryptedRecoveryPayload(
        keyHashHex: keyHashHex,
        encryptedPassB64: base64Encode(packet),
      );
    } finally {
      FuinCrypto.zeroize(derivedKey);
      FuinCrypto.zeroize(plainCopy);
      if (randomBytes == null) {
        FuinCrypto.zeroize(salt);
        FuinCrypto.zeroize(iv);
      }
    }
  }

  static Future<EncryptedRecoveryPayload> encryptPasswordForRecovery(
    String masterPassword,
    String rawRecoveryKey, {
    Uint8List Function(int length)? randomBytes,
  }) async {
    if (masterPassword.isEmpty) {
      throw ArgumentError('Master password is required');
    }
    final pwdBytes = Uint8List.fromList(utf8.encode(masterPassword));
    try {
      return await encryptPasswordBytesForRecovery(
        pwdBytes,
        rawRecoveryKey,
        randomBytes: randomBytes,
      );
    } finally {
      FuinCrypto.zeroize(pwdBytes);
    }
  }

  Future<String> createAndStoreRecoveryKeyFromBytes(
    Uint8List masterPasswordBytes, {
    Uint8List Function(int length)? randomBytes,
  }) async {
    final rawKey = generateRecoveryKey(randomBytes: randomBytes);
    final encrypted = await encryptPasswordBytesForRecovery(
      masterPasswordBytes,
      rawKey,
      randomBytes: randomBytes,
    );

    await secretStore.write(recoveryHashKey, encrypted.keyHashHex);
    await secretStore.write(recoveryDataKey, encrypted.encryptedPassB64);

    await _deleteIgnoringError(legacyCodeKey);
    await _deleteIgnoringError(legacyPassKey);

    return rawKey;
  }

  Future<String> createAndStoreRecoveryKey(
    String masterPassword, {
    Uint8List Function(int length)? randomBytes,
  }) async {
    final pwdBytes = Uint8List.fromList(utf8.encode(masterPassword));
    try {
      return await createAndStoreRecoveryKeyFromBytes(
        pwdBytes,
        randomBytes: randomBytes,
      );
    } finally {
      FuinCrypto.zeroize(pwdBytes);
    }
  }

  Future<bool> hasStoredRecoveryKey() async {
    try {
      final savedHash = await secretStore.read(recoveryHashKey);
      if (savedHash != null && savedHash.isNotEmpty) return true;
      final legacy = await secretStore.read(legacyCodeKey);
      return legacy != null && legacy.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<FuinRecoveryResult> verifyAndRecoverPassword(String inputKey) async {
    final savedHashHex = await secretStore.read(recoveryHashKey);
    final encryptedPassB64 = await secretStore.read(recoveryDataKey);
    final legacyKey = await secretStore.read(legacyCodeKey);
    final legacyPass = await secretStore.read(legacyPassKey);

    final hasModern = savedHashHex != null && savedHashHex.isNotEmpty;
    final hasLegacy = legacyKey != null && legacyKey.isNotEmpty;

    if (!hasModern && !hasLegacy) {
      return const FuinRecoveryResult.failure(FuinRecoveryFailureReason.none);
    }

    final input = normalizeRecoveryKey(inputKey);
    if (input.isEmpty) {
      return const FuinRecoveryResult.failure(FuinRecoveryFailureReason.invalid);
    }

    if (hasModern && encryptedPassB64 != null && encryptedPassB64.isNotEmpty) {
      if (!_sha256HexRe.hasMatch(savedHashHex)) {
        return const FuinRecoveryResult.failure(
          FuinRecoveryFailureReason.invalid,
        );
      }

      final inputHash = await FuinCrypto.sha256Bytes(utf8.encode(input));
      final targetHash = FuinCrypto.hexToBytes(savedHashHex);

      if (!FuinCrypto.constantTimeEquals(inputHash, targetHash)) {
        return const FuinRecoveryResult.failure(
          FuinRecoveryFailureReason.invalid,
        );
      }

      Uint8List? payload;
      Uint8List? derivedKey;
      Uint8List? decryptedBytes;

      try {
        payload = Uint8List.fromList(base64Decode(encryptedPassB64));
        if (payload.length <= FuinCrypto.headerBytes) {
          return const FuinRecoveryResult.failure(
            FuinRecoveryFailureReason.invalid,
          );
        }

        final salt = Uint8List.sublistView(payload, 0, FuinCrypto.saltBytes);
        final iv = Uint8List.sublistView(
          payload,
          FuinCrypto.saltBytes,
          FuinCrypto.saltBytes + FuinCrypto.ivBytes,
        );
        final tag = Uint8List.sublistView(
          payload,
          FuinCrypto.saltBytes + FuinCrypto.ivBytes,
          FuinCrypto.headerBytes,
        );
        final ciphertext =
            Uint8List.sublistView(payload, FuinCrypto.headerBytes);

        derivedKey = await FuinArgon2.deriveKey(
          input,
          salt,
          FuinArgon2Params.mobileLocal,
        );

        final clear = await _aesGcm.decrypt(
          SecretBox(ciphertext, nonce: iv, mac: Mac(tag)),
          secretKey: SecretKey(derivedKey),
        );
        decryptedBytes = Uint8List.fromList(clear);
        final recovered = utf8.decode(decryptedBytes);
        if (recovered.isEmpty) {
          return const FuinRecoveryResult.failure(
            FuinRecoveryFailureReason.invalid,
          );
        }
        return FuinRecoveryResult.success(recovered);
      } catch (_) {
        return const FuinRecoveryResult.failure(
          FuinRecoveryFailureReason.invalid,
        );
      } finally {
        FuinCrypto.zeroize(payload);
        FuinCrypto.zeroize(derivedKey);
        FuinCrypto.zeroize(decryptedBytes);
      }
    }

    // Legacy plaintext fallback + cleanup on match
    if (hasLegacy && legacyPass != null && legacyPass.isNotEmpty) {
      final normalizedLegacy = normalizeRecoveryKey(legacyKey);
      final inputHash = await FuinCrypto.sha256Bytes(utf8.encode(input));
      final targetHash =
          await FuinCrypto.sha256Bytes(utf8.encode(normalizedLegacy));
      if (FuinCrypto.constantTimeEquals(inputHash, targetHash)) {
        await _deleteIgnoringError(legacyCodeKey);
        await _deleteIgnoringError(legacyPassKey);
        return FuinRecoveryResult.success(legacyPass);
      }
    }

    return const FuinRecoveryResult.failure(FuinRecoveryFailureReason.invalid);
  }

  Future<void> _deleteIgnoringError(String key) async {
    try {
      await secretStore.delete(key);
    } catch (_) {}
  }
}
