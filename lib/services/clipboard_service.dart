import 'dart:async';

import 'package:flutter/services.dart';

import '../crypto/fuin_crypto.dart';
import 'native_bridge.dart';

class FuinClipboardService {
  Timer? _clearTimer;
  String? _lastCopiedHash;

  Future<void> copySecret(
    String value, {
    int clearAfterMs = 45000,
    bool isSensitive = true,
  }) async {
    _clearTimer?.cancel();
    _clearTimer = null;

    if (value.isEmpty) return;

    // On Android, delegate to native FuinClipboardHelper (API 33+ EXTRA_IS_SENSITIVE + AlarmManager clear).
    final handledNative = await FuinNativeBridge.copySensitive(
      value,
      durationMs: clearAfterMs,
      isSensitive: isSensitive,
    );
    if (handledNative) {
      return;
    }

    try {
      await Clipboard.setData(ClipboardData(text: value));
      _lastCopiedHash = await FuinCrypto.sha256Hex(value);
    } catch (_) {
      return;
    }

    if (clearAfterMs > 0) {
      _clearTimer = Timer(Duration(milliseconds: clearAfterMs), () {
        unawaited(_clearIfUnchanged());
      });
    }
  }

  Future<void> _clearIfUnchanged() async {
    final expectedHash = _lastCopiedHash;
    if (expectedHash == null) return;
    try {
      final current = await Clipboard.getData(Clipboard.kTextPlain);
      final currentText = current?.text ?? '';
      if (currentText.isEmpty) {
        _lastCopiedHash = null;
        return;
      }
      final currentHash = await FuinCrypto.sha256Hex(currentText);
      if (currentHash == expectedHash) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (_) {}
    _lastCopiedHash = null;
  }

  Future<void> clearNow() async {
    _clearTimer?.cancel();
    _clearTimer = null;
    _lastCopiedHash = null;
    await FuinNativeBridge.clearClipboardNow();
    try {
      await Clipboard.setData(const ClipboardData(text: ''));
    } catch (_) {}
  }

  void dispose() {
    _clearTimer?.cancel();
    _clearTimer = null;
    _lastCopiedHash = null;
  }
}
