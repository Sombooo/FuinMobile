# Contributing to Fuin Mobile

Thank you for helping keep Fuin Mobile safe, simple, and dependable. Contributions of bug reports, documentation improvements, security fixes, and well-scoped features are welcome.

## Reporting Bugs vs. Security Vulnerabilities

- **Bugs and feature ideas:** Open an issue on [GitHub Issues](https://github.com/Sombooo/FuinMobile/issues) with clear reproduction steps, your Android version, device model, and Fuin Mobile version. Never include real passwords, vault files, or personal secrets in issues.
- **Security vulnerabilities:** **Do not open a public issue.** Follow [`SECURITY.md`](./SECURITY.md) to report confidentially via [GitHub Security Advisories](https://github.com/Sombooo/FuinMobile/security/advisories) or email [hellofuin@gmail.com](mailto:hellofuin@gmail.com).

## Architectural Invariants

Every pull request must preserve Fuin Mobile's core guarantees:

- **Zero cloud & zero telemetry:** Fuin Mobile is 100% offline-first. No analytics, tracking, central servers, or background cloud sync.
- **Cryptography:** Use native C FFI **Argon2id / Argon2d** (`libfuin_argon2.so`) and authenticated **AES-256-GCM** / **XChaCha20-Poly1305**. Do not introduce plain SHA-256/MD5 password hashing or unauthenticated modes.
- **Offline release keystore policy:** Release signing keys stay strictly offline on the maintainer's machine and must never be committed or stored in CI secrets.
- **Screen & biometric protection:** Keep `FLAG_SECURE`, `setHideOverlayWindows(true)`, `allowBackup="false"`, and hardware-backed `BIOMETRIC_STRONG` `CryptoObject` checks enabled in production.
- **Optical pairing & LAN P2P sync:** QR codes are strictly for one-time initial device pairing; vault sync runs directly over validated private LAN / hotspot peers.
- **Design system & i18n:** Follow Fuin's Warm Dark / Warm Paper palette and keep Turkish and English translation keys in 1:1 parity.

## Pull Request & Commit Workflow

1. Fork or create a feature branch from `main` (for example, `fix/autofill-isolation` or `docs/verifying-releases`).
2. Keep each PR focused on a single concern.
3. Sign your commits with SSH or GPG (`git commit -S`).
4. Run the local verification commands below before opening a PR.
5. Open a pull request against `main` and wait for **Flutter Analyze & Domain Test Suites** to pass.

## Local Verification

```bash
# Fetch Dart/Flutter dependencies
flutter pub get

# Static analysis
flutter analyze

# Build host Argon2 FFI library (Linux/macOS)
bash tool/build_host_argon2.sh

# Full automated test suite (crypto, storage, sync, security, UI)
flutter test

# Verify Android Kotlin compilation
cd android && ./gradlew :app:compileDebugKotlin

# Generate CycloneDX 1.5 & SPDX 2.3 SBOMs
dart run tool/generate_sbom.dart build/sbom
```

For cryptographic, autofill, or packaging changes, please also review [`SECURITY.md`](./SECURITY.md) and [`THREAT_MODEL.md`](./THREAT_MODEL.md).

## License

By contributing to Fuin Mobile, you agree that your contributions will be licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)**, matching [`LICENSE`](./LICENSE).
