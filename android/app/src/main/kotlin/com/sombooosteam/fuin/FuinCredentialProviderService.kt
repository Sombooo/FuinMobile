package com.sombooosteam.fuin

import android.app.PendingIntent
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.os.CancellationSignal
import android.os.OutcomeReceiver
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.credentials.exceptions.CreateCredentialException
import androidx.credentials.exceptions.CreateCredentialUnknownException
import androidx.credentials.exceptions.CreateCredentialUnsupportedException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.GetCredentialUnknownException
import androidx.credentials.exceptions.NoCredentialException
import androidx.credentials.provider.BeginCreateCredentialRequest
import androidx.credentials.provider.BeginCreateCredentialResponse
import androidx.credentials.provider.BeginCreatePublicKeyCredentialRequest
import androidx.credentials.provider.BeginGetCredentialRequest
import androidx.credentials.provider.BeginGetCredentialResponse
import androidx.credentials.provider.BeginGetPublicKeyCredentialOption
import androidx.credentials.provider.CreateEntry
import androidx.credentials.provider.CredentialEntry
import androidx.credentials.provider.CredentialProviderService
import androidx.credentials.provider.PublicKeyCredentialEntry
import org.json.JSONObject
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger

@RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
class FuinCredentialProviderService : CredentialProviderService() {

    companion object {
        private const val TAG = "FuinPasskey"
        private val reqCodeCounter = AtomicInteger(20000)
        private fun nextReqCode(): Int = reqCodeCounter.getAndIncrement()
    }

    override fun onBeginCreateCredentialRequest(
        request: BeginCreateCredentialRequest,
        cancellationSignal: CancellationSignal,
        callback: OutcomeReceiver<BeginCreateCredentialResponse, CreateCredentialException>
    ) {
        if (request !is BeginCreatePublicKeyCredentialRequest) {
            callback.onError(CreateCredentialUnsupportedException("Fuin yalnızca Passkey (PublicKeyCredential) oluşturmayı destekler."))
            return
        }

        try {
            // Android Credential Manager may omit callingAppInfo or origin/rp.id during the Begin query
            // for privacy; strict origin, allowlist, rpId, and BIOMETRIC_STRONG checks run in FuinPasskeyActivity.
            var rpHint = ""
            try {
                val reqObj = JSONObject(request.requestJson)
                val rpObj = reqObj.optJSONObject("rp")
                rpHint = rpObj?.optString("id", "")?.takeIf { it.isNotBlank() }
                    ?: rpObj?.optString("name", "")?.takeIf { it.isNotBlank() }
                    ?: ""
                val pubParams = reqObj.optJSONArray("pubKeyCredParams")
                if (pubParams != null && pubParams.length() > 0) {
                    FuinPasskeyCrypto.selectSupportedAlg(pubParams)
                }
            } catch (arg: IllegalArgumentException) {
                Log.w(TAG, "BeginCreate unsupported params: ${arg::class.java.simpleName}")
                callback.onError(CreateCredentialUnsupportedException(arg.message ?: "Desteklenmeyen Passkey parametresi."))
                return
            } catch (e: Exception) {
                Log.w(TAG, "BeginCreate partial JSON parse: ${e::class.java.simpleName}")
            }

            val intent = Intent(this, FuinPasskeyActivity::class.java).apply {
                putExtra(FuinPasskeyActivity.EXTRA_ACTION, FuinPasskeyActivity.ACTION_CREATE)
            }
            val pendingIntent = PendingIntent.getActivity(
                this,
                nextReqCode(),
                intent,
                PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )

            val description = if (rpHint.isNotEmpty()) "Fuin Kasası • $rpHint" else "Fuin Kasası"
            val entryBuilder = CreateEntry.Builder("Fuin", pendingIntent)
                .setDescription(description)
            try {
                entryBuilder.setIcon(Icon.createWithResource(this, R.mipmap.ic_launcher))
            } catch (_: Throwable) {
            }

            val response = BeginCreateCredentialResponse.Builder()
                .addCreateEntry(entryBuilder.build())
                .build()
            callback.onResult(response)
        } catch (e: Exception) {
            Log.w(TAG, "BeginCreate failed: ${e::class.java.simpleName}")
            callback.onError(CreateCredentialUnknownException("Passkey isteği işlenemedi."))
        }
    }

