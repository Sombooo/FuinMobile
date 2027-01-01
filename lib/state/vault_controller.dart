import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../crypto/fuin_crypto.dart';
import '../crypto/recovery_service.dart';
import '../crypto/session_security.dart';
import '../crypto/vault_format_v2.dart';
import '../i18n/fuin_i18n.dart';
import '../models/vault_entry.dart';
import '../services/autofill_merge.dart';
import '../services/attachment_service.dart';
import '../services/clipboard_service.dart';
import '../services/kdbx_service.dart';
import '../services/keyfile_service.dart';
import '../services/lan_sync_service.dart';
import '../services/native_bridge.dart';
import '../services/one_pux_importer.dart';
import '../services/sync_merge.dart';
import '../services/vault_health.dart';
import '../services/vault_importer.dart';
import '../storage/vault_storage.dart';
import '../theme/fuin_theme.dart';

enum FuinAppMode { lock, vault }

class VaultImportSummary {
  const VaultImportSummary({
    required this.format,
    required this.importedCount,
    required this.skippedCount,
  });

  final String format;
  final int importedCount;
  final int skippedCount;
}

class FuinVaultController extends ChangeNotifier {
  FuinVaultController({
    FuinVaultStorage? storage,
    FuinSecretStore? secretStore,
    FuinRecoveryService? recoveryService,
    FuinSessionSecurity? session,
    FuinClipboardService? clipboard,
    FuinLanSyncService? lanSync,
    this.themeController,
    this.i18nController,
    DateTime Function()? clock,
    bool Function()? isNativeModalActive,
    FuinBiometricBridge? biometricBridge,
  })  : _secretStore = secretStore ?? FlutterSecureSecretStore(),
        _session = session ?? FuinSessionSecurity(),
        _clipboard = clipboard ?? FuinClipboardService(),
        _clock = clock ?? DateTime.now,
        _isNativeModalActive =
            isNativeModalActive ?? (() => FuinNativeBridge.isNativeModalActive),
        _biometricBridge = biometricBridge ?? const NativeFuinBiometricBridge() {
    _storage = storage ?? FuinVaultStorage(secretStore: _secretStore);
    _recovery =
        recoveryService ?? FuinRecoveryService(secretStore: _secretStore);
    _lanSync = lanSync ?? FuinLanSyncService(_secretStore);
  }

  static const String _themePrefKey = 'fuin-theme';
  static const String _langPrefKey = 'fuin-lang';
  static const String _autoLockPrefKey = 'fuin-lock-timeout';
  static const String _failCountKey = 'fuin_fail_count';
  static const String _lockUntilKey = 'fuin_lock_until';
  static const String _lockoutMacKey = 'fuin_lockout_mac';
  static const String _lockoutSecretKey = 'fuin_lockout_hmac_key';
  static const String _bioEnabledKey = 'fuin_bio_enabled';
  static const String _bioSecretKey = 'fuin_bio_secret';
  static const List<int> _backoffSeconds = <int>[5, 15, 30, 60, 120, 300];

  final FuinSecretStore _secretStore;
  final FuinSessionSecurity _session;
  final FuinClipboardService _clipboard;
  final DateTime Function() _clock;
  final bool Function() _isNativeModalActive;
  final FuinBiometricBridge _biometricBridge;
  late final FuinVaultStorage _storage;
  late final FuinRecoveryService _recovery;
  late final FuinLanSyncService _lanSync;

  final FuinThemeController? themeController;
  final FuinI18nController? i18nController;

  bool _initialized = false;
  bool _busy = false;
  bool _hasVault = false;
  bool _hasRecoveryKey = false;
  bool _keyfileEnabled = false;
  String? _keyfileHashHint;
  String _vaultFormat = 'v1';
  int _activeKdfMemoryKiB = VaultFormatV2.minMemoryKiB;
  int _activeKdfIterations = VaultFormatV2.minTimeCost;
  int _activeKdfParallelism = VaultFormatV2.minParallelism;
  Uint8List? _pendingKeyfileBytes;
  String? _pendingKeyfileName;
  String? _pendingKeyfileHashHint;
  Uint8List? _activeKeyfileBytes;
  String? _lastUnlockErrorCode;
  bool _biometricAvailable = false;
  bool _biometricEnabled = false;
  String _biometricSecurityLevel = 'none';
  bool _biometricRebootRequired = false;
  FuinBiometricUnlockStatus _lastBiometricUnlockStatus =
      FuinBiometricUnlockStatus.ok;
  bool _autofillEnabled = false;
  bool _passkeyEnabled = false;
  LanPairingInfo? _pairedDevice;
  FuinAppMode _mode = FuinAppMode.lock;
  int _autoLockMinutes = 5;
  int _failCount = 0;
  int _lockUntilMs = 0;
  DateTime? _backgroundedAt;
  Timer? _bgAutoLockTimer;
  Timer? _lockoutTimer;
  int _activeCriticalOps = 0;
  bool _pendingDeferredLock = false;

  Uint8List? _masterPasswordBytes;
  List<String> _categories = const <String>[];
  List<VaultEntry> _entries = const <VaultEntry>[];
  VaultHealthMetrics _healthMetrics = const VaultHealthMetrics(
    score: 100,
    totalLogins: 0,
    weakEntries: <VaultEntry>[],
    reusedEntries: <VaultEntry>[],
    dupPeersById: <String, List<String>>{},
    uniqueIssueCount: 0,
  );
  Future<void>? _persistChain;

  bool get initialized => _initialized;
  bool get busy => _busy;
  bool get hasVault => _hasVault;
  bool get hasRecoveryKey => _hasRecoveryKey;
  bool get keyfileEnabled => _keyfileEnabled;
  String? get keyfileHashHint => _keyfileHashHint;
  bool get hasPendingKeyfile =>
      _pendingKeyfileBytes != null && _pendingKeyfileBytes!.length == 32;
  String? get pendingKeyfileName => _pendingKeyfileName;
  String? get pendingKeyfileHashHint => _pendingKeyfileHashHint;
  String? get lastUnlockErrorCode => _lastUnlockErrorCode;
  bool get biometricAvailable => _biometricAvailable;
  bool get biometricEnabled => _biometricEnabled;
  String get biometricSecurityLevel => _biometricSecurityLevel;
  bool get biometricRebootRequired => _biometricRebootRequired;
  FuinBiometricUnlockStatus get lastBiometricUnlockStatus =>
      _lastBiometricUnlockStatus;
  bool get autofillEnabled => _autofillEnabled;
  bool get passkeyEnabled => _passkeyEnabled;
  LanPairingInfo? get pairedDevice => _pairedDevice;
  FuinAppMode get mode => _mode;
  int get autoLockMinutes => _autoLockMinutes;
  String get vaultFormat => _vaultFormat;
  int get activeKdfMemoryKiB => _activeKdfMemoryKiB;
  int get activeKdfIterations => _activeKdfIterations;
  int get activeKdfParallelism => _activeKdfParallelism;
  List<String> get categories => _categories;
  List<VaultEntry> get entries => _entries;
  VaultHealthMetrics get healthMetrics => _healthMetrics;
  FuinClipboardService get clipboard => _clipboard;
  FuinLanSyncService get lanSync => _lanSync;

  bool get _hasMasterPassword =>
      _masterPasswordBytes != null && _masterPasswordBytes!.isNotEmpty;

  @visibleForTesting
  bool get hasMasterPasswordInMemory => _hasMasterPassword;

  void _setMasterPasswordFromString(String password) {
    _clearMasterPassword();
    _masterPasswordBytes = Uint8List.fromList(utf8.encode(password));
  }

  void _setMasterPasswordBytes(Uint8List passwordBytes) {
    _clearMasterPassword();
    _masterPasswordBytes = Uint8List.fromList(passwordBytes);
  }

  void _clearMasterPassword() {
    FuinCrypto.zeroize(_masterPasswordBytes);
    _masterPasswordBytes = null;
  }

  void clearPendingVaultKeyfile() {
    FuinCrypto.zeroize(_pendingKeyfileBytes);
    _pendingKeyfileBytes = null;
    _pendingKeyfileName = null;
    _pendingKeyfileHashHint = null;
    notifyListeners();
  }

  void _clearAllKeyfileMemory() {
    FuinCrypto.zeroize(_pendingKeyfileBytes);
    _pendingKeyfileBytes = null;
    _pendingKeyfileName = null;
    _pendingKeyfileHashHint = null;
    FuinCrypto.zeroize(_activeKeyfileBytes);
    _activeKeyfileBytes = null;
  }

