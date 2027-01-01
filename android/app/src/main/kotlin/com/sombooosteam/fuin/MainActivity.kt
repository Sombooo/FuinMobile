package com.sombooosteam.fuin

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Base64
import android.view.WindowManager
import android.view.autofill.AutofillManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.nio.charset.StandardCharsets

class MainActivity : FlutterFragmentActivity() {

    companion object {
        private const val CH_AUTOFILL = "com.sombooosteam.fuin/autofill"
        private const val CH_CLIPBOARD = "com.sombooosteam.fuin/clipboard"
        private const val CH_BIOMETRIC = "com.sombooosteam.fuin/biometric"
        private const val CH_QR = "com.sombooosteam.fuin/qr"
        private const val CH_FILE = "com.sombooosteam.fuin/file"
        private const val CH_UPDATER = "com.sombooosteam.fuin/updater"
        private const val CH_LIFECYCLE = "com.sombooosteam.fuin/lifecycle"

        private const val REQ_QR_SCAN = 9101
        private const val REQ_PICK_FILE = 9102
        private const val REQ_SAVE_FILE = 9103
        private const val MAX_IMPORT_BYTES = 16 * 1024 * 1024
    }

    private var lifecycleChannel: MethodChannel? = null
    private var screenOffReceiver: BroadcastReceiver? = null
    private var pendingQrResult: MethodChannel.Result? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveContent: String? = null
    private var pendingSaveBytes: ByteArray? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Enforce screen capture protection and tapjacking overlay defense synchronously at startup
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            window.setHideOverlayWindows(true)
        }
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == Intent.ACTION_SCREEN_OFF) {
                    AutofillSecureStore.clearSession(this@MainActivity)
                    runOnUiThread {
                        lifecycleChannel?.invokeMethod("onScreenOff", null)
                    }
                }
            }
        }
        screenOffReceiver = receiver
        runCatching {
            ContextCompat.registerReceiver(
                this,
                receiver,
                IntentFilter(Intent.ACTION_SCREEN_OFF),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
        }
    }

    override fun onDestroy() {
        screenOffReceiver?.let { receiver ->
            runCatching { unregisterReceiver(receiver) }
        }
        screenOffReceiver = null
        lifecycleChannel = null
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        lifecycleChannel = MethodChannel(messenger, CH_LIFECYCLE)
        MethodChannel(messenger, CH_AUTOFILL).setMethodCallHandler(::handleAutofill)
        MethodChannel(messenger, CH_CLIPBOARD).setMethodCallHandler(::handleClipboard)
        MethodChannel(messenger, CH_BIOMETRIC).setMethodCallHandler(::handleBiometric)
        MethodChannel(messenger, CH_QR).setMethodCallHandler(::handleQr)
        MethodChannel(messenger, CH_FILE).setMethodCallHandler(::handleFile)
        MethodChannel(messenger, CH_UPDATER).setMethodCallHandler(::handleUpdater)
    }

    private fun handleAutofill(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "isAutofillEnabled" -> {
                    val enabled = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        getSystemService(AutofillManager::class.java)
                            ?.hasEnabledAutofillServices() ?: false
                    } else {
                        false
                    }
                    result.success(enabled)
                }
                "prepareBiometricKey" -> {
                    val ok = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        AutofillSecureStore.ensureBiometricAuthKey(this)
                    } else {
                        false
                    }
                    result.success(ok)
                }
                "isPasskeyProviderEnabled" -> {
                    val enabled = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        val credManager = getSystemService(android.credentials.CredentialManager::class.java)
                        val comp = ComponentName(this, FuinCredentialProviderService::class.java)
                        try {
                            credManager?.isEnabledCredentialProviderService(comp) ?: false
                        } catch (_: Throwable) {
                            false
                        }
                    } else {
                        false
                    }
                    result.success(enabled)
                }
                "openAutofillSettings" -> {
                    openSystemAutofillSettings()
                    result.success(true)
                }
                "syncAutofillVault" -> {
                    val entriesJson = call.argument<String>("entriesJson") ?: "[]"
                    val timeoutMs = (call.argument<Number>("timeoutMs")?.toLong() ?: 60_000L)
                        .coerceAtLeast(0L)
                    AutofillSecureStore.saveVaultEntries(this, entriesJson, timeoutMs)
                    result.success(true)
                }
                "syncAutofillVaultWithPasskeys" -> {
                    val entriesJson = call.argument<String>("entriesJson") ?: "[]"
                    val passkeysJson = call.argument<String>("passkeysJson") ?: "[]"
                    val timeoutMs = (call.argument<Number>("timeoutMs")?.toLong() ?: 60_000L)
                        .coerceAtLeast(0L)
                    AutofillSecureStore.saveVaultEntriesAndPasskeys(
                        this,
                        entriesJson,
                        passkeysJson,
                        timeoutMs,
                    )
                    result.success(true)
                }
                "peekPendingSaves" -> {
                    result.success(AutofillSecureStore.peekPendingSavesJson(this))
                }
                "ackPendingSaves" -> {
                    val idsJson = call.argument<String>("consumedIdsJson") ?: "[]"
                    AutofillSecureStore.ackPendingSaves(this, idsJson)
                    result.success(true)
                }
                "clearAutofillVault" -> {
                    AutofillSecureStore.clearAll(this)
                    result.success(true)
                }
                "lockAutofillSession" -> {
                    AutofillSecureStore.clearSession(this)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("AUTOFILL_ERROR", e.message, null)
        }
    }

    private fun openSystemAutofillSettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            try {
                startActivity(
                    Intent("android.settings.CREDENTIAL_PROVIDER").apply {
                        data = Uri.parse("package:$packageName")
                    },
                )
                return
            } catch (_: Exception) {
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                startActivity(
                    Intent(Settings.ACTION_REQUEST_SET_AUTOFILL_SERVICE).apply {
                        data = Uri.parse("package:$packageName")
                    },
                )
                return
            } catch (_: Exception) {
            }
        }
        startActivity(Intent(Settings.ACTION_SETTINGS))
    }

    private fun handleClipboard(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "copySensitive" -> {
                    val text = call.argument<String>("text") ?: ""
                    val durationMs = (call.argument<Number>("durationMs")?.toLong() ?: 30_000L)
                        .coerceAtLeast(0L)
                    val isSensitive = call.argument<Boolean>("isSensitive") ?: true
                    FuinClipboardHelper.copyToClipboard(
                        applicationContext,
                        text,
                        durationMs,
                        isSensitive,
                    )
                    result.success(true)
                }
                "clearNow" -> {
                    FuinClipboardHelper.clearNow(applicationContext)
                    result.success(true)
                }
                "clearIfExpired" -> {
                    result.success(FuinClipboardHelper.clearIfExpired(applicationContext))
                }
                "cancelPendingClear" -> {
                    FuinClipboardHelper.cancelPendingClear(applicationContext)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("CLIPBOARD_ERROR", e.message, null)
        }
    }

    private fun handleBiometric(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> {
                result.success(FuinBiometricKeyStore.isStrongBiometricAvailable(this))
            }
            "getStatus" -> {
                result.success(FuinBiometricKeyStore.getStatus(this))
            }
            "markManualUnlock" -> {
                result.success(FuinBiometricKeyStore.markManualUnlockBootCount(this))
            }
            "clearSecret" -> {
                result.success(FuinBiometricKeyStore.clearAll(this))
            }
            "enrollSecret" -> {
                val title = call.argument<String>("title") ?: "Fuin"
                val subtitle = call.argument<String>("subtitle") ?: ""
                val negativeButton = (call.argument<String>("negativeButton") ?: "").ifBlank { "Cancel" }
                val secretBytes = call.argument<ByteArray>("secretBytes")
                if (secretBytes == null || secretBytes.isEmpty()) {
                    result.success(
                        mapOf(
                            "ok" to false,
                            "securityLevel" to "none",
                            "status" to "invalid_input",
                        ),
                    )
                    return
                }
                if (!FuinBiometricKeyStore.isStrongBiometricAvailable(this)) {
                    secretBytes.fill(0)
                    result.success(
                        mapOf(
                            "ok" to false,
                            "securityLevel" to "none",
                            "status" to "unavailable",
                        ),
                    )
                    return
                }
                val prep = FuinBiometricKeyStore.createEnrollCipher(this)
                if (prep == null) {
                    secretBytes.fill(0)
                    result.success(
                        mapOf(
                            "ok" to false,
                            "securityLevel" to "none",
                            "status" to "hardware_unavailable",
                        ),
                    )
                    return
                }
                val (cipher, level) = prep
                val promptInfo = BiometricPrompt.PromptInfo.Builder()
                    .setTitle(title)
                    .apply { if (subtitle.isNotEmpty()) setSubtitle(subtitle) }
                    .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
                    .setNegativeButtonText(negativeButton)
                    .build()

                var settled = false
                val executor = ContextCompat.getMainExecutor(this)
                val prompt = BiometricPrompt(
                    this,
                    executor,
                    object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(
                            authResult: BiometricPrompt.AuthenticationResult,
                        ) {
                            if (settled) return
                            settled = true
                            val stored = try {
                                FuinBiometricKeyStore.finishEnrollAndStore(
                                    this@MainActivity,
                                    authResult.cryptoObject?.cipher ?: cipher,
                                    secretBytes,
                                )
                            } finally {
                                secretBytes.fill(0)
                            }
                            result.success(
                                mapOf(
                                    "ok" to stored,
                                    "securityLevel" to if (stored) level.wireName else "none",
                                    "status" to if (stored) "ok" else "error",
                                ),
                            )
                        }

                        override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                            if (settled) return
                            settled = true
                            secretBytes.fill(0)
                            result.success(
                                mapOf(
                                    "ok" to false,
                                    "securityLevel" to "none",
                                    "status" to "cancelled",
                                ),
                            )
                        }
                    },
                )
                try {
                    prompt.authenticate(promptInfo, BiometricPrompt.CryptoObject(cipher))
                } catch (_: Throwable) {
                    if (!settled) {
                        settled = true
                        secretBytes.fill(0)
                        result.success(
                            mapOf(
                                "ok" to false,
                                "securityLevel" to "none",
                                "status" to "error",
                            ),
                        )
                    }
                }
            }
            "unlockSecret" -> {
                val title = call.argument<String>("title") ?: "Fuin"
                val subtitle = call.argument<String>("subtitle") ?: ""
                val negativeButton = (call.argument<String>("negativeButton") ?: "").ifBlank { "Cancel" }
                if (!FuinBiometricKeyStore.isStrongBiometricAvailable(this)) {
                    result.success(mapOf("status" to "unavailable"))
                    return
                }
                when (val prep = FuinBiometricKeyStore.prepareDecryptCipher(this)) {
                    FuinBiometricKeyStore.DecryptCipherPrep.RebootRequired -> {
                        result.success(mapOf("status" to "reboot_required"))
                    }
                    FuinBiometricKeyStore.DecryptCipherPrep.Invalidated -> {
                        result.success(mapOf("status" to "invalidated"))
                    }
                    FuinBiometricKeyStore.DecryptCipherPrep.Unavailable -> {
                        result.success(mapOf("status" to "unavailable"))
                    }
                    is FuinBiometricKeyStore.DecryptCipherPrep.Ready -> {
                        val cipher = prep.cipher
                        val ciphertext = prep.ciphertext
                        val promptInfo = BiometricPrompt.PromptInfo.Builder()
                            .setTitle(title)
                            .apply { if (subtitle.isNotEmpty()) setSubtitle(subtitle) }
                            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
                            .setNegativeButtonText(negativeButton)
                            .build()

                        var settled = false
                        val executor = ContextCompat.getMainExecutor(this)
                        val prompt = BiometricPrompt(
                            this,
                            executor,
                            object : BiometricPrompt.AuthenticationCallback() {
                                override fun onAuthenticationSucceeded(
                                    authResult: BiometricPrompt.AuthenticationResult,
                                ) {
                                    if (settled) return
                                    settled = true
                                    var plain: ByteArray? = null
                                    try {
                                        plain = FuinBiometricKeyStore.finishDecrypt(
                                            authResult.cryptoObject?.cipher ?: cipher,
                                            ciphertext,
                                        )
                                        if (plain != null && plain.isNotEmpty()) {
                                            result.success(
                                                mapOf(
                                                    "status" to "ok",
                                                    "secretBytes" to plain,
                                                ),
                                            )
                                        } else {
                                            result.success(mapOf("status" to "error"))
                                        }
                                    } finally {
                                        plain?.fill(0)
                                        ciphertext.fill(0)
                                    }
                                }

                                override fun onAuthenticationError(
                                    errorCode: Int,
                                    errString: CharSequence,
                                ) {
                                    if (settled) return
                                    settled = true
                                    ciphertext.fill(0)
                                    result.success(mapOf("status" to "cancelled"))
                                }
                            },
                        )
                        try {
                            prompt.authenticate(promptInfo, BiometricPrompt.CryptoObject(cipher))
                        } catch (_: Throwable) {
                            if (!settled) {
                                settled = true
                                ciphertext.fill(0)
                                result.success(mapOf("status" to "error"))
                            }
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun handleQr(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "scanQr") {
            result.notImplemented()
            return
        }
        if (pendingQrResult != null) {
            pendingQrResult?.success(null)
            pendingQrResult = null
        }
        pendingQrResult = result
        val intent = Intent(this, FuinQrScannerActivity::class.java).apply {
            putExtra(FuinQrScannerActivity.EXTRA_TITLE, call.argument<String>("title"))
            putExtra(FuinQrScannerActivity.EXTRA_HINT, call.argument<String>("hint"))
        }
        startActivityForResult(intent, REQ_QR_SCAN)
    }

    private fun handleFile(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickFile" -> {
                if (pendingPickResult != null) {
                    pendingPickResult?.success(null)
                    pendingPickResult = null
                }
                pendingPickResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                }
                startActivityForResult(intent, REQ_PICK_FILE)
            }
            "saveExportFile" -> {
                val fileName = call.argument<String>("fileName") ?: "fuin-backup.fuin"
                val content = call.argument<String>("content") ?: ""
                if (pendingSaveResult != null) {
                    pendingSaveResult?.success(false)
                    pendingSaveResult = null
                }
                pendingSaveBytes = null
                pendingSaveContent = content
                pendingSaveResult = result
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/octet-stream"
                    putExtra(Intent.EXTRA_TITLE, fileName)
                }
                startActivityForResult(intent, REQ_SAVE_FILE)
            }
            "saveExportBytes" -> {
                val fileName = call.argument<String>("fileName") ?: "fuin-backup.kdbx"
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null) {
                    result.success(false)
                    return
                }
                if (pendingSaveResult != null) {
                    pendingSaveResult?.success(false)
                    pendingSaveResult = null
                }
                pendingSaveContent = null
                pendingSaveBytes = bytes
                pendingSaveResult = result
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/octet-stream"
                    putExtra(Intent.EXTRA_TITLE, fileName)
                }
                startActivityForResult(intent, REQ_SAVE_FILE)
            }
            "openExternalUrl" -> {
                val rawUrl = call.argument<String>("url")?.trim() ?: ""
                if (!rawUrl.startsWith("https://")) {
                    result.success(false)
                    return
                }
                try {
                    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(rawUrl)).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(intent)
                    result.success(true)
                } catch (_: Exception) {
                    result.success(false)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun handleUpdater(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "getAppVersionInfo" -> {
                    result.success(FuinAppUpdaterHelper.getAppVersionInfo(this))
                }
                "getUpdateTargetFilePath" -> {
                    result.success(FuinAppUpdaterHelper.getUpdateTargetFilePath(this))
                }
                "canInstallPackages" -> {
                    result.success(FuinAppUpdaterHelper.canInstallPackages(this))
                }
                "openInstallPermissionSettings" -> {
                    result.success(FuinAppUpdaterHelper.openInstallPermissionSettings(this))
                }
                "cleanupUpdateCache" -> {
                    Thread {
                        val cleaned = FuinAppUpdaterHelper.cleanupUpdateCache(applicationContext)
                        runOnUiThread { result.success(cleaned) }
                    }.start()
                }
                "verifyDownloadedApk" -> {
                    val filePath = call.argument<String>("filePath") ?: ""
                    val expectedSha256 = call.argument<String>("expectedSha256")
                    Thread {
                        try {
                            val map = FuinAppUpdaterHelper.verifyDownloadedApk(
                                applicationContext,
                                filePath,
                                expectedSha256,
                            )
                            runOnUiThread { result.success(map) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error(
                                    "APK_VERIFY_FAILED",
                                    e.message ?: "Verification failed",
                                    null,
                                )
                            }
                        }
                    }.start()
                }
                "installVerifiedApk" -> {
                    val filePath = call.argument<String>("filePath") ?: ""
                    Thread {
                        try {
                            val launched = FuinAppUpdaterHelper.installVerifiedApk(
                                applicationContext,
                                filePath,
                            )
                            runOnUiThread { result.success(launched) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error(
                                    "APK_INSTALL_FAILED",
                                    e.message ?: "Install failed",
                                    null,
                                )
                            }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("UPDATER_ERROR", e.message, null)
        }
    }

    @Deprecated("Required for ActivityResult with FlutterFragmentActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        when (requestCode) {
            REQ_QR_SCAN -> {
                val res = pendingQrResult
                pendingQrResult = null
                if (resultCode == Activity.RESULT_OK && data != null) {
                    res?.success(data.getStringExtra(FuinQrScannerActivity.EXTRA_QR_DATA))
                } else {
                    res?.success(null)
                }
            }
            REQ_PICK_FILE -> {
                val res = pendingPickResult
                pendingPickResult = null
                val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
                if (uri == null) {
                    res?.success(null)
                    return
                }
                if (!isSafeExternalContentUri(uri)) {
                    res?.error("INVALID_URI", "Only external content:// URIs are allowed.", null)
                    return
                }
                try {
                    val name = queryDisplayName(uri) ?: "import.txt"
                    val rawBytes = readLimitedBytes(uri)
                    val content = String(rawBytes, StandardCharsets.UTF_8)
                    val b64 = Base64.encodeToString(rawBytes, Base64.NO_WRAP)
                    res?.success(mapOf("name" to name, "content" to content, "base64" to b64))
                } catch (e: Exception) {
                    res?.error("FILE_READ_ERROR", e.message, null)
                }
            }
            REQ_SAVE_FILE -> {
                val res = pendingSaveResult
                val payload = pendingSaveContent
                val payloadBytes = pendingSaveBytes
                pendingSaveResult = null
                pendingSaveContent = null
                pendingSaveBytes = null
                val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
                if (uri == null || (payload == null && payloadBytes == null)) {
                    res?.success(false)
                    return
                }
                if (!isSafeExternalContentUri(uri)) {
                    res?.error("INVALID_URI", "Only external content:// URIs are allowed.", null)
                    return
                }
                try {
                    contentResolver.openOutputStream(uri)?.use { out ->
                        out.write(payloadBytes ?: payload!!.toByteArray(StandardCharsets.UTF_8))
                        out.flush()
                    } ?: run {
                        res?.success(false)
                        return
                    }
                    res?.success(true)
                } catch (e: Exception) {
                    res?.error("FILE_WRITE_ERROR", e.message, null)
                }
            }
        }
    }

    private fun isSafeExternalContentUri(uri: Uri): Boolean {
        if (!ContentResolver.SCHEME_CONTENT.equals(uri.scheme, ignoreCase = true)) {
            return false
        }
        val authority = uri.authority?.trim().orEmpty()
        if (authority.isEmpty()) return false
        if (authority.equals(packageName, ignoreCase = true) ||
            authority.startsWith("$packageName.", ignoreCase = true)
        ) {
            return false
        }
        return true
    }

    private fun queryDisplayName(uri: Uri): String? {
        return contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            }
    }

    private fun readLimitedBytes(uri: Uri): ByteArray {
        val out = ByteArrayOutputStream()
        contentResolver.openInputStream(uri)?.use { input ->
            val buf = ByteArray(8192)
            var total = 0
            while (true) {
                val read = input.read(buf)
                if (read <= 0) break
                total += read
                if (total > MAX_IMPORT_BYTES) {
                    throw IllegalStateException("Dosya 16 MB sınırını aşıyor.")
                }
                out.write(buf, 0, read)
            }
        } ?: throw IllegalStateException("Dosya açılamadı.")
        return out.toByteArray()
    }
}
