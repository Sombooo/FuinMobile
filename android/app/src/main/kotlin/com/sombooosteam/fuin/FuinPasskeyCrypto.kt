package com.sombooosteam.fuin

import android.content.Context
import android.os.Build
import android.util.Base64
import androidx.credentials.provider.CallingAppInfo
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.math.BigInteger
import java.net.URI
import java.nio.ByteBuffer
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.PKCS8EncodedKeySpec
import java.util.Locale
import java.util.UUID

/**
 * Offline-first WebAuthn / FIDO2 cryptographic engine for Fuin's Android 14+ CredentialProviderService.
 *
 * Compatible byte-for-byte with Fuin Desktop's `services/passkeyEngine.js`:
 * - Same FUIN_AAGUID (`f01400004675696e506173736b657901`)
 * - Deterministic CTAP2 Canonical CBOR (RFC 8949)
 * - ES256 (ECDSA P-256, alg -7) and EdDSA (Ed25519, alg -8 when supported by Android JCA)
 * - Privileged browser origin validation via CallingAppInfo.getOrigin(allowlistJson)
 */
object FuinPasskeyCrypto {

    const val ALG_ES256 = -7
    const val ALG_EDDSA = -8

    // Matching Desktop passkeyEngine.js FUIN_AAGUID = f01400004675696e506173736b657901
    val FUIN_AAGUID: ByteArray = byteArrayOf(
        0xf0.toByte(), 0x14, 0x00, 0x00,
        0x46, 0x75, 0x69, 0x6e,
        0x50, 0x61, 0x73, 0x73,
        0x6b, 0x65, 0x79, 0x01
    )

    // Base64URL("<placeholder>") for privileged browsers that supply clientDataHash directly
    private const val PLACEHOLDER_CLIENT_DATA_B64U = "PHBsYWNlaG9sZGVyPg"
    private const val B64U_FLAGS = Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP

    private val secureRandom = SecureRandom()
    @Volatile
    private var ed25519SupportCached: Boolean? = null

    data class ResolvedCaller(
        val rpId: String,
        val webOrigin: String?,
        val clientOrigin: String,
        val callingPackage: String,
        val isNativeApp: Boolean
    )

    fun b64uEncode(bytes: ByteArray): String = Base64.encodeToString(bytes, B64U_FLAGS)

    fun b64uDecode(raw: String): ByteArray {
        val clean = raw.trim().replace('-', '+').replace('_', '/')
        val pad = (4 - (clean.length % 4)) % 4
        val padded = clean + "=".repeat(pad)
        return Base64.decode(padded, Base64.DEFAULT)
    }

    fun sha256(bytes: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(bytes)

    fun isEd25519Supported(): Boolean {
        ed25519SupportCached?.let { return it }
        val ok = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            try {
                val kpg = KeyPairGenerator.getInstance("Ed25519")
                val kp = kpg.generateKeyPair()
                Signature.getInstance("Ed25519")
                kp.public != null && kp.private != null
            } catch (_: Throwable) {
                false
            }
        } else {
            false
        }
        ed25519SupportCached = ok
        return ok
    }

    fun canSignAlg(alg: Int): Boolean = (alg == ALG_ES256) || (alg == ALG_EDDSA && isEd25519Supported())

    fun selectSupportedAlg(pubKeyCredParams: JSONArray?): Int {
        if (pubKeyCredParams == null || pubKeyCredParams.length() == 0) {
            return ALG_ES256
        }
        val allowEd = isEd25519Supported()
        for (i in 0 until pubKeyCredParams.length()) {
            val item = pubKeyCredParams.opt(i)
            val alg = when (item) {
                is Number -> item.toInt()
                is JSONObject -> item.optInt("alg", Int.MIN_VALUE)
                else -> Int.MIN_VALUE
            }
            if (alg == ALG_ES256) return ALG_ES256
            if (alg == ALG_EDDSA && allowEd) return ALG_EDDSA
        }
        throw IllegalArgumentException("No supported WebAuthn algorithm requested (supports ES256 -7, EdDSA -8)")
    }

