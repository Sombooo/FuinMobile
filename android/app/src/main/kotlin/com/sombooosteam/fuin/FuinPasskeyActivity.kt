package com.sombooosteam.fuin

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.view.WindowManager
import androidx.annotation.RequiresApi
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.credentials.CreatePublicKeyCredentialRequest
import androidx.credentials.CreatePublicKeyCredentialResponse
import androidx.credentials.GetCredentialResponse
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PublicKeyCredential
import androidx.credentials.exceptions.CreateCredentialCancellationException
import androidx.credentials.exceptions.CreateCredentialException
import androidx.credentials.exceptions.CreateCredentialUnknownException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.GetCredentialUnknownException
import androidx.credentials.exceptions.NoCredentialException
import androidx.credentials.exceptions.domerrors.InvalidStateError
import androidx.credentials.exceptions.publickeycredential.CreatePublicKeyCredentialDomException
import androidx.credentials.provider.PendingIntentHandler
import androidx.credentials.provider.ProviderCreateCredentialRequest
import androidx.credentials.provider.ProviderGetCredentialRequest
import androidx.fragment.app.FragmentActivity
import org.json.JSONObject

/**
 * Biometric confirmation and WebAuthn signing Activity for Fuin's Android 14+ CredentialProviderService.
 *
 * Security invariants:
 * - Enforces FLAG_SECURE synchronously in onCreate.
 * - Requires BIOMETRIC_STRONG bound to AndroidKeyStore CryptoObject (no PIN/pattern or weak biometric fallback).
 * - Discloses target package name for native Android app passkey requests and enforces TOFU APK cert pinning.
 */
@RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
class FuinPasskeyActivity : FragmentActivity() {

    companion object {
        const val EXTRA_ACTION = "fuin_passkey_action"
        const val ACTION_CREATE = "create"
        const val ACTION_GET = "get"
        const val EXTRA_PASSKEY_ID = "fuin_passkey_id"
        const val EXTRA_PASSKEY_CRED_ID = "fuin_passkey_cred_id"
    }

