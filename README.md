<div align="center">

<img src="assets/images/icon.png" width="80" alt="Fuin Mobile Logo" />

# Fuin Mobile
**Quietly secure on the go.**

The native Flutter Android companion app for **[Fuin](https://github.com/Sombooo/Fuin)**—works standalone or synced directly with Desktop over local Wi-Fi, with no accounts, no telemetry, and no cloud servers.

[![License: AGPL v3](https://img.shields.io/badge/License-AGPLv3-blue.svg)](https://www.gnu.org/licenses/agpl-3.0)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/Sombooo/FuinMobile/badge)](https://scorecard.dev/viewer/?uri=github.com/Sombooo/FuinMobile)
[![Platform: Android](https://img.shields.io/badge/Platform-Android-366347.svg)](#)
[![Built with: Flutter](https://img.shields.io/badge/Built_with-Flutter-5a9a6e.svg)](#)
[![Desktop: Fuin](https://img.shields.io/badge/Desktop-macOS%20%7C%20Windows-lightgray.svg)](https://github.com/Sombooo/Fuin)
[![Support: Buy Me A Coffee](https://img.shields.io/badge/Support-Buy_Me_A_Coffee-c88040.svg)](https://fuindev.lemonsqueezy.com/checkout/buy/c898c753-098b-4c0b-a721-77332db06bdc)

</div>

<br />

> [!NOTE]
> **Fuin Mobile** is built by a solo developer with the help of **AI coding tools**. It hasn’t had an external third-party security audit yet. Android APKs are currently distributed via GitHub Releases (no iOS version yet). Keep a backup while testing.

---

## How It Works

- **Local Encrypted Vault:** One encrypted vault on your phone for logins, 2FA (TOTP with offline QR scanner), cards, notes, SSH keys, and passkeys. Works standalone or paired with Desktop—no accounts, no cloud.
- **Direct LAN Sync:** Pair once via QR code and sync both ways with Fuin Desktop over local Wi-Fi or hotspot.
- **Native Android Autofill & Passkeys:** System-wide autofill (`AutofillService`) and Android 14+ passkeys (`CredentialProviderService`), gated by biometric unlock and APK signature checks.
- **No Lock-In:** Import/export **KeePass (`.kdbx` 4.0)** and `.fuin` backups, plus imports from Bitwarden, Proton Pass, 1Password, LastPass, or Chrome CSV.
- **Essentials:** Password generator, health audit (opt-in HIBP k-Anonymity), verified in-app updates, biometric unlock, Warm Dark / Warm Paper themes, and EN/TR UI.

---

## Fuin Desktop

There is also a desktop app (**Fuin**) for macOS and Windows with browser extensions and direct local Wi-Fi sync.

[![Fuin Desktop on GitHub](https://img.shields.io/badge/Fuin_Desktop-macOS_%7C_Windows-5a9a6e?style=for-the-badge&logo=github&logoColor=white)](https://github.com/Sombooo/Fuin)

---

## Technical Details

- **KDF & Vault Encryption:** Native C **Argon2id / Argon2d** FFI (`libfuin_argon2.so`: `64 MiB`, `3` iterations, `1` lane) derives keys for **AES-256-GCM** encrypted vaults with `.tmp` + `.bak` atomic replacement.
- **In-Memory Protection:** Unlocked session secrets are encrypted in memory (`FuinSessionSecurity`) and cleared on lock.
- **LAN P2P Transport:** End-to-end **XChaCha20-Poly1305** AEAD with protocol AAD, per-request nonces, directional binding, strict dotted-decimal `RFC1918` IPv4 checks, and disabled HTTP redirects.
- **Android Hardening:** Synchronous `FLAG_SECURE` at launch (`MainActivity.onCreate`), `android:allowBackup="false"`, APK signing-certificate verification on browser autofill, `BiometricPrompt` gating, and `EXTRA_IS_SENSITIVE` clipboard tagging with `AlarmManager` auto-clear.
- **Verified Updates:** In-app GitHub Release APK updates verify both SHA-256 checksums and signing certificates before installation.

Docs: [`SECURITY.md`](./SECURITY.md) · [`THREAT_MODEL.md`](./THREAT_MODEL.md) · [`VERIFYING_RELEASES.md`](./VERIFYING_RELEASES.md) · [`CONTRIBUTING.md`](./CONTRIBUTING.md) · [`PRIVACY.md`](./PRIVACY.md) · [`THIRD_PARTY_LICENSES.md`](./THIRD_PARTY_LICENSES.md)

### Build from Source

```bash
flutter pub get
./tool/build_host_argon2.sh
flutter analyze
flutter test --reporter expanded
flutter build apk --release
```

---

## Support & Feedback

Fuin Mobile is free, open-source software under **AGPLv3**. If you find a bug or see something that can be safer, opening an issue or PR helps a lot. And if you’d like to support the project with a coffee, you can do that below.

Wishing you all happy days — stay hydrated!

[![Support via Lemon Squeezy](https://img.shields.io/badge/Support_Fuin-Buy_Me_A_Coffee-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black)](https://fuindev.lemonsqueezy.com/checkout/buy/c898c753-098b-4c0b-a721-77332db06bdc)
