package com.sombooosteam.fuin

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.Locale

/**
 * Secure native Android self-updater helper:
 * - Streaming SHA-256 verification off the UI thread
 * - Verifies downloaded APK packageName, signing certificate continuity, and anti-downgrade versionCode
 * - Launches Android system PackageInstaller via scoped FuinUpdateFileProvider
 */
object FuinAppUpdaterHelper {

    @Volatile
    private var lastVerifiedApkPath: String? = null

    @Volatile
    private var lastVerifiedApkSha256: String? = null

    private fun getUpdateDir(context: Context): File {
        val dir = File(context.cacheDir, "fuin_updates")
        if (!dir.exists()) {
            dir.mkdirs()
        }
        return dir
    }

    private fun resolveSafeUpdateFile(context: Context, rawPath: String): File? {
        if (rawPath.isBlank()) return null
        val cleanPath = rawPath.trim().removePrefix("file://")
        val target = File(cleanPath)
        val allowedRoot = getUpdateDir(context).canonicalFile
        val canonicalTarget = target.canonicalFile
        val rootPrefix = allowedRoot.path + File.separator
        if (!canonicalTarget.path.startsWith(rootPrefix)) {
            return null
        }
        return canonicalTarget
    }

    private fun getLongVersionCode(info: PackageInfo): Long {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
    }

    @Suppress("DEPRECATION")
    private fun getArchivePackageInfoAndCertSha256(
        context: Context,
        apkPath: String,
    ): Pair<PackageInfo, String>? {
        val pm = context.packageManager
        val archiveInfo: PackageInfo = when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> {
                val combinedFlags =
                    (PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES)
                        .toLong()
                pm.getPackageArchiveInfo(
                    apkPath,
                    PackageManager.PackageInfoFlags.of(combinedFlags),
                )
            }
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.P -> {
                pm.getPackageArchiveInfo(
                    apkPath,
                    PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES,
                )
            }
            else -> {
                pm.getPackageArchiveInfo(apkPath, PackageManager.GET_SIGNATURES)
            }
        } ?: return null

