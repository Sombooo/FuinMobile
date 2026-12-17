# SECURITY ARCHITECTURE

Fuin Mobile is engineered around a strict **zero-knowledge, offline-first, peer-to-peer** security model.

## 1. Local Vault Cryptography
- **Key Derivation (Argon2id):** Master passwords, recovery keys, and KDBX 4.0 exports use **Argon2id** (and Argon2d where required by KDBX files: `m = 65536` [64 MiB], `t = 3`, `p = 1`) executed locally through a compiled native C FFI library (`libfuin_argon2.so`).
- **Authenticated Encryption at Rest:** The local vault and portable `.fuin` backups are encrypted with **AES-256-GCM** using CSPRNG nonces and 128-bit authentication tags (`cryptography` / `cryptography_flutter`), persisted via atomic `.tmp` + `.bak` file replacement transactions (`allowBackup="false"`).
- **In-Memory Ephemeral Protection:** While unlocked, sensitive entry fields (passwords, TOTP seeds, card numbers/CVVs/PINs, secure notes, SSH/passkey private keys, hidden custom fields) stay encrypted in RAM under a per-session ephemeral AES-256-GCM key (`FuinSessionSecurity`), scrubbed on lock.
- **Brute-Force & Tamper Defense:**
  - Failed unlock attempts are persisted in `flutter_secure_storage` / Android Keystore with exponential backoff (`5s` up to `300s` starting at 3 failures) and automatic vault wipe after 15 consecutive failed attempts.
  - Destructive vault wipe from Settings additionally requires explicit typed confirmation (`SIFIRLA` / `RESET`), and recovery key regeneration requires explicit user confirmation.

## 2. Screen, Clipboard, Autofill & Passkey Hardening
- **Screen Capture Prevention:** `MainActivity.onCreate` synchronously sets `WindowManager.LayoutParams.FLAG_SECURE` to block screenshots, screen recording, and recent-apps thumbnail previews.
- **Auto-Expiring Clipboard:** Copied secrets use OS `EXTRA_IS_SENSITIVE` tagging (Android 13+) and scheduled `AlarmManager` (`ClipboardClearReceiver`) auto-clear after 30–45 seconds, verified against SHA-256 hashes so unrelated clipboard text is not erased.
- **Native Autofill & Passkeys:** `FuinAutofillService` and `FuinCredentialProviderService` verify calling app package names / APK signing certificate digests, isolate autofill state from the unlocked UI session (`AutofillSecureStore`), and gate prompts with Android `BiometricPrompt`.

## 3. Cross-Device P2P & Portability Security
- **Local LAN Sync (P2P):**
  - Initial trust is established once via optical QR pairing carrying a 256-bit CSPRNG `pairKey` (never cloud relays).
  - Sync requests/responses use **XChaCha20-Poly1305** AEAD (`AAD = FUIN_LAN_SYNC_V1_PROTOCOL`), strict `RFC1918` / loopback IPv4 validation, disabled HTTP redirects, `direction === 'response'` checks, `requestNonce` cryptographic binding, 120-second timestamp windows, and 5-minute response-nonce replay protection.
  - `android:usesCleartextTraffic="true"` is declared exclusively to allow direct local HTTP sockets to validated private `RFC1918` / loopback LAN peers (where all payloads remain end-to-end encrypted with `XChaCha20-Poly1305` AEAD), while all external internet requests (HIBP breach checks and GitHub Release updates) strictly enforce HTTPS.
  - Two-way merging (`SyncMergeEngine`) uses deterministic LWW + history preservation with multi-type semantic key unification to prevent duplicate drift across Desktop and Mobile.
- **KDBX 4.0 & Verified Updates:** KDBX parsing rejects unsafe `<!DOCTYPE` / `<!ENTITY` (XXE) declarations, verifies HMAC-SHA256 header & block integrity, and bounds XML node depth/count. In-app updates enforce HTTPS trusted release URL allowlisting, mandatory SHA-256 digest verification, and signing certificate matching before install.

## Responsible Disclosure
If you discover a security vulnerability, please open a confidential GitHub Security Advisory (`Sombooo/FuinMobile`) before public disclosure.
