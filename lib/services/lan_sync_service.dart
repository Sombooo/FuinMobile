import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../crypto/fuin_crypto.dart';
import '../crypto/recovery_service.dart';

class LanPairingInfo {
  const LanPairingInfo({
    required this.deviceId,
    required this.pairKey,
    required this.port,
    required this.addresses,
  });

  final String deviceId;
  final String pairKey;
  final int port;
  final List<String> addresses;

  LanPairingInfo copyWith({
    String? deviceId,
    String? pairKey,
    int? port,
    List<String>? addresses,
  }) {
    return LanPairingInfo(
      deviceId: deviceId ?? this.deviceId,
      pairKey: pairKey ?? this.pairKey,
      port: port ?? this.port,
      addresses: addresses ?? this.addresses,
    );
  }
}

class LanSyncResponse {
  const LanSyncResponse({
    required this.entries,
    required this.timestamp,
    this.rawPayload = const <String, dynamic>{},
  });

  final List<Map<String, dynamic>> entries;
  final int? timestamp;
  final Map<String, dynamic> rawPayload;
}

class LanSyncException implements Exception {
  const LanSyncException(this.message, {this.isUnauthorized = false});

  final String message;
  final bool isUnauthorized;

  @override
  String toString() => message;
}

/// Offline-first LAN P2P Synchronization & Optical QR Pairing Engine.
/// Matches Desktop `sync-lan.js` and RN `sync-lan-mobile.js` wire protocol:
/// XChaCha20-Poly1305 AEAD, AAD = `FUIN_LAN_SYNC_V1_PROTOCOL`, strict RFC1918 SSRF guards,
/// request-nonce / direction reflection binding, and 5-minute response-nonce replay protection.
class FuinLanSyncService {
  FuinLanSyncService(
    this._secretStore, {
    HttpClient Function()? httpClientFactory,
  }) : _httpClientFactory = httpClientFactory ?? _defaultHttpClient;

  static const String _aadString = 'FUIN_LAN_SYNC_V1_PROTOCOL';
  static final Uint8List lanSyncAad =
      Uint8List.fromList(utf8.encode(_aadString));

  static const String _keyPairedDevice = 'fuin_lan_paired_device';
  static const String _keyPairKey = 'fuin_lan_pair_key';
  static const String _keyPort = 'fuin_lan_port';
  static const String _keyAddresses = 'fuin_lan_addresses';
  static const String _keyMobileDeviceId = 'fuin_mobile_device_id';
  static const int _responseNonceTtlMs = 5 * 60 * 1000;

  static final Xchacha20 _cipher = Xchacha20.poly1305Aead();
  static final Random _rng = Random.secure();

  final FuinSecretStore _secretStore;
  final HttpClient Function() _httpClientFactory;
  final Map<String, int> _usedResponseNonces = <String, int>{};

