# Verifying Fuin Mobile Releases

Fuin Mobile follows an **offline release keystore policy**: the Android signing keystore never leaves the maintainer's trusted machine and is never uploaded to CI secrets.

GitHub Actions builds an unsigned release artifact for reproducibility and publishes **CycloneDX 1.5 / SPDX 2.3 SBOMs** plus **SLSA Build Provenance** attestations. The maintainer then builds and signs the final release APK offline and attaches it alongside `SHA256SUMS.txt`.

---

## Quick Verification

Download the release APK and `SHA256SUMS.txt` from [GitHub Releases](https://github.com/Sombooo/FuinMobile/releases) into the same directory, then verify:

### 1. Verify the APK SHA-256 Checksum

**macOS:**

```bash
shasum -a 256 --ignore-missing -c SHA256SUMS.txt
```

**Linux:**

```bash
sha256sum --ignore-missing -c SHA256SUMS.txt
```

**Windows (PowerShell):**

```powershell
Get-FileHash .\fuin-mobile-<version>.apk -Algorithm SHA256
```

Compare the printed hex digest (case-insensitive) against the matching line in `SHA256SUMS.txt`.

### 2. Verify the APK Signing Certificate

Using Android Build Tools (`apksigner`):

```bash
apksigner verify --print-certs fuin-mobile-<version>.apk
```

Or using Java's `keytool`:

```bash
keytool -printcert -jarfile fuin-mobile-<version>.apk
```

Confirm that:
- The APK passes signature verification with no errors.
- The certificate **SHA-256 digest** matches the digest of your previously installed Fuin Mobile release (never accept a debug certificate or a changed certificate).

### 3. Verify SLSA Build Provenance & CycloneDX SBOM (CI Artifacts)

Using the [GitHub CLI](https://cli.github.com/), you can verify the CI-built unsigned verification artifact and attached CycloneDX SBOM attestation:

```bash
# 1. Verify SLSA Build Provenance
gh attestation verify fuin-mobile-<version>-unsigned.apk --repo Sombooo/FuinMobile

# 2. Verify attached CycloneDX SBOM attestation
gh attestation verify fuin-mobile-<version>-unsigned.apk --repo Sombooo/FuinMobile --predicate-type https://cyclonedx.org/bom
```

Standalone SBOM files (`fuin-mobile-sbom.cdx.json` and `fuin-mobile-sbom.spdx.json`) are attached directly to every GitHub Release.

---

## Built-In In-App Updater Protections

When updating from inside Fuin Mobile, [`FuinAppUpdaterHelper.kt`](./android/app/src/main/kotlin/com/sombooosteam/fuin/FuinAppUpdaterHelper.kt) enforces:
- **HTTPS release allowlist:** Only official `https://github.com/Sombooo/FuinMobile/releases/download/*.apk` URLs without credentials are accepted.
- **SHA-256 verification:** Streams and verifies the downloaded APK digest off the UI thread before launching Android's PackageInstaller.
- **Signing-certificate continuity:** Rejects APKs whose package name or signing certificate does not match the currently installed app.
- **Anti-downgrade guard:** Rejects APKs with a lower `versionCode`.
