# SECURITY ARCHITECTURE

Fuin Mobile is engineered around a strict **zero-knowledge, offline-first, peer-to-peer** security model.

## 1. Local Vault Cryptography
- **Key Derivation (Argon2id):** Master passwords, recovery keys, and KDBX 4.0 exports use **Argon2id** (and Argon2d where required by KDBX files: `m = 65536` [64 MiB], `t = 3`, `p = 1`) executed locally through a compiled native C FFI library (`libfuin_argon2.so`).
- **Authenticated Encryption at Rest:** The local vault and portable `.fuin` backups are encrypted with **AES-256-GCM** using CSPRNG nonces and 128-bit authentication tags (`cryptography` / `cryptography_flutter`), persisted via atomic `.tmp` + `.bak` file replacement transactions (`allowBackup="false"`).
- **In-Memory Ephemeral Protection:** While unlocked, sensitive entry fields (passwords, TOTP seeds, card numbers/CVVs/PINs, secure notes, SSH/passkey private keys, hidden custom fields) stay encrypted in RAM under a per-session ephemeral AES-256-GCM key (`FuinSessionSecurity`), and the unlocked master password is held in a zeroizable `Uint8List` buffer rather than an immutable `String`. On `paused`/`hidden` or native `ACTION_SCREEN_OFF`, "Immediate" (`0 min`) auto-lock wipes keys and master password bytes immediately (with deferral only while an active disk write, sync, or import/export is in flight, and suppression while an in-app QR/SAF modal is open on `paused` though `ACTION_SCREEN_OFF` still locks), while timed modes arm a background lock timer so keys do not linger in RAM.
- **Hardware-Backed Biometric Unlock:** Main-app biometric unlock (`FuinBiometricKeyStore`) strictly requires Class 3 (`BIOMETRIC_STRONG`) authentication bound to an `AndroidKeyStore` AES-256-GCM `BiometricPrompt.CryptoObject` with domain-separated AAD (`fuin-vault-biometric-v1`), `setInvalidatedByBiometricEnrollment(true)`, `setUnlockedDeviceRequired(true)`, and no `DEVICE_CREDENTIAL` fallback. Devices advertising `FEATURE_STRONGBOX_KEYSTORE` enforce StrongBox with zero silent downgrade to TEE; devices without StrongBox use hardware TEE, and software-only keys are always rejected. Encrypted biometric blobs live in `noBackupFilesDir`, require a manual master-password unlock once after every device reboot (`Settings.Global.BOOT_COUNT`), are zero-trust invalidated on master password changes, and unlock via a byte-only (`Uint8List`) path that scrubs returned secret bytes immediately after decryption.
- **Brute-Force & Tamper Defense:**
  - Failed unlock attempts are persisted in `flutter_secure_storage` / Android Keystore with an HMAC-SHA256 integrity tag (`fuin_lockout_mac`) and exponential backoff (`5s`, `15s`, `30s`, `60s`, `120s`, capped at `300s`, starting at 3 consecutive failures). Any tampering or malformed lockout state fails closed into a `300s` safety lockout. Offline vaults intentionally avoid silent automatic wipe after failed attempts to prevent accidental permanent data loss.
  - Destructive vault wipe from Settings additionally requires explicit typed confirmation (`SIFIRLA` / `RESET`), and recovery key regeneration requires explicit user confirmation.

## 2. Screen, Clipboard, Autofill & Passkey Hardening
- **Screen Capture, Overlay & Backup Prevention:** All sensitive Activities (`MainActivity`, `AutofillAuthActivity`, `FuinPasskeyActivity`, `FuinQrScannerActivity`) synchronously enforce `WindowManager.LayoutParams.FLAG_SECURE` and `window.setHideOverlayWindows(true)` (Android 12+ with `HIDE_OVERLAY_WINDOWS`) in `onCreate` to block screenshots, screen recording, recent-apps thumbnails, and tapjacking overlays. `AndroidManifest.xml` disables cloud/device backups via `allowBackup="false"`, `fullBackupContent="false"`, and `data_extraction_rules.xml`, and enables `android:memtagMode="async"`.
- **Auto-Expiring Clipboard:** Copied secrets use OS `EXTRA_IS_SENSITIVE` tagging (Android 13+) and scheduled `AlarmManager` (`ClipboardClearReceiver`) auto-clear after 30–45 seconds, verified against SHA-256 hashes so unrelated clipboard text is not erased.
- **Native Autofill & Passkeys:** `FuinAutofillService` and `FuinCredentialProviderService` verify calling app package names / APK signing certificate digests, isolate autofill state from the unlocked UI session (`AutofillSecureStore`, also cleared immediately on `ACTION_SCREEN_OFF`), and gate prompts with Android `BiometricPrompt` (`BIOMETRIC_STRONG` + Keystore `CryptoObject`).

## 3. Cross-Device P2P & Portability Security
- **Local LAN Sync (P2P):**
  - Initial trust is established once via optical QR pairing carrying a 256-bit CSPRNG `pairKey` (never cloud relays).
  - Sync requests/responses use **XChaCha20-Poly1305** AEAD (`AAD = FUIN_LAN_SYNC_V1_PROTOCOL`), strict `RFC1918` / loopback IPv4 validation, disabled HTTP redirects, `direction === 'response'` checks, `requestNonce` cryptographic binding, 120-second timestamp windows, and 5-minute response-nonce replay protection.
  - `AndroidManifest.xml` enforces `android:usesCleartextTraffic="false"` and `network_security_config.xml` (trusting system CAs only), so the Android platform HTTP stack blocks cleartext traffic and user-installed CAs. Direct LAN P2P sync runs exclusively in Dart (`dart:io` sockets in `lan_sync_service.dart`) against validated private `RFC1918` / loopback peers with end-to-end `XChaCha20-Poly1305` AEAD payloads, while all external internet requests (HIBP breach checks and GitHub Release updates) strictly enforce HTTPS.
  - Two-way merging (`SyncMergeEngine`) uses deterministic LWW + history preservation with multi-type semantic key unification to prevent duplicate drift across Desktop and Mobile.
- **KDBX 4.0 & Verified Updates:** KDBX parsing rejects unsafe `<!DOCTYPE` / `<!ENTITY` (XXE) declarations, verifies HMAC-SHA256 header & block integrity, and bounds XML node depth/count. In-app updates enforce HTTPS trusted release URL allowlisting, mandatory SHA-256 digest verification, and signing certificate matching before install.

## 4. Vulnerability Reporting & Responsible Disclosure
We welcome security researchers and independent auditors to inspect Fuin Mobile's open-source codebase. Fuin Mobile maintains an RFC 9116 security policy:

- **Confidential Advisories (Preferred):** Report vulnerabilities privately via [GitHub Security Advisories](https://github.com/Sombooo/FuinMobile/security/advisories) before public disclosure.
- **Security Contact:** [hellofuin@gmail.com](mailto:hellofuin@gmail.com)
- **RFC 9116 Policy:** [/.well-known/security.txt](./.well-known/security.txt)
- **Coordinated Disclosure Process:** Please include reproduction steps, affected version/commit, and impact assessment. We review reports, coordinate a fix before public disclosure, and credit researchers in release notes when requested.

## 5. Release Verification
- Step-by-step instructions for verifying APK checksums (`SHA256SUMS.txt`), signing certificate SHA-256 fingerprints, CycloneDX SBOMs, and GitHub SLSA Build Provenance attestations are documented in [`VERIFYING_RELEASES.md`](./VERIFYING_RELEASES.md).