  static HttpClient _defaultHttpClient() {
    return HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 2800);
  }

  /// Strict canonical IPv4 check restricted exclusively to RFC1918 subnets or loopback (`127/8`).
  static bool isRFC1918OrLoopback(String? ip) {
    if (ip == null || ip.isEmpty) return false;
    final cleanIp = ip.trim();
    if (cleanIp.isEmpty || cleanIp != ip) return false;

    final parts = cleanIp.split('.');
    if (parts.length != 4) return false;

    final octets = <int>[];
    for (final part in parts) {
      if (!RegExp(r'^(?:0|[1-9]\d{0,2})$').hasMatch(part)) return false;
      final numVal = int.tryParse(part);
      if (numVal == null || numVal < 0 || numVal > 255) return false;
      octets.add(numVal);
    }

    final a = octets[0];
    final b = octets[1];
    if (a == 127) return true;
    if (a == 10) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 192 && b == 168) return true;
    return false;
  }

  /// Validates and builds a strict `http://<rfc1918-ip>:<port>/<endpoint>` target URI.
  static Uri buildLanTargetUrl(String ip, int port, String endpoint) {
    final cleanIp = ip.trim();
    if (!isRFC1918OrLoopback(cleanIp)) {
      throw const LanSyncException(
        'Hedef adres geçerli bir yerel ağ (RFC1918) IPv4 adresi değil.',
      );
    }
    if (port < 1024 || port > 65535) {
      throw const LanSyncException(
        'Geçersiz yerel ağ port numarası (1024-65535).',
      );
    }
    if (endpoint != '/sync' && endpoint != '/pair') {
      throw const LanSyncException('Geçersiz senkronizasyon uç noktası.');
    }

    final uri = Uri(
      scheme: 'http',
      host: cleanIp,
      port: port,
      path: endpoint,
    );
    if (uri.scheme != 'http' ||
        uri.userInfo.isNotEmpty ||
        uri.host != cleanIp ||
        uri.port != port ||
        uri.path != endpoint) {
      throw const LanSyncException('Yerel ağ URL doğrulaması başarısız.');
    }
    return uri;
  }

  /// Parses optical QR payload (JSON `{protocol, deviceId, pairKey, port, addresses}` or `fuin://pair?...`).
  /// Returns `null` if invalid or containing no valid RFC1918 address.
  static LanPairingInfo? parsePairingQr(String rawQr) {
    final cleanData = rawQr.trim();
    if (cleanData.isEmpty || cleanData.length > 8192) return null;

    String deviceId = '';
    String pairKey = '';
    int port = 8765;
    List<String> rawAddresses = const <String>[];

    if (cleanData.startsWith('{') &&
        (cleanData.contains('fuin-lan') || cleanData.contains('pairKey'))) {
      try {
        final decoded = jsonDecode(cleanData);
        if (decoded is Map) {
          deviceId = (decoded['deviceId']?.toString() ?? '').trim();
          pairKey = (decoded['pairKey']?.toString() ?? '').trim();
          final p = decoded['port'];
          if (p is num) port = p.toInt();
          if (p is String) port = int.tryParse(p) ?? 8765;
          final addrs = decoded['addresses'];
          if (addrs is List) {
            rawAddresses = addrs.map((a) => a.toString()).toList();
          }
        }
      } catch (_) {
        return null;
      }
    } else if (RegExp(r'^fuin://pair(?:[/?#]|$)', caseSensitive: false)
        .hasMatch(cleanData)) {
      try {
        final uri = Uri.parse(cleanData);
        if (uri.scheme.toLowerCase() != 'fuin') return null;
        deviceId = (uri.queryParameters['id'] ??
                uri.queryParameters['deviceId'] ??
                '')
            .trim();
        pairKey = (uri.queryParameters['key'] ??
                uri.queryParameters['pairKey'] ??
                '')
            .trim();
        port = int.tryParse(uri.queryParameters['port'] ?? '8765') ?? 8765;
        final ipsParam = uri.queryParameters['ips'] ?? '';
        rawAddresses = ipsParam
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
      } catch (_) {
        return null;
      }
    } else {
      return null;
    }

    if (deviceId.isEmpty) return null;
    if (deviceId.length > 128) deviceId = deviceId.substring(0, 128);
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(pairKey)) return null;
    if (port < 1024 || port > 65535) return null;

    final validIps = rawAddresses
        .map((ip) => ip.trim())
        .where((ip) => isRFC1918OrLoopback(ip))
        .take(16)
        .toList();
    if (validIps.isEmpty) return null;

    return LanPairingInfo(
      deviceId: deviceId,
      pairKey: pairKey.toLowerCase(),
      port: port,
      addresses: validIps,
    );
  }

  static Future<Map<String, String>> encryptLanPayload(
    Map<String, dynamic> dataObj,
    Uint8List pairKeyBytes,
  ) async {
    if (pairKeyBytes.length != 32) {
      throw const LanSyncException('pairKey must be exactly 32 bytes.');
    }
    final nonce = Uint8List.fromList(
      List<int>.generate(24, (_) => _rng.nextInt(256)),
    );
    final plaintext = utf8.encode(jsonEncode(dataObj));
    final secretBox = await _cipher.encrypt(
      plaintext,
      secretKey: SecretKey(pairKeyBytes),
      nonce: nonce,
      aad: lanSyncAad,
    );

    final combined = Uint8List(
      secretBox.cipherText.length + secretBox.mac.bytes.length,
    )
      ..setAll(0, secretBox.cipherText)
      ..setAll(secretBox.cipherText.length, secretBox.mac.bytes);

    return <String, String>{
      'nonce': FuinCrypto.bytesToHex(nonce),
      'ciphertext': FuinCrypto.bytesToHex(combined),
    };
  }

  static Future<Map<String, dynamic>> decryptLanPayload(
    Map<String, dynamic> packet,
    Uint8List pairKeyBytes,
  ) async {
    if (pairKeyBytes.length != 32) {
      throw const LanSyncException('pairKey must be exactly 32 bytes.');
    }
    final nonceHex = packet['nonce'];
    final ctHex = packet['ciphertext'];
    if (nonceHex is! String || ctHex is! String) {
      throw const LanSyncException('Eksik şifreli LAN paketi alanları.');
    }

    final nonce = FuinCrypto.hexToBytes(nonceHex);
    final combined = FuinCrypto.hexToBytes(ctHex);
    if (nonce.length != 24 || combined.length < 16) {
      throw const LanSyncException('Geçersiz LAN paket uzunluğu.');
    }

    final cipherText = combined.sublist(0, combined.length - 16);
    final macBytes = combined.sublist(combined.length - 16);

    try {
      final clearBytes = await _cipher.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: SecretKey(pairKeyBytes),
        aad: lanSyncAad,
      );
      final decoded = jsonDecode(utf8.decode(clearBytes));
      if (decoded is! Map) {
        throw const LanSyncException('Geçersiz LAN yanıt formatı.');
      }
      return Map<String, dynamic>.from(decoded);
    } on SecretBoxAuthenticationError {
      throw const LanSyncException(
        'LAN senkronizasyonu şifre çözme doğrulaması başarısız (yetkisiz anahtar veya bozuk veri).',
      );
    }
  }

  Future<void> savePairingInfo(LanPairingInfo info) async {
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(info.pairKey)) {
      throw const LanSyncException('Geçersiz eşleşme anahtarı (32 bayt hex olmalı).');
    }
    if (info.port < 1024 || info.port > 65535) {
      throw const LanSyncException('Geçersiz yerel ağ port numarası.');
    }
    final validAddrs = info.addresses
        .map((ip) => ip.trim())
        .where((ip) => isRFC1918OrLoopback(ip))
        .take(16)
        .toList();
    if (validAddrs.isEmpty) {
      throw const LanSyncException(
        'QR kodundaki adres yerel ağ (RFC1918) adresi değil.',
      );
    }

    final safeId = info.deviceId.trim();
    await _secretStore.write(
      _keyPairedDevice,
      safeId.length > 128 ? safeId.substring(0, 128) : safeId,
    );
    await _secretStore.write(_keyPairKey, info.pairKey.toLowerCase());
    await _secretStore.write(_keyPort, info.port.toString());
    await _secretStore.write(_keyAddresses, jsonEncode(validAddrs));
  }

  Future<LanPairingInfo?> getPairingInfo() async {
    final deviceId = await _secretStore.read(_keyPairedDevice);
    final pairKey = await _secretStore.read(_keyPairKey);
    final portStr = await _secretStore.read(_keyPort);
    final addrsStr = await _secretStore.read(_keyAddresses);

    if (deviceId == null ||
        deviceId.isEmpty ||
        pairKey == null ||
        !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(pairKey)) {
      return null;
    }

    final parsedPort = int.tryParse(portStr ?? '') ?? 8765;
    final port = (parsedPort >= 1024 && parsedPort <= 65535) ? parsedPort : 8765;

    var addresses = <String>[];
    if (addrsStr != null && addrsStr.isNotEmpty) {
      try {
        final list = jsonDecode(addrsStr);
        if (list is List) {
          addresses = list
              .map((ip) => ip.toString().trim())
              .where((ip) => isRFC1918OrLoopback(ip))
              .toList();
        }
      } catch (_) {}
    }

    return LanPairingInfo(
      deviceId: deviceId,
      pairKey: pairKey,
      port: port,
      addresses: addresses,
    );
  }

  Future<String> getMobileDeviceId() async {
    var id = await _secretStore.read(_keyMobileDeviceId);
    if (id == null || id.isEmpty) {
      final bytes = Uint8List.fromList(
        List<int>.generate(8, (_) => _rng.nextInt(256)),
      );
      id = 'mobile-${FuinCrypto.bytesToHex(bytes)}';
      await _secretStore.write(_keyMobileDeviceId, id);
    }
    return id;
  }

  Future<void> clearPairingInfo() async {
    await _secretStore.delete(_keyPairedDevice);
    await _secretStore.delete(_keyPairKey);
    await _secretStore.delete(_keyPort);
    await _secretStore.delete(_keyAddresses);
  }

  void _checkAndRecordResponseNonce(String nonce) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _usedResponseNonces.removeWhere((_, ts) => now - ts > _responseNonceTtlMs);
    if (_usedResponseNonces.containsKey(nonce)) {
      throw const LanSyncException(
        'Tekrarlanan senkronizasyon yanıtı algılandı (replay engellendi).',
      );
    }
    _usedResponseNonces[nonce] = now;
  }

  Future<({int statusCode, String body, bool redirected})> _postJson(
    Uri url,
    Map<String, dynamic> body,
    Duration timeout,
  ) async {
    final client = _httpClientFactory();
    try {
      final req = await client.postUrl(url).timeout(timeout);
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));

      final res = await req.close().timeout(timeout);
      final responseBody =
          await utf8.decoder.bind(res).join().timeout(timeout);
      final redirected =
          res.isRedirect || (res.statusCode >= 300 && res.statusCode < 400);
      return (
        statusCode: res.statusCode,
        body: responseBody,
        redirected: redirected,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Sends authenticated `/pair` proof to Desktop ephemeral server and returns the working
  /// `LanPairingInfo` (with responsive IP promoted first), or `null` if handshake failed.
  Future<LanPairingInfo?> sendPairRequest(LanPairingInfo pairing) async {
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(pairing.pairKey)) return null;
    final candidateIps = pairing.addresses
        .map((ip) => ip.trim())
        .where((ip) => isRFC1918OrLoopback(ip))
        .toList();
    if (candidateIps.isEmpty) return null;

    final mobileDeviceId = await getMobileDeviceId();
    final pairKeyBytes = FuinCrypto.hexToBytes(pairing.pairKey);

    try {
      final encryptedProof = await encryptLanPayload(
        <String, dynamic>{
          'action': 'pair',
          'direction': 'request',
          'deviceId': mobileDeviceId,
          'deviceName': 'Mobil Cihaz',
          'timestamp': DateTime.now().millisecondsSinceEpoch,
        },
        pairKeyBytes,
      );

      for (final ip in candidateIps) {
        try {
          final url = buildLanTargetUrl(ip, pairing.port, '/pair');
          final res = await _postJson(
            url,
            <String, dynamic>{
              'deviceId': mobileDeviceId,
              'deviceName': 'Mobil Cihaz',
              'nonce': encryptedProof['nonce'],
              'ciphertext': encryptedProof['ciphertext'],
            },
            const Duration(milliseconds: 2200),
          );

          if (res.redirected || res.statusCode < 200 || res.statusCode >= 300) {
            continue;
          }

          final resJson = jsonDecode(res.body);
          if (resJson is! Map) continue;
          final rNonce = resJson['nonce'];
          final rCt = resJson['ciphertext'];
          if (rNonce is! String ||
              rCt is! String ||
              rNonce == encryptedProof['nonce']) {
            continue;
          }

          final ack = await decryptLanPayload(
            Map<String, dynamic>.from(resJson),
            pairKeyBytes,
          );
          if (ack['action'] != 'pair-ack' ||
              ack['direction'] != 'response' ||
              ack['requestNonce'] != encryptedProof['nonce']) {
            continue;
          }

          final promoted = <String>[
            ip,
            ...candidateIps.where((a) => a != ip),
          ];
          return pairing.copyWith(addresses: promoted);
        } catch (_) {
          // Try next local candidate IP
        }
      }
      return null;
    } finally {
      pairKeyBytes.fillRange(0, pairKeyBytes.length, 0);
    }
  }

  /// Performs two-way encrypted LAN P2P sync with the paired Desktop device.
  Future<LanSyncResponse> performLanSync(
    List<Map<String, dynamic>> plainEntries,
  ) async {
    final pairing = await getPairingInfo();
    if (pairing == null) {
      throw const LanSyncException(
        'Eşleşmiş masaüstü cihazı bulunamadı. Lütfen önce QR ile eşleştirin.',
      );
    }

    final candidateIps = pairing.addresses
        .map((ip) => ip.trim())
        .where((ip) => isRFC1918OrLoopback(ip))
        .toList();
    if (candidateIps.isEmpty) {
      throw const LanSyncException(
        'Geçerli bir yerel ağ (RFC1918) IP adresi bulunamadı.',
      );
    }

    final pairKeyBytes = FuinCrypto.hexToBytes(pairing.pairKey);
    try {
      final encrypted = await encryptLanPayload(
        <String, dynamic>{
          'protocol': 'fuin-lan-v1',
          'direction': 'request',
          'timestamp': DateTime.now().millisecondsSinceEpoch,
          'entries': plainEntries,
        },
        pairKeyBytes,
      );
      final mobileDeviceId = await getMobileDeviceId();

      Object? lastError;
      bool unauthorized = false;
      Map<String, dynamic>? responseJson;

      for (final ip in candidateIps) {
        try {
          final url = buildLanTargetUrl(ip, pairing.port, '/sync');
          final res = await _postJson(
            url,
            <String, dynamic>{
              'deviceId': pairing.deviceId,
              'mobileDeviceId': mobileDeviceId,
              'deviceName': 'Mobil Cihaz',
              'nonce': encrypted['nonce'],
              'ciphertext': encrypted['ciphertext'],
            },
            const Duration(milliseconds: 3500),
          );

          if (res.redirected) {
            throw const LanSyncException(
              'Yerel ağ senkronizasyonunda HTTP yönlendirmesi engellendi.',
            );
          }

          if (res.statusCode < 200 || res.statusCode >= 300) {
            String errMsg = 'HTTP ${res.statusCode}';
            try {
              final decoded = jsonDecode(res.body);
              if (decoded is Map && decoded['error'] != null) {
                errMsg = decoded['error'].toString();
              }
            } catch (_) {}

            if (res.statusCode == 401 ||
                res.statusCode == 403 ||
                res.statusCode == 400) {
              // Never auto-delete local pairKey on HTTP 401 (ARP-spoof DoS protection)
              if (res.statusCode == 401 ||
                  errMsg.toLowerCase().contains('not paired')) {
                unauthorized = true;
                lastError = const LanSyncException(
                  'Masaüstü cihazı eşleşmeyi doğrulayamadı. Masaüstünde eşleşmeyi kaldırdıysanız yeniden QR okutun.',
                  isUnauthorized: true,
                );
              } else {
                lastError = LanSyncException(errMsg);
              }
              break;
            }
            throw LanSyncException(errMsg);
          }

          final parsed = jsonDecode(res.body);
          if (parsed is Map) {
            responseJson = Map<String, dynamic>.from(parsed);
            if (pairing.addresses.firstOrNull != ip) {
              final reordered = <String>[
                ip,
                ...pairing.addresses.where((a) => a != ip),
              ];
              unawaited(
                savePairingInfo(pairing.copyWith(addresses: reordered))
                    .catchError((_) {}),
              );
            }
            break;
          }
        } catch (e) {
          lastError = e;
        }
      }

      if (responseJson == null ||
          responseJson['nonce'] is! String ||
          responseJson['ciphertext'] is! String) {
        if (lastError is LanSyncException) throw lastError;
        throw LanSyncException(
          'Masaüstü cihazına bağlanılamadı: ${lastError ?? 'Zaman aşımı'}',
          isUnauthorized: unauthorized,
        );
      }

      final respNonce = responseJson['nonce'] as String;
      if (respNonce == encrypted['nonce']) {
        throw const LanSyncException(
          'İstek paketi yansıtma saldırısı engellendi (reflection).',
        );
      }
      _checkAndRecordResponseNonce(respNonce);

      final decrypted = await decryptLanPayload(responseJson, pairKeyBytes);

      if (decrypted['direction'] != 'response' ||
          decrypted['requestNonce'] != encrypted['nonce']) {
        throw const LanSyncException(
          'Senkronizasyon yanıtı bu istekle eşleşmiyor (MitM / Reflection engellendi).',
        );
      }

      final rawTs = decrypted['timestamp'];
      if (rawTs is num) {
        final delta =
            (DateTime.now().millisecondsSinceEpoch - rawTs.toInt()).abs();
        if (delta > 120000) {
          throw const LanSyncException(
            'Senkronizasyon yanıtı zaman aşımına uğramış (replay koruması).',
          );
        }
      }

      final rawEntries = decrypted['entries'];
      final remoteEntries = rawEntries is List
          ? rawEntries
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList()
          : <Map<String, dynamic>>[];

      return LanSyncResponse(
        entries: remoteEntries,
        timestamp: rawTs is num ? rawTs.toInt() : null,
        rawPayload: decrypted,
      );
    } finally {
      pairKeyBytes.fillRange(0, pairKeyBytes.length, 0);
    }
  }
}
