import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

import '../crypto/fuin_crypto.dart';
import '../models/vault_entry.dart';

class BreachScanEntry {
  const BreachScanEntry({
    required this.entry,
    required this.count,
  });

  final VaultEntry entry;
  final int count;
}

class BreachScanSummary {
  const BreachScanSummary({
    required this.breached,
    required this.cleanCount,
    required this.errorCount,
  });

  final List<BreachScanEntry> breached;
  final int cleanCount;
  final int errorCount;
}

/// Privacy-preserving HIBP k-Anonymity data breach check service.
/// Opt-in only: hashes the password locally with SHA-1 and sends ONLY the first 5 hex
/// characters over HTTPS to `api.pwnedpasswords.com/range/{prefix}` with `Add-Padding: true`.
class BreachCheckService {
  BreachCheckService._();

  static const int _timeoutMs = 8000;
  static const int _maxResponseChars = 262144;
  static final Sha1 _sha1 = Sha1();

  static Future<String> sha1HexUpper(String password) async {
    final digest = await _sha1.hash(utf8.encode(password));
    return FuinCrypto.bytesToHex(digest.bytes).toUpperCase();
  }

  /// Parses HIBP range API response (`SUFFIX:COUNT` per line) for the remaining 35 hex chars.
  static int parseRangeResponse(String body, String suffixUpper) {
    if (body.isEmpty || body.length > _maxResponseChars) return -1;
    final cleanSuffix = suffixUpper.trim().toUpperCase();
    for (final line in body.split('\n')) {
      final parts = line.trim().split(':');
      if (parts.length < 2) continue;
      if (parts[0].trim().toUpperCase() == cleanSuffix) {
        final count = int.tryParse(parts[1].trim());
        if (count != null && count >= 0) return count;
        return -1;
      }
    }
    return 0;
  }

  /// Returns `>0` breach count if exposed, `0` if clean, or `-1` on network/protocol failure.
  static Future<int> checkPasswordPwned(
    String password, {
    HttpClient Function()? httpClientFactory,
  }) async {
    if (password.isEmpty) return 0;

    final fullHash = await sha1HexUpper(password);
    if (fullHash.length != 40) return -1;
    final prefix = fullHash.substring(0, 5);
    final suffix = fullHash.substring(5);
    if (!RegExp(r'^[0-9A-F]{5}$').hasMatch(prefix)) return -1;

    final client = (httpClientFactory ??
            () => HttpClient()
              ..connectionTimeout = const Duration(milliseconds: _timeoutMs))();
    try {
      final uri = Uri.parse('https://api.pwnedpasswords.com/range/$prefix');
      final req = await client
          .getUrl(uri)
          .timeout(const Duration(milliseconds: _timeoutMs));
      req.followRedirects = false;
      req.headers.set('Add-Padding', 'true');
      req.headers.set('User-Agent', 'FuinMobile');

      final res = await req
          .close()
          .timeout(const Duration(milliseconds: _timeoutMs));
      if (res.statusCode < 200 || res.statusCode >= 300 || res.isRedirect) {
        return -1;
      }

      final text = await utf8.decoder
          .bind(res)
          .join()
          .timeout(const Duration(milliseconds: _timeoutMs));
      return parseRangeResponse(text, suffix);
    } catch (_) {
      return -1;
    } finally {
      client.close(force: true);
    }
  }
}
