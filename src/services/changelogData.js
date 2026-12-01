// ═══════════════════════════════════════════════════════════════════
// FUIN MOBILE CHANGELOG DATA
// src/services/changelogData.js
// 100% Offline, static release notes catalog for Fuin Mobile.
// ═══════════════════════════════════════════════════════════════════

const CHANGELOG_ENTRIES = [
  {
    version: '1.0.0-beta.13',
    tag: 'v1.0.0-beta.13',
    date: 'Aralık 2026',
    dateEn: 'December 2026',
    isCurrent: true,
    title: 'Proton Pass İçe Aktarım, Proton Mail Autofill & İzin Sertleştirmesi',
    titleEn: 'Proton Pass Import, Proton Mail Autofill & Permission Hardening',
    summary: 'Proton Pass CSV/JSON (vaults) içe aktarım desteği, ch.protonmail.android ve Compose ekranları için geliştirilmiş otomatik doldurma, gereksiz Android izinlerinin manifestten temizlenmesi, TOTP SHA-256/512 desteği ve Ayarlar destek kartı sunulur.',
    summaryEn: 'Adds Proton Pass CSV/JSON import support, ch.protonmail.android and Compose autofill matching, manifest permission stripping via tools:node="remove", TOTP SHA-256/512 support, and a quiet Support Fuin card in Settings.',
    highlights: [
      {
        badge: 'crypto',
        badgeText: 'PROTON PASS AKTARIMI',
        badgeTextEn: 'PROTON PASS IMPORT',
        icon: 'key',
        title: 'Proton Pass CSV & JSON Tam İçe Aktarım',
        titleEn: 'Full Proton Pass CSV & JSON Import',
        desc: 'Proton Pass CSV dışa aktarımlarında username boşken email sütununun düşmesi sorunu giderildi; vault kategorileri, notlar, kartlar ve data.json formatı masaüstüyle birebir eşitlendi.',
        descEn: 'Fixes missing email logins when Proton Pass CSV leaves username blank; maps vault categories, notes, cards, and data.json with full desktop importer parity.'
      },
      {
        badge: 'mobile',
        badgeText: 'AUTOFILL & İZİNLER',
        badgeTextEn: 'AUTOFILL & PERMS',
        icon: 'smartphone',
        title: 'Proton Mail Eşleşmesi & Sıfır Fazla İzin Politikası',
        titleEn: 'Proton Mail Matching & Minimal Permission Policy',
        desc: 'ch.protonmail.android gibi .ch uzantılı resmi uygulamalar sertifika doğrulaması korunarak alan adına bağlandı; RECORD_AUDIO ve depolama gibi gereksiz izinler Android manifestinden kaldırıldı.',
        descEn: 'Connects official .ch packages like ch.protonmail.android to proton.me while preserving APK cert checks, and strips unnecessary RECORD_AUDIO/storage permissions from AndroidManifest.'
      },
      {
        badge: 'security',
        badgeText: 'TOTP & DESTEK',
        badgeTextEn: 'TOTP & SUPPORT',
        icon: 'shield-check',
        title: 'SHA-256/512 TOTP, Temiz Bağımlılıklar & Destek Kartı',
        titleEn: 'SHA-256/512 TOTP, Clean Dependencies & Support Card',
        desc: '2FA motoruna SHA-256/SHA-512 algoritma desteği eklendi, üretim bağımlılık açıkları sıfırlandı ve Ayarlar en altına sade bir Fuin\'i Destekle kartı eklendi.',
        descEn: 'Adds SHA-256/SHA-512 algorithm resolution to the TOTP engine, clears all production npm audit advisories, and adds a quiet Support Fuin card at the bottom of Settings.'
      }
    ]
  },
  {
    version: '1.0.0-beta.12',
    tag: 'v1.0.0-beta.12',
    date: 'Kasım 2026',
    dateEn: 'November 2026',
    isCurrent: false,
    title: 'Native Android Pano Güvenliği & Arka Plan Otomatik Temizleme',
    titleEn: 'Native Android Clipboard Security & Background Auto-Clear',
    summary: 'Bitwarden / KeePassDX standardında Android EXTRA_IS_SENSITIVE maskelemesi, AlarmManager + BroadcastReceiver ile arka planda güvenilir clearPrimaryClip() temizliği, harici kopya koruması ve kurtarma anahtarı güvenli kopyalama sunar.',
    summaryEn: 'Brings Bitwarden / KeePassDX grade native Android EXTRA_IS_SENSITIVE masking, background AlarmManager + clearPrimaryClip() auto-clearing, external copy preservation via OnPrimaryClipChangedListener, and secure recovery key copying.',
    highlights: [
      {
        badge: 'security',
        badgeText: 'PANO GÜVENLİĞİ',
        badgeTextEn: 'CLIPBOARD GUARD',
        icon: 'shield-check',
        title: 'EXTRA_IS_SENSITIVE Maskeleme & Gerçek clearPrimaryClip()',
        titleEn: 'EXTRA_IS_SENSITIVE Masking & Native clearPrimaryClip()',
        desc: 'Kopyalanan şifre, kart, 2FA ve kurtarma anahtarları Android 13+ pano önizlemesinde gizlenir; süre bitince Android sistem panosu clearPrimaryClip() ile kesin olarak temizlenir.',
        descEn: 'Copied passwords, cards, 2FA codes, and recovery keys are flagged sensitive on Android 13+ preview sheets and wiped directly via ClipboardManager.clearPrimaryClip() upon expiry.'
      },
      {
        badge: 'mobile',
        badgeText: 'ARKA PLAN',
        badgeTextEn: 'BACKGROUND',
        icon: 'smartphone',
        title: 'AlarmManager + Harici Kopya Koruması (OnPrimaryClipChangedListener)',
        titleEn: 'AlarmManager + External Copy Preservation',
        desc: 'Uygulama arka plana atılsa dahi OS AlarmManager + ClipboardClearReceiver temizliği tamamlar; arada başka bir metin kopyalanırsa eski zamanlayıcı yeni panonuzu asla silmez.',
        descEn: 'OS-level AlarmManager + ClipboardClearReceiver fires reliably even when backgrounded, while OnPrimaryClipChangedListener cancels stale timers if you copy something else.'
      },
      {
        badge: 'crypto',
        badgeText: 'KURTARMA & STABİLİTE',
        badgeTextEn: 'RECOVERY & SYNC',
        icon: 'key',
        title: 'Kurtarma Anahtarı Kopyalama & Android 10+ Arka Plan Düzeltmesi',
        titleEn: 'Recovery Key Secure Copy & Android 10+ Fallback Fix',
        desc: 'Kurtarma anahtarı kopyalaması zaman aşımı korumasına alındı; Android 10+/iOS arka plan kısıtı nedeniyle sürenin erken silinmesi hatası giderildi ve hiçbir açık metin diske yazılmaz.',
        descEn: 'Routed recovery key copying through copySecure(), fixed premature expiry deletion under Android 10+/iOS background restrictions, and persisted zero plaintext.'
      }
    ]
  },
  {
    version: '1.0.0-beta.11',
    tag: 'v1.0.0-beta.11',
    date: 'Kasım 2026',
    dateEn: 'November 2026',
    isCurrent: false,
    title: '2FA QR Tarayıcı, Canlı TOTP, Tek Adım Biyometrik Kilit & Taşınabilir Yedek Eşliği',
    titleEn: '2FA QR Scanner, Live TOTP, Single-Step Biometric Unlock & Portable Backup Parity',
    summary: '2FA otpauth:// QR kamera tarayıcı, canlı 30 sn TOTP kodu gösterimi, tek adım biyometrik kilit açma, çapraz platform .fuin / CSV / JSON kart-not içe aktarma ve LAN Eşitleme Hotspot rehberliği sunar.',
    summaryEn: 'Introduces 2FA otpauth:// QR camera scanner, live 30s TOTP display, single-step biometric unlock, cross-platform .fuin / CSV / JSON card & note import parity, and LAN Sync AP Isolation / Hotspot guidance.',
    highlights: [
      {
        badge: 'mobile',
        badgeText: '2FA & KAMERA',
        badgeTextEn: '2FA & CAMERA',
        icon: 'smartphone',
        title: '2FA QR Kamera Tarayıcı & Canlı TOTP Sayacı',
        titleEn: '2FA QR Camera Scanner & Live TOTP Countdown',
        desc: 'Kayıt düzenlerken tek dokunuşla otpauth:// doğrulayıcı QR kodu tarama, tam ekran düzeltilmiş Android kamera görünümü ve kart üzerinde canlı 30 sn TOTP kodu eklendi.',
        descEn: 'Added one-tap otpauth:// authenticator QR scanning, fixed full-screen Android camera layout, and live 30s TOTP countdown codes directly on vault cards.'
      },
      {
        badge: 'crypto',
        badgeText: 'BİYOMETRİK & .FUIN',
        badgeTextEn: 'BIOMETRIC & .FUIN',
        icon: 'key',
        title: 'Tek Adım Biyometrik Kilit & Çapraz .fuin Yedekleme',
        titleEn: 'Single-Step Biometric Unlock & Portable .fuin Backup',
        desc: 'Çift parmak izi/Face ID istemi tek adıma indirildi; Argon2id + AES-256-GCM şifreli .fuin yedek dosyaları Masaüstü ile tamamen uyumlu hale getirildi.',
        descEn: 'Streamlined unlock to a single biometric prompt and enabled full Argon2id + AES-256-GCM encrypted .fuin backup portability with Fuin Desktop.'
      },
      {
        badge: 'storage',
        badgeText: 'İÇE AKTAR',
        badgeTextEn: 'IMPORTERS',
        icon: 'database',
        title: 'Chrome CSV & JSON Kart/Not İçe Aktarma Eşliği',
        titleEn: 'Chrome CSV & JSON Card/Note Import Parity',
        desc: 'Bitwarden, 1Password ve Chrome CSV/JSON dışa aktarımlarından Kredi Kartı ve Güvenli Not kayıtları doğrudan Fuin Mobile\'a aktarılabilir.',
        descEn: 'Import Credit Cards and Secure Notes directly from Bitwarden, 1Password, and Chrome CSV/JSON exports.'
      },
      {
        badge: 'security',
        badgeText: 'EŞİTLEME',
        badgeTextEn: 'SYNC',
        icon: 'shield-check',
        title: 'AP İzolasyonu (Hotspot) Rehberliği',
        titleEn: 'LAN Sync AP Isolation Guidance',
        desc: 'Kurumsal/yurt Wi-Fi ağlarında eşleşme ve eşitleme uyarılarına Kişisel Erişim Noktası (Hotspot) ipucu eklendi.',
        descEn: 'Added Personal Hotspot guidance to pairing and sync failure alerts when corporate/dorm Wi-Fi uses AP Isolation.'
      }
    ]
  },
  {
    version: '1.0.0-beta.10',
    tag: 'v1.0.0-beta.10',
    date: 'Kasım 2026',
    dateEn: 'November 2026',
    isCurrent: false,
    title: 'Kredi Kartı & Güvenli Not Kasası, Otomatik Formatlama ve Kurumsal Güvenlik Denetimi',
    titleEn: 'Credit Card & Secure Note Vault, Auto-Formatting, and Enterprise Security Audit',
    summary: 'Kredi kartı ve şifreli güvenli not kasa türleri, otomatik 4\'lü kart numarası/CVV/SKT formatlayıcı, dinamik TR/EN anlık dil desteği ve kurumsal seviye siber güvenlik denetimi doğrulaması getirir.',
    summaryEn: 'Introduces Credit Card and Secure Note vault item types, auto-formatting for card numbers/CVV/expiry, dynamic TR/EN live language switching, and comprehensive enterprise security audit verification.',
    highlights: [
      {
        badge: 'vault',
        badgeText: 'KART KASASI',
        badgeTextEn: 'CARD VAULT',
        icon: 'credit-card',
        title: 'Kredi Kartı Kasası & Akıllı Otomatik Formatlama',
        titleEn: 'Credit Card Vault & Smart Auto-Formatting',
        desc: 'Kart numaralarını yazarken otomatik 4\'lü gruplama, AA/YY son kullanma tarihi ve CVV maskeleme; Visa, Mastercard, Troy marka tespiti ve tek tıkla güvenli kopyalama eklendi.',
        descEn: 'Auto-formats card numbers into 4-digit groups, MM/YY expiry and CVV masks; automatically detects Visa, Mastercard, Troy, and provides one-click secure clipboard copy.'
      },
      {
        badge: 'notes',
        badgeText: 'GÜVENLİ NOT',
        badgeTextEn: 'SECURE NOTE',
        icon: 'file-text',
        title: 'AES-256-GCM Şifreli Güvenli Notlar',
        titleEn: 'AES-256-GCM Encrypted Secure Notes',
        desc: 'Kurtarma kodları, sunucu anahtarları veya özel notlar için sıfır bilgi mimarisinde güvenli not saklama ve kopyalama desteği sunuldu.',
        descEn: 'Store private recovery codes, server keys, or confidential notes with zero-knowledge AES-256-GCM encryption and one-click copy.'
      },
      {
        badge: 'ui',
        badgeText: 'ARAYÜZ & İ18N',
        badgeTextEn: 'UI & I18N',
        icon: 'layout',
        title: 'Dinamik Çoklu Dil Eşliği ve Arayüz Cilalaması',
        titleEn: 'Dynamic Multi-Language Parity & UI Polish',
        desc: 'Kart/Not modalı açıkken anlık TR/EN dil geçişi, nötr İsim Soyisim yer tutucusu, 2FA flexbox boşluğu ve kenarlıksız Touch ID butonu ile kusursuz Warm Dark UX sağlandı.',
        descEn: 'Live TR/EN language switching in open modals, neutral name placeholders, 2FA flexbox spacing, and borderless Touch ID styling aligned with Fuin design guidelines.'
      },
      {
        badge: 'security',
        badgeText: 'GÜVENLİK',
        badgeTextEn: 'SECURITY',
        icon: 'shield-check',
        title: 'Kapsamlı Güvenlik Denetimi & Depo Hijyeni',
        titleEn: 'Comprehensive Security Audit & Repo Hygiene',
        desc: 'AST regex sızıntı taraması (0 sızıntı), işletim sistemi kalıntılarının temizliği, electron-builder kurulum boyutu optimizasyonu ve 29/29 test paketi ile sıfır regresyon garantilendi.',
        descEn: 'AST regex secret leak scanning (0 leaks found), OS artifact purge, electron-builder packaging optimization, and 29/29 test suite pass guaranteeing zero regressions.'
      }
    ]
  },
  {
    version: '1.0.0-beta.9',
    tag: 'v1.0.0-beta.9',
    date: 'Kasım 2026',
    dateEn: 'November 2026',
    isCurrent: false,
    title: 'SHA-256 Yedek Geçmişi, Kurtarma Anahtarı Doğrulama & Acil Durum Kiti Yenilemesi',
    titleEn: 'SHA-256 Backup History, Recovery Key Self-Test & Emergency Kit Redesign',
    summary: 'SHA-256 bütünlük doğrulamalı kasa yedek günlüğü, anlık yedek geri yükleme, şifreli .fuin yedeği, Kurtarma Anahtarı kendi kendine doğrulama (Self-Test) ve yenilenen çevrimdışı Acil Durum Kiti sunar.',
    summaryEn: 'Introduces SHA-256 integrity-verified backup history, point-in-time snapshot restore, encrypted .fuin vault backups, Recovery Key self-verification, and a redesigned offline Emergency Kit.',
    highlights: [
      {
        badge: 'storage',
        badgeText: 'YEDEKLEME',
        badgeTextEn: 'BACKUP & WAL',
        icon: 'database',
        title: 'SHA-256 Yedek Geçmişi & Anlık Geri Yükleme',
        titleEn: 'SHA-256 Backup History & Point-in-Time Restore',
        desc: 'Otomatik ve manuel kasa yedekleri SHA-256 bütünlük imzasıyla kaydedilir; tek dokunuşla doğrulanıp geri yüklenebilir.',
        descEn: 'Automatic and manual vault snapshots are tracked with SHA-256 integrity verification and one-tap point-in-time restore.'
      },
      {
        badge: 'crypto',
        badgeText: 'KURTARMA',
        badgeTextEn: 'RECOVERY',
        icon: 'key',
        title: 'Kurtarma Anahtarı Doğrulama (Self-Test) & .fuin Yedeği',
        titleEn: 'Recovery Key Self-Test & Encrypted .fuin Backup',
        desc: 'Kurtarma anahtarınızı kasanızı sıfırlamadan çevrimdışı test edebilir ve kasanızı Argon2id + AES-256-GCM şifreli .fuin dosyası olarak dışa/içe aktarabilirsiniz.',
        descEn: 'Verify your Recovery Key offline without resetting your vault, and export/import portable Argon2id + AES-256-GCM encrypted .fuin backups.'
      },
      {
        badge: 'ui',
        badgeText: 'ACİL DURUM KİTİ',
        badgeTextEn: 'EMERGENCY KIT',
        icon: 'file-text',
        title: 'Warm Dark & Warm Paper Acil Durum Kiti Tasarımı',
        titleEn: 'Warm Dark & Warm Paper Emergency Kit Redesign',
        desc: 'Acil Durum Kiti HTML çıktısı Fuin renk paleti, resmi altıgen logo, açık/koyu tema geçişi ve çevrimdışı CSP koruması ile yenilendi.',
        descEn: 'Redesigned Emergency Kit HTML with Fuin warm palette, official flat-top hexagon logo, light/dark toggle, and strict offline CSP.'
      },
      {
        badge: 'security',
        badgeText: 'GÜVENLİK',
        badgeTextEn: 'SECURITY',
        icon: 'shield',
        title: 'Derin Güvenlik Sertleştirmesi & Bellek Korunumu',
        titleEn: 'Deep Security Hardening & Memory Scrubbing',
        desc: 'Yedek IPC kilit doğrulaması, sembolik bağ (symlink) reddi, AGPLv3 lisans uyumu ve kilitlenmede tam bellek temizliği eklendi.',
        descEn: 'Enforced unlocked-vault guard, symlink rejection on backup IPCs, AGPLv3 license parity, and full memory scrubbing on lock.'
      }
    ]
  },
  {
    version: '1.0.0-beta.8',
    tag: 'v1.0.0-beta.8',
    date: 'Kasım 2026',
    dateEn: 'November 2026',
    isCurrent: false,
    title: "Neler Yeni (What's New) Modalı, Dinamik Dil Senkronizasyonu & Gelişmiş UI Cilalaması",
    titleEn: "What's New Modal, Reactive Dynamic i18n Sync & UI Refinement",
    summary: "Kullanıcıların en son güncellemeleri ve güvenlik iyileştirmelerini çevrimdışı inceleyebileceği 'Neler Yeni?' yama modalı, yeniden başlatma gerektirmeyen anlık reaktif dil senkronizasyonu ve sadeleştirilmiş dikkatsiz-tasarım arayüzü sunar.",
    summaryEn: "Introduces an offline-first 'What's New?' changelog modal, instant dynamic multi-language reactivity without application restart, and distraction-free centered action layouts.",
    highlights: [
      {
        badge: 'ui',
        badgeText: 'ARAYÜZ',
        badgeTextEn: 'UI / UX',
        icon: 'file-text',
        title: "Çevrimdışı 'Neler Yeni?' ve Yama Notları Gezgini",
        titleEn: "Offline 'What's New?' & Release Navigator",
        desc: "Ayarlar ve kasa açılışında en son sürüm değişikliklerini, güvenlik iyileştirmelerini ve özelliklerini gösteren sıcak organik koyu temalı sürüm gezgini eklendi.",
        descEn: "Integrated a warm organic dark release explorer showing latest features, security enhancements, and changelog history directly within the vault."
      },
      {
        badge: 'ui',
        badgeText: 'DİL & i18N',
        badgeTextEn: 'i18N / SYNC',
        icon: 'sliders',
        title: 'Anlık Reaktif Çoklu Dil (TR / EN) Senkronizasyonu',
        titleEn: 'Instant Reactive Multi-Language (TR / EN) Parity',
        desc: "Dinamik arayüz bileşenleri için onLanguageChanged reaktif kancası tanımlandı; dil değiştiğinde modallar, rozetler ve sürüm sekmeleri anında çevrilir.",
        descEn: "Reactive onLanguageChanged hook for dynamic components ensuring tabs, badges, and modals translate immediately upon language toggle without app restart."
      },
      {
        badge: 'ui',
        badgeText: 'SADELİK',
        badgeTextEn: 'CLEAN UX',
        icon: 'lock',
        title: 'Sakin ve Odaklı Modal Mimarisi (Quietly Secure)',
        titleEn: 'Calm & Centered Action Hierarchy',
        desc: "Aksiyon modallarındaki gereksiz alt sloganlar ve yinelenen linkler kaldırıldı; kapatma butonları tam odaklı, ortalanmış ve konforlu genişliğe kavuşturuldu.",
        descEn: "Removed repetitive marketing slogans from modal footers; action buttons are now prominently centered, comfortably wide, and free of visual noise."
      },
      {
        badge: 'security',
        badgeText: 'GÜVENLİK',
        badgeTextEn: 'SECURITY',
        icon: 'shield',
        title: 'Kapsamlı Karşıt Güvenlik & Regresyon Doğrulaması',
        titleEn: 'Exhaustive Adversarial Security Verification',
        desc: "Android AutofillService, Keystore donanım zarfı, ters-domain phishing koruması ve bellek sıfırlama (Zeroization) testleri %100 başarıyla onaylandı.",
        descEn: "Android AutofillService, Keystore hardware envelope, reverse-domain phishing guard, and memory zeroization suites verified with zero regressions."
      }
    ]
  },
  {
    version: '1.0.0-beta.7',
    tag: 'v1.0.0-beta.7',
    date: 'Kasım 2026',
    dateEn: 'November 2026',
    isCurrent: false,
    title: 'Resmi AGPLv3 Lisansı, Uygulama İçi Güncelleme & Dokunsal Arayüz',
    titleEn: 'Official AGPLv3 License, In-App Update Management & Tactile UI',
    summary: "Fuin'in sıfır-bulut felsefesini tam metin GNU AGPL-3.0 standardına taşırken; tek tıkla güncelleme indirici, tarayıcı eklentisi v1.0.2 güvenliği ve dokunsal arayüz mikro-geçişleri sunar.",
    summaryEn: 'Transfers Fuin to the official GNU AGPL-3.0 open-source standard with in-app direct updater, browser extension v1.0.2 hardening, and 120ms tactile UI transitions.',
    highlights: [
      {
        badge: 'license',
        badgeText: 'LİSANS',
        badgeTextEn: 'LICENSE',
        icon: 'file-text',
        title: 'Resmi GNU AGPL-3.0 Lisansı',
        titleEn: 'Official GNU AGPL-3.0 License',
        desc: 'Projenin açık kaynak mirasını ve kullanıcı gizliliğini korumak amacıyla tam resmi GNU AGPLv3 lisansına geçildi.',
        descEn: 'Adopted full official GNU Affero GPLv3 to preserve permanent open-source user rights and zero-knowledge privacy.'
      },
      {
        badge: 'update',
        badgeText: 'GÜNCELLEME',
        badgeTextEn: 'UPDATE',
        icon: 'download',
        title: 'Uygulama İçi Doğrudan Güncelleme & İndirici',
        titleEn: 'In-App Direct Update & Downloader',
        desc: 'Ayarlar > Sistem altına açılışta otomatik denetim ve tek dokunuşla doğrudan indirme entegre edildi.',
        descEn: 'Settings toggle for automatic startup update checks with direct one-touch downloading.'
      },
      {
        badge: 'extension',
        badgeText: 'EKLENTİ',
        badgeTextEn: 'EXTENSION',
        icon: 'cpu',
        title: 'Tarayıcı Eklentisi (v1.0.2) Dayanıklılığı & Paritesi',
        titleEn: 'Browser Extension (v1.0.2) Resilience & Parity',
        desc: 'Firefox Promise API tam uyumluluğu, form temizliği ve RAM arabellek sıfırlaması getirildi.',
        descEn: 'Full Firefox Promise API compatibility, RAM/form zeroization upon dismiss, and strict CSP.'
      },
      {
        badge: 'ui',
        badgeText: 'ARAYÜZ',
        badgeTextEn: 'UI / UX',
        icon: 'sliders',
        title: 'Dokunsal Arayüz & Tema İyileştirmeleri',
        titleEn: 'Tactile Micro-Transitions & Theme Polish',
        desc: 'Açık tema kurtarma anahtarı renk uyumu düzeltildi ve 120ms dokunsal geçiş standartlaştırıldı.',
        descEn: 'Recovery modal card tokens dynamic theme fix with snappy 120ms transitions across controls.'
      },
      {
        badge: 'security',
        badgeText: 'GÜVENLİK',
        badgeTextEn: 'SECURITY',
        icon: 'shield',
        title: '21/21 Kapsamlı Güvenlik Testi Doğrulaması',
        titleEn: '21/21 Exhaustive Security Verification',
        desc: 'NIST KAT vektörleri, Argon2id KDF ve LAN P2P senkronizasyon test paketleri %100 doğrulandı.',
        descEn: 'Cryptographic KATs, Argon2id KDF bounds, and LAN P2P pairing suites verified with zero regressions.'
      }
    ]
  },
  {
    version: '1.0.0-beta.6',
    tag: 'v1.0.0-beta.6',
    date: 'Kasım 2026',
    dateEn: 'November 2026',
    isCurrent: false,
    title: 'Yerel Android Autofill & Doğrulanmış APK Güncelleyici',
    titleEn: 'Native Android Autofill & Verified APK Self-Updater',
    summary: 'Tam yerel Android AutofillService ile donanım destekli Android Keystore AES-256-GCM zarfı, ters-domain ve phishing koruması, doğrulanmış APK self-updater ve WAL veri dayanıklılığı.',
    summaryEn: 'Hardware-backed Android Keystore AES-256-GCM envelope storage, reverse-domain phishing defenses, verified in-app APK self-updater, and WAL crash durability.',
    highlights: [
      {
        badge: 'mobile',
        badgeText: 'MOBİL',
        badgeTextEn: 'MOBILE',
        icon: 'smartphone',
        title: 'Yerel Android Autofill Servisi',
        titleEn: 'Native Android AutofillService',
        desc: 'Android Keystore AES-256-GCM donanım zarfı ile Chrome ve mobil uygulamalarda tek dokunuşla otomatik doldurma ve şifre kaydetme desteği.',
        descEn: 'Hardware-backed Android Keystore AES-256-GCM envelope storage with seamless autofill and credential save across Chrome and mobile apps.'
      },
      {
        badge: 'security',
        badgeText: 'GÜVENLİK',
        badgeTextEn: 'SECURITY',
        icon: 'shield',
        title: 'Ters-Domain ve Phishing Engelleme',
        titleEn: 'Reverse-Domain & Phishing Guard',
        desc: 'Kimlik bilgisi sızdırmaya çalışan sahte paket adları ve @-userinfo phishing saldırılarına karşı akıllı alan adı eşleştirici geliştirildi.',
        descEn: 'Heuristic domain matcher preventing package-name spoofing and userinfo-based phishing attempts.'
      },
      {
        badge: 'update',
        badgeText: 'GÜNCELLEME',
        badgeTextEn: 'UPDATE',
        icon: 'package',
        title: 'Doğrulanmış Uygulama İçi APK Güncelleyici',
        titleEn: 'Verified In-App APK Self-Updater',
        desc: 'GitHub Releases üzerinden SHA-256 sağlama toplamı, X.509 APK sertifika doğrulaması ve sürüm düşürme (anti-downgrade) koruması.',
        descEn: 'Direct in-app APK downloads with streaming SHA-256 checksum and anti-downgrade verification.'
      },
      {
        badge: 'storage',
        badgeText: 'DEPOLAMA',
        badgeTextEn: 'STORAGE',
        icon: 'database',
        title: 'WAL (Write-Ahead Logging) ve Çökme İzolasyonu',
        titleEn: 'Write-Ahead Log (WAL) Durability',
        desc: 'Beklenmeyen güç kesintisi veya işletim sistemi kapanmalarında kasa verisinin bozulmasını önleyen atomik yazma mimarisi.',
        descEn: 'Atomic crash-resilient persistence ensuring zero data corruption during unexpected system power loss.'
      }
    ]
  }
];

function getLatestEntry() {
  return CHANGELOG_ENTRIES[0];
}

function getEntryByVersion(ver) {
  if (!ver) return CHANGELOG_ENTRIES[0];
  const clean = String(ver).trim().replace(/^v/i, '');
  return CHANGELOG_ENTRIES.find(e => e.version === clean) || CHANGELOG_ENTRIES[0];
}

module.exports = {
  CHANGELOG_ENTRIES,
  getLatestEntry,
  getEntryByVersion
};
