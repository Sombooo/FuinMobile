import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

enum FuinArgon2Type {
  argon2d(0),
  argon2id(2);

  const FuinArgon2Type(this.nativeCode);
  final int nativeCode;
}

class FuinArgon2Params {
  const FuinArgon2Params({
    required this.memoryKiB,
    required this.iterations,
    required this.parallelism,
    this.hashLength = 32,
  });

  final int memoryKiB;
  final int iterations;
  final int parallelism;
  final int hashLength;

  /// Mobile local vault: Argon2id (m=65536 KiB / 64 MiB, t=3, p=1)
  static const FuinArgon2Params mobileLocal = FuinArgon2Params(
    memoryKiB: 65536,
    iterations: 3,
    parallelism: 1,
  );

  /// Desktop vault / Desktop .fuin backup: Argon2id (m=131072 KiB / 128 MiB, t=4, p=1)
  static const FuinArgon2Params desktopVault = FuinArgon2Params(
    memoryKiB: 131072,
    iterations: 4,
    parallelism: 1,
  );

  /// LAN P2P Sync V2: Argon2id (m=65536 KiB / 64 MiB, t=3, p=4)
  static const FuinArgon2Params syncV2 = FuinArgon2Params(
    memoryKiB: 65536,
    iterations: 3,
    parallelism: 4,
  );
}

typedef _Argon2HashC = Int32 Function(
  Uint32 tCost,
  Uint32 mCost,
  Uint32 parallelism,
  Pointer<Void> pwd,
  Size pwdLen,
  Pointer<Void> salt,
  Size saltLen,
  Pointer<Void> hash,
  Size hashLen,
  Pointer<Utf8> encoded,
  Size encodedLen,
  Int32 type,
  Uint32 version,
);

typedef _Argon2HashDart = int Function(
  int tCost,
  int mCost,
  int parallelism,
  Pointer<Void> pwd,
  int pwdLen,
  Pointer<Void> salt,
  int saltLen,
  Pointer<Void> hash,
  int hashLen,
  Pointer<Utf8> encoded,
  int encodedLen,
  int type,
  int version,
);

class FuinArgon2 {
  FuinArgon2._();

  static const int _argon2Version13 = 0x13;
  static const int _argon2Ok = 0;

  static String? _cachedHostLibPath;

  static String? resolveHostLibraryPath() {
    if (_cachedHostLibPath != null && File(_cachedHostLibPath!).existsSync()) {
      return _cachedHostLibPath;
    }

    final envPath = Platform.environment['FUIN_ARGON2_LIB'];
    if (envPath != null && envPath.isNotEmpty && File(envPath).existsSync()) {
      _cachedHostLibPath = envPath;
      return _cachedHostLibPath;
    }

    final libName = Platform.isMacOS
        ? 'libfuin_argon2.dylib'
        : (Platform.isWindows ? 'fuin_argon2.dll' : 'libfuin_argon2.so');

    var dir = Directory.current.absolute;
    for (var i = 0; i < 6; i++) {
      final candidate = File('${dir.path}${Platform.pathSeparator}build${Platform.pathSeparator}native${Platform.pathSeparator}$libName');
      if (candidate.existsSync()) {
        _cachedHostLibPath = candidate.path;
        return _cachedHostLibPath;
      }
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    return null;
  }

  static DynamicLibrary _openLibrary(String? hostLibPath) {
    if (Platform.isAndroid) {
      return DynamicLibrary.open('libfuin_argon2.so');
    }
    if (Platform.isIOS) {
      return DynamicLibrary.process();
    }
    final resolved = hostLibPath ?? resolveHostLibraryPath();
    if (resolved != null) {
      return DynamicLibrary.open(resolved);
    }
    throw UnsupportedError(
      'Native Fuin Argon2 library ($hostLibPath) not found. Run tool/build_host_argon2.sh first.',
    );
  }

  static bool get isNativeAvailable {
    try {
      _openLibrary(resolveHostLibraryPath());
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<Uint8List> deriveKey(
    String password,
    Uint8List salt,
    FuinArgon2Params params, {
    FuinArgon2Type type = FuinArgon2Type.argon2id,
  }) {
    final pwdBytes = Uint8List.fromList(utf8.encode(password));
    final saltCopy = Uint8List.fromList(salt);
    final hostLibPath = resolveHostLibraryPath();
    return Isolate.run(() {
      try {
        return _hashSync(
          pwdBytes,
          saltCopy,
          params.memoryKiB,
          params.iterations,
          params.parallelism,
          params.hashLength,
          type.nativeCode,
          hostLibPath,
        );
      } finally {
        pwdBytes.fillRange(0, pwdBytes.length, 0);
        saltCopy.fillRange(0, saltCopy.length, 0);
      }
    });
  }

  static Future<Uint8List> deriveKeyRaw(
    Uint8List keyBytes,
    Uint8List salt,
    FuinArgon2Params params, {
    FuinArgon2Type type = FuinArgon2Type.argon2id,
  }) {
    final keyCopy = Uint8List.fromList(keyBytes);
    final saltCopy = Uint8List.fromList(salt);
    final hostLibPath = resolveHostLibraryPath();
    return Isolate.run(() {
      try {
        return _hashSync(
          keyCopy,
          saltCopy,
          params.memoryKiB,
          params.iterations,
          params.parallelism,
          params.hashLength,
          type.nativeCode,
          hostLibPath,
        );
      } finally {
        keyCopy.fillRange(0, keyCopy.length, 0);
        saltCopy.fillRange(0, saltCopy.length, 0);
      }
    });
  }

  static Uint8List _hashSync(
    Uint8List pwdBytes,
    Uint8List saltBytes,
    int memoryKiB,
    int iterations,
    int parallelism,
    int hashLength,
    int typeCode,
    String? hostLibPath,
  ) {
    final lib = _openLibrary(hostLibPath);
    final argon2Hash = lib.lookupFunction<_Argon2HashC, _Argon2HashDart>('argon2_hash');

    final pwdAllocLen = pwdBytes.isEmpty ? 1 : pwdBytes.length;
    final saltAllocLen = saltBytes.isEmpty ? 1 : saltBytes.length;
    final pwdPtr = calloc<Uint8>(pwdAllocLen);
    final saltPtr = calloc<Uint8>(saltAllocLen);
    final outPtr = calloc<Uint8>(hashLength);

    try {
      if (pwdBytes.isNotEmpty) {
        pwdPtr.asTypedList(pwdBytes.length).setAll(0, pwdBytes);
      }
      if (saltBytes.isNotEmpty) {
        saltPtr.asTypedList(saltBytes.length).setAll(0, saltBytes);
      }

      final rc = argon2Hash(
        iterations,
        memoryKiB,
        parallelism,
        pwdPtr.cast<Void>(),
        pwdBytes.length,
        saltPtr.cast<Void>(),
        saltBytes.length,
        outPtr.cast<Void>(),
        hashLength,
        nullptr.cast<Utf8>(),
        0,
        typeCode,
        _argon2Version13,
      );

      if (rc != _argon2Ok) {
        throw StateError('Argon2 key derivation failed with native code $rc');
      }

      return Uint8List.fromList(outPtr.asTypedList(hashLength));
    } finally {
      pwdPtr.asTypedList(pwdAllocLen).fillRange(0, pwdAllocLen, 0);
      saltPtr.asTypedList(saltAllocLen).fillRange(0, saltAllocLen, 0);
      outPtr.asTypedList(hashLength).fillRange(0, hashLength, 0);
      calloc.free(pwdPtr);
      calloc.free(saltPtr);
      calloc.free(outPtr);
    }
  }
}
