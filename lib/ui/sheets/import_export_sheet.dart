import 'package:material_ui/material_ui.dart';

import '../../i18n/fuin_i18n.dart';
import '../../motion/fuin_motion.dart';
import '../../services/kdbx_service.dart';
import '../../services/native_bridge.dart';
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
    final kdbxPw = await _promptPassword(
      title: t('exportKdbxPwTitle'),
      message: t('exportKdbxPwMsg'),
      hint: t('exportKdbxPwPh'),
    );
    if (!mounted || kdbxPw == null || kdbxPw.isEmpty) return;

    setState(() {
      _busy = true;
      _statusMsg = '';
      _statusError = false;
    });

    try {
      final saved = await widget.controller.exportKdbxBackup(password: kdbxPw);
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

  Future<String?> _promptPassword({
    required String title,
    required String message,
    required String hint,
  }) async {
    final ctrl = TextEditingController();
    final t = widget.i18n.t;
    try {
      return await showFuinDialog<String>(
        context: context,
        builder: (BuildContext dialogCtx) {
          final colors = dialogCtx.fuin;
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
                    obscureText: true,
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

    String? backupPw;
    if (isKdbx) {
      backupPw = await _promptPassword(
        title: t('importKdbxPwTitle'),
        message: t('importKdbxPwMsg'),
        hint: t('importBackupPwPh'),
      );
      if (!mounted || backupPw == null || backupPw.isEmpty) return;
    } else if (picked.name.toLowerCase().endsWith('.fuin')) {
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
              password: backupPw!,
            )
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
