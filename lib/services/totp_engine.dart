import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

class OtpAuthUriData {
  const OtpAuthUriData({
    required this.valid,
    required this.secret,
    this.issuer = '',
    this.account = '',
    this.digits = 6,
    this.period = 30,
    this.algorithm = 'SHA-1',
    this.error,
  });

  final bool valid;
  final String secret;
  final String issuer;
  final String account;
  final int digits;
  final int period;
  final String algorithm;
  final String? error;
}

class TotpCodeResult {
  const TotpCodeResult({
    required this.token,
    required this.formattedToken,
    required this.secondsRemaining,
    required this.period,
    required this.progressPercent,
    required this.valid,
  });

  const TotpCodeResult.invalid()
      : token = '------',
        formattedToken = '--- ---',
        secondsRemaining = 30,
        period = 30,
        progressPercent = 0,
        valid = false;

  final String token;
  final String formattedToken;
  final int secondsRemaining;
  final int period;
  final int progressPercent;
  final bool valid;
}

class TotpEngine {
  TotpEngine._();

  static const String _base32Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  static Uint8List decodeBase32(String input) {
    final cleaned = input.replaceAll(RegExp(r'[\s=\-]'), '').toUpperCase();
    if (cleaned.isEmpty) {
      throw const FormatException('Empty Base32 secret');
    }

    var buffer = 0;
    var bitsLeft = 0;
    final out = <int>[];

    for (var i = 0; i < cleaned.length; i++) {
      final ch = cleaned[i];
      final val = _base32Alphabet.indexOf(ch);
      if (val < 0) {
        throw FormatException('Invalid Base32 character: $ch');
      }
      buffer = (buffer << 5) | val;
      bitsLeft += 5;
      if (bitsLeft >= 8) {
        bitsLeft -= 8;
        out.add((buffer >> bitsLeft) & 0xff);
      }
    }

    return Uint8List.fromList(out);
  }

  static String _normalizeAlgorithm(String? raw) {
    final clean = (raw ?? 'SHA-1')
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (clean == 'SHA256') return 'SHA-256';
    if (clean == 'SHA512') return 'SHA-512';
    return 'SHA-1';
  }

  static OtpAuthUriData parseOtpAuthUri(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) {
      return const OtpAuthUriData(valid: false, secret: '', error: 'empty');
    }

    if (trimmed.toLowerCase().startsWith('otpauth://')) {
      if (!RegExp(r'^otpauth://totp(/|\?|$)', caseSensitive: false)
          .hasMatch(trimmed)) {
        return const OtpAuthUriData(
          valid: false,
          secret: '',
          error: 'unsupported-otp-type',
        );
      }

      final uri = Uri.tryParse(trimmed);
      if (uri == null) {
        return const OtpAuthUriData(valid: false, secret: '', error: 'malformed');
      }

      final secret = (uri.queryParameters['secret'] ?? '')
          .replaceAll(RegExp(r'[\s\-]'), '')
          .toUpperCase();
      if (secret.isEmpty) {
        return const OtpAuthUriData(
          valid: false,
          secret: '',
          error: 'missing-secret',
        );
      }

      final rawLabel = Uri.decodeComponent(
        uri.path.startsWith('/') ? uri.path.substring(1) : uri.path,
      );
      var labelIssuer = '';
      var account = rawLabel.trim();
      if (rawLabel.contains(':')) {
        final idx = rawLabel.indexOf(':');
        labelIssuer = rawLabel.substring(0, idx).trim();
        account = rawLabel.substring(idx + 1).trim();
      }

      final queryIssuer = (uri.queryParameters['issuer'] ?? '').trim();
      final issuer = queryIssuer.isNotEmpty ? queryIssuer : labelIssuer;

      final digitsRaw = int.tryParse(uri.queryParameters['digits'] ?? '');
      final digits = digitsRaw == 8 ? 8 : 6;
      final periodRaw = int.tryParse(uri.queryParameters['period'] ?? '');
      final period =
          (periodRaw != null && periodRaw >= 10 && periodRaw <= 300)
              ? periodRaw
              : 30;
      final algorithm = _normalizeAlgorithm(uri.queryParameters['algorithm']);

      return OtpAuthUriData(
        valid: true,
        secret: secret,
        issuer: issuer,
        account: account,
        digits: digits,
        period: period,
        algorithm: algorithm,
      );
    }

    final cleanSecret = trimmed.replaceAll(RegExp(r'[\s\-]'), '').toUpperCase();
    return OtpAuthUriData(
      valid: RegExp(r'^[A-Z2-7=]+$').hasMatch(cleanSecret),
      secret: cleanSecret,
    );
  }

  static Future<TotpCodeResult> generateTotp(
    String rawSecretOrUri, {
    int? timestampMs,
    int defaultDigits = 6,
    int defaultPeriod = 30,
  }) async {
    try {
      final parsed = parseOtpAuthUri(rawSecretOrUri);
      if (!parsed.valid || parsed.secret.isEmpty) {
        return const TotpCodeResult.invalid();
      }

      final keyBytes = decodeBase32(parsed.secret);
      final digits = parsed.digits;
      final period = parsed.period > 0 ? parsed.period : defaultPeriod;
      final nowMs = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
      final epochSeconds = nowMs ~/ 1000;
      final counter = epochSeconds ~/ period;

      final counterBytes = Uint8List(8);
      var temp = counter;
      for (var i = 7; i >= 0; i--) {
        counterBytes[i] = temp & 0xff;
        temp >>= 8;
      }

      final HashAlgorithm hashAlg;
      switch (parsed.algorithm) {
        case 'SHA-256':
          hashAlg = Sha256();
          break;
        case 'SHA-512':
          hashAlg = Sha512();
          break;
        default:
          hashAlg = Sha1();
          break;
      }

      final hmac = Hmac(hashAlg);
      final mac = await hmac.calculateMac(
        counterBytes,
        secretKey: SecretKey(keyBytes),
      );
      final digest = mac.bytes;
      final offset = digest[digest.length - 1] & 0x0f;
      final binary = ((digest[offset] & 0x7f) << 24) |
          ((digest[offset + 1] & 0xff) << 16) |
          ((digest[offset + 2] & 0xff) << 8) |
          (digest[offset + 3] & 0xff);

      final mod = digits == 8 ? 100000000 : 1000000;
      final otp = (binary % mod).toString().padLeft(digits, '0');
      final formatted = digits == 6
          ? '${otp.substring(0, 3)} ${otp.substring(3)}'
          : '${otp.substring(0, 4)} ${otp.substring(4)}';
      final remaining = period - (epochSeconds % period);
      final progress = ((remaining / period) * 100).round().clamp(0, 100);

      return TotpCodeResult(
        token: otp,
        formattedToken: formatted,
        secondsRemaining: remaining,
        period: period,
        progressPercent: progress,
        valid: true,
      );
    } catch (_) {
      return const TotpCodeResult.invalid();
    }
  }
}
