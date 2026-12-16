import 'package:material_ui/material_ui.dart';

import '../../i18n/fuin_i18n.dart';
import '../../models/vault_entry.dart';
import '../../motion/fuin_motion.dart';
import '../../services/breach_service.dart';
import '../../state/vault_controller.dart';
import '../../theme/fuin_theme.dart';

Future<void> showHealthSheet({
  required BuildContext context,
  required FuinVaultController controller,
  required FuinI18nController i18n,
  required Future<void> Function(VaultEntry entry) onOpenEdit,
}) {
  return showFuinBottomSheet<void>(
    context: context,
    heightFactor: FuinMotion.sheetHeightFactor,
    builder: (BuildContext sheetCtx) => _HealthSheetBody(
      controller: controller,
      i18n: i18n,
      onOpenEdit: onOpenEdit,
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
}

class _HealthSheetBody extends StatefulWidget {
  const _HealthSheetBody({
    required this.controller,
    required this.i18n,
    required this.onOpenEdit,
    required this.onClose,
  });

  final FuinVaultController controller;
  final FuinI18nController i18n;
  final Future<void> Function(VaultEntry entry) onOpenEdit;
  final VoidCallback onClose;

  @override
  State<_HealthSheetBody> createState() => _HealthSheetBodyState();
}

class _HealthSheetBodyState extends State<_HealthSheetBody> {
  bool _scanning = false;
  int _scanSession = 0;
  int _scanCurrent = 0;
  int _scanTotal = 0;
  String _scanSite = '';
  BreachScanSummary? _scanSummary;

  @override
  void dispose() {
    _scanSession += 1;
    super.dispose();
  }

  Future<void> _startBreachScan() async {
    final sessionId = ++_scanSession;
    final candidates = widget.controller.entries
        .where((e) => !e.isDeleted && e.isLogin)
        .toList();

    setState(() {
      _scanning = true;
      _scanSummary = null;
      _scanCurrent = 0;
      _scanTotal = candidates.length;
      _scanSite = '';
    });

    final breached = <BreachScanEntry>[];
    var clean = 0;
    var errors = 0;

    for (var i = 0; i < candidates.length; i++) {
      if (!mounted || _scanSession != sessionId) return;
      final entry = candidates[i];
      final rawPw = await widget.controller.revealSecret(entry.password);
      if (rawPw.isEmpty) continue;

      if (!mounted || _scanSession != sessionId) return;
      setState(() {
        _scanCurrent = i + 1;
        _scanTotal = candidates.length;
        _scanSite = entry.site.isNotEmpty ? entry.site : '—';
      });

      final count = await BreachCheckService.checkPasswordPwned(rawPw);
      if (!mounted || _scanSession != sessionId) return;

      if (count > 0) {
        breached.add(BreachScanEntry(entry: entry, count: count));
      } else if (count == 0) {
        clean++;
      } else {
        errors++;
      }
    }

    if (!mounted || _scanSession != sessionId) return;
    breached.sort((a, b) => b.count.compareTo(a.count));
    setState(() {
      _scanning = false;
      _scanSummary = BreachScanSummary(
        breached: breached,
        cleanCount: clean,
        errorCount: errors,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final t = widget.i18n.t;
    final metrics = widget.controller.healthMetrics;
    final scoreColor = metrics.score >= 80
        ? colors.accent
        : (metrics.score >= 50 ? colors.amber : colors.red);
    final progressRatio =
        _scanTotal > 0 ? (_scanCurrent / _scanTotal).clamp(0.0, 1.0) : 0.0;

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
                    t('healthTitle'),
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: colors.text,
                    ),
                  ),
                  Text(
                    t('healthSub'),
                    style: TextStyle(fontSize: 12, color: colors.muted),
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
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.paper,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.border),
              ),
              child: Row(
                children: <Widget>[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        t('healthScoreLabel'),
                        style: TextStyle(fontSize: 12, color: colors.muted),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${metrics.score}%',
                        style: FuinTypography.mono(
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          color: scoreColor,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: metrics.uniqueIssueCount == 0
                          ? colors.accentTint
                          : colors.amberTint,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: metrics.uniqueIssueCount == 0
                            ? colors.accent
                            : colors.amber,
                      ),
                    ),
                    child: Text(
                      t('healthIssuesFound', <String, String>{
                        'n': '${metrics.uniqueIssueCount}',
                      }),
                      style: FuinTypography.mono(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: metrics.uniqueIssueCount == 0
                            ? colors.accent
                            : colors.amber,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Opt-in k-Anonymity Data Breach Check Card
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.security_outlined,
                        size: 18,
                        color: colors.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          t('hibpTitle'),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: colors.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    t('hibpDesc'),
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: colors.muted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_scanning) ...<Widget>[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: progressRatio,
                        minHeight: 5,
                        backgroundColor: colors.paper,
                        color: colors.accent,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      t('hibpScanning', <String, String>{
                        'cur': '$_scanCurrent',
                        'total': '$_scanTotal',
                        'site': _scanSite,
                      }),
                      style: FuinTypography.mono(
                        fontSize: 11.5,
                        color: colors.muted,
                      ),
                    ),
                  ] else
                    OutlinedButton.icon(
                      key: const Key('health_run_breach_btn'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(42),
                        foregroundColor: colors.accent,
                        backgroundColor: colors.paper,
                        side: BorderSide(color: colors.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      onPressed: _startBreachScan,
                      icon: const Icon(Icons.radar, size: 17),
                      label: Text(t('hibpStartBtn')),
                    ),
                  if (_scanSummary != null) ...<Widget>[
                    const SizedBox(height: 12),
                    if (_scanSummary!.breached.isNotEmpty) ...<Widget>[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.redTint,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: colors.red.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          t('hibpBreachedWarning', <String, String>{
                            'n': '${_scanSummary!.breached.length}',
                          }),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: colors.red,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final item in _scanSummary!.breached)
                        _HealthEntryTile(
                          entry: item.entry,
                          badgeLabel: t('hibpBreachedCount', <String, String>{
                            'n': '${item.count}',
                          }),
                          badgeColor: colors.red,
                          badgeTint: colors.redTint,
                          subtitle: item.entry.username,
                          onTap: () async {
                            widget.onClose();
                            await widget.onOpenEdit(item.entry);
                          },
                        ),
                    ] else if (_scanSummary!.errorCount == 0)
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.accentTint,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: colors.accent.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          t('hibpAllClean'),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: colors.accent,
                          ),
                        ),
                      ),
                    if (_scanSummary!.errorCount > 0) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        t('hibpScanErrors', <String, String>{
                          'n': '${_scanSummary!.errorCount}',
                        }),
                        style: TextStyle(fontSize: 11.5, color: colors.amber),
                      ),
                    ],
                  ],
                ],
              ),
            ),

            const SizedBox(height: 14),
            if (metrics.uniqueIssueCount == 0)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: colors.card,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(Icons.verified_outlined, color: colors.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        t('healthAllClear'),
                        style: TextStyle(fontSize: 13.5, color: colors.text),
                      ),
                    ),
                  ],
                ),
              ),
            if (metrics.weakEntries.isNotEmpty) ...<Widget>[
              Text(
                widget.i18n.upper('healthWeakSection'),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                  color: colors.muted,
                ),
              ),
              const SizedBox(height: 8),
              for (final e in metrics.weakEntries)
                _HealthEntryTile(
                  entry: e,
                  badgeLabel: t('healthWeakPill'),
                  badgeColor: colors.red,
                  badgeTint: colors.redTint,
                  subtitle: e.username,
                  onTap: () async {
                    widget.onClose();
                    await widget.onOpenEdit(e);
                  },
                ),
              const SizedBox(height: 14),
            ],
            if (metrics.reusedEntries.isNotEmpty) ...<Widget>[
              Text(
                widget.i18n.upper('healthReusedSection'),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                  color: colors.muted,
                ),
              ),
              const SizedBox(height: 8),
              for (final e in metrics.reusedEntries)
                _HealthEntryTile(
                  entry: e,
                  badgeLabel: t('healthReusedPill'),
                  badgeColor: colors.amber,
                  badgeTint: colors.amberTint,
                  subtitle: t('healthReusedPeers', <String, String>{
                    'peers':
                        (metrics.dupPeersById[e.id] ?? <String>[]).join(', '),
                  }),
                  onTap: () async {
                    widget.onClose();
                    await widget.onOpenEdit(e);
                  },
                ),
            ],
          ],
        ),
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
          onPressed: widget.onClose,
          child: Text(t('btnClose')),
        ),
      ),
    );
  }
}

class _HealthEntryTile extends StatelessWidget {
  const _HealthEntryTile({
    required this.entry,
    required this.badgeLabel,
    required this.badgeColor,
    required this.badgeTint,
    required this.subtitle,
    required this.onTap,
  });

  final VaultEntry entry;
  final String badgeLabel;
  final Color badgeColor;
  final Color badgeTint;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: colors.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        entry.site.isNotEmpty ? entry.site : '—',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: colors.text,
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: colors.muted),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: badgeTint,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: badgeColor.withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    badgeLabel,
                    style: FuinTypography.mono(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: badgeColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
