import 'package:material_ui/material_ui.dart';

import '../../i18n/fuin_i18n.dart';
import '../../motion/fuin_motion.dart';
import '../../services/lan_sync_service.dart';
import '../../services/native_bridge.dart';
import '../../state/vault_controller.dart';
import '../../theme/fuin_theme.dart';
import '../widgets/fuin_dialogs.dart';
import '../widgets/fuin_toast.dart';

Future<void> showLanSyncSheet({
  required BuildContext context,
  required FuinVaultController controller,
  required FuinI18nController i18n,
}) {
  return showFuinBottomSheet<void>(
    context: context,
    heightFactor: FuinMotion.sheetHeightFactor,
    builder: (BuildContext sheetCtx) => FuinSheetFrame(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                i18n.t('lanSyncTitle'),
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                  color: sheetCtx.fuin.text,
                ),
              ),
            ),
            IconButton(
              tooltip: i18n.t('btnClose'),
              onPressed: () => Navigator.of(sheetCtx).pop(),
              icon: Icon(Icons.close, color: sheetCtx.fuin.text),
            ),
          ],
        ),
      ),
      body: LanSyncPanel(
        controller: controller,
        i18n: i18n,
      ),
    ),
  );
}

class LanSyncPanel extends StatefulWidget {
  const LanSyncPanel({
    super.key,
    required this.controller,
    required this.i18n,
    this.padding = const EdgeInsets.all(16),
  });

  final FuinVaultController controller;
  final FuinI18nController i18n;
  final EdgeInsetsGeometry padding;

  @override
  State<LanSyncPanel> createState() => _LanSyncPanelState();
}

class _LanSyncPanelState extends State<LanSyncPanel> {
  final _manualCtrl = TextEditingController();
  bool _showManual = false;
  bool _busy = false;
  String _statusMsg = '';
  bool _statusError = false;

  @override
  void dispose() {
    _manualCtrl.dispose();
    super.dispose();
  }

  Future<void> _scanQr() async {
    final t = widget.i18n.t;
    final raw = await FuinNativeBridge.scanQr(
      title: t('lanQrScannerTitle'),
      hint: t('lanQrScannerHint'),
    );
    if (!mounted || raw == null || raw.trim().isEmpty) return;
    await _pairWithString(raw);
  }

  Future<void> _pairWithString(String rawQr) async {
    final t = widget.i18n.t;
    final parsed = FuinLanSyncService.parsePairingQr(rawQr);
    if (parsed == null) {
      setState(() {
        _statusError = true;
        _statusMsg = t('lanInvalidQrErr');
      });
      return;
    }

    setState(() {
      _busy = true;
      _statusError = false;
      _statusMsg = '';
    });

    final ok = await widget.controller.pairWithQr(rawQr);
    if (!mounted) return;
    if (ok == null) {
      setState(() {
        _busy = false;
        _statusError = true;
        _statusMsg = t('lanPairFailedErr');
      });
      return;
    }

    _manualCtrl.clear();
    setState(() {
      _busy = false;
      _showManual = false;
      _statusError = false;
      _statusMsg = t('lanPairedSuccessToast');
    });
    FuinToastHost.show(context, t('lanPairedSuccessToast'));
  }