    private var activePrompt: BiometricPrompt? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            window.setHideOverlayWindows(true)
        }

        val createRequest = PendingIntentHandler.retrieveProviderCreateCredentialRequest(intent)
        if (createRequest != null) {
            handleCreateRequest(createRequest)
            return
        }

        val getRequest = PendingIntentHandler.retrieveProviderGetCredentialRequest(intent)
        if (getRequest != null) {
            handleGetRequest(getRequest)
            return
        }

        setResult(Activity.RESULT_CANCELED)
        finish()
    }

    override fun onDestroy() {
        activePrompt?.cancelAuthentication()
        super.onDestroy()
    }

    private fun handleCreateRequest(providerReq: ProviderCreateCredentialRequest) {
        val pubReq = providerReq.callingRequest as? CreatePublicKeyCredentialRequest
        if (pubReq == null) {
            finishCreateError(CreateCredentialUnknownException("Desteklenmeyen Passkey oluşturma isteği."))
            return
        }

        val caller = try {
            val reqObj = JSONObject(pubReq.requestJson)
            val rawRpId = reqObj.optJSONObject("rp")?.optString("id", "")?.takeIf { it.isNotBlank() }
            FuinPasskeyCrypto.resolveCaller(this, providerReq.callingAppInfo, rawRpId)
        } catch (sec: SecurityException) {
            finishCreateError(CreateCredentialUnknownException(sec.message ?: "Güvenlik doğrulaması başarısız."))
            return
        } catch (e: Exception) {
            finishCreateError(CreateCredentialUnknownException("Passkey isteği geçersiz."))
            return
        }

        val reqObj = try {
            JSONObject(pubReq.requestJson)
        } catch (_: Exception) {
            finishCreateError(CreateCredentialUnknownException("Geçersiz WebAuthn JSON."))
            return
        }

        // Enforce excludeCredentials per WebAuthn spec
        val excludeIds = mutableSetOf<String>()
        val excludeArr = reqObj.optJSONArray("excludeCredentials")
        if (excludeArr != null) {
            for (i in 0 until excludeArr.length()) {
                val cid = excludeArr.optJSONObject(i)?.optString("id", "").orEmpty().trim()
                if (cid.isNotEmpty()) excludeIds.add(cid)
            }
        }
        if (excludeIds.isNotEmpty()) {
            val existing = AutofillSecureStore.findMatchingPasskeys(this, caller.rpId, excludeIds)
            if (existing.isNotEmpty()) {
                finishCreateError(
                    CreatePublicKeyCredentialDomException(
                        InvalidStateError(),
                        "Bu hesap için Fuin kasasında zaten Passkey mevcut."
                    )
                )
                return
            }
        }

        val authCipher = AutofillSecureStore.createBiometricAuthCipher(this)
        if (authCipher == null) {
            finishCreateError(
                CreateCredentialUnknownException("Fuin biyometrik anahtarı hazır değil. Önce Fuin uygulamasını açın.")
            )
            return
        }

        val userLabel = reqObj.optJSONObject("user")?.optString("name", "").orEmpty()
            .ifBlank { reqObj.optJSONObject("user")?.optString("displayName", "").orEmpty() }
            .ifBlank { caller.rpId }

        val subtitle = "${caller.rpId} • $userLabel"
        val description = if (caller.isNativeApp) {
            "Uygulama: ${caller.callingPackage}"
        } else {
            "Kaynak: ${caller.clientOrigin}"
        }

        showStrongBiometricPrompt(
            title = "Passkey Oluştur (Fuin)",
            subtitle = subtitle,
            description = description,
            cryptoObject = BiometricPrompt.CryptoObject(authCipher),
            onAuthenticated = { result ->
                if (!AutofillSecureStore.verifyBiometricAuthCipher(result.cryptoObject?.cipher)) {
                    finishCreateError(CreateCredentialUnknownException("Biyometrik kriptografik doğrulama başarısız."))
                    return@showStrongBiometricPrompt
                }
                if (caller.isNativeApp && !AutofillSecureStore.recordVerifiedPackageFill(this, caller.callingPackage, null)) {
                    finishCreateError(CreateCredentialUnknownException("Uygulama imza sertifikası doğrulanamadı."))
                    return@showStrongBiometricPrompt
                }

                try {
                    val (entry, responseJson) = FuinPasskeyCrypto.createPasskey(
                        requestJson = pubReq.requestJson,
                        clientDataHash = pubReq.clientDataHash,
                        caller = caller
                    )
                    val originUrl = caller.webOrigin ?: "https://${caller.rpId}"
                    AutofillSecureStore.enqueuePendingPasskeySave(this, entry, originUrl)

                    val resultIntent = Intent()
                    PendingIntentHandler.setCreateCredentialResponse(
                        resultIntent,
                        CreatePublicKeyCredentialResponse(responseJson)
                    )
                    setResult(Activity.RESULT_OK, resultIntent)
                    finish()
                } catch (e: Exception) {
                    finishCreateError(CreateCredentialUnknownException(e.message ?: "Passkey oluşturulamadı."))
                }
            },
            onCancelled = {
                finishCreateError(CreateCredentialCancellationException("Kullanıcı iptal etti."))
            },
            onFailed = { msg ->
                finishCreateError(CreateCredentialUnknownException(msg))
            }
        )
    }

    private fun handleGetRequest(providerReq: ProviderGetCredentialRequest) {
        val pubOption = providerReq.credentialOptions
            .filterIsInstance<GetPublicKeyCredentialOption>()
            .firstOrNull()
        if (pubOption == null) {
            finishGetError(NoCredentialException("Passkey seçeneği bulunamadı."))
            return
        }

        val pubOptObj = try {
            JSONObject(pubOption.requestJson)
        } catch (_: Exception) {
            finishGetError(GetCredentialUnknownException("Geçersiz WebAuthn JSON."))
            return
        }

        val caller = try {
            val rawRpId = pubOptObj.optString("rpId", "").takeIf { it.isNotBlank() }
            FuinPasskeyCrypto.resolveCaller(this, providerReq.callingAppInfo, rawRpId)
        } catch (sec: SecurityException) {
            finishGetError(GetCredentialUnknownException(sec.message ?: "Güvenlik doğrulaması başarısız."))
            return
        } catch (e: Exception) {
            finishGetError(GetCredentialUnknownException("Passkey isteği geçersiz."))
            return
        }

        val allowIds = mutableSetOf<String>()
        val allowArr = pubOptObj.optJSONArray("allowCredentials")
        if (allowArr != null) {
            for (i in 0 until allowArr.length()) {
                val cid = allowArr.optJSONObject(i)?.optString("id", "").orEmpty().trim()
                if (cid.isNotEmpty()) allowIds.add(cid)
            }
        }

        val extraId = intent.getStringExtra(EXTRA_PASSKEY_ID)
        val extraCredId = intent.getStringExtra(EXTRA_PASSKEY_CRED_ID)
        val entry = AutofillSecureStore.findPasskeyByIdOrCredentialId(this, extraId, extraCredId)
            ?: AutofillSecureStore.findMatchingPasskeys(this, caller.rpId, allowIds).firstOrNull()

        if (entry == null ||
            !entry.rpId.equals(caller.rpId, ignoreCase = true) ||
            !FuinPasskeyCrypto.canSignAlg(entry.alg) ||
            (allowIds.isNotEmpty() && !allowIds.contains(entry.credentialId))
        ) {
            finishGetError(NoCredentialException("Eşleşen Passkey bulunamadı."))
            return
        }

        val authCipher = AutofillSecureStore.createBiometricAuthCipher(this)
        if (authCipher == null) {
            finishGetError(
                GetCredentialUnknownException("Fuin biyometrik anahtarı hazır değil. Önce Fuin uygulamasını açın.")
            )
            return
        }

        val subtitle = "${caller.rpId} • ${entry.userName.ifBlank { entry.rpName }}"
        val description = if (caller.isNativeApp) {
            "Uygulama: ${caller.callingPackage}"
        } else {
            "Kaynak: ${caller.clientOrigin}"
        }

        showStrongBiometricPrompt(
            title = "Passkey ile Giriş (Fuin)",
            subtitle = subtitle,
            description = description,
            cryptoObject = BiometricPrompt.CryptoObject(authCipher),
            onAuthenticated = { result ->
                if (!AutofillSecureStore.verifyBiometricAuthCipher(result.cryptoObject?.cipher)) {
                    finishGetError(GetCredentialUnknownException("Biyometrik kriptografik doğrulama başarısız."))
                    return@showStrongBiometricPrompt
                }
                if (caller.isNativeApp && !AutofillSecureStore.recordVerifiedPackageFill(this, caller.callingPackage, entry.id)) {
                    finishGetError(GetCredentialUnknownException("Uygulama imza sertifikası doğrulanamadı."))
                    return@showStrongBiometricPrompt
                }

                try {
                    val nextCount = entry.signCount + 1L
                    val responseJson = FuinPasskeyCrypto.signAssertion(
                        entry = entry,
                        nextSignCount = nextCount,
                        requestJson = pubOption.requestJson,
                        clientDataHash = pubOption.clientDataHash,
                        caller = caller
                    )
                    AutofillSecureStore.recordPasskeySignCount(this, entry.credentialId, nextCount)

                    val resultIntent = Intent()
                    PendingIntentHandler.setGetCredentialResponse(
                        resultIntent,
                        GetCredentialResponse(PublicKeyCredential(responseJson))
                    )
                    setResult(Activity.RESULT_OK, resultIntent)
                    finish()
                } catch (e: Exception) {
                    finishGetError(GetCredentialUnknownException(e.message ?: "Passkey imzalanamadı."))
                }
            },
            onCancelled = {
                finishGetError(GetCredentialCancellationException("Kullanıcı iptal etti."))
            },
            onFailed = { msg ->
                finishGetError(GetCredentialUnknownException(msg))
            }
        )
    }

    private fun showStrongBiometricPrompt(
        title: String,
        subtitle: String,
        description: String,
        cryptoObject: BiometricPrompt.CryptoObject,
        onAuthenticated: (BiometricPrompt.AuthenticationResult) -> Unit,
        onCancelled: () -> Unit,
        onFailed: (String) -> Unit
    ) {
        val biometricManager = BiometricManager.from(this)
        if (biometricManager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) != BiometricManager.BIOMETRIC_SUCCESS) {
            onFailed("Güçlü biyometrik doğrulama (BIOMETRIC_STRONG) kullanılabilir değil.")
            return
        }

        val executor = ContextCompat.getMainExecutor(this)
        val prompt = BiometricPrompt(
            this,
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    super.onAuthenticationSucceeded(result)
                    onAuthenticated(result)
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    super.onAuthenticationError(errorCode, errString)
                    if (errorCode == BiometricPrompt.ERROR_NEGATIVE_BUTTON ||
                        errorCode == BiometricPrompt.ERROR_USER_CANCELED ||
                        errorCode == BiometricPrompt.ERROR_CANCELED
                    ) {
                        onCancelled()
                    } else {
                        onFailed(errString.toString())
                    }
                }
            }
        )
        activePrompt = prompt

        val promptInfo = BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .setSubtitle(subtitle)
            .setDescription(description)
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            .setNegativeButtonText("İptal")
            .build()

        prompt.authenticate(promptInfo, cryptoObject)
    }

    private fun finishCreateError(ex: CreateCredentialException) {
        Log.w("FuinPasskey", "Passkey create rejected: ${ex::class.java.simpleName}")
        val resultIntent = Intent()
        PendingIntentHandler.setCreateCredentialException(resultIntent, ex)
        setResult(Activity.RESULT_OK, resultIntent)
        finish()
    }

    private fun finishGetError(ex: GetCredentialException) {
        Log.w("FuinPasskey", "Passkey get rejected: ${ex::class.java.simpleName}")
        val resultIntent = Intent()
        PendingIntentHandler.setGetCredentialException(resultIntent, ex)
        setResult(Activity.RESULT_OK, resultIntent)
        finish()
    }
}
