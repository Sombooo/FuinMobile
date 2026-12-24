import 'package:material_ui/material_ui.dart';

import '../../i18n/fuin_i18n.dart';
import '../../motion/fuin_motion.dart';
import '../../theme/fuin_theme.dart';

class _ChangelogRelease {
  const _ChangelogRelease({
    required this.version,
    required this.date,
    required this.itemsTr,
    required this.itemsEn,
  });

  final String version;
  final String date;
  final List<String> itemsTr;
  final List<String> itemsEn;
}

const List<_ChangelogRelease> _fuinReleases = <_ChangelogRelease>[
  _ChangelogRelease(
    version: '1.0.0-beta.17',
    date: '2026-12',
    itemsTr: <String>[
      'AndroidKeyStore tabanlı donanım biyometrik kilidi, yaşam döngüsü kilitleme ve geliştirilmiş ekran/düz HTTP koruması eklendi.',
      'Otomatik doldurma (Autofill) için çapraz site izolasyonu ve sıkı alan adı eşleme kontrolleri güçlendirildi.',
      'OpenSSF Scorecard, CodeQL Kotlin SAST, CycloneDX/SPDX SBOM ve sıfır-sır SLSA sürüm doğrulama hattı devreye alındı.',
      'RFC 9116 security.txt güvenlik bildirimi ve Warm Dark / Warm Paper tema isimlendirmesi standartlaştırıldı.',
    ],
    itemsEn: <String>[
      'Hardened Android biometrics with AndroidKeyStore binding, lifecycle auto-lock, and stricter screen/cleartext policies.',
      'Strengthened Android Autofill cross-site isolation and domain matching defenses.',
      'Added OpenSSF Scorecard, CodeQL Kotlin SAST, CycloneDX/SPDX SBOM generation, and zero-secret SLSA release verification.',
      'Published RFC 9116 security.txt disclosure policy and standardized Warm Dark / Warm Paper theme naming.',
    ],
  ),
  _ChangelogRelease(
    version: '1.0.0-beta.16',
    date: '2026-12',
    itemsTr: <String>[
      'Uygulama içi güncelleme denetiminde sonuç bildirimlerinin (FuinToastHost) görünmemesi sorunu giderildi.',
      'Kurtarma anahtarı onay düğmesi ortalama ve uzun kategori adlarında üst filtre çubuğu taşması düzeltildi.',
      'Türkçe arayüz başlıklarında görülen İ/I büyük harf yerelleştirme tutarsızlıkları giderildi.',
      'Domain bazlı test mimarisi, düz HTTP / allowBackup / FLAG_SECURE güvenlik kapısı ve iki kademeli CI eklendi.',
    ],
    itemsEn: <String>[
      'Fixed missing in-app update check status toast notifications via FuinToastHost.',
      'Fixed recovery key confirm button centering and top filter bar overflow with long category names.',
      'Fixed Turkish locale İ/I uppercase localization inconsistencies across headers and labels.',
      'Added domain-based test structure, cleartext HTTP / allowBackup / FLAG_SECURE security gate, and two-tier CI.',
    ],
  ),
  _ChangelogRelease(
    version: '1.0.0-beta.15',
    date: '2026-12',
    itemsTr: <String>[
      'KeePass (.kdbx 4.0) çift yönlü şifreli içe ve dışa aktarma eklendi.',
      'Kayıt düzenleyicide tek dokunuşla Ed25519 SSH anahtar çifti üretme ve TOTP QR okutma eklendi.',
      'Proton Pass JSON & CSV içe aktarma desteği eklendi.',
      'Arama çubuğunda `#` yazarak anlık etiket filtreleme ve öneri desteği eklendi.',
      'Kurtarma anahtarı yenileme ve kasa sıfırlama için ek güvenlik onayları eklendi.',
    ],
    itemsEn: <String>[
      'Added bidirectional encrypted KeePass (.kdbx 4.0) import and export.',
      'Added one-tap Ed25519 SSH key pair generation and TOTP QR code scanning in the entry editor.',
      'Added Proton Pass JSON & CSV import support.',
      'Added dynamic `#` tag search suggestions and inline filtering in the search bar.',
      'Added extra confirmation guards before regenerating recovery keys or wiping the vault.',
    ],
  ),
  _ChangelogRelease(
    version: '1.0.0-beta.14',
    date: '2026-08',
    itemsTr: <String>[
      'k-Anonymity (HIBP) veri sızıntısı kontrolü ve Güvenlik Raporu iyileştirmeleri.',
      'Doğrudan GitHub imzalı APK doğrulama ve uygulama içi güncelleyici.',
      'LAN P2P eşitleme (XChaCha20-Poly1305) ve optik QR cihaz eşleştirme.',
      'Android Sistem Otomatik Doldurma (AutofillService) ve Passkey desteği.',
    ],
    itemsEn: <String>[
      'k-Anonymity (HIBP) data breach check integrated into Security Health Report.',
      'In-app updater with SHA-256 and APK signing certificate verification.',
      'LAN P2P sync (XChaCha20-Poly1305) and optical QR device pairing.',
      'Native Android AutofillService and Passkey credential provider support.',
    ],
  ),
];

Future<void> showWhatsNewSheet({
  required BuildContext context,
  required FuinI18nController i18n,
}) {
  return showFuinBottomSheet<void>(
    context: context,
    heightFactor: FuinMotion.sheetHeightFactor,
    builder: (BuildContext sheetCtx) => _WhatsNewSheetBody(
      i18n: i18n,
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
}

class _WhatsNewSheetBody extends StatelessWidget {
  const _WhatsNewSheetBody({
    required this.i18n,
    required this.onClose,
  });

  final FuinI18nController i18n;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final t = i18n.t;
    final isEn = i18n.lang == FuinLang.en;

    return FuinSheetFrame(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: <Widget>[
            Icon(Icons.new_releases_outlined, size: 19, color: colors.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                t('whatsNewTitle'),
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                  color: colors.text,
                ),
              ),
            ),
            IconButton(
              tooltip: t('btnClose'),
              onPressed: onClose,
              icon: Icon(Icons.close, color: colors.text),
            ),
          ],
        ),
      ),
      body: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: _fuinReleases.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (BuildContext ctx, int index) {
          final rel = _fuinReleases[index];
          final items = isEn ? rel.itemsEn : rel.itemsTr;
          return Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colors.card,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: index == 0
                    ? colors.accent.withValues(alpha: 0.45)
                    : colors.border,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: colors.accentTint,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: colors.accent.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        'v${rel.version}',
                        style: FuinTypography.mono(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: colors.accent,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      rel.date,
                      style: FuinTypography.mono(
                        fontSize: 11.5,
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (final item in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '•  ',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: colors.accent,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            item,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.4,
                              color: colors.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
