<div align="center">

<img src="assets/images/icon.png" width="84" alt="Fuin Mobile Logo" />

# Fuin Mobile
**Quietly secure on the go.**

The native Flutter Android companion app for **[Fuin](https://github.com/Sombooo/Fuin)** — works both synced with Desktop over your local Wi-Fi/hotspot and standalone on your phone with zero cloud servers.

[![License: AGPL v3](https://img.shields.io/badge/License-AGPLv3-blue.svg)](https://www.gnu.org/licenses/agpl-3.0)
[![Platform: Android](https://img.shields.io/badge/Platform-Android-366347.svg)](#)
[![Built with: Flutter](https://img.shields.io/badge/Built_with-Flutter-5a9a6e.svg)](#)
[![Desktop: Fuin](https://img.shields.io/badge/Desktop-macOS%20%7C%20Windows%20%7C%20Linux-lightgray.svg)](https://github.com/Sombooo/Fuin)
[![Support: Buy Me A Coffee](https://img.shields.io/badge/Support-Buy_Me_A_Coffee-c88040.svg)](https://fuindev.lemonsqueezy.com/checkout/buy/c898c753-098b-4c0b-a721-77332db06bdc)

</div>

<br />

## An Honest Note Before You Start

I built **Fuin Mobile** with the help of **AI coding tools** because after building [Fuin Desktop](https://github.com/Sombooo/Fuin), I still needed my passwords and 2FA codes on my phone without putting my vault in the cloud. Starting from **`v1.0.0-beta.15`**, Fuin Mobile is rebuilt natively in **Flutter + Kotlin** for fast 120fps scrolling, instant UI responsiveness, and a compact ~55 MB universal APK (down from 146 MB).

I'm a solo developer working on this in my own time, not a big security company. I test it daily and fix rough edges as quickly as I find them, **but** no software is perfect and it hasn't had a formal external audit yet. Because Play Store and Apple Developer accounts carry recurring fees and review overhead I prefer not to pass on right now, APK builds are distributed directly through GitHub Releases (with SHA-256 checksums and signing certificate verification), and an iOS release isn't available yet.

---

## What It Includes

- **Offline Vault (Logins, Cards, Notes, SSH Keys & Passkeys):** Store website logins, formatted credit/debit cards, private notes, Ed25519 SSH keys (with one-tap generator & `SHA256:` fingerprint), and WebAuthn Passkeys encrypted locally on your device.
- **Dedicated Sync Tab & Direct LAN P2P Sync:** Pair once with [Fuin Desktop](https://github.com/Sombooo/Fuin) via an optical QR code, then sync edits deterministically back and forth over your own Wi-Fi or phone hotspot (`XChaCha20-Poly1305`, zero cloud relays).
- **2-Column Category Picker & `#` Tag Search:** Compact filter bar (`Categories ▾`, `Favorites`, `Trash`) with live entry counts and dynamic `#tag` suggestions when typing `#` in search.
- **Built-in 2FA & Offline QR Scanner:** Save TOTP secrets (SHA-1 / SHA-256 / SHA-512), scan `otpauth://` QR codes offline using CameraX + ZXing, and copy live codes with auto-expiring OS clipboard hygiene.
- **Native Android Autofill & Android 14+ Passkeys:** Fill credentials across apps and browsers via Android's `AutofillService` + `CredentialProviderService`, protected by APK signing verification and `BiometricPrompt`.
- **Breach Check, KeePass (`.kdbx` 4.0) & Multi-Format Importers:** Run offline weak/reused password audits or opt-in HIBP k-Anonymity breach checks, export/import KeePass `.kdbx` 4.0 and portable `.fuin` encrypted backups, and import from Bitwarden, Proton Pass, 1Password, Chrome, and LastPass.
- **Safety Guards & In-App Updater:** Confirmation prompt before regenerating recovery keys, typed `SIFIRLA` / `RESET` verification before wiping the vault, and SHA-256 + signing-certificate verified GitHub APK updates.

---

## Technical Details & Running from Source

### Security Summary (Plainly Stated)
- **Argon2id KDF:** Derives vault and KDBX keys locally on-device via native C **Argon2id / Argon2d** FFI (`libfuin_argon2.so`: `64 MiB` memory, `3` iterations, `1` lane).
- **AES-256-GCM Storage & RAM Protection:** Local vault files (`.tmp` + `.bak` atomic replacement) and `.fuin` backups use **AES-256-GCM**; unlocked in-memory secrets are further encrypted per-session (`FuinSessionSecurity`).
- **Local LAN P2P (`XChaCha20-Poly1305`):** Sync packets enforce AEAD with protocol AAD, per-request nonces, directional binding, strict dotted-decimal `RFC1918` IPv4 validation, and disabled HTTP redirects.
- **Android Hardening:** Enforces `FLAG_SECURE` synchronously at launch (`MainActivity.onCreate`), `android:allowBackup="false"`, APK certificate verification on browser autofill, and OS `EXTRA_IS_SENSITIVE` clipboard tagging + `AlarmManager` auto-clear.

More details are in [`SECURITY.md`](./SECURITY.md) and [`PRIVACY.md`](./PRIVACY.md).

### Running & Testing Locally

Prerequisites: Flutter SDK (`>=3.x`), Android NDK/SDK (for APK builds), and CMake/clang (for the desktop unit-test FFI library).

```bash
# Install Dart/Flutter dependencies
flutter pub get

# Build the native host Argon2 library required for Dart/Flutter unit & KAT tests
./tool/build_host_argon2.sh

# Run static analysis and the full test suite (34 tests)
flutter analyze
flutter test --reporter expanded

# Build release Android APK (debug-signed automatically unless android/key.properties is present)
flutter build apk --release
```

---

## Support & License

- **License:** [GNU AGPL v3.0](./LICENSE) — see [`THIRD_PARTY_LICENSES.md`](./THIRD_PARTY_LICENSES.md) for bundled open-source notices.
- **Desktop App:** [github.com/Sombooo/Fuin](https://github.com/Sombooo/Fuin)
- **Support Development:** [Buy Me A Coffee](https://fuindev.lemonsqueezy.com/checkout/buy/c898c753-098b-4c0b-a721-77332db06bdc)
