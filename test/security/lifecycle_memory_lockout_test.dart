import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuin_mobile/crypto/fuin_crypto.dart';
import 'package:fuin_mobile/crypto/recovery_service.dart';
import 'package:fuin_mobile/crypto/session_security.dart';
import 'package:fuin_mobile/services/native_bridge.dart';
import 'package:fuin_mobile/state/vault_controller.dart';
import 'package:fuin_mobile/storage/vault_storage.dart';
import 'package:material_ui/material_ui.dart';

class _FakeBiometricBridge implements FuinBiometricBridge {
  bool available = true;
  bool enrolled = false;
  String securityLevel = 'strongbox';
  bool rebootRequired = false;
  bool invalidated = false;
  Uint8List? storedSecret;
  Uint8List? lastReturnedUnlockBuffer;
  int clearCalls = 0;
  int markManualCalls = 0;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<FuinBiometricStatus> getStatus() async => FuinBiometricStatus(
        available: available,
        enrolled: enrolled,
        securityLevel: enrolled ? securityLevel : 'none',
        rebootRequired: rebootRequired,
      );

  @override
  Future<FuinBiometricEnrollResult> enrollSecret({
    required String title,
    String subtitle = '',
    required String negativeButton,
    required Uint8List secretBytes,
  }) async {
    if (!available) {
      return const FuinBiometricEnrollResult(
        ok: false,
        securityLevel: 'none',
        status: 'unavailable',
      );
    }
    storedSecret = Uint8List.fromList(secretBytes);
    enrolled = true;
    invalidated = false;
    rebootRequired = false;
    return FuinBiometricEnrollResult(
      ok: true,
      securityLevel: securityLevel,
      status: 'ok',
    );
  }

  @override
  Future<FuinBiometricUnlockResult> unlockSecret({
    required String title,
    String subtitle = '',
    required String negativeButton,
  }) async {
    if (!available || !enrolled) {
      return const FuinBiometricUnlockResult(
        status: FuinBiometricUnlockStatus.unavailable,
      );
    }
    if (invalidated) {
      enrolled = false;
      storedSecret = null;
      return const FuinBiometricUnlockResult(
        status: FuinBiometricUnlockStatus.invalidated,
      );
    }
    if (rebootRequired) {
      return const FuinBiometricUnlockResult(
        status: FuinBiometricUnlockStatus.rebootRequired,
      );
    }
    final buf = Uint8List.fromList(storedSecret ?? const <int>[]);
    lastReturnedUnlockBuffer = buf;
    return FuinBiometricUnlockResult(
      status: FuinBiometricUnlockStatus.ok,
      secretBytes: buf,
    );
  }

  @override
  Future<bool> clearSecret() async {
    clearCalls += 1;
    enrolled = false;
    rebootRequired = false;
    storedSecret = null;
    return true;
  }

