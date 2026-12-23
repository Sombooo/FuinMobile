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

## An Honest Note

I built **Fuin Mobile** with the help of **AI coding tools**. Just like [Fuin Desktop](https://github.com/Sombooo/Fuin), there’s no big backstory—I simply wanted to build it, so I did. I’ve been working on it for a long time and I’m not going to stop. Since **`v1.0.0-beta.15`**, it’s rebuilt natively in **Flutter + Kotlin** for smooth 120fps scrolling and a compact ~55 MB APK.

I’m a solo builder, not a security company. I use and test it every day, **but** no software is bug-free and it hasn’t had an external third-party audit yet. For now, Android APKs are distributed directly through GitHub Releases (verified with SHA-256 checksums and signing-certificate checks), and there’s no iOS version yet. Please don’t move your entire digital life over on day one—keep your current manager while testing. If something doesn’t work as expected, I’m genuinely sorry—let me know and I’ll do my best to fix it right away.

---

## How It Works & Features

- **100% Local Vault:** Everything stays encrypted on your phone—works completely offline on its own or paired with [Fuin Desktop](https://github.com/Sombooo/Fuin).
- **Logins, 2FA, Cards, Notes, SSH Keys & Passkeys:** Store logins, TOTP 2FA codes (with offline QR scanner), payment cards, secure notes, Ed25519 SSH keys, and WebAuthn passkeys with categories, `#tags`, and password history.
- **Direct Desktop Sync (LAN P2P):** Pair once via QR code, then sync edits both ways over your local Wi-Fi or phone hotspot with zero cloud relays.
- **Native Android Autofill & Passkeys:** Autofill across apps and browsers via Android’s `AutofillService` and Android 14+ `CredentialProviderService`, gated by biometric unlock and APK signature checks.
- **Health Check & Safety Guards:** Offline password generator, weak/reused audit, opt-in HaveIBeenPwned k-Anonymity check, recovery key confirmations, and verified in-app GitHub Release updates.
- **No Lock-In:** Bidirectional **KeePass (`.kdbx` 4.0)**, portable `.fuin` encrypted backups, and imports from **Bitwarden**, **Proton Pass**, **1Password**, **LastPass**, and **Chrome CSV**.
- **Comfort:** **Zen Dark** and **Warm Paper** themes, Turkish & English UI, and biometric unlock.

---

## Fuin Desktop (macOS & Windows)

Looking for the desktop app and browser extensions? Check out **[Fuin Desktop](https://github.com/Sombooo/Fuin)** — for macOS and Windows, with Chrome/Brave/Edge & Firefox extensions and direct local Wi-Fi sync with Mobile.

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