    /**
     * Verifies caller origin (for privileged browsers via allowlist) or computes
     * `android:apk-key-hash:<b64u>` (for native Android apps), and validates rpId boundaries.
     */
    fun resolveCaller(
        context: Context,
        callingAppInfo: CallingAppInfo,
        rawRpId: String?
    ): ResolvedCaller {
        val pkgName = callingAppInfo.packageName.lowercase(Locale.ROOT).trim()
        val allowlist = AutofillDomainMatcher.buildPrivilegedBrowserAllowlistJson()
        val webOrigin: String? = try {
            callingAppInfo.getOrigin(allowlist)
        } catch (_: IllegalStateException) {
            throw SecurityException("Unverified browser or caller attempted to claim a web origin ($pkgName)")
        }

        if (!webOrigin.isNullOrBlank()) {
            val uri = try {
                URI(webOrigin)
            } catch (_: Exception) {
                throw SecurityException("Invalid WebAuthn origin")
            }
            if (!"https".equals(uri.scheme, ignoreCase = true)) {
                throw SecurityException("WebAuthn requires an https:// origin")
            }
            if (uri.userInfo != null) {
                throw SecurityException("WebAuthn origin must not contain userinfo")
            }
            val host = uri.host?.lowercase(Locale.ROOT)?.trim()?.trimEnd('.').orEmpty()
            if (host.isEmpty() || AutofillDomainMatcher.isIpAddressLiteral(host)) {
                throw SecurityException("WebAuthn does not allow IP address origins")
            }
            val rpId = (rawRpId?.takeIf { it.isNotBlank() } ?: host)
                .lowercase(Locale.ROOT)
                .trim()
                .trimEnd('.')
            if (rpId.isEmpty() || rpId.length > 253 || !rpId.contains('.') ||
                AutofillDomainMatcher.isIpAddressLiteral(rpId)
            ) {
                throw IllegalArgumentException("Invalid rpId: $rpId")
            }
            if (AutofillDomainMatcher.isDisallowedPasskeyRpId(rpId)) {
                throw SecurityException("Disallowed public-suffix/multi-tenant rpId: $rpId")
            }
            if (host != rpId && !host.endsWith(".$rpId")) {
                throw SecurityException("Origin $host is not authorized for rpId $rpId")
            }
            val normalizedOrigin = "https://$host" + if (uri.port > 0 && uri.port != 443) ":${uri.port}" else ""
            return ResolvedCaller(
                rpId = rpId,
                webOrigin = normalizedOrigin,
                clientOrigin = normalizedOrigin,
                callingPackage = pkgName,
                isNativeApp = false
            )
        }

        val rpId = rawRpId?.lowercase(Locale.ROOT)?.trim()?.trimEnd('.').orEmpty()
        if (rpId.isEmpty() || rpId.length > 253 || !rpId.contains('.') ||
            AutofillDomainMatcher.isIpAddressLiteral(rpId)
        ) {
            throw IllegalArgumentException("Invalid native app rpId: $rpId")
        }
        if (AutofillDomainMatcher.isDisallowedPasskeyRpId(rpId)) {
            throw SecurityException("Disallowed public-suffix/multi-tenant rpId: $rpId")
        }

        val certSha256 = extractCallingApkCertSha256(context, callingAppInfo, pkgName)
            ?: throw SecurityException("Unable to verify APK signing certificate for $pkgName")
        val apkOrigin = "android:apk-key-hash:${b64uEncode(certSha256)}"

        return ResolvedCaller(
            rpId = rpId,
            webOrigin = null,
            clientOrigin = apkOrigin,
            callingPackage = pkgName,
            isNativeApp = true
        )
    }