  @override
  Future<bool> markManualUnlock() async {
    markManualCalls += 1;
    rebootRequired = false;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Security Hardening — Lifecycle Auto-Lock, Memory Zeroization & Lockout', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fuin_sec_lifecycle_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('Byte-based crypto and recovery round-trip cleanly without leaving caller bytes altered', () async {
      final pwBytes = Uint8List.fromList(utf8.encode('ByteSecret#2026!'));
      const jsonVault = '{"type":"fuin/vault","categories":[],"entries":[]}';

      final packet = await FuinCrypto.encryptLocalVaultBytes(jsonVault, pwBytes);
      expect(await FuinCrypto.decryptLocalVaultBytes(packet, pwBytes), jsonVault);

      final rec = await FuinRecoveryService.encryptPasswordBytesForRecovery(
        pwBytes,
        'ABCD-EFGH-IJKL-MNOP-QRST-UVWX',
      );
      expect(rec.keyHashHex.length, 64);
      expect(rec.encryptedPassB64.isNotEmpty, isTrue);

      FuinCrypto.zeroize(pwBytes);
      expect(pwBytes.every((b) => b == 0), isTrue);
    });

    test('Immediate (0 min) auto-lock wipes keys & master password on paused/hidden without waiting for resumed', () async {
      var now = DateTime(2026, 12, 18, 12, 0, 0);
      var modalActive = false;
      final store = InMemorySecretStore();
      final session = FuinSessionSecurity();
      final controller = FuinVaultController(
        storage: FuinVaultStorage(baseDirectory: tempDir, secretStore: store),
        secretStore: store,
        session: session,
        clock: () => now,
        isNativeModalActive: () => modalActive,
      );
      addTearDown(controller.dispose);

      await controller.init();
      await controller.createVault('Master#2026!');
      await controller.setAutoLockMinutes(0);

      expect(controller.mode, FuinAppMode.vault);
      expect(controller.hasMasterPasswordInMemory, isTrue);
      expect(session.isSessionActive, isTrue);

      // Native modal active (e.g. QR scanner or SAF picker) suppresses paused lock
      modalActive = true;
      controller.handleAppLifecycle(AppLifecycleState.paused);
      expect(controller.mode, FuinAppMode.vault);
      expect(controller.hasMasterPasswordInMemory, isTrue);

      // Physical screen-off ignores native modal suppression and locks immediately
      controller.handleScreenOff();
      expect(controller.mode, FuinAppMode.lock);
      expect(controller.hasMasterPasswordInMemory, isFalse);
      expect(session.isSessionActive, isFalse);

      // Unlock again and verify paused without modal locks immediately
      modalActive = false;
      expect(await controller.unlockVault('Master#2026!'), isTrue);
      expect(controller.mode, FuinAppMode.vault);

      controller.handleAppLifecycle(AppLifecycleState.hidden);
      expect(controller.mode, FuinAppMode.lock);
      expect(controller.hasMasterPasswordInMemory, isFalse);
      expect(session.isSessionActive, isFalse);
    });

    test('Immediate lock defers while a critical operation is active and fires right when it finishes', () async {
      final store = InMemorySecretStore();
      final session = FuinSessionSecurity();
      final controller = FuinVaultController(
        storage: FuinVaultStorage(baseDirectory: tempDir, secretStore: store),
        secretStore: store,
        session: session,
        isNativeModalActive: () => false,
      );
      addTearDown(controller.dispose);

      await controller.init();
      await controller.createVault('Master#2026!');
      await controller.setAutoLockMinutes(0);

      final gate = Completer<void>();
      final opFuture = controller.runCriticalOpForTest(() => gate.future);

      controller.handleAppLifecycle(AppLifecycleState.paused);
      expect(controller.mode, FuinAppMode.vault);
      expect(controller.hasMasterPasswordInMemory, isTrue);

      gate.complete();
      await opFuture;

      expect(controller.mode, FuinAppMode.lock);
      expect(controller.hasMasterPasswordInMemory, isFalse);
      expect(session.isSessionActive, isFalse);
    });

    testWidgets('Timed auto-lock (1 min) locks via background timer even without resumed, and respects early resume', (WidgetTester tester) async {
      var now = DateTime(2026, 12, 18, 12, 0, 0);
      final store = InMemorySecretStore();
      final session = FuinSessionSecurity();
      final controller = FuinVaultController(
        storage: FuinVaultStorage(baseDirectory: tempDir, secretStore: store),
        secretStore: store,
        session: session,
        clock: () => now,
        isNativeModalActive: () => false,
      );
      addTearDown(controller.dispose);

      await tester.runAsync(() async {
        await controller.init();
        await controller.createVault('Master#2026!');
        await controller.setAutoLockMinutes(1);
      });

      // Resume within 30s -> stays unlocked
      controller.handleAppLifecycle(AppLifecycleState.paused);
      now = now.add(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 30));
      controller.handleAppLifecycle(AppLifecycleState.resumed);
      expect(controller.mode, FuinAppMode.vault);
      expect(controller.hasMasterPasswordInMemory, isTrue);

      // Pause and let full 1 minute pass in background without resuming -> timer locks
      controller.handleAppLifecycle(AppLifecycleState.paused);
      expect(controller.mode, FuinAppMode.vault);
      await tester.pump(const Duration(minutes: 1, seconds: 1));
      expect(controller.mode, FuinAppMode.lock);
      expect(controller.hasMasterPasswordInMemory, isFalse);
      expect(session.isSessionActive, isFalse);
    });

    test('HMAC-SHA256 lockout triggers 5s..300s backoff at 3 failures and fails closed on tampering', () async {
      var now = DateTime(2026, 12, 18, 12, 0, 0);
      final store = InMemorySecretStore();
      final controller = FuinVaultController(
        storage: FuinVaultStorage(baseDirectory: tempDir, secretStore: store),
        secretStore: store,
        clock: () => now,
      );
      addTearDown(controller.dispose);

      await controller.init();
      await controller.createVault('Master#2026!');
      controller.lock();

      expect(await controller.unlockVault('wrong1'), isFalse);
      expect(controller.lockoutSecondsRemaining, 0);
      expect(await controller.unlockVault('wrong2'), isFalse);
      expect(controller.lockoutSecondsRemaining, 0);

      // 3rd failure -> 5s lockout
      expect(await controller.unlockVault('wrong3'), isFalse);
      expect(controller.lockoutSecondsRemaining, 5);
      expect(await store.read('fuin_lockout_mac'), isNotNull);

      // Tamper with persisted fail count in a fresh controller init -> fail-closed 300s lockout
      await store.write('fuin_fail_count', '0');
      await store.write('fuin_lock_until', '0');

      final reloaded = FuinVaultController(
        storage: FuinVaultStorage(baseDirectory: tempDir, secretStore: store),
        secretStore: store,
        clock: () => now,
      );
      addTearDown(reloaded.dispose);
      await reloaded.init();

      expect(reloaded.lockoutSecondsRemaining, 300);
    });

    test('Hardware biometric bridge enrolls without FlutterSecureStorage plaintext, scrubs legacy secrets, enforces reboot gate, and invalidates on password change', () async {
      final store = InMemorySecretStore();
      // Seed legacy plaintext biometric entries that must be scrubbed on init()
      await store.write('fuin_bio_enabled', '1');
      await store.write('fuin_bio_secret', 'OldPlaintextSecret!');

      final bioBridge = _FakeBiometricBridge();
      final controller = FuinVaultController(
        storage: FuinVaultStorage(baseDirectory: tempDir, secretStore: store),
        secretStore: store,
        biometricBridge: bioBridge,
      );
      addTearDown(controller.dispose);

      await controller.init();
      expect(await store.read('fuin_bio_enabled'), isNull);
      expect(await store.read('fuin_bio_secret'), isNull);
      expect(controller.biometricAvailable, isTrue);
      expect(controller.biometricEnabled, isFalse);

      await controller.createVault('Master#2026!');
      expect(bioBridge.markManualCalls, 1);

      final enrolledOk = await controller.setBiometricEnabled(
        true,
        promptTitle: 'Unlock',
        promptSubtitle: 'Verify',
        negativeButton: 'Cancel',
      );
      expect(enrolledOk, isTrue);
      expect(controller.biometricEnabled, isTrue);
      expect(controller.biometricSecurityLevel, 'strongbox');
      // Must NEVER persist plaintext password in FlutterSecureStorage
      expect(await store.read('fuin_bio_secret'), isNull);
      expect(await store.read('fuin_bio_enabled'), isNull);

      controller.lock();
      expect(controller.mode, FuinAppMode.lock);

      // Post-reboot gate blocks biometric unlock without counting as a failed password attempt
      bioBridge.rebootRequired = true;
      final rebootBlocked = await controller.unlockWithBiometric(
        promptTitle: 'Unlock',
        promptSubtitle: 'Verify',
        negativeButton: 'Cancel',
      );
      expect(rebootBlocked, isFalse);
      expect(
        controller.lastBiometricUnlockStatus,
        FuinBiometricUnlockStatus.rebootRequired,
      );
      expect(controller.lockoutSecondsRemaining, 0);

      // Manual password unlock clears reboot gate via markManualUnlock()
      expect(await controller.unlockVault('Master#2026!'), isTrue);
      expect(bioBridge.rebootRequired, isFalse);

      controller.lock();

      // Normal hardware biometric unlock succeeds via byte-only path and zeroizes returned buffer
      final bioUnlocked = await controller.unlockWithBiometric(
        promptTitle: 'Unlock',
        promptSubtitle: 'Verify',
        negativeButton: 'Cancel',
      );
      expect(bioUnlocked, isTrue);
      expect(controller.mode, FuinAppMode.vault);
      expect(
        bioBridge.lastReturnedUnlockBuffer!.every((b) => b == 0),
        isTrue,
      );

      // Changing master password invalidates hardware biometric enrollment
      final rotatedRecovery = await controller.changeMasterPassword(
        'Master#2026!',
        'NewMaster#2026!',
      );
      expect(rotatedRecovery, isNotNull);
      expect(bioBridge.clearCalls, greaterThanOrEqualTo(1));
      expect(controller.biometricEnabled, isFalse);
      expect(controller.biometricSecurityLevel, 'none');

      // Re-enroll and verify invalidated Keystore key cleanly disables biometricEnabled
      expect(
        await controller.setBiometricEnabled(
          true,
          promptTitle: 'Unlock',
          promptSubtitle: 'Verify',
          negativeButton: 'Cancel',
        ),
        isTrue,
      );
      controller.lock();
      bioBridge.invalidated = true;
      final invUnlocked = await controller.unlockWithBiometric(
        promptTitle: 'Unlock',
        promptSubtitle: 'Verify',
        negativeButton: 'Cancel',
      );
      expect(invUnlocked, isFalse);
      expect(
        controller.lastBiometricUnlockStatus,
        FuinBiometricUnlockStatus.invalidated,
      );
      expect(controller.biometricEnabled, isFalse);
    });
  });
}
