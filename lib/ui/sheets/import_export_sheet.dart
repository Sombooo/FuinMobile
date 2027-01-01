import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../crypto/fuin_crypto.dart';
import '../../i18n/fuin_i18n.dart';
import '../../motion/fuin_motion.dart';
import '../../services/kdbx_service.dart';
import '../../services/keyfile_service.dart';
import '../../services/native_bridge.dart';
import '../../services/one_pux_importer.dart';
import '../../state/vault_controller.dart';
import '../../theme/fuin_theme.dart';
import '../widgets/fuin_toast.dart';

Future<void> showImportExportSheet({
  required BuildContext context,
  required FuinVaultController controller,
  required FuinI18nController i18n,
}) {
  return showFuinBottomSheet<void>(
    context: context,
    heightFactor: FuinMotion.sheetHeightFactor,
    builder: (BuildContext sheetCtx) => _ImportExportSheetBody(
      controller: controller,
      i18n: i18n,
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
}

class _ImportExportSheetBody extends StatefulWidget {
  const _ImportExportSheetBody({
    required this.controller,
    required this.i18n,
    required this.onClose,
  });

  final FuinVaultController controller;
  final FuinI18nController i18n;
  final VoidCallback onClose;

  @override
  State<_ImportExportSheetBody> createState() => _ImportExportSheetBodyState();
}

class _ImportExportSheetBodyState extends State<_ImportExportSheetBody> {
  bool _busy = false;
  String _statusMsg = '';
  bool _statusError = false;

  Future<void> _exportBackup() async {
    final t = widget.i18n.t;
    setState(() {
      _busy = true;
      _statusMsg = '';
      _statusError = false;
    });

    try {
      final saved = await widget.controller.exportEncryptedBackup();
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (saved) {
          _statusMsg = t('exportSuccessToast');
          _statusError = false;
        }
      });
      if (saved) {
        FuinToastHost.show(context, t('exportSuccessToast'));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusError = true;
        _statusMsg = e.toString();
      });
    }
  }

  Future<void> _exportKdbx() async {
    final t = widget.i18n.t;
    final creds = await _promptKdbxCredentials(
      title: t('exportKdbxPwTitle'),
      message: t('exportKdbxPwMsg'),
      hint: t('exportKdbxPwPh'),
      allowGenerate: true,
    );
    if (!mounted || creds == null) {
      FuinCrypto.zeroize(creds?.keyFileBytes);
      return;
    }

    setState(() {
      _busy = true;
      _statusMsg = '';
      _statusError = false;
    });

    try {
      final saved = await widget.controller.exportKdbxBackup(
        password: creds.password,
        keyFileBytes: creds.keyFileBytes,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (saved) {
          _statusMsg = t('exportSuccessToast');
          _statusError = false;
        }
      });
      if (saved) {
        FuinToastHost.show(context, t('exportSuccessToast'));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusError = true;
        _statusMsg = e.toString();
      });
    } finally {
      FuinCrypto.zeroize(creds.keyFileBytes);
    }
  }

  Future<({String password, Uint8List? keyFileBytes})?> _promptKdbxCredentials({
    required String title,
    required String message,
    required String hint,
    required bool allowGenerate,
  }) async {
    final ctrl = TextEditingController();
    final t = widget.i18n.t;
    Uint8List? selectedKeyBytes;
    String? selectedKeyLabel;
    String? keyErr;
    var submitted = false;
    var obscurePw = true;
    try {
      final result =
          await showFuinDialog<({String password, Uint8List? keyFileBytes})>(
        context: context,
        builder: (BuildContext dialogCtx) {
          return StatefulBuilder(
            builder: (BuildContext ctx, StateSetter setLocalState) {
              final colors = ctx.fuin;

              Future<void> pickKeyfile() async {
                final picked = await FuinNativeBridge.pickFile();
                if (!ctx.mounted || picked == null) return;
                final rawPicked = picked.resolvedBytes;
                try {
                  final parsed = await KeyfileService.parseKeyfileBytes(
                    rawPicked,
                  );
                  if (!ctx.mounted) {
                    FuinCrypto.zeroize(parsed.keyBytes);
                    return;
                  }
                  setLocalState(() {
                    FuinCrypto.zeroize(selectedKeyBytes);
                    selectedKeyBytes = parsed.keyBytes;
                    selectedKeyLabel = '${picked.name} (#${parsed.hashHint})';
                    keyErr = null;
                  });
                } catch (_) {
                  if (!ctx.mounted) return;
                  setLocalState(() => keyErr = t('toastKeyfileInvalid'));
                } finally {
                  FuinCrypto.zeroize(rawPicked);
                }
              }

              Future<void> generateKeyfile() async {
                final gen = await KeyfileService.generateKeyxXml();
                final xmlBytes = Uint8List.fromList(utf8.encode(gen.xml));
                bool saved;
                try {
                  saved = await FuinNativeBridge.saveExportBytes(
                    fileName: 'fuin-kdbx.keyx',
                    bytes: xmlBytes,
                  );
                } finally {
                  FuinCrypto.zeroize(xmlBytes);
                }
                if (!ctx.mounted) {
                  FuinCrypto.zeroize(gen.keyBytes);
                  return;
                }
                if (!saved) {
                  FuinCrypto.zeroize(gen.keyBytes);
                  setLocalState(() => keyErr = t('toastKeyfileSaveFailed'));
                  return;
                }
                setLocalState(() {
                  FuinCrypto.zeroize(selectedKeyBytes);
                  selectedKeyBytes = gen.keyBytes;
                  selectedKeyLabel = 'fuin-kdbx.keyx (#${gen.hashHint})';
                  keyErr = null;
                });
                if (mounted) {
                  FuinToastHost.show(
                    context,
                    t('toastKdbxKeyfileGenerated', <String, String>{
                      'hash': gen.hashHint,
                    }),
                  );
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
                        title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: colors.text,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: colors.muted),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: ctrl,
                        obscureText: obscurePw,
                        autofocus: true,
                        style: FuinTypography.mono(
                          fontSize: 14,
                          color: colors.text,
                        ),
                        decoration: InputDecoration(
                          hintText: hint,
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
                          suffixIcon: IconButton(
                            tooltip: t(obscurePw ? 'btnShow' : 'btnHide'),
                            onPressed: () => setLocalState(
                              () => obscurePw = !obscurePw,
                            ),
                            icon: Icon(
                              obscurePw
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                              color: colors.muted,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (selectedKeyBytes != null)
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
                                size: 15,
                                color: colors.accent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  selectedKeyLabel ?? '.keyx',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: FuinTypography.mono(
                                    fontSize: 11.5,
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
                                onPressed: () {
                                  setLocalState(() {
                                    FuinCrypto.zeroize(selectedKeyBytes);
                                    selectedKeyBytes = null;
                                    selectedKeyLabel = null;
                                  });
                                },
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
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(38),
                                  foregroundColor: colors.text,
                                  backgroundColor: colors.card,
                                  side: BorderSide(color: colors.border),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                ),
                                onPressed: pickKeyfile,
                                icon: const Icon(
                                  Icons.vpn_key_outlined,
                                  size: 15,
                                ),
                                label: Text(
                                  t('kdbxSelectKeyfileBtn'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                            if (allowGenerate) ...<Widget>[
                              const SizedBox(width: 8),
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 38),
                                  foregroundColor: colors.accent,
                                  backgroundColor: colors.card,
                                  side: BorderSide(color: colors.border),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                onPressed: generateKeyfile,
                                child: Text(
                                  t('kdbxGenKeyfileBtn'),
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ],
                        ),
                      if (keyErr != null) ...<Widget>[
                        const SizedBox(height: 6),
                        Text(
                          keyErr!,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: colors.red),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                foregroundColor: colors.text,
                                side: BorderSide(color: colors.border),
                              ),
                              onPressed: () => Navigator.of(dialogCtx).pop(),
                              child: Text(t('btnCancel')),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                backgroundColor: colors.accent,
                                foregroundColor: colors.bg,
                              ),
                              onPressed: () {
                                if (ctrl.text.isEmpty &&
                                    selectedKeyBytes == null) {
                                  return;
                                }
                                submitted = true;
                                Navigator.of(dialogCtx).pop((
                                  password: ctrl.text,
                                  keyFileBytes: selectedKeyBytes,
                                ));
                              },
                              child: Text(t('btnOk')),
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
      if (result == null) {
        FuinCrypto.zeroize(selectedKeyBytes);
      }
      return result;
    } finally {
      if (!submitted) {
        FuinCrypto.zeroize(selectedKeyBytes);
      }
      ctrl.dispose();
    }
  }

  Future<String?> _promptPassword({
    required String title,
    required String message,
    required String hint,
  }) async {
    final ctrl = TextEditingController();
    final t = widget.i18n.t;
    var obscure = true;
    try {
      return await showFuinDialog<String>(
        context: context,
        builder: (BuildContext dialogCtx) {
          return StatefulBuilder(
            builder: (BuildContext ctx, StateSetter setLocalState) {
              final colors = ctx.fuin;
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
                        title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: colors.text,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: colors.muted),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: ctrl,
                        obscureText: obscure,
                        autofocus: true,
                        style: FuinTypography.mono(
                          fontSize: 14,
                          color: colors.text,
                        ),
                        decoration: InputDecoration(
                          hintText: hint,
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
                          suffixIcon: IconButton(
                            tooltip: t(obscure ? 'btnShow' : 'btnHide'),
                            onPressed: () =>
                                setLocalState(() => obscure = !obscure),
                            icon: Icon(
                              obscure
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                              color: colors.muted,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                foregroundColor: colors.text,
                                side: BorderSide(color: colors.border),
                              ),
                              onPressed: () => Navigator.of(dialogCtx).pop(),
                              child: Text(t('btnCancel')),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                backgroundColor: colors.accent,
                                foregroundColor: colors.bg,
                              ),
                              onPressed: () =>
                                  Navigator.of(dialogCtx).pop(ctrl.text),
                              child: Text(t('btnOk')),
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
      ctrl.dispose();
    }
  }

  Future<void> _pickAndImport() async {
    final t = widget.i18n.t;
    final picked = await FuinNativeBridge.pickFile();
    if (!mounted || picked == null) return;

    final rawBytes = picked.resolvedBytes;
    final isKdbx = picked.name.toLowerCase().endsWith('.kdbx') ||
        KdbxService.looksLikeKdbx(rawBytes);
    final isOnePux = !isKdbx &&
        (picked.name.toLowerCase().endsWith('.1pux') ||
            OnePuxImporter.looksLikeZip(rawBytes));

    String? backupPw;
    Uint8List? kdbxKeyBytes;
    if (isKdbx) {
      final creds = await _promptKdbxCredentials(
        title: t('importKdbxPwTitle'),
        message: t('importKdbxPwMsg'),
        hint: t('importBackupPwPh'),
        allowGenerate: false,
      );
      if (!mounted || creds == null) {
        FuinCrypto.zeroize(creds?.keyFileBytes);
        return;
      }
      backupPw = creds.password;
      kdbxKeyBytes = creds.keyFileBytes;
    } else if (!isOnePux && picked.name.toLowerCase().endsWith('.fuin')) {
      backupPw = await _promptPassword(
        title: t('importBackupPwTitle'),
        message: t('importBackupPwMsg'),
        hint: t('importBackupPwPh'),
      );
      if (!mounted || backupPw == null || backupPw.isEmpty) return;
    }

    setState(() {
      _busy = true;
      _statusMsg = '';
      _statusError = false;
    });

    try {
      final summary = isKdbx
          ? await widget.controller.importKdbxBackup(
              bytes: rawBytes,
              password: backupPw ?? '',
              keyFileBytes: kdbxKeyBytes,
            )
          : isOnePux
              ? await widget.controller.importOnePuxBackup(bytes: rawBytes)
              : await widget.controller.importFromTextOrBackup(
                  fileName: picked.name,
                  content: picked.content,
                  backupPassword: backupPw,
                );
      if (!mounted) return;
      final msg = t('importDoneToast', <String, String>{
        'count': '${summary.importedCount}',
        'skipped': '${summary.skippedCount}',
      });
      setState(() {
        _busy = false;
        _statusError = false;
        _statusMsg = msg;
      });
      FuinToastHost.show(context, msg);
    } catch (e) {
      if (!mounted) return;
      final errMsg = t('importFailedErr', <String, String>{
        'msg': e.toString(),
      });
      setState(() {
        _busy = false;
        _statusError = true;
        _statusMsg = errMsg;
      });
    } finally {
      FuinCrypto.zeroize(kdbxKeyBytes);
      FuinCrypto.zeroize(rawBytes);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final t = widget.i18n.t;

    return FuinSheetFrame(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                t('importExportTitle'),
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                  color: colors.text,
                ),
              ),
            ),
            IconButton(
              tooltip: t('btnClose'),
              onPressed: widget.onClose,
              icon: Icon(Icons.close, color: colors.text),
            ),
          ],
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    t('exportSectionTitle'),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: colors.text,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    t('exportSectionDesc'),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: colors.muted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      backgroundColor: colors.accent,
                      foregroundColor: colors.bg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: _busy ? null : _exportBackup,
                    icon: const Icon(Icons.save_alt, size: 18),
                    label: Text(t('exportFuinBtn')),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    key: const Key('import_export_kdbx_export_btn'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      foregroundColor: colors.text,
                      backgroundColor: colors.paper,
                      side: BorderSide(color: colors.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: _busy ? null : _exportKdbx,
                    icon: const Icon(Icons.key_outlined, size: 18),
                    label: Text(t('exportKdbxBtn')),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    t('importSectionTitle'),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: colors.text,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    t('importSectionDesc'),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: colors.muted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      foregroundColor: colors.text,
                      backgroundColor: colors.paper,
                      side: BorderSide(color: colors.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: _busy ? null : _pickAndImport,
                    icon: const Icon(Icons.file_open_outlined, size: 18),
                    label: Text(t('importPickFileBtn')),
                  ),
                ],
              ),
            ),
            if (_statusMsg.isNotEmpty) ...<Widget>[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _statusError ? colors.redTint : colors.accentTint,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: (_statusError ? colors.red : colors.accent)
                        .withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  _statusMsg,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: _statusError ? colors.red : colors.accent,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