  /// Parses & stages a `.keyx`/`.key` file on the lock screen (RAM-only).
  /// Returns `'ok'`, `'hash_mismatch'`, or `'invalid'`.
  Future<String> selectPendingVaultKeyfile({
    required Uint8List bytes,
    required String fileName,
  }) async {
    try {
      final parsed = await KeyfileService.parseKeyfileBytes(bytes);
      if (_keyfileEnabled &&
          _keyfileHashHint != null &&
          parsed.hashHint.toUpperCase() != _keyfileHashHint!.toUpperCase()) {
        FuinCrypto.zeroize(parsed.keyBytes);
        return 'hash_mismatch';
      }
      FuinCrypto.zeroize(_pendingKeyfileBytes);
      _pendingKeyfileBytes = parsed.keyBytes;
      _pendingKeyfileName = fileName;
      _pendingKeyfileHashHint = parsed.hashHint;
      notifyListeners();
      return 'ok';
    } catch (_) {
      return 'invalid';
    }
  }

  /// Returns a freshly allocated secret buffer for Argon2id vault key derivation.
  /// Caller MUST call `FuinCrypto.zeroize` on the returned buffer.
  Future<Uint8List> _deriveVaultSecretBytes(
    Uint8List passwordBytes, {
    Uint8List? keyfileBytesOverride,
    bool? useKeyfileOverride,
  }) async {
    final useKf = useKeyfileOverride ?? _keyfileEnabled;
    if (!useKf) {
      return Uint8List.fromList(passwordBytes);
    }
    final kfBytes =
        keyfileBytesOverride ?? _activeKeyfileBytes ?? _pendingKeyfileBytes;
    if (kfBytes == null || kfBytes.length != 32) {
      throw const KeyfileException(
        'KEYFILE_REQUIRED',
        code: 'keyfile_required',
      );
    }
    return KeyfileService.combineMasterAndKeyfileBytes(passwordBytes, kfBytes);
  }

  int get lockoutSecondsRemaining {
    if (_lockUntilMs <= 0) return 0;
    final diff = _lockUntilMs - _clock().millisecondsSinceEpoch;
    return diff > 0 ? (diff / 1000).ceil() : 0;
  }

  Future<void> init() async {
    if (_initialized) return;
    try {
      final savedTheme = await _secretStore.read(_themePrefKey);
      if (savedTheme != null && themeController != null) {
        switch (savedTheme) {
          case 'light':
            themeController!.setMode(ThemeMode.light);
            break;
          case 'system':
            themeController!.setMode(ThemeMode.system);
            break;
          default:
            themeController!.setMode(ThemeMode.dark);
            break;
        }
      }

      final savedLang = await _secretStore.read(_langPrefKey);
      if (savedLang != null && i18nController != null) {
        i18nController!.setLang(
          savedLang == 'en' ? FuinLang.en : FuinLang.tr,
        );
      }

      final timeoutStr = await _secretStore.read(_autoLockPrefKey);
      if (timeoutStr != null) {
        final parsed = int.tryParse(timeoutStr);
        if (parsed != null && parsed >= 0) {
          _autoLockMinutes = parsed;
        }
      }

      final failStr = await _secretStore.read(_failCountKey);
      final lockStr = await _secretStore.read(_lockUntilKey);
      final macStr = await _secretStore.read(_lockoutMacKey);
      final parsedFail = int.tryParse(failStr ?? '') ?? 0;
      final parsedLock = int.tryParse(lockStr ?? '') ?? 0;

      if (failStr != null || lockStr != null || macStr != null) {
        final keyHex = await _secretStore.read(_lockoutSecretKey);
        var verified = false;
        if (keyHex != null &&
            keyHex.length == 64 &&
            macStr != null &&
            macStr.length == 64 &&
            parsedFail >= 0 &&
            parsedLock >= 0) {
          Uint8List? keyBytes;
          Uint8List? expectedMac;
          Uint8List? actualMac;
          try {
            keyBytes = FuinCrypto.hexToBytes(keyHex);
            expectedMac = await FuinCrypto.hmacSha256(
              keyBytes,
              utf8.encode('fuin-lockout-v1:$parsedFail:$parsedLock'),
            );
            actualMac = FuinCrypto.hexToBytes(macStr);
            verified = FuinCrypto.constantTimeEquals(expectedMac, actualMac);
          } catch (_) {
            verified = false;
          } finally {
            FuinCrypto.zeroize(keyBytes);
            FuinCrypto.zeroize(expectedMac);
            FuinCrypto.zeroize(actualMac);
          }
        }
        if (verified) {
          _failCount = parsedFail;
          _lockUntilMs = parsedLock;
        } else {
          _failCount = math.max(parsedFail, 8);
          _lockUntilMs = _clock().millisecondsSinceEpoch + 300 * 1000;
          await _persistSignedLockout();
        }
      } else {
        _failCount = 0;
        _lockUntilMs = 0;
      }
      _scheduleLockoutTickIfNeeded();

      // Scrub legacy plaintext biometric secrets from FlutterSecureStorage
      try {
        await _secretStore.delete(_bioEnabledKey);
        await _secretStore.delete(_bioSecretKey);
      } catch (_) {}

      final vaultContent = await _storage.loadVault();
      _hasVault = vaultContent != null && vaultContent.isNotEmpty;
      final kfMeta = await _storage.loadKeyfileMeta();
      _keyfileEnabled = kfMeta.enabled;
      _keyfileHashHint = kfMeta.hashHint;
      _hasRecoveryKey = await _recovery.hasStoredRecoveryKey();
      _pairedDevice = await _lanSync.getPairingInfo();
      await refreshPlatformStatus(notify: false);
    } catch (_) {}
    _initialized = true;
    notifyListeners();
  }

  Future<void> refreshPlatformStatus({bool notify = true}) async {
    try {
      final bioStatus = await _biometricBridge.getStatus();
      _biometricAvailable = bioStatus.available;
      _biometricEnabled = !_keyfileEnabled && bioStatus.enrolled;
      _biometricSecurityLevel = _keyfileEnabled ? 'none' : bioStatus.securityLevel;
      _biometricRebootRequired = !_keyfileEnabled && bioStatus.rebootRequired;
      _autofillEnabled = await FuinNativeBridge.isAutofillEnabled();
      _passkeyEnabled = await FuinNativeBridge.isPasskeyProviderEnabled();
      if (_biometricAvailable) {
        unawaited(FuinNativeBridge.prepareBiometricKey());
      }
    } catch (_) {}
    if (notify) {
      notifyListeners();
    }
  }

