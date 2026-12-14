# PRIVACY POLICY & DISCLOSURES

Fuin Mobile is built on a strict **local-first, zero-knowledge** privacy model.

## 1. What We Do Not Collect
- **No Cloud Infrastructure:** Your vault is never uploaded to or stored on any remote server.
- **No User Accounts:** Fuin Mobile requires no sign-up, email address, or personal identifier.
- **No Telemetry or Analytics:** Fuin Mobile contains zero analytics SDKs, advertising identifiers, or crash-reporting trackers.

## 2. Local Data Storage
All passwords, TOTP secrets, payment cards, SSH keys, passkeys, and notes are encrypted with **AES-256-GCM** using keys derived via **Argon2id**, and stored exclusively in your device's sandboxed application storage and hardware-backed Android Keystore (`flutter_secure_storage`). Android system cloud backups (`android:allowBackup="false"`) are explicitly disabled.

## 3. Cross-Device Synchronization
Your data only moves between your own devices when you explicitly initiate a sync session:
- **Local LAN Sync (P2P):** Transfers `XChaCha20-Poly1305` encrypted vault packets directly between Fuin Mobile and Fuin Desktop over your private local network (`RFC1918` Wi-Fi or phone hotspot) while Desktop's temporary 120-second listener is active. Initial device trust is established once via an optical QR code pairing exchange. No third-party servers, relays, or cloud intermediaries are ever involved.

## 4. Device Permissions
- **Camera (`CAMERA`):** Used exclusively on demand inside the offline CameraX + ZXing scanner to read the Desktop device pairing QR code and `otpauth://` 2FA QR codes.
- **Biometrics (`USE_BIOMETRIC`):** Used locally to unlock your vault or approve autofill/passkey prompts via Android `BiometricPrompt`.
- **Install Packages (`REQUEST_INSTALL_PACKAGES`):** Used only when you explicitly initiate an in-app update from GitHub Releases after SHA-256 and APK signing certificate verification succeed.

## 5. Optional External Network Requests & Local LAN Transport
Fuin Mobile operates completely offline by default. Network requests (`INTERNET`) occur only in these user-initiated scenarios:
1. **Password Breach Check (HIBP k-Anonymity, HTTPS):** When you manually run a breach check from Security Health, Fuin Mobile sends only the first **5 hex characters** of each password's SHA-1 hash to `https://api.pwnedpasswords.com/range/`. Full hashes and plaintext passwords never leave your device.
2. **Release Update Check (HTTPS):** Checking for app updates queries GitHub Releases (`https://api.github.com/repos/Sombooo/FuinMobile/releases`) over HTTPS, downloads strictly from trusted `/Sombooo/FuinMobile/releases/download/` URLs, and verifies both SHA-256 checksums and Android signing certificate continuity before launching the installer.
3. **Local LAN P2P Sync:** Connects directly over your local Wi-Fi/hotspot strictly to validated private `RFC1918` / loopback IPv4 addresses (HTTP redirects disabled).