    override fun onBeginGetCredentialRequest(
        request: BeginGetCredentialRequest,
        cancellationSignal: CancellationSignal,
        callback: OutcomeReceiver<BeginGetCredentialResponse, GetCredentialException>
    ) {
        val callingAppInfo = request.callingAppInfo

        try {
            val snapshot = AutofillSecureStore.loadSnapshot(this)
            val credentialEntries = mutableListOf<CredentialEntry>()

            for (option in request.beginGetCredentialOptions) {
                if (option !is BeginGetPublicKeyCredentialOption) continue

                val reqObj = try {
                    JSONObject(option.requestJson)
                } catch (_: Exception) {
                    continue
                }
                val rawRpId = reqObj.optString("rpId", "").lowercase(Locale.ROOT).trim().trimEnd('.')
                val resolvedRpId = if (callingAppInfo != null) {
                    try {
                        FuinPasskeyCrypto.resolveCaller(this, callingAppInfo, rawRpId.ifEmpty { null }).rpId
                    } catch (e: Exception) {
                        Log.w(TAG, "BeginGet caller check failed: ${e::class.java.simpleName}")
                        continue
                    }
                } else {
                    if (rawRpId.isEmpty() || rawRpId.length > 253 || !rawRpId.contains('.') ||
                        AutofillDomainMatcher.isIpAddressLiteral(rawRpId) ||
                        AutofillDomainMatcher.isDisallowedPasskeyRpId(rawRpId)
                    ) {
                        continue
                    }
                    rawRpId
                }

                val allowIds = mutableSetOf<String>()
                val allowArr = reqObj.optJSONArray("allowCredentials")
                if (allowArr != null) {
                    for (i in 0 until allowArr.length()) {
                        val credId = allowArr.optJSONObject(i)?.optString("id", "").orEmpty().trim()
                        if (credId.isNotEmpty()) allowIds.add(credId)
                    }
                }

                val matches = snapshot.passkeys.filter { pk ->
                    pk.rpId.equals(resolvedRpId, ignoreCase = true) &&
                        FuinPasskeyCrypto.canSignAlg(pk.alg) &&
                        (allowIds.isEmpty() || allowIds.contains(pk.credentialId))
                }

                for (pk in matches) {
                    val intent = Intent(this, FuinPasskeyActivity::class.java).apply {
                        putExtra(FuinPasskeyActivity.EXTRA_ACTION, FuinPasskeyActivity.ACTION_GET)
                        putExtra(FuinPasskeyActivity.EXTRA_PASSKEY_ID, pk.id)
                        putExtra(FuinPasskeyActivity.EXTRA_PASSKEY_CRED_ID, pk.credentialId)
                    }
                    val pendingIntent = PendingIntent.getActivity(
                        this,
                        nextReqCode(),
                        intent,
                        PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                    )

                    val entryTitle = pk.userName.ifBlank { pk.rpName.ifBlank { pk.rpId } }
                    val displaySub = pk.rpName.ifBlank { pk.rpId }
                    val entryBuilder = PublicKeyCredentialEntry.Builder(
                        this,
                        entryTitle,
                        pendingIntent,
                        option
                    )
                        .setDisplayName(displaySub)
                        .setAutoSelectAllowed(false)
                    try {
                        entryBuilder.setIcon(Icon.createWithResource(this, R.mipmap.ic_launcher))
                    } catch (_: Throwable) {
                    }

                    credentialEntries.add(entryBuilder.build())
                }
            }

            if (credentialEntries.isNotEmpty()) {
                val response = BeginGetCredentialResponse.Builder()
                    .setCredentialEntries(credentialEntries)
                    .build()
                callback.onResult(response)
            } else {
                callback.onError(NoCredentialException("Fuin kasasında eşleşen Passkey bulunamadı."))
            }
        } catch (e: Exception) {
            Log.w(TAG, "BeginGet failed: ${e::class.java.simpleName}")
            callback.onError(GetCredentialUnknownException("Passkey sorgusu başarısız."))
        }
    }

    override fun onClearCredentialStateRequest(
        request: androidx.credentials.provider.ProviderClearCredentialStateRequest,
        cancellationSignal: CancellationSignal,
        callback: OutcomeReceiver<Void?, androidx.credentials.exceptions.ClearCredentialException>
    ) {
        callback.onResult(null)
    }
}
