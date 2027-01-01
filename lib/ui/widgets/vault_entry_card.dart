import 'package:material_ui/material_ui.dart';

import '../../i18n/fuin_i18n.dart';
import '../../models/vault_entry.dart';
import '../../services/category_helper.dart';
import '../../theme/fuin_theme.dart';
import 'syntax_password_text.dart';

class VaultEntryCard extends StatelessWidget {
  const VaultEntryCard({
    super.key,
    required this.entry,
    required this.i18n,
    required this.onTap,
    required this.onCopySecret,
    required this.onCopyPlain,
    this.revealedSecret,
    this.onToggleReveal,
  });

  final VaultEntry entry;
  final FuinI18nController i18n;
  final VoidCallback onTap;
  final Future<void> Function(dynamic encOrPlain, String label) onCopySecret;
  final Future<void> Function(String text, String label) onCopyPlain;
  final String? revealedSecret;
  final VoidCallback? onToggleReveal;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final t = i18n.t;
    final catLabel = CategoryHelper.getLabel(
      entry.category.isNotEmpty
          ? entry.category
          : (entry.isCard ? 'Finans' : 'Diğer'),
      t,
    );
    final isRevealed = revealedSecret != null;

    return Material(
      color: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // Card Header
              Container(
                padding: const EdgeInsets.only(bottom: 10),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: colors.border2)),
                ),
                child: Row(
                  children: <Widget>[
                    _buildTypeEmblem(colors),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Row(
                        children: <Widget>[
                          if (entry.fav) ...<Widget>[
                            Icon(Icons.star, size: 14, color: colors.accent),
                            const SizedBox(width: 4),
                          ],
                          Flexible(
                            child: Text(
                              entry.site.isNotEmpty ? entry.site : '—',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                color: colors.text,
                              ),
                            ),
                          ),
                          if (entry.reprompt) ...<Widget>[
                            const SizedBox(width: 5),
                            Icon(
                              Icons.shield_outlined,
                              size: 13,
                              color: colors.accent,
                            ),
                          ],
                          if (entry.hasHttpWarning) ...<Widget>[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: colors.amberTint,
                                borderRadius: BorderRadius.circular(3),
                                border: Border.all(
                                  color: colors.amber.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Text(
                                'HTTP',
                                style: FuinTypography.mono(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: colors.amber,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      i18n.toUpper(catLabel),
                      style: FuinTypography.mono(
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        color: colors.muted,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),

              if (entry.isCard) _buildCardSummary(colors, t, isRevealed),
              if (entry.isNote) _buildNoteSummary(colors, t, isRevealed),
              if (entry.isSshKey) _buildSshSummary(colors, t, isRevealed),
              if (entry.isPasskey) _buildPasskeySummary(colors, t),
              if (entry.isLogin) _buildLoginSummary(colors, t, isRevealed),

              if (entry.tags.isNotEmpty ||
                  entry.customFields.isNotEmpty ||
                  entry.attachments.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final tag in entry.tags.take(3))
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colors.paper,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: colors.border),
                          ),
                          child: Text(
                            '#$tag',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: colors.accent,
                            ),
                          ),
                        ),
                      if (entry.customFields.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colors.paper,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: colors.border),
                          ),
                          child: Text(
                            '+${entry.customFields.length} ${t('cfBadgeLabel')}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: colors.muted,
                            ),
                          ),
                        ),
                      if (entry.attachments.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colors.paper,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: colors.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.attach_file,
                                size: 12,
                                color: colors.muted,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                '${entry.attachments.length} ${t('attBadgeLabel')}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: colors.muted,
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
        ),
      ),
    );
  }

  Widget _buildTypeEmblem(FuinColors colors) {
    Widget icon;
    if (entry.isCard) {
      icon = Icon(Icons.credit_card, size: 16, color: colors.accent2);
    } else if (entry.isNote) {
      icon = Icon(Icons.description_outlined, size: 16, color: colors.accent);
    } else if (entry.isSshKey) {
      icon = Icon(Icons.terminal, size: 16, color: colors.accent);
    } else if (entry.isPasskey) {
      icon = Icon(Icons.verified_user_outlined, size: 16, color: colors.accent);
    } else {
      final letters = entry.site.trim();
      final monogram = letters.length >= 2
          ? i18n.toUpper(letters.substring(0, 2))
          : (letters.isEmpty ? '?' : i18n.toUpper(letters));
      icon = Text(
        monogram,
        style: FuinTypography.mono(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: colors.accent,
        ),
      );
    }

    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.border),
      ),
      alignment: Alignment.center,
      child: icon,
    );
  }

  Widget _buildLoginSummary(
    FuinColors colors,
    String Function(String) t,
    bool isRevealed,
  ) {
    return Column(
      children: <Widget>[
        if (entry.username.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: <Widget>[
                Flexible(
                  child: Text(
                    t('fieldUser'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: colors.muted),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: () => onCopyPlain(entry.username, t('fieldUser')),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          entry.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: colors.accent,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        Row(
          children: <Widget>[
            Text(
              t('fieldPassword'),
              style: TextStyle(fontSize: 12.5, color: colors.muted),
            ),
            const Spacer(),
            if (onToggleReveal != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: t(isRevealed ? 'btnHide' : 'btnShow'),
                onPressed: onToggleReveal,
                icon: Icon(
                  isRevealed
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 17,
                  color: colors.muted,
                ),
              ),
            InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: () => onCopySecret(entry.password, t('fieldPassword')),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: isRevealed
                    ? SyntaxPasswordText(value: revealedSecret!, fontSize: 13.5)
                    : Text(
                        '••••••••',
                        style: FuinTypography.mono(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: colors.accent,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCardSummary(
    FuinColors colors,
    String Function(String) t,
    bool isRevealed,
  ) {
    final last4 = entry.cardLastFour.isNotEmpty ? entry.cardLastFour : '••••';
    final masked = '•••• •••• •••• $last4';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colors.paper,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: InkWell(
                  onTap: () =>
                      onCopySecret(entry.cardNumber, t('fieldCardNumber')),
                  child: Text(
                    isRevealed ? (revealedSecret ?? masked) : masked,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: FuinTypography.mono(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: colors.text,
                    ),
                  ),
                ),
              ),
              if (entry.cardBrand.isNotEmpty && entry.cardBrand != 'generic')
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    entry.cardBrand.toUpperCase(),
                    style: FuinTypography.mono(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: colors.accent2,
                    ),
                  ),
                ),
              if (onToggleReveal != null)
                InkWell(
                  onTap: onToggleReveal,
                  child: Icon(
                    isRevealed
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 16,
                    color: colors.muted,
                  ),
                ),
            ],
          ),
        ),
        if (entry.cardExpiry.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '${t('fieldCardExpiryShort')}: ${entry.cardExpiry}',
              style: FuinTypography.mono(fontSize: 12, color: colors.muted),
            ),
          ),
      ],
    );
  }

  Widget _buildNoteSummary(
    FuinColors colors,
    String Function(String) t,
    bool isRevealed,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              isRevealed
                  ? (revealedSecret ?? '—')
                  : '••••••••••••••••••••••••••••',
              maxLines: isRevealed ? 3 : 1,
              overflow: TextOverflow.ellipsis,
              style: FuinTypography.mono(
                fontSize: 12.5,
                color: isRevealed ? colors.text : colors.muted,
              ),
            ),
          ),
          if (onToggleReveal != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: onToggleReveal,
              icon: Icon(
                isRevealed
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 16,
                color: colors.muted,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSshSummary(
    FuinColors colors,
    String Function(String) t,
    bool isRevealed,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.border),
      ),
      child: Text(
        isRevealed
            ? (revealedSecret ?? entry.sshFingerprint)
            : (entry.sshFingerprint.isNotEmpty
                ? entry.sshFingerprint
                : 'SHA256:••••'),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: FuinTypography.mono(
          fontSize: 12,
          color: isRevealed ? colors.text : colors.muted,
        ),
      ),
    );
  }

  Widget _buildPasskeySummary(FuinColors colors, String Function(String) t) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Expanded(
          child: Text(
            entry.passkeyUserName.isNotEmpty
                ? entry.passkeyUserName
                : entry.passkeyRpId,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: colors.text),
          ),
        ),
        Text(
          '${t('passkeySignCountLabel')}: ${entry.passkeySignCount}',
          style: FuinTypography.mono(fontSize: 11.5, color: colors.muted),
        ),
      ],
    );
  }
}
