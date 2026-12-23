package com.sombooosteam.fuin

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.biometric.BiometricManager
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec

/**
 * Hardware-backed Class 3 (BIOMETRIC_STRONG) Keystore manager for main vault biometric unlock.
 *
 * Security invariants:
 * - Strict StrongBox policy: devices advertising [PackageManager.FEATURE_STRONGBOX_KEYSTORE]
 *   must back keys in StrongBox with zero silent fallback to TEE.
 * - Devices without StrongBox hardware may use hardware TEE.
 * - Software-only keys are rejected on every API level.
 * - Keys require per-use [KeyProperties.AUTH_BIOMETRIC_STRONG] authentication, require an
 *   unlocked device on API 28+, and permanently invalidate on biometric enrollment changes.
 * - Post-reboot gate tracks [Settings.Global.BOOT_COUNT] inside `noBackupFilesDir` so
 *   a manual master password unlock is required once after every device restart.
 */
object FuinBiometricKeyStore {

    enum class HardwareSecurityLevel(val wireName: String) {
        STRONGBOX("strongbox"),
        TEE("tee"),
        NONE("none"),
    }

    sealed class DecryptCipherPrep {
        data class Ready(val cipher: Cipher, val ciphertext: ByteArray) : DecryptCipherPrep()
        data object RebootRequired : DecryptCipherPrep()
        data object Invalidated : DecryptCipherPrep()
        data object Unavailable : DecryptCipherPrep()
    }

    private const val ANDROID_KEYSTORE = "AndroidKeyStore"
    private const val VAULT_BIO_KEY_ALIAS = "fuin_vault_biometric_wrap_v1"
    private const val AES_GCM_TRANSFORMATION = "AES/GCM/NoPadding"
    private const val GCM_TAG_BITS = 128
    private const val BLOB_PREFIX = "v2:"
    private const val BLOB_FILE_NAME = "fuin_vault_biometric_v2.enc"
    private const val BLOB_TMP_NAME = "fuin_vault_biometric_v2.tmp"
    private const val BOOT_FILE_NAME = "fuin_vault_biometric_boot_count"
    private val BIO_AAD = "fuin-vault-biometric-v1".toByteArray(Charsets.UTF_8)

    private fun blobFile(context: Context): File = File(context.noBackupFilesDir, BLOB_FILE_NAME)
    private fun blobTmpFile(context: Context): File = File(context.noBackupFilesDir, BLOB_TMP_NAME)
    private fun bootFile(context: Context): File = File(context.noBackupFilesDir, BOOT_FILE_NAME)

