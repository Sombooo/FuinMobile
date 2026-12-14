import 'package:material_ui/material_ui.dart';

import '../../i18n/fuin_i18n.dart';
import '../../motion/fuin_motion.dart';
import '../../state/vault_controller.dart';
import '../../storage/vault_storage.dart';
import '../../theme/fuin_theme.dart';
import '../widgets/fuin_dialogs.dart';
import '../widgets/fuin_toast.dart';

Future<void> showBackupHistorySheet({
  required BuildContext context,
  required FuinVaultController controller,
  required FuinI18nController i18n,
}) async {
  final backups = await controller.loadBackups();
  if (!context.mounted) return;

  await showFuinBottomSheet<void>(
    context: context,
    heightFactor: FuinMotion.sheetHeightFactor,
    builder: (BuildContext sheetCtx) {
      final colors = sheetCtx.fuin;
      final t = i18n.t;

      return FuinSheetFrame(
        header: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      t('toolsBackupsTitle'),
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        color: colors.text,
                      ),
                    ),
                    Text(
                      t('toolsBackupsSub'),
                      style: TextStyle(fontSize: 12, color: colors.muted),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: t('btnClose'),
                onPressed: () => Navigator.of(sheetCtx).pop(),
                icon: Icon(Icons.close, color: colors.text),
              ),
            ],
          ),
        ),
        body: backups.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    t('backupsEmpty'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, color: colors.muted),
                  ),
                ),
              )
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: backups.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (BuildContext itemCtx, int index) {
                  final b = backups[index];
                  return _BackupTile(
                    backup: b,
                    onTap: () async {
                      final confirmed = await showFuinConfirmDialog(
                        context: sheetCtx,
                        title: t('backupRestoreConfirmTitle'),
                        message: t('backupRestoreConfirmMsg'),
                        confirmLabel: t('btnRestoreEntry'),
                        cancelLabel: t('btnCancel'),
                      );
                      if (!confirmed) return;
                      final ok = await controller.restoreBackup(b.fileName);
                      if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                      if (ok && context.mounted) {
                        FuinToastHost.show(context, t('backupRestoredToast'));
                      }
                    },
                  );
                },
              ),
        footer: SizedBox(
          width: double.infinity,
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(44),
              backgroundColor: colors.accent,
              foregroundColor: colors.bg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => Navigator.of(sheetCtx).pop(),
            child: Text(t('btnClose')),
          ),
        ),
      );
    },
  );
}

class _BackupTile extends StatelessWidget {
  const _BackupTile({required this.backup, required this.onTap});

  final FuinVaultBackupInfo backup;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final dt = DateTime.fromMillisecondsSinceEpoch(backup.timestamp);
    final formatted =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

    return Material(
      color: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: colors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: <Widget>[
              Icon(Icons.history, size: 18, color: colors.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      formatted,
                      style: FuinTypography.mono(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: colors.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      backup.fileName,
                      style: FuinTypography.mono(
                        fontSize: 11,
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.restore, size: 18, color: colors.muted),
            ],
          ),
        ),
      ),
    );
  }
}
