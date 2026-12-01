# Fuin Mobile 1.0.0-Beta.13 — Release Notes

> **"Proton Pass Import, Proton Mail Autofill & Permission Hardening"**  
> *Version:* `1.0.0-beta.13`  
> *Release Date:* December 2026  
> *Architecture Standard:* Zero Cloud, Offline-First, P2P Sync  

---

## 🌟 What's New in Beta 13

Adds Proton Pass CSV/JSON (`vaults`) import support, `ch.protonmail.android` and Compose autofill matching, manifest permission stripping via `tools:node="remove"`, TOTP SHA-256/512 support, and a quiet Support Fuin card in Settings.

---

## 🛡️ Key Changes & Improvements

1. **Full Proton Pass CSV & JSON Import (`src/services/importers/`):**
   - Fixes missing email identifiers when Proton Pass CSV leaves `username` blank; maps vault categories, notes, credit cards, and `data.json` with full Desktop importer parity.

2. **Proton Mail Autofill & Minimal Permission Policy (`AutofillDomainMatcher.kt`, `AutofillStructureParser.kt`, `app.json`):**
   - Connects curated `.ch` official packages such as `ch.protonmail.android` to `proton.me` / `protonmail.com` while enforcing APK SHA-256 certificate pinning and biometric confirmation.
   - Improves Jetpack Compose virtual leaf input detection and strips unused `RECORD_AUDIO`, `SYSTEM_ALERT_WINDOW`, and storage permissions from the Android manifest via `tools:node="remove"`.

3. **SHA-256/512 TOTP, Clean Dependencies & Support Card:**
   - Adds SHA-256/SHA-512 support to the TOTP engine, clears all production `npm audit` advisories, and adds a quiet "Support Fuin" card at the bottom of Settings.

---

## 🐞 Bug Fixes
- Fixed missing email usernames when importing Proton Pass CSV exports.
- Fixed `proton.me` entries not appearing automatically inside the native `ch.protonmail.android` app.

## ⚠️ Known Issues
- Inside third-party apps that do not emit Android Autofill Save signals, long-pressing an input field and choosing **Autofill → Pick from Fuin Vault** once pins that entry to the app for future automatic prompts.

## ⬆️ Upgrading
- Did the vault format change? No, existing `.enc` vaults and Desktop LAN P2P sync remain fully compatible.

---

## 📦 Verification

| Platform | File | Architecture |
|---|---|---|
| **Android** | [`Fuin-1.0.0-beta.13.apk`](https://github.com/Sombooo/FuinMobile/releases/download/v1.0.0-beta.13/Fuin-1.0.0-beta.13.apk) | Universal Android (arm64-v8a / armeabi-v7a / x86_64) |
| **Checksums** | [`SHA256SUMS.txt`](https://github.com/Sombooo/FuinMobile/releases/download/v1.0.0-beta.13/SHA256SUMS.txt) | SHA-256 Verification |

```bash
sha256sum -c SHA256SUMS.txt
```