    fun hasStrongBoxHardware(context: Context): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && runCatching {
            context.packageManager?.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE) == true
        }.getOrDefault(false)
    }

    fun inspectKeySecurityLevel(context: Context, key: SecretKey): HardwareSecurityLevel {
        return try {
            val factory = SecretKeyFactory.getInstance(key.algorithm, ANDROID_KEYSTORE)
            val keyInfo = factory.getKeySpec(key, KeyInfo::class.java) as? KeyInfo
                ?: return HardwareSecurityLevel.NONE
            val strongBoxRequired = hasStrongBoxHardware(context)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val level = keyInfo.securityLevel
                if (strongBoxRequired) {
                    if (level == KeyProperties.SECURITY_LEVEL_STRONGBOX) {
                        HardwareSecurityLevel.STRONGBOX
                    } else {
                        HardwareSecurityLevel.NONE
                    }
                } else {
                    when (level) {
                        KeyProperties.SECURITY_LEVEL_STRONGBOX -> HardwareSecurityLevel.STRONGBOX
                        KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT,
                        KeyProperties.SECURITY_LEVEL_UNKNOWN_SECURE -> HardwareSecurityLevel.TEE
                        else -> HardwareSecurityLevel.NONE
                    }
                }
            } else {
                @Suppress("DEPRECATION")
                if (!keyInfo.isInsideSecureHardware) {
                    HardwareSecurityLevel.NONE
                } else if (strongBoxRequired) {
                    HardwareSecurityLevel.STRONGBOX
                } else {
                    HardwareSecurityLevel.TEE
                }
            }
        } catch (_: Throwable) {
            HardwareSecurityLevel.NONE
        }
    }

    fun buildAuthBoundKeySpec(context: Context, alias: String): KeyGenParameterSpec {
        val builder = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            builder.setUnlockedDeviceRequired(true)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
        } else {
            @Suppress("DEPRECATION")
            builder.setUserAuthenticationValidityDurationSeconds(-1)
        }

        // Strict StrongBox enforcement: zero silent fallback to TEE on StrongBox-capable devices.
        if (hasStrongBoxHardware(context) && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            builder.setIsStrongBoxBacked(true)
        }
        return builder.build()
    }

    fun isStrongBiometricAvailable(context: Context): Boolean {
        return try {
            val manager = BiometricManager.from(context)
            manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) ==
                BiometricManager.BIOMETRIC_SUCCESS
        } catch (_: Throwable) {
            false
        }
    }

    fun currentBootCount(context: Context): Int {
        return runCatching {
            Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
        }.getOrDefault(-1)
    }

    @Synchronized
    fun markManualUnlockBootCount(context: Context): Boolean {
        val count = currentBootCount(context)
        if (count < 0) return false
        return try {
            val file = bootFile(context)
            file.parentFile?.mkdirs()
            val tmp = File(context.noBackupFilesDir, "${BOOT_FILE_NAME}.tmp")
            tmp.writeText(count.toString(), Charsets.UTF_8)
            if (file.exists()) {
                file.delete()
            }
            tmp.renameTo(file)
        } catch (_: Throwable) {
            false
        }
    }

    fun isRebootUnlockRequired(context: Context): Boolean {
        if (!blobFile(context).exists()) return false
        val current = currentBootCount(context)
        if (current < 0) return false
        val stored = try {
            val file = bootFile(context)
            if (!file.exists()) null else file.readText(Charsets.UTF_8).trim().toIntOrNull()
        } catch (_: Throwable) {
            null
        }
        return stored == null || stored != current
    }

    @Synchronized
    fun getStatus(context: Context): Map<String, Any> {
        val available = isStrongBiometricAvailable(context)
        val file = blobFile(context)
        if (!file.exists()) {
            return mapOf(
                "available" to available,
                "enrolled" to false,
                "securityLevel" to HardwareSecurityLevel.NONE.wireName,
                "rebootRequired" to false,
            )
        }

        return try {
            val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
            val key = (keyStore.getEntry(VAULT_BIO_KEY_ALIAS, null) as? KeyStore.SecretKeyEntry)
                ?.secretKey
            if (key == null) {
                clearAll(context)
                return mapOf(
                    "available" to available,
                    "enrolled" to false,
                    "securityLevel" to HardwareSecurityLevel.NONE.wireName,
                    "rebootRequired" to false,
                )
            }

            val level = inspectKeySecurityLevel(context, key)
            if (level == HardwareSecurityLevel.NONE) {
                clearAll(context)
                return mapOf(
                    "available" to available,
                    "enrolled" to false,
                    "securityLevel" to HardwareSecurityLevel.NONE.wireName,
                    "rebootRequired" to false,
                )
            }

            val parts = parseBlobParts(context)
            if (parts == null) {
                clearAll(context)
                return mapOf(
                    "available" to available,
                    "enrolled" to false,
                    "securityLevel" to HardwareSecurityLevel.NONE.wireName,
                    "rebootRequired" to false,
                )
            }

            try {
                val checkCipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
                checkCipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, parts.first))
            } catch (_: KeyPermanentlyInvalidatedException) {
                clearAll(context)
                return mapOf(
                    "available" to available,
                    "enrolled" to false,
                    "securityLevel" to HardwareSecurityLevel.NONE.wireName,
                    "rebootRequired" to false,
                )
            } finally {
                parts.first.fill(0)
                parts.second.fill(0)
            }

            mapOf(
                "available" to available,
                "enrolled" to true,
                "securityLevel" to level.wireName,
                "rebootRequired" to isRebootUnlockRequired(context),
            )
        } catch (_: Throwable) {
            mapOf(
                "available" to available,
                "enrolled" to false,
                "securityLevel" to HardwareSecurityLevel.NONE.wireName,
                "rebootRequired" to false,
            )
        }
    }

    @Synchronized
    fun createEnrollCipher(context: Context): Pair<Cipher, HardwareSecurityLevel>? {
        return try {
            val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
            if (keyStore.containsAlias(VAULT_BIO_KEY_ALIAS)) {
                keyStore.deleteEntry(VAULT_BIO_KEY_ALIAS)
            }
            val keyGenerator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
            keyGenerator.init(buildAuthBoundKeySpec(context, VAULT_BIO_KEY_ALIAS))
            val key = keyGenerator.generateKey()
            val level = inspectKeySecurityLevel(context, key)
            if (level == HardwareSecurityLevel.NONE) {
                runCatching { keyStore.deleteEntry(VAULT_BIO_KEY_ALIAS) }
                return null
            }
            val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, key)
            Pair(cipher, level)
        } catch (_: Throwable) {
            null
        }
    }

    @Synchronized
    fun finishEnrollAndStore(
        context: Context,
        authedCipher: Cipher,
        secretBytes: ByteArray,
    ): Boolean {
        if (secretBytes.isEmpty()) return false
        var iv: ByteArray? = null
        var encrypted: ByteArray? = null
        return try {
            authedCipher.updateAAD(BIO_AAD)
            encrypted = authedCipher.doFinal(secretBytes)
            iv = authedCipher.iv
            val ivB64 = Base64.encodeToString(iv, Base64.NO_WRAP)
            val ctB64 = Base64.encodeToString(encrypted, Base64.NO_WRAP)
            val payload = "$BLOB_PREFIX$ivB64:$ctB64"

            val target = blobFile(context)
            val tmp = blobTmpFile(context)
            target.parentFile?.mkdirs()
            tmp.writeText(payload, Charsets.UTF_8)
            if (target.exists()) {
                target.delete()
            }
            if (!tmp.renameTo(target)) {
                tmp.delete()
                return false
            }
            markManualUnlockBootCount(context)
            true
        } catch (_: Throwable) {
            clearAll(context)
            false
        } finally {
            iv?.fill(0)
            encrypted?.fill(0)
        }
    }

    @Synchronized
    fun prepareDecryptCipher(context: Context): DecryptCipherPrep {
        val file = blobFile(context)
        if (!file.exists()) return DecryptCipherPrep.Unavailable
        if (isRebootUnlockRequired(context)) return DecryptCipherPrep.RebootRequired

        val parts = parseBlobParts(context)
        if (parts == null) {
            clearAll(context)
            return DecryptCipherPrep.Invalidated
        }
        val iv = parts.first
        val ciphertext = parts.second

        return try {
            val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
            val key = (keyStore.getEntry(VAULT_BIO_KEY_ALIAS, null) as? KeyStore.SecretKeyEntry)
                ?.secretKey
            if (key == null) {
                iv.fill(0)
                ciphertext.fill(0)
                clearAll(context)
                return DecryptCipherPrep.Invalidated
            }
            if (inspectKeySecurityLevel(context, key) == HardwareSecurityLevel.NONE) {
                iv.fill(0)
                ciphertext.fill(0)
                clearAll(context)
                return DecryptCipherPrep.Invalidated
            }
            val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
            iv.fill(0)
            DecryptCipherPrep.Ready(cipher, ciphertext)
        } catch (_: KeyPermanentlyInvalidatedException) {
            iv.fill(0)
            ciphertext.fill(0)
            clearAll(context)
            DecryptCipherPrep.Invalidated
        } catch (_: Throwable) {
            iv.fill(0)
            ciphertext.fill(0)
            DecryptCipherPrep.Unavailable
        }
    }

    fun finishDecrypt(authedCipher: Cipher, ciphertext: ByteArray): ByteArray? {
        return try {
            authedCipher.updateAAD(BIO_AAD)
            authedCipher.doFinal(ciphertext)
        } catch (_: Throwable) {
            null
        }
    }

    @Synchronized
    fun clearAll(context: Context): Boolean {
        return try {
            for (f in listOf(blobFile(context), blobTmpFile(context), bootFile(context))) {
                if (f.exists()) {
                    runCatching {
                        val len = f.length().toInt().coerceIn(0, 4096)
                        if (len > 0) {
                            f.writeBytes(ByteArray(len))
                        }
                    }
                    f.delete()
                }
            }
            val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
            if (keyStore.containsAlias(VAULT_BIO_KEY_ALIAS)) {
                keyStore.deleteEntry(VAULT_BIO_KEY_ALIAS)
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun parseBlobParts(context: Context): Pair<ByteArray, ByteArray>? {
        return try {
            val raw = blobFile(context).readText(Charsets.UTF_8).trim()
            if (!raw.startsWith(BLOB_PREFIX)) return null
            val parts = raw.removePrefix(BLOB_PREFIX).split(":", limit = 2)
            if (parts.size != 2) return null
            val iv = Base64.decode(parts[0], Base64.NO_WRAP)
            val ct = Base64.decode(parts[1], Base64.NO_WRAP)
            if (iv.size != 12 || ct.size < 16) {
                iv.fill(0)
                ct.fill(0)
                return null
            }
            Pair(iv, ct)
        } catch (_: Throwable) {
            null
        }
    }
}
