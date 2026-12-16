import 'package:material_ui/material_ui.dart';

import '../../i18n/fuin_i18n.dart';
import '../../motion/fuin_motion.dart';
import '../../state/vault_controller.dart';
import '../../theme/fuin_theme.dart';
import 'fuin_toast.dart';

Future<bool> showFuinConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  required String cancelLabel,
  bool destructive = false,
}) async {
  final result = await showFuinDialog<bool>(
    context: context,
    builder: (BuildContext dialogCtx) {
      final colors = dialogCtx.fuin;
      final accent = destructive ? colors.red : colors.accent;

      return Material(
        color: colors.bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: BorderSide(color: colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(height: 3, color: accent),
            Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.45,
                      color: colors.text,
                    ),
                  ),
                  const SizedBox(height: 20),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Expanded(
                          flex: 2,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                              alignment: Alignment.center,
                              foregroundColor: colors.text,
                              backgroundColor: colors.card,
                              side: BorderSide(color: colors.border),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            onPressed: () => Navigator.of(dialogCtx).pop(false),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.center,
                              child: Text(
                                cancelLabel,
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 3,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                              alignment: Alignment.center,
                              backgroundColor: accent,
                              foregroundColor: colors.bg,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            onPressed: () => Navigator.of(dialogCtx).pop(true),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.center,
                              child: Text(
                                confirmLabel,
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
  return result == true;
}

Future<void> showFuinRecoveryKeyDialog({
  required BuildContext context,
  required FuinVaultController controller,
  required FuinI18nController i18n,
  required String recoveryKey,
  bool isRegenerated = false,
}) async {
  await showFuinDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogCtx) {
      final colors = dialogCtx.fuin;
      return Material(
        color: colors.bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: BorderSide(color: colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                i18n.t(
                  isRegenerated
                      ? 'recoveryRegeneratedTitle'
                      : 'recoveryCreatedTitle',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: colors.text,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                i18n.t('recoveryCreatedBody'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: colors.muted,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.card,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.border),
                ),
                child: SelectableText(
                  recoveryKey,
                  textAlign: TextAlign.center,
                  style: FuinTypography.mono(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: colors.accent,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        alignment: Alignment.center,
                        foregroundColor: colors.text,
                        backgroundColor: Colors.transparent,
                        side: BorderSide(color: colors.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      onPressed: () => Navigator.of(dialogCtx).pop(),
                      child: Text(
                        i18n.t('btnCloseUpper'),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        alignment: Alignment.center,
                        backgroundColor: colors.accent,
                        foregroundColor: colors.bg,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      onPressed: () async {
                        await controller.clipboard.copySecret(recoveryKey);
                        if (context.mounted) {
                          FuinToastHost.show(
                            context,
                            i18n.t('toastCopiedRecovery'),
                          );
                        }
                      },
                      child: Text(
                        i18n.t('btnCopyUpper'),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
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
}

Future<bool> showFuinRepromptDialog({
  required BuildContext context,
  required FuinVaultController controller,
  required FuinI18nController i18n,
}) async {
  final pwController = TextEditingController();
  try {
    final result = await showFuinDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (BuildContext dialogCtx) {
        var obscure = true;
        var errMsg = '';
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setLocalState) {
            final colors = ctx.fuin;

            Future<void> submit() async {
              final ok =
                  await controller.verifyCurrentPassword(pwController.text);
              if (ok) {
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop(true);
              } else {
                setLocalState(() => errMsg = i18n.t('repromptWrongErr'));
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
                      i18n.t('repromptModalTitle'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: colors.text,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      i18n.t('repromptModalSub'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: colors.muted),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: pwController,
                      obscureText: obscure,
                      autofocus: true,
                      onSubmitted: (_) => submit(),
                      style: TextStyle(color: colors.text, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: i18n.t('lockMasterPwPh'),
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
                              setLocalState(() => obscure = !obscure),
                          icon: Icon(
                            obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            color: colors.muted,
                            size: 18,
                          ),
                        ),
                      ),
                    ),
                    if (errMsg.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 8),
                      Text(
                        errMsg,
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
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              alignment: Alignment.center,
                              foregroundColor: colors.text,
                              backgroundColor: colors.card,
                              side: BorderSide(color: colors.border),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            onPressed: () => Navigator.of(dialogCtx).pop(false),
                            child: Text(
                              i18n.t('btnCancel'),
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              alignment: Alignment.center,
                              backgroundColor: colors.accent,
                              foregroundColor: colors.bg,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            onPressed: submit,
                            child: Text(
                              i18n.t('btnOk'),
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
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
    return result == true;
  } finally {
    pwController.dispose();
  }
}

/// Typed confirmation modal requiring the user to type `SIFIRLA` (TR) / `RESET` (EN)
/// before permanently wiping the local vault.
Future<bool> showFuinWipeVaultDialog({
  required BuildContext context,
  required FuinI18nController i18n,
}) async {
  final ctrl = TextEditingController();
  var errMsg = '';
  final requiredWord = i18n.t('wipeConfirmWord').trim().toUpperCase();

  try {
    final result = await showFuinDialog<bool>(
      context: context,
      builder: (BuildContext dialogCtx) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setLocalState) {
            final colors = ctx.fuin;

            void submit() {
              final typed = ctrl.text.trim().toUpperCase();
              if (typed != requiredWord) {
                setLocalState(() {
                  errMsg = i18n.t(
                    'wipeTypeMismatchErr',
                    <String, String>{'word': requiredWord},
                  );
                });
                return;
              }
              Navigator.of(dialogCtx).pop(true);
            }

            return Material(
              color: colors.bg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
                side: BorderSide(color: colors.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(height: 3, color: colors.red),
                  Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Text(
                          i18n.t('wipeConfirmTitle'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: colors.red,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          i18n.t('wipeConfirmMsg'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.45,
                            color: colors.text,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          i18n.t(
                            'wipeTypeConfirmHint',
                            <String, String>{'word': requiredWord},
                          ),
                          textAlign: TextAlign.center,
                          style: FuinTypography.mono(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colors.amber,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          key: const Key('wipe_vault_confirm_input'),
                          controller: ctrl,
                          autofocus: true,
                          textCapitalization: TextCapitalization.characters,
                          onSubmitted: (_) => submit(),
                          onChanged: (_) {
                            if (errMsg.isNotEmpty) {
                              setLocalState(() => errMsg = '');
                            }
                          },
                          style: FuinTypography.mono(
                            fontSize: 14,
                            color: colors.text,
                          ),
                          decoration: InputDecoration(
                            hintText: requiredWord,
                            hintStyle: TextStyle(color: colors.placeholder),
                            filled: true,
                            fillColor: colors.paper,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 11,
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
                              borderSide: BorderSide(color: colors.red),
                            ),
                          ),
                        ),
                        if (errMsg.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 8),
                          Text(
                            errMsg,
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
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  alignment: Alignment.center,
                                  foregroundColor: colors.text,
                                  backgroundColor: colors.card,
                                  side: BorderSide(color: colors.border),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                onPressed: () =>
                                    Navigator.of(dialogCtx).pop(false),
                                child: Text(
                                  i18n.t('btnCancel'),
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton(
                                key: const Key('wipe_vault_confirm_submit'),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  alignment: Alignment.center,
                                  backgroundColor: colors.red,
                                  foregroundColor: colors.bg,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                onPressed: submit,
                                child: Text(
                                  i18n.t('btnDelete'),
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    return result == true;
  } finally {
    ctrl.dispose();
  }
}