        val certBytes: ByteArray? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = archiveInfo.signingInfo
            val signers = if (signingInfo != null) {
                if (signingInfo.hasMultipleSigners()) signingInfo.apkContentsSigners
                else signingInfo.signingCertificateHistory
            } else {
                null
            }
            signers?.firstOrNull()?.toByteArray()
                ?: archiveInfo.signatures?.firstOrNull()?.toByteArray()
        } else {
            archiveInfo.signatures?.firstOrNull()?.toByteArray()
        }

        if (certBytes == null || certBytes.isEmpty()) return null

        val digest = MessageDigest.getInstance("SHA-256").digest(certBytes)
        val hex = digest.joinToString("") { "%02x".format(Locale.ROOT, it) }
        return Pair(archiveInfo, hex)
    }

    private fun computeFileSha256Hex(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(65536)
        FileInputStream(file).use { fis ->
            while (true) {
                val read = fis.read(buffer)
                if (read <= 0) break
                md.update(buffer, 0, read)
            }
        }
        return md.digest().joinToString("") { "%02x".format(Locale.ROOT, it) }
    }

    private fun verifyApkIntegrityInternal(
        context: Context,
        apkFile: File,
        expectedSha256: String?,
    ): Pair<PackageInfo, String> {
        if (!apkFile.exists() || !apkFile.isFile || apkFile.length() < 1024L) {
            throw SecurityException("APK_FILE_INVALID")
        }

        val cleanExpected = expectedSha256?.trim()?.lowercase(Locale.ROOT) ?: ""
        if (cleanExpected.isEmpty()) {
            apkFile.delete()
            throw SecurityException("APK_SHA256_REQUIRED")
        }
        if (!Regex("^[0-9a-f]{64}$").matches(cleanExpected)) {
            apkFile.delete()
            throw SecurityException("EXPECTED_SHA256_MALFORMED")
        }
        val actualSha256 = computeFileSha256Hex(apkFile)
        val matches = MessageDigest.isEqual(
            actualSha256.toByteArray(Charsets.UTF_8),
            cleanExpected.toByteArray(Charsets.UTF_8),
        )
        if (!matches) {
            apkFile.delete()
            throw SecurityException("APK_SHA256_MISMATCH")
        }

        val parsed = getArchivePackageInfoAndCertSha256(context, apkFile.absolutePath)
        if (parsed == null) {
            apkFile.delete()
            throw SecurityException("APK_ARCHIVE_CORRUPT_OR_UNSIGNED")
        }
        val (archiveInfo, archiveCertSha256) = parsed

        if (archiveInfo.packageName != context.packageName) {
            apkFile.delete()
            throw SecurityException("APK_PACKAGE_MISMATCH")
        }

        val installedCertSha256 = AutofillDomainMatcher.getApkSignatureSha256(
            context,
            context.packageName,
        )
        if (installedCertSha256.isNullOrEmpty()) {
            apkFile.delete()
            throw SecurityException("INSTALLED_SIGNATURE_UNAVAILABLE")
        }

        val certMatches = MessageDigest.isEqual(
            archiveCertSha256.toByteArray(Charsets.UTF_8),
            installedCertSha256.lowercase(Locale.ROOT).toByteArray(Charsets.UTF_8),
        )
        if (!certMatches) {
            apkFile.delete()
            throw SecurityException("APK_SIGNATURE_MISMATCH")
        }

        val installedInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.packageManager.getPackageInfo(
                context.packageName,
                PackageManager.PackageInfoFlags.of(0L),
            )
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(context.packageName, 0)
        }

        val installedCode = getLongVersionCode(installedInfo)
        val archiveCode = getLongVersionCode(archiveInfo)
        if (archiveCode < installedCode) {
            apkFile.delete()
            throw SecurityException("APK_VERSION_DOWNGRADE_BLOCKED")
        }

        return Pair(archiveInfo, actualSha256)
    }

    fun getAppVersionInfo(context: Context): Map<String, Any> {
        val pm = context.packageManager
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0L))
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageInfo(context.packageName, 0)
        }
        return mapOf(
            "versionName" to (info.versionName ?: "1.0.0"),
            "versionCode" to getLongVersionCode(info),
            "packageName" to context.packageName,
        )
    }

    fun getUpdateTargetFilePath(context: Context): String {
        lastVerifiedApkPath = null
        lastVerifiedApkSha256 = null
        val target = File(getUpdateDir(context), "fuin-update.apk")
        if (target.exists()) {
            target.delete()
        }
        return target.absolutePath
    }

    fun canInstallPackages(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.packageManager.canRequestPackageInstalls()
        } else {
            true
        }
    }

    fun openInstallPermissionSettings(context: Context): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val intent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${context.packageName}"),
                ).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(intent)
            }
            true
        } catch (_: Exception) {
            val fallback = Intent(Settings.ACTION_SECURITY_SETTINGS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(fallback)
            true
        }
    }

    fun verifyDownloadedApk(
        context: Context,
        filePath: String,
        expectedSha256: String?,
    ): Map<String, Any> {
        lastVerifiedApkPath = null
        lastVerifiedApkSha256 = null
        val safeFile = resolveSafeUpdateFile(context, filePath)
            ?: throw SecurityException("UNSAFE_UPDATE_PATH")
        val (archiveInfo, verifiedSha256) =
            verifyApkIntegrityInternal(context, safeFile, expectedSha256)
        lastVerifiedApkPath = safeFile.absolutePath
        lastVerifiedApkSha256 = verifiedSha256
        return mapOf(
            "verified" to true,
            "path" to safeFile.absolutePath,
            "sha256" to verifiedSha256,
            "versionName" to (archiveInfo.versionName ?: ""),
            "versionCode" to getLongVersionCode(archiveInfo),
        )
    }

    fun installVerifiedApk(context: Context, filePath: String): Boolean {
        val safeFile = resolveSafeUpdateFile(context, filePath)
            ?: throw SecurityException("UNSAFE_UPDATE_PATH")
        val expectedPath = lastVerifiedApkPath
        val expectedHash = lastVerifiedApkSha256
        if (expectedPath != safeFile.absolutePath || expectedHash.isNullOrEmpty()) {
            throw SecurityException("APK_SHA256_REQUIRED")
        }

        verifyApkIntegrityInternal(context, safeFile, expectedHash)

        val authority = "${context.packageName}.apkupdateprovider"
        val contentUri = FileProvider.getUriForFile(context, authority, safeFile)
        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(contentUri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(installIntent)
        return true
    }

    fun cleanupUpdateCache(context: Context): Boolean {
        return try {
            lastVerifiedApkPath = null
            lastVerifiedApkSha256 = null
            val dir = File(context.cacheDir, "fuin_updates")
            if (dir.exists() && dir.isDirectory) {
                dir.listFiles()?.forEach { f ->
                    try {
                        f.delete()
                    } catch (_: Exception) {
                    }
                }
            }
            true
        } catch (_: Exception) {
            false
        }
    }
}