    @Suppress("DEPRECATION")
    private fun extractCallingApkCertSha256(
        context: Context,
        callingAppInfo: CallingAppInfo,
        pkgName: String
    ): ByteArray? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                val si = callingAppInfo.signingInfo
                val signers = if (si.hasMultipleSigners()) si.apkContentsSigners else si.signingCertificateHistory
                val rawCert = signers?.firstOrNull()?.toByteArray()
                if (rawCert != null && rawCert.isNotEmpty()) {
                    return sha256(rawCert)
                }
            } catch (_: Throwable) {
            }
        }
        return AutofillDomainMatcher.getApkSignatureSha256Bytes(context, pkgName)
    }

    // ── Deterministic CTAP2 Canonical CBOR (RFC 8949) ────────────────────────

    private fun encodeCborHeader(majorType: Int, value: Long): ByteArray {
        val mt = majorType shl 5
        return when {
            value < 24L -> byteArrayOf((mt or value.toInt()).toByte())
            value <= 0xffL -> byteArrayOf((mt or 24).toByte(), value.toByte())
            value <= 0xffffL -> byteArrayOf(
                (mt or 25).toByte(),
                ((value ushr 8) and 0xff).toByte(),
                (value and 0xff).toByte()
            )
            value <= 0xffffffffL -> ByteBuffer.allocate(5)
                .put((mt or 26).toByte())
                .putInt(value.toInt())
                .array()
            else -> ByteBuffer.allocate(9)
                .put((mt or 27).toByte())
                .putLong(value)
                .array()
        }
    }

    fun encodeCanonicalCbor(value: Any?): ByteArray {
        return when (value) {
            null -> byteArrayOf(0xf6.toByte())
            is Boolean -> byteArrayOf(if (value) 0xf5.toByte() else 0xf4.toByte())
            is Byte, is Short, is Int, is Long -> {
                val n = (value as Number).toLong()
                if (n >= 0L) encodeCborHeader(0, n) else encodeCborHeader(1, -1L - n)
            }
            is ByteArray -> {
                val out = ByteArrayOutputStream()
                out.write(encodeCborHeader(2, value.size.toLong()))
                out.write(value)
                out.toByteArray()
            }
            is String -> {
                val utf8 = value.toByteArray(Charsets.UTF_8)
                val out = ByteArrayOutputStream()
                out.write(encodeCborHeader(3, utf8.size.toLong()))
                out.write(utf8)
                out.toByteArray()
            }
            is List<*> -> {
                val out = ByteArrayOutputStream()
                out.write(encodeCborHeader(4, value.size.toLong()))
                for (item in value) {
                    out.write(encodeCanonicalCbor(item))
                }
                out.toByteArray()
            }
            is Map<*, *> -> {
                val pairs = mutableListOf<Pair<ByteArray, ByteArray>>()
                for ((k, v) in value.entries) {
                    if (v == null && k == null) continue
                    val encK = encodeCanonicalCbor(k)
                    val encV = encodeCanonicalCbor(v)
                    pairs.add(encK to encV)
                }
                pairs.sortWith { a, b ->
                    if (a.first.size != b.first.size) {
                        a.first.size - b.first.size
                    } else {
                        compareUnsignedBytes(a.first, b.first)
                    }
                }
                val out = ByteArrayOutputStream()
                out.write(encodeCborHeader(5, pairs.size.toLong()))
                for ((encK, encV) in pairs) {
                    out.write(encK)
                    out.write(encV)
                }
                out.toByteArray()
            }
            else -> throw IllegalArgumentException("Unsupported CBOR type: ${value::class.java.name}")
        }
    }

    private fun compareUnsignedBytes(a: ByteArray, b: ByteArray): Int {
        val len = minOf(a.size, b.size)
        for (i in 0 until len) {
            val cmp = (a[i].toInt() and 0xff) - (b[i].toInt() and 0xff)
            if (cmp != 0) return cmp
        }
        return a.size - b.size
    }

    private fun bigIntToFixed32(bi: BigInteger): ByteArray {
        val raw = bi.toByteArray()
        val out = ByteArray(32)
        if (raw.size == 32) return raw
        if (raw.size > 32) {
            System.arraycopy(raw, raw.size - 32, out, 0, 32)
        } else {
            System.arraycopy(raw, 0, out, 32 - raw.size, raw.size)
        }
        return out
    }

    private fun encodePkcs8Pem(pkcs8Der: ByteArray): String {
        val b64 = Base64.encodeToString(pkcs8Der, Base64.NO_WRAP)
        val sb = StringBuilder("-----BEGIN PRIVATE KEY-----\n")
        var idx = 0
        while (idx < b64.length) {
            val end = minOf(idx + 64, b64.length)
            sb.append(b64, idx, end).append('\n')
            idx = end
        }
        sb.append("-----END PRIVATE KEY-----\n")
        return sb.toString()
    }

    private fun decodePkcs8Pem(pem: String): ByteArray {
        val body = pem
            .replace("-----BEGIN PRIVATE KEY-----", "")
            .replace("-----END PRIVATE KEY-----", "")
            .replace(Regex("\\s+"), "")
        return Base64.decode(body, Base64.DEFAULT)
    }

    // ── Registration (WebAuthn create) ───────────────────────────────────────

    fun createPasskey(
        requestJson: String,
        clientDataHash: ByteArray?,
        caller: ResolvedCaller
    ): Pair<PasskeyVaultEntry, String> {
        val reqObj = JSONObject(requestJson)
        val challenge = reqObj.optString("challenge", "").trim()
        if (challenge.isEmpty() && clientDataHash == null) {
            throw IllegalArgumentException("Missing WebAuthn challenge")
        }

        val alg = selectSupportedAlg(reqObj.optJSONArray("pubKeyCredParams"))
        val rpObj = reqObj.optJSONObject("rp")
        val rpName = rpObj?.optString("name", "")?.takeIf { it.isNotBlank() }?.take(128) ?: caller.rpId

        val userObj = reqObj.optJSONObject("user")
        val fallbackUserBytes = ByteArray(16).also { secureRandom.nextBytes(it) }
        val userIdB64u = userObj?.optString("id", "")?.takeIf { it.isNotBlank() }?.take(256)
            ?: b64uEncode(fallbackUserBytes)
        val userName = userObj?.optString("name", "")?.take(256).orEmpty()
        val userDisplayName = userObj?.optString("displayName", "")?.takeIf { it.isNotBlank() }?.take(256)
            ?: userName

        val keyPair = if (alg == ALG_EDDSA) {
            KeyPairGenerator.getInstance("Ed25519").generateKeyPair()
        } else {
            KeyPairGenerator.getInstance("EC").apply {
                initialize(ECGenParameterSpec("secp256r1"), secureRandom)
            }.generateKeyPair()
        }

        val pkcs8Bytes = keyPair.private.encoded
        val privateKeyPem = try {
            encodePkcs8Pem(pkcs8Bytes)
        } finally {
            pkcs8Bytes.fill(0)
        }

        val spkiBytes = keyPair.public.encoded
        val publicKeySpkiB64u = b64uEncode(spkiBytes)

        val cosePublicKey = if (alg == ALG_EDDSA) {
            if (spkiBytes.size < 32) {
                throw IllegalStateException("Invalid Ed25519 SPKI key length")
            }
            val rawPub32 = spkiBytes.copyOfRange(spkiBytes.size - 32, spkiBytes.size)
            encodeCanonicalCbor(
                linkedMapOf<Int, Any>(
                    1 to 1,       // kty: OKP
                    3 to ALG_EDDSA,
                    -1 to 6,      // crv: Ed25519
                    -2 to rawPub32
                )
            )
        } else {
            val ecPub = keyPair.public as ECPublicKey
            val x32 = bigIntToFixed32(ecPub.w.affineX)
            val y32 = bigIntToFixed32(ecPub.w.affineY)
            encodeCanonicalCbor(
                linkedMapOf<Int, Any>(
                    1 to 2,       // kty: EC2
                    3 to ALG_ES256,
                    -1 to 1,      // crv: P-256
                    -2 to x32,
                    -3 to y32
                )
            )
        }

        val credentialIdBytes = ByteArray(32).also { secureRandom.nextBytes(it) }
        val credentialIdB64u = b64uEncode(credentialIdBytes)

        val rpIdHash = sha256(caller.rpId.toByteArray(Charsets.UTF_8))
        val flags = byteArrayOf(0x5d) // UP(0x01) | UV(0x04) | BE(0x08) | BS(0x10) | AT(0x40)
        val signCountBuf = ByteArray(4) // 0
        val credIdLenBuf = byteArrayOf(
            ((credentialIdBytes.size ushr 8) and 0xff).toByte(),
            (credentialIdBytes.size and 0xff).toByte()
        )

        val authenticatorData = ByteArrayOutputStream().apply {
            write(rpIdHash)
            write(flags)
            write(signCountBuf)
            write(FUIN_AAGUID)
            write(credIdLenBuf)
            write(credentialIdBytes)
            write(cosePublicKey)
        }.toByteArray()

        val attestationObject = encodeCanonicalCbor(
            linkedMapOf<String, Any>(
                "fmt" to "none",
                "attStmt" to emptyMap<String, Any>(),
                "authData" to authenticatorData
            )
        )

        val clientDataJsonB64u = if (clientDataHash != null) {
            PLACEHOLDER_CLIENT_DATA_B64U
        } else {
            val clientDataObj = JSONObject().apply {
                put("type", "webauthn.create")
                put("challenge", challenge)
                put("origin", caller.clientOrigin)
                if (caller.isNativeApp) {
                    put("androidPackageName", caller.callingPackage)
                } else {
                    put("crossOrigin", false)
                }
            }
            b64uEncode(clientDataObj.toString().toByteArray(Charsets.UTF_8))
        }

        val responseJsonObj = JSONObject().apply {
            put("id", credentialIdB64u)
            put("rawId", credentialIdB64u)
            put("type", "public-key")
            put("authenticatorAttachment", "platform")
            put("response", JSONObject().apply {
                put("clientDataJSON", clientDataJsonB64u)
                put("attestationObject", b64uEncode(attestationObject))
                put("authenticatorData", b64uEncode(authenticatorData))
                put("publicKey", publicKeySpkiB64u)
                put("publicKeyAlgorithm", alg)
                put("transports", JSONArray().apply {
                    put("internal")
                    put("hybrid")
                })
            })
            put("clientExtensionResults", JSONObject())
        }

        val vaultEntry = PasskeyVaultEntry(
            id = UUID.randomUUID().toString(),
            title = rpName.ifBlank { caller.rpId },
            rpId = caller.rpId,
            rpName = rpName,
            credentialId = credentialIdB64u,
            userHandle = userIdB64u,
            userName = userName.ifBlank { userDisplayName },
            alg = alg,
            signCount = 0L,
            publicKeySpki = publicKeySpkiB64u,
            privateKeyPem = privateKeyPem
        )

        return vaultEntry to responseJsonObj.toString()
    }

    // ── Assertion (WebAuthn get) ─────────────────────────────────────────────

    fun signAssertion(
        entry: PasskeyVaultEntry,
        nextSignCount: Long,
        requestJson: String,
        clientDataHash: ByteArray?,
        caller: ResolvedCaller
    ): String {
        if (!entry.rpId.equals(caller.rpId, ignoreCase = true)) {
            throw SecurityException("Passkey rpId mismatch (${entry.rpId} != ${caller.rpId})")
        }
        val reqObj = JSONObject(requestJson)
        val challenge = reqObj.optString("challenge", "").trim()
        if (challenge.isEmpty() && clientDataHash == null) {
            throw IllegalArgumentException("Missing WebAuthn challenge")
        }

        val rpIdHash = sha256(caller.rpId.toByteArray(Charsets.UTF_8))
        val flags = byteArrayOf(0x1d) // UP(0x01) | UV(0x04) | BE(0x08) | BS(0x10)
        val signCountBuf = ByteBuffer.allocate(4).putInt(nextSignCount.toInt()).array()

        val authenticatorData = ByteArrayOutputStream().apply {
            write(rpIdHash)
            write(flags)
            write(signCountBuf)
        }.toByteArray()

        val effectiveHash: ByteArray
        val clientDataJsonB64u: String
        if (clientDataHash != null) {
            effectiveHash = clientDataHash
            clientDataJsonB64u = PLACEHOLDER_CLIENT_DATA_B64U
        } else {
            val clientDataObj = JSONObject().apply {
                put("type", "webauthn.get")
                put("challenge", challenge)
                put("origin", caller.clientOrigin)
                if (caller.isNativeApp) {
                    put("androidPackageName", caller.callingPackage)
                } else {
                    put("crossOrigin", false)
                }
            }
            val bytes = clientDataObj.toString().toByteArray(Charsets.UTF_8)
            effectiveHash = sha256(bytes)
            clientDataJsonB64u = b64uEncode(bytes)
        }

        val signedData = ByteArrayOutputStream().apply {
            write(authenticatorData)
            write(effectiveHash)
        }.toByteArray()

        val pkcs8Bytes = decodePkcs8Pem(entry.privateKeyPem)
        val signatureBytes = try {
            val (keyAlg, sigAlg) = when (entry.alg) {
                ALG_ES256 -> "EC" to "SHA256withECDSA"
                ALG_EDDSA -> {
                    if (!isEd25519Supported()) {
                        throw IllegalArgumentException("Ed25519 signing is not supported on this device")
                    }
                    "Ed25519" to "Ed25519"
                }
                else -> throw IllegalArgumentException("Unsupported mobile passkey algorithm: ${entry.alg}")
            }
            val privKey = KeyFactory.getInstance(keyAlg).generatePrivate(PKCS8EncodedKeySpec(pkcs8Bytes))
            Signature.getInstance(sigAlg).run {
                initSign(privKey)
                update(signedData)
                sign()
            }
        } finally {
            pkcs8Bytes.fill(0)
        }

        val responseJsonObj = JSONObject().apply {
            put("id", entry.credentialId)
            put("rawId", entry.credentialId)
            put("type", "public-key")
            put("authenticatorAttachment", "platform")
            put("response", JSONObject().apply {
                put("clientDataJSON", clientDataJsonB64u)
                put("authenticatorData", b64uEncode(authenticatorData))
                put("signature", b64uEncode(signatureBytes))
                put("userHandle", if (entry.userHandle.isNotBlank()) entry.userHandle else JSONObject.NULL)
            })
            put("clientExtensionResults", JSONObject())
        }

        return responseJsonObj.toString()
    }
}