  Future<void> _syncNow() async {
    final t = widget.i18n.t;
    setState(() {
      _busy = true;
      _statusError = false;
      _statusMsg = '';
    });

    try {
      final stats = await widget.controller.syncWithDesktopLan();
      if (!mounted) return;
      final msg = t('lanSyncDoneToast', <String, String>{
        'added': '${stats.addedFromRemote}',
        'conflicts': '${stats.conflictsResolved}',
      });
      setState(() {
        _busy = false;
        _statusError = false;
        _statusMsg = msg;
      });
      FuinToastHost.show(context, msg);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusError = true;
        _statusMsg = e.toString();
      });
    }
  }

  Future<void> _unpair() async {
    final t = widget.i18n.t;
    final confirmed = await showFuinConfirmDialog(
      context: context,
      title: t('lanUnpairConfirmTitle'),
      message: t('lanUnpairConfirmMsg'),
      confirmLabel: t('lanUnpairBtn'),
      cancelLabel: t('btnCancel'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await widget.controller.unpairDesktop();
    if (!mounted) return;
    setState(() {
      _statusError = false;
      _statusMsg = t('lanUnpairedToast');
    });
    FuinToastHost.show(context, t('lanUnpairedToast'));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final t = widget.i18n.t;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (BuildContext ctx, _) {
        final paired = widget.controller.pairedDevice;

        return SingleChildScrollView(
          padding: widget.padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                t('lanSyncSubtitle'),
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: colors.muted,
                ),
              ),
              const SizedBox(height: 14),

                if (paired != null) ...<Widget>[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colors.card,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Icon(Icons.wifi, size: 18, color: colors.accent),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                widget.i18n.upper('lanPairedDeviceLabel'),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.5,
                                  color: colors.muted,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: colors.accentTint,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                t('lanSyncPairedBadge'),
                                style: FuinTypography.mono(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: colors.accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          paired.deviceId,
                          style: FuinTypography.mono(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: colors.text,
                          ),
                        ),
                        if (paired.addresses.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(
                            '${paired.addresses.first}:${paired.port}',
                            style: FuinTypography.mono(
                              fontSize: 12,
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: const Key('lan_sync_now_btn'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                      backgroundColor: colors.accent,
                      foregroundColor: colors.bg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: _busy ? null : _syncNow,
                    icon: _busy
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.bg,
                            ),
                          )
                        : const Icon(Icons.sync, size: 18),
                    label: Text(t('lanSyncNowBtn')),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(42),
                            foregroundColor: colors.text,
                            backgroundColor: colors.paper,
                            side: BorderSide(color: colors.border),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: _busy ? null : _scanQr,
                          icon: const Icon(Icons.qr_code_scanner, size: 17),
                          label: Text(t('lanScanQrBtn')),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(42),
                            foregroundColor: colors.red,
                            backgroundColor: colors.paper,
                            side: BorderSide(color: colors.redTint),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: _busy ? null : _unpair,
                          child: Text(t('lanUnpairBtn')),
                        ),
                      ),
                    ],
                  ),
                ] else ...<Widget>[
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: colors.card,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colors.border),
                    ),
                    child: Text(
                      t('lanUnpairedHint'),
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: colors.text,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    key: const Key('lan_scan_qr_btn'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                      backgroundColor: colors.accent,
                      foregroundColor: colors.bg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: _busy ? null : _scanQr,
                    icon: const Icon(Icons.qr_code_scanner, size: 19),
                    label: Text(t('lanScanQrBtn')),
                  ),
                ],

                const SizedBox(height: 14),
                TextButton(
                  onPressed: () => setState(() => _showManual = !_showManual),
                  child: Text(
                    t('lanManualQrToggle'),
                    style: TextStyle(fontSize: 12.5, color: colors.muted),
                  ),
                ),

                if (_showManual) ...<Widget>[
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('lan_manual_qr_field'),
                    controller: _manualCtrl,
                    minLines: 2,
                    maxLines: 4,
                    style: FuinTypography.mono(fontSize: 12, color: colors.text),
                    decoration: InputDecoration(
                      hintText: t('lanManualQrPh'),
                      hintStyle: TextStyle(color: colors.placeholder),
                      filled: true,
                      fillColor: colors.paper,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: BorderSide(color: colors.border),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    key: const Key('lan_manual_pair_btn'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(42),
                      backgroundColor: colors.card,
                      foregroundColor: colors.text,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(color: colors.border),
                      ),
                    ),
                    onPressed: _busy
                        ? null
                        : () => _pairWithString(_manualCtrl.text),
                    child: Text(t('lanPairApplyBtn')),
                  ),
                ],

                if (_statusMsg.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color:
                          _statusError ? colors.redTint : colors.accentTint,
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
        );
      },
    );
  }
}
