import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../crypto/fuin_crypto.dart';
import '../../i18n/fuin_i18n.dart';
import '../../models/vault_entry.dart';
import '../../motion/fuin_motion.dart';
import '../../services/attachment_service.dart';
import '../../services/card_formatter.dart';
import '../../services/category_helper.dart';
import '../../services/native_bridge.dart';
import '../../services/password_generator.dart';
import '../../services/ssh_key_service.dart';
import '../../state/vault_controller.dart';
import '../../theme/fuin_theme.dart';
import '../widgets/fuin_toast.dart';
import 'generator_sheet.dart';

Future<void> showEntryEditSheet({
  required BuildContext context,
  required FuinVaultController controller,
  required FuinI18nController i18n,
  VaultEntry? entry,
  String defaultType = 'login',
}) {
  return showFuinBottomSheet<void>(
    context: context,
    heightFactor: 0.86,
    builder: (BuildContext sheetCtx) => _EntryEditSheetBody(
      controller: controller,
      i18n: i18n,
      entry: entry,
      defaultType: defaultType,
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
}

class _EditableCustomField {
  _EditableCustomField({
    required this.labelController,
    required this.valueController,
    required this.hidden,
  });

  final TextEditingController labelController;
  final TextEditingController valueController;
  bool hidden;

  void dispose() {
    labelController.dispose();
    valueController.dispose();
  }
}

class _EntryEditSheetBody extends StatefulWidget {
  const _EntryEditSheetBody({
    required this.controller,
    required this.i18n,
    required this.onClose,
    this.entry,
    this.defaultType = 'login',
  });

  final FuinVaultController controller;
  final FuinI18nController i18n;
  final VoidCallback onClose;
  final VaultEntry? entry;
  final String defaultType;

  @override
  State<_EntryEditSheetBody> createState() => _EntryEditSheetBodyState();
}

class _EntryEditSheetBodyState extends State<_EntryEditSheetBody> {
  late String _entryType;
  late String _categoryCanonical;
  late bool _fav;
  late bool _reprompt;
  bool _showPassword = false;
  bool _saving = false;
  String _errorMsg = '';

  final _siteCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _totpCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _tagsCtrl = TextEditingController();

  final _cardholderCtrl = TextEditingController();
  final _cardNumberCtrl = TextEditingController();
  final _cardExpiryCtrl = TextEditingController();
  final _cardCvvCtrl = TextEditingController();
  final _cardPinCtrl = TextEditingController();

  final _secureNoteCtrl = TextEditingController();
  final _sshPubCtrl = TextEditingController();
  final _sshPrivCtrl = TextEditingController();
  final _sshFpCtrl = TextEditingController();

  final List<_EditableCustomField> _customFields = <_EditableCustomField>[];
  final List<VaultAttachment> _attachments = <VaultAttachment>[];
  final List<String> _decryptedHistory = <String>[];
  String _cardBrand = '';

  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    _entryType = e?.type ?? widget.defaultType;
    _categoryCanonical = CategoryHelper.canonicalize(
      e?.category ?? (_entryType == 'card' ? 'Finans' : 'Diğer'),
    );
    if (_categoryCanonical.isEmpty) _categoryCanonical = 'Diğer';
    _fav = e?.fav ?? false;
    _reprompt = e?.reprompt ?? false;

    if (e != null) {
      _siteCtrl.text = e.site;
      _userCtrl.text = e.username;
      _urlCtrl.text = e.url;
      _notesCtrl.text = e.notes;
      _tagsCtrl.text = e.tags.join(', ');
      _cardholderCtrl.text = e.cardholderName;
      _cardExpiryCtrl.text = e.cardExpiry;
      _cardBrand = e.cardBrand;
      _sshPubCtrl.text = e.sshPublicKey;
      _sshFpCtrl.text = e.sshFingerprint;
      unawaited(_hydrateSecrets(e));
    }
  }

  Future<void> _hydrateSecrets(VaultEntry e) async {
    final c = widget.controller;
    final pw = await c.revealSecret(e.password);
    final totp = await c.revealSecret(e.totp);
    final cardNum = await c.revealSecret(e.cardNumber);
    final cardCvv = await c.revealSecret(e.cardCvv);
    final cardPin = await c.revealSecret(e.cardPin);
    final secNote = await c.revealSecret(e.secureNote);
    final sshPriv = await c.revealSecret(e.sshPrivateKey);

    final cfWidgets = <_EditableCustomField>[];
    for (final cf in e.customFields) {
      final val = cf.hidden
          ? await c.revealSecret(cf.value)
          : cf.value.toString();
      cfWidgets.add(
        _EditableCustomField(
          labelController: TextEditingController(text: cf.label),
          valueController: TextEditingController(text: val),
          hidden: cf.hidden,
        ),
      );
    }

    final hist = <String>[];
    for (final h in e.history) {
      final hp = await c.revealSecret(h.password);
      if (hp.isNotEmpty) hist.add(hp);
    }

    if (!mounted) {
      for (final cf in cfWidgets) {
        cf.dispose();
      }
      return;
    }

    setState(() {
      _passwordCtrl.text = pw;
      _totpCtrl.text = totp;
      if (cardNum.isNotEmpty) {
        final fmt = CardFormatter.formatCardNumber(cardNum);
        _cardNumberCtrl.text = fmt.formatted;
        _cardBrand = fmt.brandInfo?.brand ?? e.cardBrand;
      }
      _cardCvvCtrl.text = cardCvv;
      _cardPinCtrl.text = cardPin;
      _secureNoteCtrl.text = secNote;
      _sshPrivCtrl.text = sshPriv;
      _customFields.addAll(cfWidgets);
      _attachments.addAll(e.attachments);
      _decryptedHistory.addAll(hist);
    });
  }

  @override
  void dispose() {
    _siteCtrl.dispose();
    _userCtrl.dispose();
    _passwordCtrl.dispose();
    _urlCtrl.dispose();
    _totpCtrl.dispose();
    _notesCtrl.dispose();
    _tagsCtrl.dispose();
    _cardholderCtrl.dispose();
    _cardNumberCtrl.dispose();
    _cardExpiryCtrl.dispose();
    _cardCvvCtrl.dispose();
    _cardPinCtrl.dispose();
    _secureNoteCtrl.dispose();
    _sshPubCtrl.dispose();
    _sshPrivCtrl.dispose();
    _sshFpCtrl.dispose();
    for (final cf in _customFields) {
      cf.dispose();
    }
    _attachments.clear();
    super.dispose();
  }

  int _currentVaultAttachmentBytes() {
    final excludeId = widget.entry?.id;
    final other = AttachmentService.computeVaultAttachmentBytes(
      widget.controller.entries.map((e) => e.toMap()),
      excludeEntryId: (excludeId != null && excludeId.isNotEmpty)
          ? excludeId
          : null,
    );
    final mine = _attachments.fold<int>(0, (sum, a) => sum + a.size);
    return other + mine;
  }

  Future<void> _pickAndAddAttachment() async {
    final t = widget.i18n.t;
    if (_attachments.length >= AttachmentService.maxAttachmentsPerEntry) {
      FuinToastHost.show(context, t('attMaxPerEntryErr'));
      return;
    }
    final picked = await FuinNativeBridge.pickFile();
    if (!mounted || picked == null) return;
    final rawBytes = picked.resolvedBytes;
    try {
      if (rawBytes.isEmpty) {
        FuinToastHost.show(context, t('attEmptyErr'));
        return;
      }
      if (rawBytes.length > AttachmentService.maxAttachmentBytes) {
        FuinToastHost.show(context, t('attTooLargeErr'));
        return;
      }
      if (_currentVaultAttachmentBytes() + rawBytes.length >
          AttachmentService.maxVaultAttachmentBytes) {
        FuinToastHost.show(context, t('attVaultQuotaErr'));
        return;
      }
      final att = await AttachmentService.buildFromBytes(picked.name, rawBytes);
      final protectedAtt = await widget.controller.protectAttachment(att);
      if (!mounted) return;
      setState(() => _attachments.add(protectedAtt));
    } on AttachmentException catch (e) {
      if (!mounted) return;
      final msg = switch (e.code) {
        'too_large' => t('attTooLargeErr'),
        'empty' => t('attEmptyErr'),
        _ => t('attPickFailedToast'),
      };
      FuinToastHost.show(context, msg);
    } catch (_) {
      if (!mounted) return;
      FuinToastHost.show(context, t('attPickFailedToast'));
    } finally {
      FuinCrypto.zeroize(rawBytes);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final site = _siteCtrl.text.trim();
    if (site.isEmpty) {
      setState(() => _errorMsg = widget.i18n.t('editSiteRequiredErr'));
      return;
    }

    setState(() {
      _saving = true;
      _errorMsg = '';
    });

    final rawCardDigits = _cardNumberCtrl.text.replaceAll(RegExp(r'\D'), '');
    final cardInfo = CardFormatter.detectBrand(rawCardDigits);
    final lastFour = rawCardDigits.length >= 4
        ? rawCardDigits.substring(rawCardDigits.length - 4)
        : rawCardDigits;

    final tags = _tagsCtrl.text
        .split(RegExp(r'[,;]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final cfList = <VaultCustomField>[];
    for (final f in _customFields) {
      final lbl = f.labelController.text.trim();
      if (lbl.isEmpty) continue;
      cfList.add(
        VaultCustomField(
          label: lbl,
          value: f.valueController.text,
          hidden: f.hidden,
        ),
      );
    }

    final existing = widget.entry;
    final entryToSave = VaultEntry(
      id: existing?.id ?? '',
      type: _entryType,
      site: site,
      username: _entryType == 'login' ? _userCtrl.text.trim() : '',
      password: _entryType == 'login' ? _passwordCtrl.text : '',
      url: _entryType == 'login' ? _urlCtrl.text.trim() : '',
      totp: _entryType == 'login' ? _totpCtrl.text.trim() : '',
      category: CategoryHelper.canonicalize(_categoryCanonical),
      notes: _notesCtrl.text.trim(),
      fav: _fav,
      reprompt: _reprompt,
      created: existing?.created ?? 0,
      cardholderName: _entryType == 'card' ? _cardholderCtrl.text.trim() : '',
      cardNumber: _entryType == 'card' ? rawCardDigits : '',
      cardLastFour: _entryType == 'card' ? lastFour : '',
      cardBrand: _entryType == 'card' ? (cardInfo?.brand ?? _cardBrand) : '',
      cardExpiry: _entryType == 'card' ? _cardExpiryCtrl.text.trim() : '',
      cardCvv: _entryType == 'card' ? _cardCvvCtrl.text.trim() : '',
      cardPin: _entryType == 'card' ? _cardPinCtrl.text.trim() : '',
      secureNote: _entryType == 'note' ? _secureNoteCtrl.text : '',
      sshKeyType: _entryType == 'ssh_key'
          ? (existing?.sshKeyType.isNotEmpty == true
              ? existing!.sshKeyType
              : 'ed25519')
          : '',
      sshPublicKey: _entryType == 'ssh_key' ? _sshPubCtrl.text.trim() : '',
      sshPrivateKey: _entryType == 'ssh_key' ? _sshPrivCtrl.text.trim() : '',
      sshFingerprint: _entryType == 'ssh_key' ? _sshFpCtrl.text.trim() : '',
      tags: tags,
      customFields: cfList,
      attachments: List<VaultAttachment>.from(_attachments),
      history: existing?.history ?? const <VaultPasswordHistoryItem>[],
      extra: existing?.extra ?? const <String, dynamic>{},
    );

    final ok = await widget.controller.saveEntry(entryToSave);
    if (!mounted) return;

    if (ok) {
      FuinToastHost.show(context, widget.i18n.t('toastSaved'));
      widget.onClose();
    } else {
      setState(() {
        _saving = false;
        _errorMsg = widget.i18n.t('toastSaveFailed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final t = widget.i18n.t;
    final isEdit = widget.entry != null;
    final strength = PasswordGenerator.calculateStrength(_passwordCtrl.text);

    return FuinSheetFrame(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                t(isEdit ? 'editModalTitleEdit' : 'editModalTitleNew'),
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
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Single-row compact Entry Type selector
            Row(
              children: <Widget>[
                for (final pair in <(String, String)>[
                  ('login', t('typeLogin')),
                  ('card', t('typeCard')),
                  ('note', t('typeNote')),
                  ('ssh_key', t('typeSshKey')),
                ])
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => setState(() => _entryType = pair.$1),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          decoration: BoxDecoration(
                            color: _entryType == pair.$1
                                ? colors.accentTint
                                : colors.paper,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: _entryType == pair.$1
                                  ? colors.accent
                                  : colors.border,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            pair.$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _entryType == pair.$1
                                  ? colors.accent
                                  : colors.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),

            _FuinField(
              label: t('fieldSite'),
              lang: widget.i18n.lang,
              controller: _siteCtrl,
              hint: t('fieldSitePh'),
            ),

            if (_entryType == 'login') ...<Widget>[
              _FuinField(
                label: t('fieldUser'),
                lang: widget.i18n.lang,
                controller: _userCtrl,
                hint: t('fieldUserPh'),
              ),
              _buildPasswordField(colors, t, strength),
              _FuinField(
                label: t('fieldUrl'),
                lang: widget.i18n.lang,
                controller: _urlCtrl,
                hint: t('fieldUrlPh'),
                keyboardType: TextInputType.url,
              ),
              _FuinField(
                label: t('fieldTotp'),
                lang: widget.i18n.lang,
                controller: _totpCtrl,
                hint: t('fieldTotpPh'),
                monospace: true,
                suffixIcon: IconButton(
                  key: const Key('entry_edit_totp_qr_btn'),
                  tooltip: t('totpScanQrTooltip'),
                  onPressed: () async {
                    final scanned = await FuinNativeBridge.scanQr(
                      title: t('totpScanQrTooltip'),
                      hint: t('fieldTotpPh'),
                    );
                    if (!mounted || scanned == null || scanned.trim().isEmpty) {
                      return;
                    }
                    setState(() => _totpCtrl.text = scanned.trim());
                  },
                  icon: Icon(
                    Icons.qr_code_scanner,
                    size: 18,
                    color: colors.accent,
                  ),
                ),
              ),
            ],

            if (_entryType == 'card') ...<Widget>[
              _FuinField(
                label: t('fieldCardholder'),
                lang: widget.i18n.lang,
                controller: _cardholderCtrl,
              ),
              _FuinField(
                label: _cardBrand.isNotEmpty && _cardBrand != 'generic'
                    ? '${widget.i18n.upper('fieldCardNumber')} · ${_cardBrand.toUpperCase()}'
                    : widget.i18n.upper('fieldCardNumber'),
                lang: widget.i18n.lang,
                uppercase: false,
                controller: _cardNumberCtrl,
                keyboardType: TextInputType.number,
                monospace: true,
                onChanged: (String val) {
                  final fmt = CardFormatter.formatCardNumber(val);
                  if (fmt.formatted != _cardNumberCtrl.text) {
                    _cardNumberCtrl.value = TextEditingValue(
                      text: fmt.formatted,
                      selection: TextSelection.collapsed(
                        offset: fmt.formatted.length,
                      ),
                    );
                  }
                  setState(() {
                    _cardBrand = fmt.brandInfo?.brand ?? '';
                  });
                },
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _FuinField(
                      label: t('fieldCardExpiry'),
                      lang: widget.i18n.lang,
                      controller: _cardExpiryCtrl,
                      keyboardType: TextInputType.number,
                      monospace: true,
                      onChanged: (String val) {
                        final fmt = CardFormatter.formatExpiry(val);
                        if (fmt != _cardExpiryCtrl.text) {
                          _cardExpiryCtrl.value = TextEditingValue(
                            text: fmt,
                            selection:
                                TextSelection.collapsed(offset: fmt.length),
                          );
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _FuinField(
                      label: t('fieldCardCvv'),
                      lang: widget.i18n.lang,
                      controller: _cardCvvCtrl,
                      keyboardType: TextInputType.number,
                      monospace: true,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _FuinField(
                      label: t('fieldCardPin'),
                      lang: widget.i18n.lang,
                      controller: _cardPinCtrl,
                      keyboardType: TextInputType.number,
                      monospace: true,
                    ),
                  ),
                ],
              ),
            ],

            if (_entryType == 'note')
              _FuinField(
                label: t('fieldSecureNote'),
                lang: widget.i18n.lang,
                controller: _secureNoteCtrl,
                maxLines: 5,
                monospace: true,
              ),

            if (_entryType == 'ssh_key') ...<Widget>[
              OutlinedButton.icon(
                key: const Key('entry_edit_ssh_generate_btn'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(40),
                  foregroundColor: colors.accent,
                  backgroundColor: colors.accentTint,
                  side: BorderSide(
                    color: colors.accent.withValues(alpha: 0.45),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                onPressed: () async {
                  final rawComment = _siteCtrl.text.trim();
                  final generated = await SshKeyService.generateEd25519(
                    comment: rawComment.isNotEmpty ? rawComment : 'fuin',
                  );
                  if (!context.mounted) return;
                  setState(() {
                    _sshFpCtrl.text = generated.fingerprint;
                    _sshPubCtrl.text = generated.publicKey;
                    _sshPrivCtrl.text = generated.privateKeyPem;
                  });
                  FuinToastHost.show(context, t('sshGeneratedToast'));
                },
                icon: const Icon(Icons.vpn_key_outlined, size: 17),
                label: Text(t('sshGenerateBtn')),
              ),
              const SizedBox(height: 12),
              _FuinField(
                label: t('fieldSshFingerprint'),
                lang: widget.i18n.lang,
                controller: _sshFpCtrl,
                monospace: true,
              ),
              _FuinField(
                label: t('fieldSshPublic'),
                lang: widget.i18n.lang,
                controller: _sshPubCtrl,
                maxLines: 2,
                monospace: true,
              ),
              _FuinField(
                label: t('fieldSshPrivate'),
                lang: widget.i18n.lang,
                controller: _sshPrivCtrl,
                maxLines: 4,
                monospace: true,
              ),
            ],

            // Category chips
            Text(
              widget.i18n.upper('fieldCategory'),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
                color: colors.muted,
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  for (final def in CategoryHelper.standardCategories)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(t(def.key)),
                        selected: CategoryHelper.isSameCategory(
                          _categoryCanonical,
                          def.canonical,
                        ),
                        selectedColor: colors.accentTint,
                        backgroundColor: colors.paper,
                        side: BorderSide(
                          color: CategoryHelper.isSameCategory(
                            _categoryCanonical,
                            def.canonical,
                          )
                              ? colors.accent
                              : colors.border,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          color: CategoryHelper.isSameCategory(
                            _categoryCanonical,
                            def.canonical,
                          )
                              ? colors.accent
                              : colors.text,
                        ),
                        showCheckmark: false,
                        onSelected: (_) =>
                            setState(() => _categoryCanonical = def.canonical),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            _FuinField(
              label: t('fieldTags'),
              lang: widget.i18n.lang,
              controller: _tagsCtrl,
              hint: t('fieldTagsPh'),
            ),
            _FuinField(
              label: t('fieldNotes'),
              lang: widget.i18n.lang,
              controller: _notesCtrl,
              hint: t('fieldNotesPh'),
              maxLines: 3,
            ),

            // Custom fields
            Row(
              children: <Widget>[
                Text(
                  widget.i18n.upper('fieldCustomFields'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                    color: colors.muted,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => setState(() {
                    _customFields.add(
                      _EditableCustomField(
                        labelController: TextEditingController(),
                        valueController: TextEditingController(),
                        hidden: false,
                      ),
                    );
                  }),
                  icon: Icon(Icons.add, size: 16, color: colors.accent),
                  label: Text(
                    t('cfAddBtn'),
                    style: TextStyle(fontSize: 12, color: colors.accent),
                  ),
                ),
              ],
            ),
            for (var i = 0; i < _customFields.length; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colors.paper,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            controller: _customFields[i].labelController,
                            style: TextStyle(color: colors.text, fontSize: 13),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: t('cfLabelPh'),
                              hintStyle: TextStyle(color: colors.placeholder),
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: t('cfHiddenLabel'),
                          onPressed: () => setState(
                            () => _customFields[i].hidden =
                                !_customFields[i].hidden,
                          ),
                          icon: Icon(
                            _customFields[i].hidden
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            size: 16,
                            color: _customFields[i].hidden
                                ? colors.accent
                                : colors.muted,
                          ),
                        ),
                        IconButton(
                          tooltip: t('btnDelete'),
                          onPressed: () => setState(() {
                            final removed = _customFields.removeAt(i);
                            removed.dispose();
                          }),
                          icon: Icon(Icons.delete_outline,
                              size: 16, color: colors.red),
                        ),
                      ],
                    ),
                    Divider(height: 8, color: colors.border),
                    TextField(
                      controller: _customFields[i].valueController,
                      obscureText: _customFields[i].hidden,
                      style: FuinTypography.mono(
                        fontSize: 13,
                        color: colors.text,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: t('cfValuePh'),
                        hintStyle: TextStyle(color: colors.placeholder),
                        border: InputBorder.none,
                      ),
                    ),
                  ],
                ),
              ),

            // Encrypted File Attachments (512 KB/file, max 5/entry, 8 MB/vault)
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        widget.i18n.upper('fieldAttachments'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                          color: colors.muted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        t('attQuotaLabel', <String, String>{
                          'used': AttachmentService.formatSize(
                            _currentVaultAttachmentBytes(),
                          ),
                        }),
                        style: FuinTypography.mono(
                          fontSize: 10.5,
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: _attachments.length >=
                          AttachmentService.maxAttachmentsPerEntry
                      ? null
                      : _pickAndAddAttachment,
                  icon: Icon(Icons.attach_file, size: 15, color: colors.accent),
                  label: Text(
                    t('btnAddAttachment'),
                    style: TextStyle(fontSize: 12, color: colors.accent),
                  ),
                ),
              ],
            ),
            for (var i = 0; i < _attachments.length; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: colors.paper,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.insert_drive_file_outlined,
                      size: 16,
                      color: colors.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            _attachments[i].name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: colors.text, fontSize: 13),
                          ),
                          Text(
                            AttachmentService.formatSize(_attachments[i].size),
                            style: FuinTypography.mono(
                              fontSize: 11,
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: t('btnDelete'),
                      onPressed: () =>
                          setState(() => _attachments.removeAt(i)),
                      icon: Icon(
                        Icons.delete_outline,
                        size: 16,
                        color: colors.red,
                      ),
                    ),
                  ],
                ),
              ),

            // Reprompt switch
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Material(
                color: colors.paper,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                  side: BorderSide(color: colors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: _reprompt,
                    activeTrackColor: colors.accent,
                    title: Text(
                      t('repromptLabel'),
                      style: TextStyle(fontSize: 13, color: colors.text),
                    ),
                    onChanged: (bool val) => setState(() => _reprompt = val),
                  ),
                ),
              ),
            ),

            if (_decryptedHistory.isNotEmpty) ...<Widget>[
              const SizedBox(height: 14),
              Text(
                widget.i18n.upper('passwordHistoryTitle'),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                  color: colors.muted,
                ),
              ),
              const SizedBox(height: 6),
              for (final oldPw in _decryptedHistory)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    oldPw,
                    style: FuinTypography.mono(fontSize: 12, color: colors.muted),
                  ),
                ),
            ],

            if (_errorMsg.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                _errorMsg,
                style: TextStyle(fontSize: 12.5, color: colors.red),
              ),
            ],
          ],
        ),
      ),
      footer: Row(
        children: <Widget>[
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                foregroundColor: colors.text,
                backgroundColor: colors.card,
                side: BorderSide(color: colors.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: _saving ? null : widget.onClose,
              child: Text(t('btnCancel')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              key: const Key('edit_sheet_save_btn'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                backgroundColor: colors.accent,
                foregroundColor: colors.bg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: _saving ? null : _save,
              child: Text(_saving ? '...' : t('btnSave')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPasswordField(
    FuinColors colors,
    String Function(String) t,
    PasswordStrengthResult strength,
  ) {
    final segColor = strength.score == 0
        ? colors.red
        : (strength.score == 1
            ? colors.amber
            : (strength.score >= 3 ? colors.accent : colors.accent2));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          widget.i18n.upper('fieldPassword'),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
            color: colors.muted,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('edit_sheet_password_field'),
          controller: _passwordCtrl,
          obscureText: !_showPassword,
          onChanged: (_) => setState(() {}),
          style: FuinTypography.mono(fontSize: 14, color: colors.text),
          decoration: InputDecoration(
            hintText: t('fieldPasswordPh'),
            hintStyle: TextStyle(color: colors.placeholder),
            filled: true,
            fillColor: colors.paper,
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
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                IconButton(
                  tooltip: t(_showPassword ? 'btnHide' : 'btnShow'),
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword),
                  icon: Icon(
                    _showPassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 18,
                    color: colors.muted,
                  ),
                ),
                IconButton(
                  tooltip: t('genTitle'),
                  onPressed: () async {
                    final generated = await showGeneratorSheet(
                      context: context,
                      controller: widget.controller,
                      i18n: widget.i18n,
                      allowApply: true,
                    );
                    if (generated != null && generated.isNotEmpty && mounted) {
                      setState(() {
                        _passwordCtrl.text = generated;
                        _showPassword = true;
                      });
                    }
                  },
                  icon: Icon(Icons.auto_fix_high,
                      size: 18, color: colors.accent),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            for (var i = 0; i < 5; i++)
              Expanded(
                child: Container(
                  height: 3,
                  margin: EdgeInsets.only(right: i < 4 ? 4 : 0),
                  decoration: BoxDecoration(
                    color: _passwordCtrl.text.isNotEmpty && i <= strength.score
                        ? segColor
                        : colors.border,
                    borderRadius: BorderRadius.circular(1.5),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _FuinField extends StatelessWidget {
  const _FuinField({
    required this.label,
    required this.lang,
    required this.controller,
    this.hint,
    this.maxLines = 1,
    this.keyboardType,
    this.monospace = false,
    this.uppercase = true,
    this.onChanged,
    this.suffixIcon,
  });

  final String label;
  final FuinLang lang;
  final TextEditingController controller;
  final String? hint;
  final int maxLines;
  final TextInputType? keyboardType;
  final bool monospace;
  final bool uppercase;
  final ValueChanged<String>? onChanged;
  final Widget? suffixIcon;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          uppercase ? fuinUpperCase(label, lang) : label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
            color: colors.muted,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          maxLines: maxLines,
          keyboardType: keyboardType,
          onChanged: onChanged,
          style: monospace
              ? FuinTypography.mono(fontSize: 13.5, color: colors.text)
              : TextStyle(fontSize: 14, color: colors.text),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: colors.placeholder),
            suffixIcon: suffixIcon,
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
              borderSide: BorderSide(color: colors.accent),
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}