  void _scheduleLockoutTickIfNeeded() {
    _lockoutTimer?.cancel();
    _lockoutTimer = null;
    if (lockoutSecondsRemaining <= 0) return;

    _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (Timer timer) {
      if (lockoutSecondsRemaining <= 0) {
        timer.cancel();
        _lockoutTimer = null;
      }
      notifyListeners();
    });
  }

  Future<void> setThemeMode(ThemeMode next) async {
    themeController?.setMode(next);
    final raw = switch (next) {
      ThemeMode.light => 'light',
      ThemeMode.system => 'system',
      ThemeMode.dark => 'dark',
    };
    try {
      await _secretStore.write(_themePrefKey, raw);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> toggleLang() async {
    final next = i18nController?.lang == FuinLang.tr ? FuinLang.en : FuinLang.tr;
    await setLang(next);
  }

  Future<void> setLang(FuinLang next) async {
    i18nController?.setLang(next);
    try {
      await _secretStore.write(
        _langPrefKey,
        next == FuinLang.en ? 'en' : 'tr',
      );
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setAutoLockMinutes(int minutes) async {
    _autoLockMinutes = math.max(0, minutes);
    try {
      await _secretStore.write(_autoLockPrefKey, _autoLockMinutes.toString());
    } catch (_) {}
    notifyListeners();
  }

  Future<bool> setBiometricEnabled(
    bool enable, {
    required String promptTitle,
    required String promptSubtitle,
    String negativeButton = 'Cancel',
  }) async {
    if (!enable) {
      await _biometricBridge.clearSecret();
      try {
        await _secretStore.delete(_bioEnabledKey);
        await _secretStore.delete(_bioSecretKey);
      } catch (_) {}
      _biometricEnabled = false;
      _biometricSecurityLevel = 'none';
      _biometricRebootRequired = false;
      notifyListeners();
      return true;
    }

    if (_keyfileEnabled) return false;
    final pwBytes = _masterPasswordBytes;
    if (pwBytes == null || pwBytes.isEmpty || !_biometricAvailable) return false;

    final res = await _biometricBridge.enrollSecret(
      title: promptTitle,
      subtitle: promptSubtitle,
      negativeButton: negativeButton,
      secretBytes: pwBytes,
    );
    if (!res.ok) return false;

    _biometricEnabled = true;
    _biometricSecurityLevel = res.securityLevel;
    _biometricRebootRequired = false;
    notifyListeners();
    return true;
  }

  Future<bool> unlockWithBiometric({
    required String promptTitle,
    required String promptSubtitle,
    String negativeButton = 'Cancel',
  }) async {
    if (_busy ||
        lockoutSecondsRemaining > 0 ||
        _keyfileEnabled ||
        !_biometricAvailable ||
        !_biometricEnabled) {
      return false;
    }

    final res = await _biometricBridge.unlockSecret(
      title: promptTitle,
      subtitle: promptSubtitle,
      negativeButton: negativeButton,
    );
    _lastBiometricUnlockStatus = res.status;

    if (res.status == FuinBiometricUnlockStatus.rebootRequired) {
      _biometricRebootRequired = true;
      notifyListeners();
      return false;
    }
    if (res.status == FuinBiometricUnlockStatus.invalidated) {
      _biometricEnabled = false;
      _biometricSecurityLevel = 'none';
      _biometricRebootRequired = false;
      notifyListeners();
      return false;
    }
    final secretBytes = res.secretBytes;
    if (res.status != FuinBiometricUnlockStatus.ok ||
        secretBytes == null ||
        secretBytes.isEmpty) {
      return false;
    }

    try {
      return await unlockVaultBytes(secretBytes, isManualPasswordEntry: false);
    } finally {
      FuinCrypto.zeroize(secretBytes);
    }
  }

  Future<String> createVault(String masterPassword) async {
    if (_busy) throw StateError('busy');
    _busy = true;
    notifyListeners();

    try {
      final emptyData = VaultData.empty();
      final jsonStr = jsonEncode(emptyData.toJson());
      final encrypted =
          await FuinCrypto.encryptLocalVault(jsonStr, masterPassword);
      await _storage.saveVault(encrypted, isNewVault: true);

      final recoveryKey =
          await _recovery.createAndStoreRecoveryKey(masterPassword);

      _session.initSessionKey();
      _setMasterPasswordFromString(masterPassword);
      _categories = const <String>[];
      _entries = const <VaultEntry>[];
      _hasVault = true;
      _hasRecoveryKey = true;
      _biometricRebootRequired = false;
      _mode = FuinAppMode.vault;
      unawaited(_biometricBridge.markManualUnlock());
      await _resetLockout();
      await _recomputeHealth();
      return recoveryKey;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> unlockVault(String masterPassword) async {
    final pwdBytes = Uint8List.fromList(utf8.encode(masterPassword));
    try {
      return await unlockVaultBytes(pwdBytes, isManualPasswordEntry: true);
    } finally {
      FuinCrypto.zeroize(pwdBytes);
    }
  }

  Future<bool> unlockVaultBytes(
    Uint8List passwordBytes, {
    bool isManualPasswordEntry = false,
  }) async {
    if (_busy || lockoutSecondsRemaining > 0) return false;
    _lastUnlockErrorCode = null;

    if (_keyfileEnabled) {
      if (_pendingKeyfileBytes == null || _pendingKeyfileBytes!.length != 32) {
        _lastUnlockErrorCode = 'keyfile_required';
        notifyListeners();
        return false;
      }
      if (_keyfileHashHint != null &&
          _pendingKeyfileHashHint != null &&
          _pendingKeyfileHashHint!.toUpperCase() !=
              _keyfileHashHint!.toUpperCase()) {
        _lastUnlockErrorCode = 'keyfile_mismatch';
        notifyListeners();
        return false;
      }
    }

    _busy = true;
    notifyListeners();

    Uint8List? vaultSecretBytes;
    try {
      final b64 = await _storage.loadVault();
      if (b64 == null || b64.isEmpty) {
        _hasVault = false;
        return false;
      }

      vaultSecretBytes = await _deriveVaultSecretBytes(passwordBytes);
      if (VaultFormatV2.isVaultV2Envelope(b64)) {
        final env = VaultFormatV2.parseEnvelope(b64);
        _vaultFormat = 'v2';
        _activeKdfMemoryKiB = env.kdf.m;
        _activeKdfIterations = env.kdf.t;
        _activeKdfParallelism = env.kdf.p;
      } else {
        _vaultFormat = 'v1';
        _activeKdfMemoryKiB = VaultFormatV2.minMemoryKiB;
        _activeKdfIterations = VaultFormatV2.minTimeCost;
        _activeKdfParallelism = VaultFormatV2.minParallelism;
      }
      final jsonStr =
          await FuinCrypto.decryptLocalVaultBytes(b64, vaultSecretBytes);
      final parsed = jsonDecode(jsonStr);
      if (parsed is! Map) {
        throw const FormatException('Invalid vault JSON');
      }
      final vaultData = VaultData.fromJson(Map<String, dynamic>.from(parsed));

      var plainEntries = vaultData.entries;
      var ackPendingIds = const <String>[];

      // Two-phase consume any Android Autofill / Passkey pending captures.
      final pending = await FuinNativeBridge.peekPendingSaves();
      if (pending.isNotEmpty) {
        final merged = AutofillMerge.mergePendingSaves(plainEntries, pending);
        plainEntries = merged.entries;
        ackPendingIds = merged.acknowledgedIds;
      }

      _session.initSessionKey();
      final protectedMaps = await _session.protectEntries(
        plainEntries.map((e) => e.toMap()).toList(),
      );

      _setMasterPasswordBytes(passwordBytes);
      if (_keyfileEnabled && _pendingKeyfileBytes != null) {
        FuinCrypto.zeroize(_activeKeyfileBytes);
        _activeKeyfileBytes = Uint8List.fromList(_pendingKeyfileBytes!);
        FuinCrypto.zeroize(_pendingKeyfileBytes);
        _pendingKeyfileBytes = null;
        _pendingKeyfileName = null;
        _pendingKeyfileHashHint = null;
      }
      _categories = vaultData.categories;
      _entries = protectedMaps.map(VaultEntry.fromMap).toList();
      _hasVault = true;
      _hasRecoveryKey = await _recovery.hasStoredRecoveryKey();
      _mode = FuinAppMode.vault;
      if (isManualPasswordEntry) {
        _biometricRebootRequired = false;
        unawaited(_biometricBridge.markManualUnlock());
      }
      await _resetLockout();
      await _recomputeHealth();

      if (ackPendingIds.isNotEmpty) {
        final savedOk = await _enqueuePersist(_entries);
        if (savedOk) {
          await FuinNativeBridge.ackPendingSaves(ackPendingIds);
        }
      }
      unawaited(_syncToAndroidAutofill(plainEntries));
      return true;
    } catch (_) {
      _lastUnlockErrorCode = 'wrong_password';
      await _recordFailedUnlock();
      return false;
    } finally {
      FuinCrypto.zeroize(vaultSecretBytes);
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _syncToAndroidAutofill(List<VaultEntry> plainEntries) async {
    if (!FuinNativeBridge.isAndroid) return;
    try {
      final afList = <Map<String, dynamic>>[];
      final pkList = <Map<String, dynamic>>[];
      final timeoutMs =
          _autoLockMinutes > 0 ? _autoLockMinutes * 60000 : 60000;

      for (var i = 0; i < plainEntries.length; i++) {
        final e = plainEntries[i];
        if (e.isDeleted) continue;
        final credId =
            e.extra['passkeyCredentialId']?.toString().trim() ?? '';
        final privKey = e.extra['passkeyPrivateKey']?.toString() ?? '';
        final rpName = e.extra['passkeyRpName']?.toString().trim() ?? '';
        final userHandle = e.extra['passkeyUserHandle']?.toString() ?? '';
        final pubSpki = e.extra['passkeyPublicKeySpki']?.toString() ?? '';

        if (e.isPasskey &&
            e.passkeyRpId.isNotEmpty &&
            credId.isNotEmpty &&
            privKey.trim().isNotEmpty) {
          pkList.add(<String, dynamic>{
            'id': e.id.isNotEmpty ? e.id : 'pk-$i-$credId',
            'title': e.site.isNotEmpty
                ? e.site
                : (rpName.isNotEmpty ? rpName : e.passkeyRpId),
            'rpId': e.passkeyRpId.toLowerCase(),
            'rpName': rpName.isNotEmpty
                ? rpName
                : (e.site.isNotEmpty ? e.site : e.passkeyRpId),
            'credentialId': credId,
            'userHandle': userHandle,
            'userName': e.passkeyUserName.isNotEmpty
                ? e.passkeyUserName
                : e.username,
            'alg': e.passkeyAlg ?? -7,
            'signCount': e.passkeySignCount,
            'publicKeySpki': pubSpki,
            'privateKeyPem': privKey,
          });
          continue;
        }
        if (e.isLogin &&
            ((e.password?.toString().isNotEmpty == true) ||
                e.username.isNotEmpty)) {
          final urls = <String>[];
          String primaryDomain = '';
          void pushCandidate(String raw) {
            final t = raw.trim();
            if (t.isEmpty) return;
            if (t.toLowerCase().startsWith('androidapp://')) {
              final l = t.toLowerCase();
              if (!urls.contains(l)) urls.add(l);
            } else {
              final d = AutofillMerge.extractNormalizedDomain(t);
              if (d.isNotEmpty) {
                if (primaryDomain.isEmpty) primaryDomain = d;
                if (!urls.contains(d)) urls.add(d);
              }
            }
          }

          pushCandidate(e.url);
          if (primaryDomain.isEmpty &&
              e.site.contains('.') &&
              !e.site.contains(' ')) {
            pushCandidate(e.site);
          }

          afList.add(<String, dynamic>{
            'id': e.id.isNotEmpty ? e.id : 'idx-$i-$primaryDomain-${e.username}',
            'title': e.site.isNotEmpty ? e.site : primaryDomain,
            'username': e.username,
            'password': e.password?.toString() ?? '',
            'domain': primaryDomain,
            'urls': urls,
            'reprompt': e.reprompt,
            'totp': e.totp.isNotEmpty ? e.totp : null,
          });
        }
      }

      await FuinNativeBridge.syncAutofillVaultWithPasskeys(
        afList,
        pkList,
        timeoutMs: timeoutMs,
      );
    } catch (_) {}
  }

  Future<FuinRecoveryResult> recoverWithKey(String recoveryKey) async {
    if (_busy || lockoutSecondsRemaining > 0) {
      return const FuinRecoveryResult.failure(
        FuinRecoveryFailureReason.invalid,
      );
    }
    _busy = true;
    notifyListeners();

    try {
      final result = await _recovery.verifyAndRecoverPassword(recoveryKey);
      if (!result.ok || result.password == null) {
        if (result.reason != FuinRecoveryFailureReason.none) {
          await _recordFailedUnlock();
        }
        return result;
      }
      _busy = false;
      final unlocked = await unlockVault(result.password!);
      if (!unlocked) {
        return const FuinRecoveryResult.failure(
          FuinRecoveryFailureReason.invalid,
        );
      }
      return result;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<Uint8List> _getOrCreateLockoutHmacKey() async {
    final existing = await _secretStore.read(_lockoutSecretKey);
    if (existing != null && existing.length == 64) {
      try {
        return FuinCrypto.hexToBytes(existing);
      } catch (_) {}
    }
    final generated = FuinCrypto.randomBytes(32);
    await _secretStore.write(
      _lockoutSecretKey,
      FuinCrypto.bytesToHex(generated),
    );
    return generated;
  }

  Future<void> _persistSignedLockout() async {
    Uint8List? key;
    Uint8List? mac;
    try {
      key = await _getOrCreateLockoutHmacKey();
      mac = await FuinCrypto.hmacSha256(
        key,
        utf8.encode('fuin-lockout-v1:$_failCount:$_lockUntilMs'),
      );
      await _secretStore.write(_failCountKey, _failCount.toString());
      await _secretStore.write(_lockUntilKey, _lockUntilMs.toString());
      await _secretStore.write(_lockoutMacKey, FuinCrypto.bytesToHex(mac));
    } finally {
      FuinCrypto.zeroize(key);
      FuinCrypto.zeroize(mac);
    }
  }

  Future<void> _recordFailedUnlock() async {
    _failCount += 1;
    if (_failCount >= 3) {
      final idx = math.min(_failCount - 3, _backoffSeconds.length - 1);
      final waitSec = _backoffSeconds[idx];
      _lockUntilMs = _clock().millisecondsSinceEpoch + waitSec * 1000;
    }
    try {
      await _persistSignedLockout();
    } catch (_) {}
    if (_lockUntilMs > 0) {
      _scheduleLockoutTickIfNeeded();
    }
  }

  Future<void> _resetLockout() async {
    _failCount = 0;
    _lockUntilMs = 0;
    _lockoutTimer?.cancel();
    _lockoutTimer = null;
    try {
      await _secretStore.delete(_failCountKey);
      await _secretStore.delete(_lockUntilKey);
      await _secretStore.delete(_lockoutMacKey);
    } catch (_) {}
  }

  Future<T> _runCriticalOp<T>(Future<T> Function() action) async {
    _activeCriticalOps += 1;
    try {
      return await action();
    } finally {
      _activeCriticalOps = math.max(0, _activeCriticalOps - 1);
      if (_activeCriticalOps == 0 &&
          _pendingDeferredLock &&
          _mode == FuinAppMode.vault) {
        _pendingDeferredLock = false;
        lock();
      }
    }
  }

  @visibleForTesting
  Future<T> runCriticalOpForTest<T>(Future<T> Function() action) =>
      _runCriticalOp(action);

  void _lockOrDefer() {
    if (_mode != FuinAppMode.vault) return;
    if (_activeCriticalOps > 0) {
      _pendingDeferredLock = true;
      return;
    }
    lock();
  }

  void _armBackgroundAutoLockTimer() {
    if (_autoLockMinutes <= 0 || _bgAutoLockTimer != null) return;
    _bgAutoLockTimer = Timer(Duration(minutes: _autoLockMinutes), () {
      _bgAutoLockTimer = null;
      if (_mode == FuinAppMode.vault && _backgroundedAt != null) {
        _lockOrDefer();
      }
    });
  }

  void _cancelBackgroundAutoLockTimer() {
    _bgAutoLockTimer?.cancel();
    _bgAutoLockTimer = null;
  }

  void lock() {
    _cancelBackgroundAutoLockTimer();
    _pendingDeferredLock = false;
    _session.clearSessionKey();
    unawaited(_clipboard.clearNow());
    unawaited(FuinNativeBridge.lockAutofillSession());
    _clearMasterPassword();
    _clearAllKeyfileMemory();
    _vaultFormat = 'v1';
    _activeKdfMemoryKiB = VaultFormatV2.minMemoryKiB;
    _activeKdfIterations = VaultFormatV2.minTimeCost;
    _activeKdfParallelism = VaultFormatV2.minParallelism;
    _categories = const <String>[];
    _entries = const <VaultEntry>[];
    _mode = FuinAppMode.lock;
    _backgroundedAt = null;
    notifyListeners();
  }

  void handleScreenOff() {
    if (_mode != FuinAppMode.vault) return;
    _backgroundedAt ??= _clock();
    if (_autoLockMinutes == 0) {
      _lockOrDefer();
    } else {
      _armBackgroundAutoLockTimer();
    }
  }

  void handleAppLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_mode != FuinAppMode.vault) return;
      if (_isNativeModalActive()) return;
      _backgroundedAt ??= _clock();
      if (_autoLockMinutes == 0) {
        _lockOrDefer();
      } else {
        _armBackgroundAutoLockTimer();
      }
      return;
    }
    if (state == AppLifecycleState.resumed) {
      _cancelBackgroundAutoLockTimer();
      unawaited(FuinNativeBridge.clearClipboardIfExpired());
      unawaited(refreshPlatformStatus());
      final bg = _backgroundedAt;
      _backgroundedAt = null;
      if (bg != null && _mode == FuinAppMode.vault) {
        final elapsed = _clock().difference(bg);
        if (_autoLockMinutes == 0 ||
            elapsed >= Duration(minutes: _autoLockMinutes)) {
          _lockOrDefer();
        } else {
          unawaited(_consumePendingSavesWhileUnlocked());
        }
      }
    }
  }

  Future<void> _consumePendingSavesWhileUnlocked() async {
    if (!_session.isSessionActive || !_hasMasterPassword) return;
    try {
      final pending = await FuinNativeBridge.peekPendingSaves();
      if (pending.isEmpty) return;
      final plainMaps = await _session.unprotectEntries(
        _entries.map((e) => e.toMap()).toList(),
      );
      final plainEntries = plainMaps.map(VaultEntry.fromMap).toList();
      final merged = AutofillMerge.mergePendingSaves(plainEntries, pending);
      if (!merged.changed) {
        await FuinNativeBridge.ackPendingSaves(merged.acknowledgedIds);
        return;
      }
      final protectedMaps = await _session.protectEntries(
        merged.entries.map((e) => e.toMap()).toList(),
      );
      final ok = await _commitEntriesOptimistic(
        protectedMaps.map(VaultEntry.fromMap).toList(),
      );
      if (ok) {
        await FuinNativeBridge.ackPendingSaves(merged.acknowledgedIds);
      }
    } catch (_) {}
  }

  Future<String> revealSecret(dynamic encOrPlain) async {
    return _session.memDecrypt(encOrPlain);
  }

  Future<VaultAttachment> protectAttachment(VaultAttachment plain) async {
    final encData = await _session.memEncrypt(plain.data);
    return VaultAttachment(
      id: plain.id,
      name: plain.name,
      mime: plain.mime,
      size: plain.size,
      sha256: plain.sha256,
      addedAt: plain.addedAt,
      data: encData,
    );
  }

  Future<bool> verifyCurrentPassword(String candidate) async {
    final current = _masterPasswordBytes;
    if (current == null || current.isEmpty) return false;
    final candidateBytes = Uint8List.fromList(utf8.encode(candidate));
    try {
      return FuinCrypto.constantTimeEquals(candidateBytes, current);
    } finally {
      FuinCrypto.zeroize(candidateBytes);
    }
  }

  Future<void> _recomputeHealth() async {
    _healthMetrics = await VaultHealthAnalyzer.analyze(_entries, _session);
  }

  Future<bool> saveEntry(VaultEntry plainEntry) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final isNew = plainEntry.id.isEmpty;
    final cleanId = isNew ? _generateEntryId() : plainEntry.id;

    final existingIdx = _entries.indexWhere((e) => e.id == cleanId);
    final existing = existingIdx >= 0 ? _entries[existingIdx] : null;

    if (plainEntry.attachments.isNotEmpty) {
      final otherBytes = AttachmentService.computeVaultAttachmentBytes(
        _entries.map((e) => e.toMap()),
        excludeEntryId: cleanId,
      );
      final incomingBytes = plainEntry.attachments
          .take(AttachmentService.maxAttachmentsPerEntry)
          .fold<int>(0, (s, a) => s + (a.size > 0 ? a.size : 0));
      if (otherBytes + incomingBytes >
          AttachmentService.maxVaultAttachmentBytes) {
        return false;
      }
    }

    var updatedHistory = List<VaultPasswordHistoryItem>.from(plainEntry.history);
    if (existing != null && plainEntry.isLogin) {
      final oldPlain = await _session.memDecrypt(existing.password);
      final newPlain = plainEntry.password is String
          ? plainEntry.password as String
          : await _session.memDecrypt(plainEntry.password);
      if (oldPlain.isNotEmpty && oldPlain != newPlain) {
        final alreadyFirst = updatedHistory.isNotEmpty &&
            updatedHistory.first.password == oldPlain;
        if (!alreadyFirst) {
          updatedHistory.insert(
            0,
            VaultPasswordHistoryItem(password: oldPlain, date: now),
          );
          if (updatedHistory.length > 5) {
            updatedHistory = updatedHistory.sublist(0, 5);
          }
        }
      }
    }

    final preparedPlain = plainEntry.copyWith(
      id: cleanId,
      created: existing != null && existing.created > 0
          ? existing.created
          : (plainEntry.created > 0 ? plainEntry.created : now),
      updated: now,
      updatedAt: now,
      history: updatedHistory,
    );

    final protectedList =
        await _session.protectEntries(<Map<String, dynamic>>[
      preparedPlain.toMap(),
    ]);
    final protectedEntry = VaultEntry.fromMap(protectedList.first);

    final nextEntries = List<VaultEntry>.from(_entries);
    if (existingIdx >= 0) {
      nextEntries[existingIdx] = protectedEntry;
    } else {
      nextEntries.insert(0, protectedEntry);
    }

    return _commitEntriesOptimistic(nextEntries);
  }

  Future<bool> toggleFavorite(VaultEntry entry) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final nextEntries = _entries.map((e) {
      if (e.id != entry.id) return e;
      return e.copyWith(fav: !e.fav, updated: now, updatedAt: now);
    }).toList();
    return _commitEntriesOptimistic(nextEntries);
  }

  Future<bool> deleteEntry(String id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final nextEntries = <VaultEntry>[];
    for (final e in _entries) {
      if (e.id == id) {
        if (!e.isDeleted) {
          nextEntries.add(
            e.copyWith(
              isDeleted: true,
              deletedAt: now,
              updated: now,
              updatedAt: now,
            ),
          );
        }
      } else {
        nextEntries.add(e);
      }
    }
    return _commitEntriesOptimistic(nextEntries);
  }

  Future<bool> restoreEntry(String id) async {
    final targetIdx = _entries.indexWhere((e) => e.id == id);
    if (targetIdx >= 0 && _entries[targetIdx].attachments.isNotEmpty) {
      final otherBytes = AttachmentService.computeVaultAttachmentBytes(
        _entries.map((e) => e.toMap()),
        excludeEntryId: id,
      );
      final restoreBytes = _entries[targetIdx]
          .attachments
          .fold<int>(0, (s, a) => s + (a.size > 0 ? a.size : 0));
      if (otherBytes + restoreBytes >
          AttachmentService.maxVaultAttachmentBytes) {
        return false;
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final nextEntries = _entries.map((e) {
      if (e.id != id) return e;
      return e.copyWith(
        isDeleted: false,
        clearDeletedAt: true,
        updated: now,
        updatedAt: now,
      );
    }).toList();
    return _commitEntriesOptimistic(nextEntries);
  }

  Future<bool> emptyTrash() async {
    final nextEntries = _entries.where((e) => !e.isDeleted).toList();
    return _commitEntriesOptimistic(nextEntries);
  }

  // ── Phase 3: Optical QR Pairing & LAN P2P Sync ──

  /// Validates optical QR payload, sends `/pair` proof to Desktop, and persists pairing info.
  /// Returns `null` on invalid QR or Desktop handshake failure.
  Future<LanPairingInfo?> pairWithQr(String rawQr) async {
    final parsed = FuinLanSyncService.parsePairingQr(rawQr);
    if (parsed == null) return null;

    final verified = await _lanSync.sendPairRequest(parsed);
    if (verified == null) return null;

    await _lanSync.savePairingInfo(verified);
    _pairedDevice = verified;
    notifyListeners();
    return verified;
  }

  /// Performs two-way encrypted LAN P2P sync (`performLanSync` + `mergeVaultEntries`),
  /// re-protects entries in the active session, and saves atomically.
  Future<SyncMergeStats> syncWithDesktopLan() {
    return _runCriticalOp(() async {
      if (!_hasMasterPassword || !_session.isSessionActive) {
        throw const LanSyncException(
          'Senkronizasyon için kasanın kilidi açık olmalıdır.',
        );
      }

      final plainMaps = await _session.unprotectEntries(
        _entries.map((e) => e.toMap()).toList(),
      );
      final response = await _lanSync.performLanSync(plainMaps);
      final verifiedRemote =
          await AttachmentService.sanitizeEntryAttachmentsAsync(
        response.entries,
      );
      final merged = SyncMergeEngine.mergeVaultEntries(
        plainMaps,
        verifiedRemote,
        preferRemoteId: true,
      );

      final protectedMaps =
          await _session.protectEntries(merged.mergedEntries);
      final nextEntries = protectedMaps.map(VaultEntry.fromMap).toList();
      final savedOk = await _commitEntriesOptimistic(nextEntries);
      if (!savedOk) {
        throw const LanSyncException('Birleştirilen kasa diske yazılamadı.');
      }

      _pairedDevice = await _lanSync.getPairingInfo();
      notifyListeners();
      return merged.stats;
    });
  }

  Future<void> unpairDesktop() async {
    await _lanSync.clearPairingInfo();
    _pairedDevice = null;
    notifyListeners();
  }

  // ── Phase 3: Backup Export & Multi-format Import ──

  Future<String> buildEncryptedBackupPayload() {
    return _runCriticalOp(() async {
      final pwBytes = _masterPasswordBytes;
      if (pwBytes == null || pwBytes.isEmpty || !_session.isSessionActive) {
        throw StateError('Vault locked');
      }
      final plainMaps = await _session.unprotectEntries(
        _entries.map((e) => e.toMap()).toList(),
      );
      final vaultJson = jsonEncode(<String, dynamic>{
        'type': 'fuin/vault',
        'categories': _categories,
        'entries': plainMaps,
      });
      return FuinCrypto.encryptFuinBackupEnvelopeBytes(vaultJson, pwBytes);
    });
  }

  Future<bool> exportEncryptedBackup() async {
    final payload = await buildEncryptedBackupPayload();
    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    return FuinNativeBridge.saveExportFile(
      fileName: 'fuin-backup-$stamp.fuin',
      content: payload,
    );
  }

  Future<Uint8List> buildKdbxBackupBytes(
    String kdbxPassword, {
    Uint8List? keyFileBytes,
    int memoryBytes = 64 * 1024 * 1024,
    int iterations = 3,
  }) {
    return _runCriticalOp(() async {
      if (!_session.isSessionActive) {
        throw StateError('Vault locked');
      }
      final plainMaps = await _session.unprotectEntries(
        _entries.map((e) => e.toMap()).toList(),
      );
      final plainEntries = plainMaps.map(VaultEntry.fromMap).toList();
      return KdbxService.exportKdbx4(
        plainEntries,
        kdbxPassword,
        keyFileBytes: keyFileBytes,
        memoryBytes: memoryBytes,
        iterations: iterations,
      );
    });
  }

  Future<bool> exportKdbxBackup({
    required String password,
    Uint8List? keyFileBytes,
  }) async {
    final bytes = await buildKdbxBackupBytes(
      password,
      keyFileBytes: keyFileBytes,
    );
    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    return FuinNativeBridge.saveExportBytes(
      fileName: 'fuin-backup-$stamp.kdbx',
      bytes: bytes,
    );
  }

  Future<VaultImportSummary> importKdbxBackup({
    required Uint8List bytes,
    required String password,
    Uint8List? keyFileBytes,
  }) {
    return _runCriticalOp(() async {
      if (!_session.isSessionActive) {
        throw const VaultImportException('Kasa kilitli.');
      }
      if (password.isEmpty && keyFileBytes == null) {
        throw const VaultImportException(
          'KeePass (.kdbx) parolası veya anahtar dosyası gerekli.',
        );
      }

      final plainMaps = await _session.unprotectEntries(
        _entries.map((e) => e.toMap()).toList(),
      );
      final plainEntries = plainMaps.map(VaultEntry.fromMap).toList();
      final candidates = await KdbxService.importKdbx4(
        bytes,
        password,
        keyFileBytes: keyFileBytes,
      );

      final seen = <String>{
        for (final e in plainEntries)
          if (!e.isDeleted)
            '${e.type}||${e.site.trim().toLowerCase()}||${e.username.trim().toLowerCase()}||${e.password}',
      };

      final added = <VaultEntry>[];
      var skipped = 0;
      for (final c in candidates) {
        final sig =
            '${c.type}||${c.site.trim().toLowerCase()}||${c.username.trim().toLowerCase()}||${c.password}';
        if (seen.add(sig)) {
          added.add(c);
        } else {
          skipped++;
        }
      }

      if (added.isNotEmpty) {
        final existingBytes = AttachmentService.computeVaultAttachmentBytes(
          plainMaps,
        );
        final incomingBytes = added.fold<int>(
          0,
          (sum, e) =>
              sum +
              e.attachments.fold<int>(
                0,
                (s, a) => s + (a.size > 0 ? a.size : 0),
              ),
        );
        if (existingBytes + incomingBytes >
            AttachmentService.maxVaultAttachmentBytes) {
          throw const VaultImportException(
            'Toplam kasa dosya eki sınırı (8 MB) aşılıyor.',
          );
        }
        final combined = <VaultEntry>[...added, ...plainEntries];
        final protectedMaps = await _session.protectEntries(
          combined.map((e) => e.toMap()).toList(),
        );
        final ok = await _commitEntriesOptimistic(
          protectedMaps.map(VaultEntry.fromMap).toList(),
        );
        if (!ok) {
          throw const VaultImportException(
            'İçe aktarılan veriler kaydedilemedi.',
          );
        }
      }

      return VaultImportSummary(
        format: 'kdbx4',
        importedCount: added.length,
        skippedCount: skipped,
      );
    });
  }

  Future<VaultImportSummary> importOnePuxBackup({
    required Uint8List bytes,
  }) {
    return _runCriticalOp(() async {
      if (!_hasMasterPassword || !_session.isSessionActive) {
        throw const VaultImportException('Kasa kilitli.');
      }

      final plainMaps = await _session.unprotectEntries(
        _entries.map((e) => e.toMap()).toList(),
      );
      final plainEntries = plainMaps.map(VaultEntry.fromMap).toList();
      final res = await OnePuxImporter.importFromBytes(
        bytes,
        existingEntries: plainEntries,
      );

      if (res.entries.isNotEmpty) {
        final existingBytes = AttachmentService.computeVaultAttachmentBytes(
          plainMaps,
        );
        final incomingBytes = res.entries.fold<int>(
          0,
          (sum, e) =>
              sum +
              e.attachments.fold<int>(
                0,
                (s, a) => s + (a.size > 0 ? a.size : 0),
              ),
        );
        if (existingBytes + incomingBytes >
            AttachmentService.maxVaultAttachmentBytes) {
          throw const VaultImportException(
            'Toplam kasa dosya eki sınırı (8 MB) aşılıyor.',
          );
        }
        final combined = <VaultEntry>[...res.entries, ...plainEntries];
        final protectedMaps = await _session.protectEntries(
          combined.map((e) => e.toMap()).toList(),
        );
        final ok = await _commitEntriesOptimistic(
          protectedMaps.map(VaultEntry.fromMap).toList(),
        );
        if (!ok) {
          throw const VaultImportException(
            'İçe aktarılan veriler kaydedilemedi.',
          );
        }
      }

      return VaultImportSummary(
        format: res.format,
        importedCount: res.entries.length,
        skippedCount: res.skippedCount,
      );
    });
  }

  Future<VaultImportSummary> importFromTextOrBackup({
    required String fileName,
    required String content,
    String? backupPassword,
  }) {
    return _runCriticalOp(() async {
      if (!_hasMasterPassword || !_session.isSessionActive) {
        throw const VaultImportException('Kasa kilitli.');
      }

      final plainMaps = await _session.unprotectEntries(
        _entries.map((e) => e.toMap()).toList(),
      );
      final plainEntries = plainMaps.map(VaultEntry.fromMap).toList();

      final trimmed = content.trim();
      final looksEncryptedFuin =
          fileName.toLowerCase().endsWith('.fuin') ||
          _looksLikeFuinBackup(trimmed);

      if (looksEncryptedFuin) {
        if (backupPassword == null || backupPassword.isEmpty) {
          throw const VaultImportException('Yedek ana şifresi gerekli.');
        }
        final decryptedJson =
            await FuinCrypto.decryptFuinBackup(trimmed, backupPassword);
        final parsed = jsonDecode(decryptedJson);
        final rawEntries = parsed is Map ? parsed['entries'] : parsed;
        if (rawEntries is! List) {
          throw const VaultImportException('Geçersiz .fuin yedek içeriği.');
        }
        final remoteMaps = rawEntries
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
        final verifiedRemote =
            await AttachmentService.sanitizeEntryAttachmentsAsync(remoteMaps);
        final merged =
            SyncMergeEngine.mergeVaultEntries(plainMaps, verifiedRemote);
        final protectedMaps =
            await _session.protectEntries(merged.mergedEntries);
        final ok = await _commitEntriesOptimistic(
          protectedMaps.map(VaultEntry.fromMap).toList(),
        );
        if (!ok) {
          throw const VaultImportException(
            'İçe aktarılan veriler kaydedilemedi.',
          );
        }
        return VaultImportSummary(
          format: 'fuin_backup',
          importedCount: merged.stats.addedFromRemote,
          skippedCount: merged.stats.identicalMatches,
        );
      }

      if (VaultImporter.detectFormat(content) == '1password_1pux_json') {
        final res = await OnePuxImporter.parseExportData(
          content,
          existingEntries: plainEntries,
        );
        if (res.entries.isNotEmpty) {
          final existingBytes = AttachmentService.computeVaultAttachmentBytes(
            plainMaps,
          );
          final incomingBytes = res.entries.fold<int>(
            0,
            (sum, e) =>
                sum +
                e.attachments.fold<int>(
                  0,
                  (s, a) => s + (a.size > 0 ? a.size : 0),
                ),
          );
          if (existingBytes + incomingBytes >
              AttachmentService.maxVaultAttachmentBytes) {
            throw const VaultImportException(
              'Toplam kasa dosya eki sınırı (8 MB) aşılıyor.',
            );
          }
          final combined = <VaultEntry>[...res.entries, ...plainEntries];
          final protectedMaps = await _session.protectEntries(
            combined.map((e) => e.toMap()).toList(),
          );
          final ok = await _commitEntriesOptimistic(
            protectedMaps.map(VaultEntry.fromMap).toList(),
          );
          if (!ok) {
            throw const VaultImportException(
              'İçe aktarılan veriler kaydedilemedi.',
            );
          }
        }
        return VaultImportSummary(
          format: res.format,
          importedCount: res.entries.length,
          skippedCount: res.skippedCount,
        );
      }

      final res = VaultImporter.importFromText(
        content,
        existingEntries: plainEntries,
      );
      if (res.entries.isNotEmpty) {
        final combined = <VaultEntry>[...res.entries, ...plainEntries];
        final protectedMaps = await _session.protectEntries(
          combined.map((e) => e.toMap()).toList(),
        );
        final ok = await _commitEntriesOptimistic(
          protectedMaps.map(VaultEntry.fromMap).toList(),
        );
        if (!ok) {
          throw const VaultImportException(
            'İçe aktarılan veriler kaydedilemedi.',
          );
        }
      }

      return VaultImportSummary(
        format: res.format,
        importedCount: res.entries.length,
        skippedCount: res.skippedCount,
      );
    });
  }

  static bool _looksLikeFuinBackup(String trimmed) {
    if (!trimmed.startsWith('{')) return false;
    try {
      final m = jsonDecode(trimmed);
      return m is Map &&
          (m['format'] == 'fuin-encrypted-backup' ||
              m['format'] == 'fuin-vault-v2' ||
              m['ciphertext'] is String);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _commitEntriesOptimistic(List<VaultEntry> nextEntries) async {
    final prevEntries = _entries;
    _entries = nextEntries;
    await _recomputeHealth();
    notifyListeners();

    final ok = await _enqueuePersist(nextEntries);
    if (!ok) {
      _entries = prevEntries;
      await _recomputeHealth();
      notifyListeners();
    } else {
      final plainMaps = await _session.unprotectEntries(
        nextEntries.map((e) => e.toMap()).toList(),
      );
      unawaited(
        _syncToAndroidAutofill(plainMaps.map(VaultEntry.fromMap).toList()),
      );
    }
    return ok;
  }

  Future<bool> _enqueuePersist(List<VaultEntry> snapshotEntries) {
    final prev = _persistChain;
    final completer = Completer<bool>();

    Future<void> run() async {
      try {
        final res = await _persistNow(snapshotEntries);
        if (!completer.isCompleted) completer.complete(res);
      } catch (_) {
        if (!completer.isCompleted) completer.complete(false);
      }
    }

    final next = prev == null ? run() : prev.then((_) => run());
    _persistChain = next;
    return completer.future;
  }

  Future<String> _encryptLocalVaultWithActiveFormat(
    String vaultJson,
    Uint8List secretBytes, {
    bool? keyfileOverride,
  }) {
    if (_vaultFormat == 'v2') {
      return VaultFormatV2.createEnvelopeBytes(
        vaultJson,
        secretBytes,
        m: _activeKdfMemoryKiB,
        t: _activeKdfIterations,
        p: _activeKdfParallelism,
        keyfile: keyfileOverride ?? _keyfileEnabled,
      );
    }
    return FuinCrypto.encryptLocalVaultBytes(vaultJson, secretBytes);
  }

  Future<VaultV2CalibrationResult> calibrateArgon2id({
    required int targetMs,
  }) {
    return VaultFormatV2.calibrateArgon2idTarget(targetMs: targetMs);
  }

  Future<bool> applyArgon2idKdf({
    required String currentPassword,
    required int memoryKiB,
    required int iterations,
    required int parallelism,
  }) {
    return _runCriticalOp(() async {
      if (!_session.isSessionActive || _busy) return false;
      VaultFormatV2.validateKdfBounds(memoryKiB, iterations, parallelism);
      if (!await verifyCurrentPassword(currentPassword)) {
        return false;
      }

      _busy = true;
      notifyListeners();
      Uint8List? pwBytes;
      Uint8List? vaultSecretBytes;
      try {
        final onDisk = await _storage.loadVault();
        if (onDisk == null || onDisk.isEmpty) return false;
        pwBytes = Uint8List.fromList(utf8.encode(currentPassword));
        vaultSecretBytes = await _deriveVaultSecretBytes(pwBytes);
        await FuinCrypto.decryptLocalVaultBytes(onDisk, vaultSecretBytes);

        final plainMaps = await _session.unprotectEntries(
          _entries.map((e) => e.toMap()).toList(),
        );
        final vaultJson = jsonEncode(<String, dynamic>{
          'type': 'fuin/vault',
          'categories': _categories,
          'entries': plainMaps,
        });
        final encrypted = await VaultFormatV2.createEnvelopeBytes(
          vaultJson,
          vaultSecretBytes,
          m: memoryKiB,
          t: iterations,
          p: parallelism,
          keyfile: _keyfileEnabled,
        );
        await _storage.saveVault(encrypted);
        await _storage.saveVaultBackup(encrypted);
        await _storage.setHasLocalEdits(true);

        _vaultFormat = 'v2';
        _activeKdfMemoryKiB = memoryKiB;
        _activeKdfIterations = iterations;
        _activeKdfParallelism = parallelism;
        return true;
      } catch (_) {
        return false;
      } finally {
        FuinCrypto.zeroize(pwBytes);
        FuinCrypto.zeroize(vaultSecretBytes);
        _busy = false;
        notifyListeners();
      }
    });
  }

  Future<bool> _persistNow(List<VaultEntry> snapshotEntries) {
    return _runCriticalOp(() async {
      final pwBytes = _masterPasswordBytes;
      if (pwBytes == null || pwBytes.isEmpty || !_session.isSessionActive) {
        return false;
      }
      Uint8List? vaultSecretBytes;
      try {
        final plainMaps = await _session.unprotectEntries(
          snapshotEntries.map((e) => e.toMap()).toList(),
        );
        final vaultJson = jsonEncode(<String, dynamic>{
          'type': 'fuin/vault',
          'categories': _categories,
          'entries': plainMaps,
        });
        vaultSecretBytes = await _deriveVaultSecretBytes(pwBytes);
        final encrypted = await _encryptLocalVaultWithActiveFormat(
          vaultJson,
          vaultSecretBytes,
        );
        await _storage.saveVault(encrypted);
        await _storage.saveVaultBackup(encrypted);
        await _storage.setHasLocalEdits(true);
        return true;
      } catch (_) {
        return false;
      } finally {
        FuinCrypto.zeroize(vaultSecretBytes);
      }
    });
  }

  Future<String?> changeMasterPassword(
    String currentPassword,
    String newPassword,
  ) {
    return _runCriticalOp(() async {
      if (_busy) return null;
      if (!await verifyCurrentPassword(currentPassword)) {
        return null;
      }

      _busy = true;
      notifyListeners();
      Uint8List? oldPwBytes;
      Uint8List? newPwBytes;
      Uint8List? oldSecretBytes;
      Uint8List? newSecretBytes;
      try {
        final currentDisk = await _storage.loadVault();
        if (currentDisk == null) return null;
        oldPwBytes = Uint8List.fromList(utf8.encode(currentPassword));
        newPwBytes = Uint8List.fromList(utf8.encode(newPassword));
        oldSecretBytes = await _deriveVaultSecretBytes(oldPwBytes);
        await FuinCrypto.decryptLocalVaultBytes(currentDisk, oldSecretBytes);

        final plainMaps = await _session.unprotectEntries(
          _entries.map((e) => e.toMap()).toList(),
        );
        final vaultJson = jsonEncode(<String, dynamic>{
          'type': 'fuin/vault',
          'categories': _categories,
          'entries': plainMaps,
        });
        newSecretBytes = await _deriveVaultSecretBytes(newPwBytes);
        final reEncrypted = await _encryptLocalVaultWithActiveFormat(
          vaultJson,
          newSecretBytes,
        );
        await _storage.saveVault(reEncrypted);
        await _storage.saveVaultBackup(reEncrypted);

        if (_biometricEnabled) {
          await _biometricBridge.clearSecret();
          _biometricEnabled = false;
          _biometricSecurityLevel = 'none';
          _biometricRebootRequired = false;
        }
        try {
          await _secretStore.delete(_bioEnabledKey);
          await _secretStore.delete(_bioSecretKey);
        } catch (_) {}

        final rotatedRecovery =
            await _recovery.createAndStoreRecoveryKey(newPassword);
        _setMasterPasswordFromString(newPassword);
        _hasRecoveryKey = true;
        unawaited(_biometricBridge.markManualUnlock());
        return rotatedRecovery;
      } catch (_) {
        return null;
      } finally {
        FuinCrypto.zeroize(oldPwBytes);
        FuinCrypto.zeroize(newPwBytes);
        FuinCrypto.zeroize(oldSecretBytes);
        FuinCrypto.zeroize(newSecretBytes);
        _busy = false;
        notifyListeners();
      }
    });
  }

  Future<String?> regenerateRecoveryKey() async {
    final pwBytes = _masterPasswordBytes;
    if (pwBytes == null || pwBytes.isEmpty) return null;
    final key = await _recovery.createAndStoreRecoveryKeyFromBytes(pwBytes);
    _hasRecoveryKey = true;
    notifyListeners();
    return key;
  }

  Future<List<FuinVaultBackupInfo>> loadBackups() {
    return _storage.getVaultBackups();
  }

  Future<bool> restoreBackup(String fileName) async {
    final ok = await _storage.restoreVaultBackup(fileName);
    if (ok) {
      lock();
    }
    return ok;
  }

  /// Enables `.keyx` 2FA on the active vault. Verifies `currentPassword`
  /// against disk, re-encrypts atomically with `Master Password + .keyx`,
  /// persists non-secret hash hint, and wipes/blocks biometric unlock.
  Future<String> enableVaultKeyfile({
    required String currentPassword,
    required Uint8List keyfileBytes,
    required String hashHint,
  }) {
    return _runCriticalOp(() async {
      if (!_session.isSessionActive || _busy) return 'busy';
      if (_keyfileEnabled) return 'already_enabled';
      if (keyfileBytes.length != 32 ||
          !KeyfileService.isValidHashHint(hashHint)) {
        return 'invalid_keyfile';
      }
      if (!await verifyCurrentPassword(currentPassword)) {
        return 'wrong_password';
      }

      _busy = true;
      notifyListeners();
      Uint8List? pwBytes;
      Uint8List? combinedSecret;
      try {
        final onDisk = await _storage.loadVault();
        if (onDisk == null || onDisk.isEmpty) return 'no_vault';
        pwBytes = Uint8List.fromList(utf8.encode(currentPassword));
        await FuinCrypto.decryptLocalVaultBytes(onDisk, pwBytes);

        final plainMaps = await _session.unprotectEntries(
          _entries.map((e) => e.toMap()).toList(),
        );
        final vaultJson = jsonEncode(<String, dynamic>{
          'type': 'fuin/vault',
          'categories': _categories,
          'entries': plainMaps,
        });
        combinedSecret = await KeyfileService.combineMasterAndKeyfileBytes(
          pwBytes,
          keyfileBytes,
        );
        final encrypted = await _encryptLocalVaultWithActiveFormat(
          vaultJson,
          combinedSecret,
          keyfileOverride: true,
        );
        await _storage.saveVault(encrypted);
        try {
          await _storage.saveKeyfileMeta(hashHint.toUpperCase());
        } catch (metaErr) {
          try {
            await _storage.saveVault(onDisk);
          } catch (_) {}
          rethrow;
        }
        await _storage.saveVaultBackup(encrypted);

        FuinCrypto.zeroize(_activeKeyfileBytes);
        _activeKeyfileBytes = Uint8List.fromList(keyfileBytes);
        _keyfileEnabled = true;
        _keyfileHashHint = hashHint.toUpperCase();
        clearPendingVaultKeyfile();

        try {
          await _biometricBridge.clearSecret();
        } catch (_) {}
        try {
          await _secretStore.delete(_bioEnabledKey);
          await _secretStore.delete(_bioSecretKey);
        } catch (_) {}
        _biometricEnabled = false;
        _biometricSecurityLevel = 'none';
        _biometricRebootRequired = false;
        return 'ok';
      } catch (_) {
        return 'error';
      } finally {
        FuinCrypto.zeroize(pwBytes);
        FuinCrypto.zeroize(combinedSecret);
        _busy = false;
        notifyListeners();
      }
    });
  }

  /// Disables `.keyx` 2FA on the active vault, re-encrypting back to
  /// master password only and removing `fuin_keyfile_meta.json`.
  Future<String> disableVaultKeyfile({
    required String currentPassword,
  }) {
    return _runCriticalOp(() async {
      if (!_session.isSessionActive || _busy) return 'busy';
      if (!_keyfileEnabled) return 'not_enabled';
      final activeKf = _activeKeyfileBytes;
      if (activeKf == null || activeKf.length != 32) {
        return 'keyfile_required';
      }
      if (!await verifyCurrentPassword(currentPassword)) {
        return 'wrong_password';
      }

      _busy = true;
      notifyListeners();
      Uint8List? pwBytes;
      Uint8List? combinedSecret;
      try {
        final onDisk = await _storage.loadVault();
        if (onDisk == null || onDisk.isEmpty) return 'no_vault';
        pwBytes = Uint8List.fromList(utf8.encode(currentPassword));
        combinedSecret = await KeyfileService.combineMasterAndKeyfileBytes(
          pwBytes,
          activeKf,
        );
        await FuinCrypto.decryptLocalVaultBytes(onDisk, combinedSecret);

        final plainMaps = await _session.unprotectEntries(
          _entries.map((e) => e.toMap()).toList(),
        );
        final vaultJson = jsonEncode(<String, dynamic>{
          'type': 'fuin/vault',
          'categories': _categories,
          'entries': plainMaps,
        });
        final encrypted = await _encryptLocalVaultWithActiveFormat(
          vaultJson,
          pwBytes,
          keyfileOverride: false,
        );
        final prevHint = _keyfileHashHint;
        await _storage.saveVault(encrypted);
        try {
          await _storage.removeKeyfileMeta();
        } catch (metaErr) {
          try {
            await _storage.saveVault(onDisk);
          } catch (_) {}
          if (prevHint != null && prevHint.isNotEmpty) {
            try {
              await _storage.saveKeyfileMeta(prevHint);
            } catch (_) {}
          }
          rethrow;
        }
        await _storage.saveVaultBackup(encrypted);

        _clearAllKeyfileMemory();
        _keyfileEnabled = false;
        _keyfileHashHint = null;
        return 'ok';
      } catch (_) {
        return 'error';
      } finally {
        FuinCrypto.zeroize(pwBytes);
        FuinCrypto.zeroize(combinedSecret);
        _busy = false;
        notifyListeners();
      }
    });
  }

  Future<void> wipeVault() async {
    await _storage.clearVault();
    await _lanSync.clearPairingInfo();
    await FuinNativeBridge.clearAutofillVault();
    await _biometricBridge.clearSecret();
    try {
      await _secretStore.delete(_bioEnabledKey);
      await _secretStore.delete(_bioSecretKey);
    } catch (_) {}
    _clearAllKeyfileMemory();
    _keyfileEnabled = false;
    _keyfileHashHint = null;
    _biometricEnabled = false;
    _biometricSecurityLevel = 'none';
    _biometricRebootRequired = false;
    _pairedDevice = null;
    _hasVault = false;
    _hasRecoveryKey = false;
    await _resetLockout();
    lock();
  }

  static String _generateEntryId() {
    final bytes = FuinCrypto.randomBytes(12);
    return FuinCrypto.bytesToHex(bytes);
  }

  @override
  void dispose() {
    _cancelBackgroundAutoLockTimer();
    _lockoutTimer?.cancel();
    _pendingDeferredLock = false;
    _clearMasterPassword();
    _clearAllKeyfileMemory();
    _session.clearSessionKey();
    _clipboard.dispose();
    super.dispose();
  }
}
