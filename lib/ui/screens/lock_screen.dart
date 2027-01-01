import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../crypto/fuin_crypto.dart';
import '../../i18n/fuin_i18n.dart';
import '../../motion/fuin_motion.dart';
import '../../services/native_bridge.dart';
import '../../services/password_generator.dart';
import '../../state/vault_controller.dart';
import '../../theme/fuin_theme.dart';

class LockScreen extends StatefulWidget {
  const LockScreen({
    super.key,
    required this.controller,
    required this.i18n,
    required this.themeController,
    required this.onVaultCreatedWithRecovery,
  });

  final FuinVaultController controller;
  final FuinI18nController i18n;
  final FuinThemeController themeController;
  final Future<void> Function(String recoveryKey) onVaultCreatedWithRecovery;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _pwCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _obscurePw = true;
  bool _obscureConfirm = true;
  String _errorMsg = '';

  @override
  void dispose() {
    _pwCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitCreate() async {
    final t = widget.i18n.t;
    final pw = _pwCtrl.text;
    final confirm = _confirmCtrl.text;

    if (pw.length < 8) {
      setState(() => _errorMsg = t('lockTooShortErr'));
      return;
    }
    if (pw != confirm) {
      setState(() => _errorMsg = t('lockMismatchErr'));
      return;
    }

    setState(() => _errorMsg = '');
    final onCreated = widget.onVaultCreatedWithRecovery;
    try {
      final recoveryKey = await widget.controller.createVault(pw);
      if (mounted) {
        _pwCtrl.clear();
        _confirmCtrl.clear();
      }
      await onCreated(recoveryKey);
    } catch (_) {
      if (mounted) {
        setState(() => _errorMsg = t('alertError'));
      }
    }
  }

  Future<void> _pickKeyfile() async {
    final t = widget.i18n.t;
    final picked = await FuinNativeBridge.pickFile();
    if (!mounted || picked == null) return;
    final rawPicked = picked.resolvedBytes;
    String res;
    try {
      res = await widget.controller.selectPendingVaultKeyfile(
        bytes: rawPicked,
        fileName: picked.name,
      );
    } finally {
      FuinCrypto.zeroize(rawPicked);
    }
    if (!mounted) return;
    setState(() {
      _errorMsg = switch (res) {
        'ok' => '',
        'hash_mismatch' => t('toastKeyfileMismatch'),
        _ => t('toastKeyfileInvalid'),
      };
    });
  }

  Future<void> _submitUnlock() async {
    final t = widget.i18n.t;
    if (widget.controller.lockoutSecondsRemaining > 0) return;
    final pw = _pwCtrl.text;
    if (pw.isEmpty) return;

    setState(() => _errorMsg = '');
    final ok = await widget.controller.unlockVault(pw);
    if (!mounted) return;
    if (ok) {
      _pwCtrl.clear();
    } else {
      final code = widget.controller.lastUnlockErrorCode;
      setState(() {
        _errorMsg = switch (code) {
          'keyfile_required' => t('toastKeyfileRequired'),
          'keyfile_mismatch' => t('toastKeyfileMismatch'),
          _ => t('lockWrongPwErr'),
        };
      });
    }
  }

  Future<void> _openRecoveryDialog() async {
    final keyCtrl = TextEditingController();
    final t = widget.i18n.t;
    try {
      await showFuinDialog<void>(
        context: context,
        builder: (BuildContext dialogCtx) {
          var dialogErr = '';
          var busy = false;
          return StatefulBuilder(
            builder: (BuildContext ctx, StateSetter setLocalState) {
              final colors = ctx.fuin;

              Future<void> submit() async {
                if (busy || widget.controller.lockoutSecondsRemaining > 0) {
                  return;
                }
                setLocalState(() {
                  busy = true;
                  dialogErr = '';
                });
                final res =
                    await widget.controller.recoverWithKey(keyCtrl.text);
                if (!ctx.mounted) return;
                if (res.ok) {
                  _pwCtrl.clear();
                  Navigator.of(dialogCtx).pop();
                } else {
                  setLocalState(() {
                    busy = false;
                    final unlockErr = widget.controller.lastUnlockErrorCode;
                    dialogErr = switch (unlockErr) {
                      'keyfile_required' => t('toastKeyfileRequired'),
                      'keyfile_mismatch' => t('toastKeyfileMismatch'),
                      _ => res.reason == null
                          ? t('recoveryInvalidErr')
                          : (res.reason.toString().endsWith('none')
                              ? t('recoveryNoneErr')
                              : t('recoveryInvalidErr')),
                    };
                  });
                }
              }

              return Material(
                color: colors.paper,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(color: colors.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        t('recoveryModalTitle'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: colors.text,
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: keyCtrl,
                        autofocus: true,
                        autocorrect: false,
                        textCapitalization: TextCapitalization.characters,
                        style: FuinTypography.mono(
                          fontSize: 13.5,
                          color: colors.text,
                        ),
                        decoration: InputDecoration(
                          hintText: t('recoveryModalPh'),
                          hintStyle: TextStyle(color: colors.placeholder),
                          filled: true,
                          fillColor: colors.bg,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: colors.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: colors.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: colors.accent),
                          ),
                        ),
                      ),
                      if (dialogErr.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 8),
                        Text(
                          dialogErr,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12.5, color: colors.red),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(44),
                                foregroundColor: colors.text,
                                backgroundColor: colors.card,
                                side: BorderSide(color: colors.border),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                              onPressed: busy
                                  ? null
                                  : () => Navigator.of(dialogCtx).pop(),
                              child: Text(t('btnCancel')),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(44),
                                backgroundColor: colors.accent,
                                foregroundColor: colors.bg,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                              onPressed: busy ? null : submit,
                              child: Text(busy ? '...' : t('recoveryModalBtn')),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      keyCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final t = widget.i18n.t;
    final isCreate = !widget.controller.hasVault;
    final lockoutSec = widget.controller.lockoutSecondsRemaining;
    final isLight = widget.themeController.mode == ThemeMode.light;
    final strength = PasswordGenerator.calculateStrength(_pwCtrl.text);
    final segColor = strength.score == 0
        ? colors.red
        : (strength.score == 1
            ? colors.amber
            : (strength.score >= 3 ? colors.accent : colors.accent2));

    return Scaffold(
      backgroundColor: colors.bg,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  _TopChip(
                    label: widget.i18n.lang == FuinLang.tr ? 'EN' : 'TR',
                    onTap: widget.controller.toggleLang,
                  ),
                  const SizedBox(width: 8),
                  _TopChip(
                    label: isLight ? t('themeDark') : t('themeLight'),
                    onTap: () => widget.controller.setThemeMode(
                      isLight ? ThemeMode.dark : ThemeMode.light,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 380),
                    child: Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: colors.paper,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: colors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          const _FuinHexBrandHeader(),
                          const SizedBox(height: 18),
                          Text(
                            t(isCreate
                                ? 'lockCreateTitle'
                                : 'lockUnlockTitle'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              color: colors.text,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            t(isCreate
                                ? 'lockCreateSubtitle'
                                : 'lockUnlockSubtitle'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: colors.muted,
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            widget.i18n.upper('lockMasterPwLabel'),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.5,
                              color: colors.muted,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            key: const Key('lock_master_pw_field'),
                            controller: _pwCtrl,
                            obscureText: _obscurePw,
                            onChanged: (_) => setState(() {}),
                            onSubmitted: (_) =>
                                isCreate ? _submitCreate() : _submitUnlock(),
                            style: FuinTypography.mono(
                              fontSize: 14.5,
                              color: colors.text,
                            ),
                            decoration: InputDecoration(
                              hintText: t('lockMasterPwPh'),
                              hintStyle: TextStyle(color: colors.placeholder),
                              filled: true,
                              fillColor: colors.bg,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(color: colors.border),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(color: colors.border),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(color: colors.accent),
                              ),
                              suffixIcon: IconButton(
                                onPressed: () =>
                                    setState(() => _obscurePw = !_obscurePw),
                                icon: Icon(
                                  _obscurePw
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 18,
                                  color: colors.muted,
                                ),
                              ),
                            ),
                          ),
                          if (isCreate) ...<Widget>[
                            const SizedBox(height: 8),
                            Row(
                              children: <Widget>[
                                for (var i = 0; i < 5; i++)
                                  Expanded(
                                    child: Container(
                                      height: 3,
                                      margin: EdgeInsets.only(
                                        right: i < 4 ? 4 : 0,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _pwCtrl.text.isNotEmpty &&
                                                i <= strength.score
                                            ? segColor
                                            : colors.border,
                                        borderRadius:
                                            BorderRadius.circular(1.5),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Text(
                              widget.i18n.upper('lockConfirmPwLabel'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.5,
                                color: colors.muted,
                              ),
                            ),
                            const SizedBox(height: 6),
                            TextField(
                              key: const Key('lock_confirm_pw_field'),
                              controller: _confirmCtrl,
                              obscureText: _obscureConfirm,
                              onSubmitted: (_) => _submitCreate(),
                              style: FuinTypography.mono(
                                fontSize: 14.5,
                                color: colors.text,
                              ),
                              decoration: InputDecoration(
                                hintText: t('lockConfirmPwPh'),
                                hintStyle: TextStyle(color: colors.placeholder),
                                filled: true,
                                fillColor: colors.bg,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: BorderSide(color: colors.border),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: BorderSide(color: colors.border),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: BorderSide(color: colors.accent),
                                ),
                                suffixIcon: IconButton(
                                  onPressed: () => setState(
                                    () => _obscureConfirm = !_obscureConfirm,
                                  ),
                                  icon: Icon(
                                    _obscureConfirm
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                    size: 18,
                                    color: colors.muted,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (!isCreate &&
                              widget.controller.keyfileEnabled) ...<Widget>[
                            const SizedBox(height: 14),
                            Text(
                              widget.i18n.upper('lockKeyfileLabel'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.5,
                                color: colors.muted,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (widget.controller.hasPendingKeyfile)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.accentTint,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: colors.accent.withValues(alpha: 0.5),
                                  ),
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Icon(
                                      Icons.vpn_key_outlined,
                                      size: 16,
                                      color: colors.accent,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        widget.controller.pendingKeyfileName ??
                                            'key.keyx',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: FuinTypography.mono(
                                          fontSize: 12,
                                          color: colors.text,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 36,
                                        minHeight: 36,
                                      ),
                                      tooltip: t('btnClearKeyfile'),
                                      onPressed: widget
                                          .controller.clearPendingVaultKeyfile,
                                      icon: Icon(
                                        Icons.close,
                                        size: 16,
                                        color: colors.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else
                              OutlinedButton.icon(
                                key: const Key('lock_keyfile_select_btn'),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(42),
                                  foregroundColor: colors.text,
                                  backgroundColor: colors.card,
                                  side: BorderSide(color: colors.border),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                onPressed:
                                    widget.controller.busy ? null : _pickKeyfile,
                                icon: const Icon(
                                  Icons.vpn_key_outlined,
                                  size: 18,
                                ),
                                label: Text(t('btnSelectKeyfile')),
                              ),
                          ],
                          if (lockoutSec > 0) ...<Widget>[
                            const SizedBox(height: 12),
                            Text(
                              t('lockoutMsg', <String, String>{
                                'sec': '$lockoutSec',
                              }),
                              textAlign: TextAlign.center,
                              style: FuinTypography.mono(
                                fontSize: 12,
                                color: colors.amber,
                              ),
                            ),
                          ] else if (_errorMsg.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 10),
                            Text(
                              _errorMsg,
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12.5, color: colors.red),
                            ),
                          ],
                          const SizedBox(height: 18),
                          FilledButton(
                            key: const Key('lock_primary_submit_btn'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(46),
                              backgroundColor: colors.accent,
                              foregroundColor: colors.bg,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            onPressed: widget.controller.busy || lockoutSec > 0
                                ? null
                                : (isCreate ? _submitCreate : _submitUnlock),
                            child: Text(
                              widget.controller.busy
                                  ? '...'
                                  : t(isCreate
                                      ? 'lockCreateBtn'
                                      : 'lockUnlockBtn'),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (!isCreate &&
                              !widget.controller.keyfileEnabled &&
                              widget.controller.biometricAvailable &&
                              widget.controller.biometricEnabled) ...<Widget>[
                            const SizedBox(height: 10),
                            TextButton.icon(
                              key: const Key('lock_biometric_btn'),
                              style: TextButton.styleFrom(
                                minimumSize: const Size.fromHeight(44),
                                foregroundColor: colors.accent,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  side: BorderSide.none,
                                ),
                              ),
                              onPressed:
                                  widget.controller.busy || lockoutSec > 0
                                      ? null
                                      : () async {
                                          final ok = await widget.controller
                                              .unlockWithBiometric(
                                            promptTitle: t('bioPromptTitle'),
                                            promptSubtitle: t('bioPromptSub'),
                                            negativeButton: t('bioNegativeBtn'),
                                          );
                                          if (!ok && mounted) {
                                            final status = widget.controller
                                                .lastBiometricUnlockStatus;
                                            final msg = switch (status) {
                                              FuinBiometricUnlockStatus
                                                  .rebootRequired =>
                                                t('bioRebootRequiredToast'),
                                              FuinBiometricUnlockStatus
                                                  .invalidated =>
                                                t('bioInvalidatedToast'),
                                              _ => t('bioFailToast'),
                                            };
                                            setState(() => _errorMsg = msg);
                                          }
                                        },
                              icon: const Icon(Icons.fingerprint, size: 22),
                              label: Text(t('lockBioBtn')),
                            ),
                          ],
                          if (!isCreate &&
                              widget.controller.hasRecoveryKey) ...<Widget>[
                            const SizedBox(height: 10),
                            TextButton(
                              key: const Key('lock_forgot_btn'),
                              onPressed: widget.controller.busy
                                  ? null
                                  : _openRecoveryDialog,
                              child: Text(
                                t('lockForgotBtn'),
                                style: TextStyle(
                                  fontSize: 13,
                                  color: colors.muted,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FuinHexBrandHeader extends StatelessWidget {
  const _FuinHexBrandHeader();

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        CustomPaint(
          size: const Size(44, 50),
          painter: _HexagonPainter(
            color: colors.text,
            strokeWidth: 1.8,
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.only(left: 7),
          child: Text(
            'FUIN',
            textAlign: TextAlign.center,
            style: FuinTypography.mono(
              fontSize: 24,
              fontWeight: FontWeight.w500,
              letterSpacing: 8,
              color: colors.text,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          width: 34,
          height: 1,
          color: colors.borderSubtle,
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(left: 3),
          child: Text(
            'QUIETLY SECURE',
            textAlign: TextAlign.center,
            style: FuinTypography.mono(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              letterSpacing: 3.0,
              color: colors.muted,
            ),
          ),
        ),
      ],
    );
  }
}

class _HexagonPainter extends CustomPainter {
  const _HexagonPainter({
    required this.color,
    required this.strokeWidth,
  });

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = math.min(cx, cy) - strokeWidth;
    final path = Path();
    for (var i = 0; i < 6; i++) {
      final angle = -math.pi / 2 + (i * math.pi / 3);
      final x = cx + r * math.cos(angle);
      final y = cy + r * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeJoin = StrokeJoin.miter;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_HexagonPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
  }
}

class _TopChip extends StatelessWidget {
  const _TopChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    return Material(
      color: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: colors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            label,
            style: FuinTypography.mono(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: colors.text,
            ),
          ),
        ),
      ),
    );
  }
}
