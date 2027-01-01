import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../crypto/fuin_crypto.dart';
import '../../i18n/fuin_i18n.dart';
import '../../models/vault_entry.dart';
import '../../motion/fuin_motion.dart';
import '../../services/attachment_service.dart';
import '../../services/category_helper.dart';
import '../../services/native_bridge.dart';
import '../../services/totp_engine.dart';
import '../../state/vault_controller.dart';
import '../../theme/fuin_theme.dart';
import '../widgets/fuin_toast.dart';
import '../widgets/syntax_password_text.dart';

Future<void> showEntryDetailSheet({
  required BuildContext context,
  required VaultEntry entry,
  required FuinVaultController controller,
  required FuinI18nController i18n,
  required Future<void> Function(VaultEntry entry) onOpenEdit,
}) {
  return showFuinBottomSheet<void>(
    context: context,
    heightFactor: FuinMotion.sheetHeightFactor,
    builder: (BuildContext sheetCtx) => _EntryDetailSheetBody(
      entry: entry,
      controller: controller,
      i18n: i18n,
      onClose: () => Navigator.of(sheetCtx).pop(),
      onOpenEdit: () async {
        Navigator.of(sheetCtx).pop();
        await onOpenEdit(entry);
      },
    ),
  );
}

class _EntryDetailSheetBody extends StatefulWidget {
  const _EntryDetailSheetBody({
    required this.entry,
    required this.controller,
    required this.i18n,
    required this.onClose,
    required this.onOpenEdit,
  });

  final VaultEntry entry;
  final FuinVaultController controller;
  final FuinI18nController i18n;
  final VoidCallback onClose;
  final Future<void> Function() onOpenEdit;

  @override
  State<_EntryDetailSheetBody> createState() => _EntryDetailSheetBodyState();
}

class _EntryDetailSheetBodyState extends State<_EntryDetailSheetBody> {
  final Set<String> _revealedKeys = <String>{};
  final Map<String, String> _decryptedCache = <String, String>{};
  Timer? _totpTimer;
  TotpCodeResult? _totpResult;
  bool _hasTotp = false;

  @override
  void initState() {
    super.initState();
    _initTotpIfPresent();
  }

  @override
  void dispose() {
    _totpTimer?.cancel();
    super.dispose();
  }

