import 'package:material_ui/material_ui.dart';

import '../../i18n/fuin_i18n.dart';
import '../../motion/fuin_motion.dart';
import '../../services/password_generator.dart';
import '../../state/vault_controller.dart';
import '../../theme/fuin_theme.dart';
import '../widgets/fuin_toast.dart';
import '../widgets/syntax_password_text.dart';

Future<String?> showGeneratorSheet({
  required BuildContext context,
  required FuinVaultController controller,
  required FuinI18nController i18n,
  bool allowApply = false,
}) {
  return showFuinBottomSheet<String>(
    context: context,
    heightFactor: FuinMotion.sheetHeightFactor,
    builder: (BuildContext sheetCtx) => _GeneratorSheetBody(
      controller: controller,
      i18n: i18n,
      allowApply: allowApply,
      onClose: ([String? result]) => Navigator.of(sheetCtx).pop(result),
    ),
  );
}

class _GeneratorSheetBody extends StatefulWidget {
  const _GeneratorSheetBody({
    required this.controller,
    required this.i18n,
    required this.allowApply,
    required this.onClose,
  });

  final FuinVaultController controller;
  final FuinI18nController i18n;
  final bool allowApply;
  final void Function([String? result]) onClose;

  @override
  State<_GeneratorSheetBody> createState() => _GeneratorSheetBodyState();
}

class _GeneratorSheetBodyState extends State<_GeneratorSheetBody>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spinController;

  int _length = 16;
  bool _upper = true;
  bool _lower = true;
  bool _digits = true;
  bool _symbols = true;
  bool _excludeSimilar = true;

  late PasswordGenerationResult _result;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _result = PasswordGenerator.generate(length: _length);
  }

  @override
  void dispose() {
    _spinController.dispose();
    super.dispose();
  }

  void _regenerate({bool animate = true}) {
    final next = PasswordGenerator.generate(
      length: _length,
      includeUpper: _upper,
      includeLower: _lower,
      includeDigits: _digits,
      includeSymbols: _symbols,
      excludeSimilar: _excludeSimilar,
    );
    setState(() => _result = next);
    if (animate && !FuinMotion.isReducedMotion(context)) {
      _spinController.forward(from: 0.0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final t = widget.i18n.t;
    final isTr = widget.i18n.lang == FuinLang.tr;
    final s = _result.strength;
    final tierColor = s.score == 0
        ? colors.red
        : (s.score == 1
            ? colors.amber
            : (s.score >= 3 ? colors.accent : colors.accent2));
    final tierKey = switch (s.level) {
      PasswordStrengthLevel.veryWeak => 'strengthVeryWeak',
      PasswordStrengthLevel.weak => 'strengthWeak',
      PasswordStrengthLevel.medium => 'strengthMedium',
      PasswordStrengthLevel.strong => 'strengthStrong',
      PasswordStrengthLevel.veryStrong => 'strengthVeryStrong',
    };

    return FuinSheetFrame(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                t('genTitle'),
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                  color: colors.text,
                ),
              ),
            ),
            IconButton(
              tooltip: t('btnClose'),
              onPressed: () => widget.onClose(),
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
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.paper,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.border),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: SyntaxPasswordText(
                      value: _result.password,
                      fontSize: 16,
                      maxLines: 3,
                      selectable: true,
                    ),
                  ),
                  IconButton(
                    tooltip: t('genCopy'),
                    onPressed: () async {
                      if (_result.password.isEmpty) return;
                      await widget.controller.clipboard
                          .copySecret(_result.password);
                      if (!context.mounted) return;
                      FuinToastHost.show(
                        context,
                        t('toastCopied45s', <String, String>{
                          'label': t('fieldPassword'),
                        }),
                      );
                    },
                    icon: Icon(Icons.copy_outlined,
                        size: 18, color: colors.accent),
                  ),
                  IconButton(
                    tooltip: t('genTitle'),
                    onPressed: _regenerate,
                    icon: RotationTransition(
                      turns: CurvedAnimation(
                        parent: _spinController,
                        curve: FuinMotion.enterCurve,
                      ),
                      child: Icon(Icons.refresh, size: 20, color: colors.text),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: s.percent / 100.0,
                minHeight: 5,
                backgroundColor: colors.border,
                valueColor: AlwaysStoppedAnimation<Color>(tierColor),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Text(
                  t(tierKey),
                  style: FuinTypography.mono(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: tierColor,
                  ),
                ),
                const Spacer(),
                Text(
                  '${s.entropy.round()} bits · ${isTr ? s.crackTimeTr : s.crackTimeEn}',
                  style: FuinTypography.mono(fontSize: 11, color: colors.muted),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.paper,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text(
                        t('genLength'),
                        style: TextStyle(fontSize: 13.5, color: colors.text),
                      ),
                      const Spacer(),
                      Text(
                        '$_length',
                        style: FuinTypography.mono(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: colors.accent,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: _length.toDouble(),
                    min: 8,
                    max: 64,
                    divisions: 56,
                    activeColor: colors.accent,
                    inactiveColor: colors.border,
                    onChanged: (double v) {
                      _length = v.round();
                      _regenerate(animate: false);
                    },
                  ),
                  _OptionToggle(
                    label: t('genUpper'),
                    value: _upper,
                    onChanged: (bool v) {
                      _upper = v;
                      _regenerate(animate: false);
                    },
                  ),
                  _OptionToggle(
                    label: t('genLower'),
                    value: _lower,
                    onChanged: (bool v) {
                      _lower = v;
                      _regenerate(animate: false);
                    },
                  ),
                  _OptionToggle(
                    label: t('genDigits'),
                    value: _digits,
                    onChanged: (bool v) {
                      _digits = v;
                      _regenerate(animate: false);
                    },
                  ),
                  _OptionToggle(
                    label: t('genSymbols'),
                    value: _symbols,
                    onChanged: (bool v) {
                      _symbols = v;
                      _regenerate(animate: false);
                    },
                  ),
                  _OptionToggle(
                    label: t('genExcludeSimilar'),
                    value: _excludeSimilar,
                    onChanged: (bool v) {
                      _excludeSimilar = v;
                      _regenerate(animate: false);
                    },
                  ),
                ],
              ),
            ),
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
              onPressed: () async {
                if (_result.password.isEmpty) return;
                await widget.controller.clipboard.copySecret(_result.password);
                if (!context.mounted) return;
                FuinToastHost.show(
                  context,
                  t('toastCopied45s', <String, String>{
                    'label': t('fieldPassword'),
                  }),
                );
              },
              child: Text(t('genCopy')),
            ),
          ),
          if (widget.allowApply) ...<Widget>[
            const SizedBox(width: 10),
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
                onPressed: () => widget.onClose(_result.password),
                child: Text(t('genApply')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _OptionToggle extends StatelessWidget {
  const _OptionToggle({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    return SwitchListTile.adaptive(
      dense: true,
      contentPadding: EdgeInsets.zero,
      activeTrackColor: colors.accent,
      title: Text(label, style: TextStyle(fontSize: 13, color: colors.text)),
      value: value,
      onChanged: onChanged,
    );
  }
}