  Future<void> _initTotpIfPresent() async {
    final raw = await widget.controller.revealSecret(widget.entry.totp);
    if (!mounted || raw.trim().isEmpty) return;
    _hasTotp = true;
    _decryptedCache['totp'] = raw;
    await _refreshTotp(raw);
    _totpTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final secret = _decryptedCache['totp'];
      if (secret != null && secret.isNotEmpty) {
        unawaited(_refreshTotp(secret));
      }
    });
  }

  Future<void> _refreshTotp(String secret) async {
    final res = await TotpEngine.generateTotp(secret);
    if (!mounted) return;
    setState(() => _totpResult = res);
  }

  Future<void> _toggleReveal(String key, dynamic encOrPlain) async {
    if (_revealedKeys.contains(key)) {
      setState(() => _revealedKeys.remove(key));
      return;
    }
    final plain = await widget.controller.revealSecret(encOrPlain);
    if (!mounted) return;
    setState(() {
      _decryptedCache[key] = plain;
      _revealedKeys.add(key);
    });
  }

  Future<void> _copySecret(
    dynamic encOrPlain,
    String label, {
    int clearAfterMs = 45000,
  }) async {
    final plain = await widget.controller.revealSecret(encOrPlain);
    if (plain.isEmpty) return;
    await widget.controller.clipboard.copySecret(
      plain,
      clearAfterMs: clearAfterMs,
    );
    if (!mounted) return;
    FuinToastHost.show(
      context,
      widget.i18n.t('toastCopied45s', <String, String>{'label': label}),
    );
  }

  Future<void> _copyPlain(String text, String label) async {
    if (text.isEmpty) return;
    await widget.controller.clipboard.copySecret(text);
    if (!mounted) return;
    FuinToastHost.show(
      context,
      widget.i18n.t('toastCopied45s', <String, String>{'label': label}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final t = widget.i18n.t;
    final entry = widget.entry;
    final catLabel = CategoryHelper.getLabel(
      entry.category.isNotEmpty
          ? entry.category
          : (entry.isCard ? 'Finans' : 'Diğer'),
      t,
    );

    return FuinSheetFrame(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: <Widget>[
            _buildEmblem(colors),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    entry.site.isNotEmpty ? entry.site : '—',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: colors.text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text(
                        catLabel,
                        style: TextStyle(fontSize: 12, color: colors.muted),
                      ),
                      if (entry.reprompt)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colors.accentTint,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: colors.accent),
                          ),
                          child: Text(
                            t('badgeReprompt'),
                            style: FuinTypography.mono(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: colors.accent,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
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
            if (entry.isDeleted) _buildTrashBanner(colors, t),
            if (entry.isLogin) ..._buildLoginBody(colors, t),
            if (entry.isCard) ..._buildCardBody(colors, t),
            if (entry.isNote) ..._buildNoteBody(colors, t),
            if (entry.isSshKey) ..._buildSshBody(colors, t),
            if (entry.isPasskey) ..._buildPasskeyBody(colors, t),
            if (entry.notes.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              _DetailBox(
                children: <Widget>[
                  _DetailRow(
                    label: t('fieldNotes'),
                    lang: widget.i18n.lang,
                    value: entry.notes,
                    onCopy: () => _copyPlain(entry.notes, t('fieldNotes')),
                    t: t,
                  ),
                ],
              ),
            ],
            if (entry.customFields.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              _DetailBox(
                children: <Widget>[
                  for (var i = 0; i < entry.customFields.length; i++)
                    _buildCustomFieldRow(i, entry.customFields[i], t),
                ],
              ),
            ],
            if (entry.attachments.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              _DetailBox(
                children: <Widget>[
                  for (final att in entry.attachments)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            Icons.attach_file,
                            size: 16,
                            color: colors.accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  att.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: colors.text,
                                  ),
                                ),
                                Text(
                                  AttachmentService.formatSize(att.size),
                                  style: FuinTypography.mono(
                                    fontSize: 11,
                                    color: colors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () => _saveAttachment(att, t),
                            child: Text(
                              t('btnSaveAttachment'),
                              style: TextStyle(
                                fontSize: 12.5,
                                color: colors.accent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            if (entry.tags.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final tag in entry.tags)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.card,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: colors.border),
                      ),
                      child: Text(
                        '#$tag',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: colors.accent,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            Text(
              t('detailEncryptedLocal'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: colors.muted),
            ),
          ],
        ),
      ),
      footer: entry.isDeleted
          ? null
          : Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      foregroundColor:
                          entry.fav ? colors.amber : colors.text,
                      backgroundColor: colors.card,
                      side: BorderSide(
                        color: entry.fav ? colors.amber : colors.border,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: () async {
                      await widget.controller.toggleFavorite(entry);
                      widget.onClose();
                    },
                    child: Text(
                      entry.fav ? '★ ${t('detailFavOn')}' : '☆ ${t('detailFavOff')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (!entry.isPasskey) ...<Widget>[
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        backgroundColor: colors.accent,
                        foregroundColor: colors.bg,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: widget.onOpenEdit,
                      child: Text(
                        t('btnEdit'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      foregroundColor: colors.red,
                      backgroundColor: colors.card,
                      side: BorderSide(color: colors.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: () async {
                      await widget.controller.deleteEntry(entry.id);
                      if (!context.mounted) return;
                      FuinToastHost.show(context, t('toastDeleted'));
                      widget.onClose();
                    },
                    child: Text(
                      t('detailMoveTrash'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildEmblem(FuinColors colors) {
    final entry = widget.entry;
    Widget child;
    if (entry.isCard) {
      child = Icon(Icons.credit_card, size: 18, color: colors.accent2);
    } else if (entry.isNote) {
      child = Icon(Icons.description_outlined, size: 18, color: colors.accent);
    } else if (entry.isSshKey) {
      child = Icon(Icons.terminal, size: 18, color: colors.accent);
    } else if (entry.isPasskey) {
      child = Icon(Icons.verified_user_outlined, size: 18, color: colors.accent);
    } else {
      final s = entry.site.trim();
      final label = s.length >= 2
          ? widget.i18n.toUpper(s.substring(0, 2))
          : (s.isEmpty ? '?' : widget.i18n.toUpper(s));
      child = Text(
        label,
        style: FuinTypography.mono(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: colors.accent,
        ),
      );
    }
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.border),
      ),
      alignment: Alignment.center,
      child: child,
    );
  }

  Widget _buildTrashBanner(FuinColors colors, String Function(String) t) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.redTint,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.red),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            t('cat_trash'),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: colors.text,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(40),
                    backgroundColor: colors.accent,
                    foregroundColor: colors.bg,
                  ),
                  onPressed: () async {
                    final ok = await widget.controller.restoreEntry(widget.entry.id);
                    if (!mounted) return;
                    if (ok) {
                      FuinToastHost.show(context, t('toastRestored'));
                      widget.onClose();
                    } else {
                      FuinToastHost.show(context, t('attVaultQuotaErr'));
                    }
                  },
                  child: Text(t('btnRestoreEntry')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(40),
                    backgroundColor: colors.red,
                    foregroundColor: colors.bg,
                  ),
                  onPressed: () async {
                    await widget.controller.deleteEntry(widget.entry.id);
                    if (mounted) {
                      widget.onClose();
                    }
                  },
                  child: Text(t('btnDeleteForever')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildLoginBody(FuinColors colors, String Function(String) t) {
    final entry = widget.entry;
    final pwShown = _revealedKeys.contains('pw');
    final pwPlain = _decryptedCache['pw'] ?? '';

    return <Widget>[
      _DetailBox(
        children: <Widget>[
          if (entry.username.isNotEmpty)
            _DetailRow(
              label: t('fieldUser'),
              lang: widget.i18n.lang,
              value: entry.username,
              onCopy: () => _copyPlain(entry.username, t('fieldUser')),
              t: t,
            ),
          _DetailRow(
            label: t('fieldPassword'),
            lang: widget.i18n.lang,
            valueWidget: pwShown
                ? SyntaxPasswordText(value: pwPlain, fontSize: 14, selectable: true)
                : Text(
                    '••••••••••••',
                    style: FuinTypography.mono(
                      fontSize: 14,
                      color: colors.text,
                    ),
                  ),
            onToggleReveal: () => _toggleReveal('pw', entry.password),
            isRevealed: pwShown,
            onCopy: () => _copySecret(entry.password, t('fieldPassword')),
            t: t,
          ),
          if (entry.hasWebUrl)
            _DetailRow(
              label: t('fieldUrl'),
              lang: widget.i18n.lang,
              value: entry.url,
              onCopy: () => _copyPlain(entry.url, t('fieldUrl')),
              t: t,
            ),
        ],
      ),
      if (_hasTotp && _totpResult != null) ...<Widget>[
        const SizedBox(height: 12),
        _buildTotpCard(colors, t, _totpResult!),
      ],
    ];
  }

  Widget _buildTotpCard(
    FuinColors colors,
    String Function(String) t,
    TotpCodeResult totp,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                '2FA · TOTP',
                style: FuinTypography.mono(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: colors.muted,
                ),
              ),
              const Spacer(),
              Text(
                '${totp.secondsRemaining}s',
                style: FuinTypography.mono(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: totp.secondsRemaining <= 5 ? colors.red : colors.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => _copyPlain(totp.token, '2FA'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                totp.formattedToken,
                style: FuinTypography.mono(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: colors.accent,
                  letterSpacing: 3,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: totp.progressPercent / 100.0,
              minHeight: 3,
              backgroundColor: colors.border,
              valueColor: AlwaysStoppedAnimation<Color>(
                totp.secondsRemaining <= 5 ? colors.red : colors.accent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildCardBody(FuinColors colors, String Function(String) t) {
    final entry = widget.entry;
    final numShown = _revealedKeys.contains('cardNum');
    final cvvShown = _revealedKeys.contains('cvv');
    final pinShown = _revealedKeys.contains('pin');
    final masked =
        '•••• •••• •••• ${entry.cardLastFour.isNotEmpty ? entry.cardLastFour : '••••'}';

    return <Widget>[
      _DetailBox(
        children: <Widget>[
          if (entry.cardholderName.isNotEmpty)
            _DetailRow(
              label: t('fieldCardholder'),
              lang: widget.i18n.lang,
              value: entry.cardholderName,
              onCopy: () =>
                  _copyPlain(entry.cardholderName, t('fieldCardholder')),
              t: t,
            ),
          _DetailRow(
            label: t('fieldCardNumber'),
            lang: widget.i18n.lang,
            value: numShown ? (_decryptedCache['cardNum'] ?? masked) : masked,
            monospace: true,
            isRevealed: numShown,
            onToggleReveal: () => _toggleReveal('cardNum', entry.cardNumber),
            onCopy: () => _copySecret(
              entry.cardNumber,
              t('fieldCardNumber'),
              clearAfterMs: 30000,
            ),
            t: t,
          ),
          if (entry.cardExpiry.isNotEmpty)
            _DetailRow(
              label: t('fieldCardExpiry'),
              lang: widget.i18n.lang,
              value: entry.cardExpiry,
              monospace: true,
              onCopy: () => _copyPlain(entry.cardExpiry, t('fieldCardExpiry')),
              t: t,
            ),
          if (entry.cardCvv != '')
            _DetailRow(
              label: t('fieldCardCvv'),
              lang: widget.i18n.lang,
              value: cvvShown ? (_decryptedCache['cvv'] ?? '•••') : '•••',
              monospace: true,
              isRevealed: cvvShown,
              onToggleReveal: () => _toggleReveal('cvv', entry.cardCvv),
              onCopy: () => _copySecret(
                entry.cardCvv,
                t('fieldCardCvv'),
                clearAfterMs: 20000,
              ),
              t: t,
            ),
          if (entry.cardPin != '')
            _DetailRow(
              label: t('fieldCardPin'),
              lang: widget.i18n.lang,
              value: pinShown ? (_decryptedCache['pin'] ?? '••••') : '••••',
              monospace: true,
              isRevealed: pinShown,
              onToggleReveal: () => _toggleReveal('pin', entry.cardPin),
              onCopy: () => _copySecret(
                entry.cardPin,
                t('fieldCardPin'),
                clearAfterMs: 15000,
              ),
              t: t,
            ),
        ],
      ),
    ];
  }

  List<Widget> _buildNoteBody(FuinColors colors, String Function(String) t) {
    final shown = _revealedKeys.contains('note');
    return <Widget>[
      _DetailBox(
        children: <Widget>[
          _DetailRow(
            label: t('typeNote'),
            lang: widget.i18n.lang,
            value: shown
                ? (_decryptedCache['note'] ?? '—')
                : '••••••••••••••••••••••••••••',
            monospace: true,
            isRevealed: shown,
            onToggleReveal: () => _toggleReveal('note', widget.entry.secureNote),
            onCopy: () => _copySecret(widget.entry.secureNote, t('typeNote')),
            t: t,
          ),
        ],
      ),
    ];
  }

  List<Widget> _buildSshBody(FuinColors colors, String Function(String) t) {
    final privShown = _revealedKeys.contains('sshPriv');
    return <Widget>[
      _DetailBox(
        children: <Widget>[
          if (widget.entry.sshFingerprint.isNotEmpty)
            _DetailRow(
              label: t('fieldSshFingerprint'),
              lang: widget.i18n.lang,
              value: widget.entry.sshFingerprint,
              monospace: true,
              onCopy: () => _copyPlain(
                widget.entry.sshFingerprint,
                t('fieldSshFingerprint'),
              ),
              t: t,
            ),
          if (widget.entry.sshPublicKey.isNotEmpty)
            _DetailRow(
              label: t('fieldSshPublic'),
              lang: widget.i18n.lang,
              value: widget.entry.sshPublicKey,
              monospace: true,
              onCopy: () =>
                  _copyPlain(widget.entry.sshPublicKey, t('fieldSshPublic')),
              t: t,
            ),
          _DetailRow(
            label: t('fieldSshPrivate'),
            lang: widget.i18n.lang,
            value: privShown
                ? (_decryptedCache['sshPriv'] ?? '—')
                : '••••••••••••••••••••••••',
            monospace: true,
            isRevealed: privShown,
            onToggleReveal: () =>
                _toggleReveal('sshPriv', widget.entry.sshPrivateKey),
            onCopy: () => _copySecret(
              widget.entry.sshPrivateKey,
              t('fieldSshPrivate'),
            ),
            t: t,
          ),
        ],
      ),
    ];
  }

  List<Widget> _buildPasskeyBody(FuinColors colors, String Function(String) t) {
    final entry = widget.entry;
    return <Widget>[
      _DetailBox(
        children: <Widget>[
          _DetailRow(
            label: t('passkeyRpIdLabel'),
            lang: widget.i18n.lang,
            value: entry.passkeyRpId.isNotEmpty ? entry.passkeyRpId : entry.site,
            t: t,
          ),
          if (entry.passkeyUserName.isNotEmpty)
            _DetailRow(
              label: t('fieldUser'),
              lang: widget.i18n.lang,
              value: entry.passkeyUserName,
              t: t,
            ),
          _DetailRow(
            label: t('passkeySignCountLabel'),
            lang: widget.i18n.lang,
            value: '${entry.passkeySignCount}',
            monospace: true,
            t: t,
          ),
        ],
      ),
    ];
  }

  Future<void> _saveAttachment(
    VaultAttachment att,
    String Function(String) t,
  ) async {
    Uint8List? rawBytes;
    try {
      final plainB64 = await widget.controller.revealSecret(att.data);
      if (plainB64.isEmpty) {
        if (mounted) FuinToastHost.show(context, t('attSaveFailedToast'));
        return;
      }
      final cleanB64 = plainB64.replaceAll(RegExp(r'\s+'), '');
      final decodedLen = AttachmentService.decodedBase64ByteLength(cleanB64);
      if (decodedLen <= 0 ||
          decodedLen > AttachmentService.maxAttachmentBytes) {
        if (mounted) FuinToastHost.show(context, t('attSaveFailedToast'));
        return;
      }
      rawBytes = Uint8List.fromList(base64Decode(cleanB64));
      final hashOk =
          await AttachmentService.verifySha256Hex(rawBytes, att.sha256);
      if (!hashOk) {
        if (mounted) FuinToastHost.show(context, t('attSaveFailedToast'));
        return;
      }
      final saved = await FuinNativeBridge.saveExportBytes(
        fileName: AttachmentService.sanitizeName(att.name),
        bytes: rawBytes,
      );
      if (!mounted) return;
      if (saved) {
        FuinToastHost.show(context, t('attSavedToast'));
      }
    } catch (_) {
      if (mounted) FuinToastHost.show(context, t('attSaveFailedToast'));
    } finally {
      FuinCrypto.zeroize(rawBytes);
    }
  }

  Widget _buildCustomFieldRow(
    int index,
    VaultCustomField field,
    String Function(String) t,
  ) {
    final key = 'cf_$index';
    final shown = _revealedKeys.contains(key);
    final plainStatic = field.hidden ? null : field.value.toString();

    return _DetailRow(
      label: field.label,
      lang: widget.i18n.lang,
      value: field.hidden
          ? (shown ? (_decryptedCache[key] ?? '••••') : '••••••••')
          : (plainStatic ?? ''),
      monospace: field.hidden,
      isRevealed: shown,
      onToggleReveal:
          field.hidden ? () => _toggleReveal(key, field.value) : null,
      onCopy: () => field.hidden
          ? _copySecret(field.value, field.label)
          : _copyPlain(plainStatic ?? '', field.label),
      t: t,
    );
  }
}

class _DetailBox extends StatelessWidget {
  const _DetailBox({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    return Container(
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          for (var i = 0; i < children.length; i++) ...<Widget>[
            children[i],
            if (i < children.length - 1)
              Divider(height: 1, thickness: 1, color: colors.border),
          ],
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.lang,
    required this.t,
    this.value = '',
    this.valueWidget,
    this.monospace = false,
    this.isRevealed = false,
    this.onToggleReveal,
    this.onCopy,
  });

  final String label;
  final FuinLang lang;
  final String Function(String) t;
  final String value;
  final Widget? valueWidget;
  final bool monospace;
  final bool isRevealed;
  final VoidCallback? onToggleReveal;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  fuinUpperCase(label, lang),
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.6,
                    color: colors.muted,
                  ),
                ),
                const SizedBox(height: 4),
                valueWidget ??
                    Text(
                      value.isNotEmpty ? value : '—',
                      style: monospace
                          ? FuinTypography.mono(
                              fontSize: 13.5,
                              color: colors.text,
                            )
                          : TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: colors.text,
                            ),
                    ),
              ],
            ),
          ),
          if (onToggleReveal != null)
            IconButton(
              tooltip: t(isRevealed ? 'btnHide' : 'btnShow'),
              onPressed: onToggleReveal,
              icon: Icon(
                isRevealed
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 18,
                color: colors.muted,
              ),
            ),
          if (onCopy != null)
            IconButton(
              tooltip: t('btnCopy'),
              onPressed: onCopy,
              icon: Icon(Icons.copy_outlined, size: 17, color: colors.accent),
            ),
        ],
      ),
    );
  }
}
