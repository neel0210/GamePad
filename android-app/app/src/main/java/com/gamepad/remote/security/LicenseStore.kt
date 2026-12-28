package com.gamepad.remote.security

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.gamepad.remote.BuildConfig
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

data class LicenseState(
    val isActivated: Boolean = false,
    val payload: LicensePayload? = null,
    val error: String? = null,
    val plan: String? = null,
    val copiesUsed: Int? = null,
    val maxCopies: Int? = null,
    val userLabel: String? = null,
    val leaseTtlSecs: Long? = null
)

data class ParsedActivationInput(
    val key: String,
    val serverUrl: String? = null
)

private sealed class ServerCallResult {
    data class Ok(val json: JSONObject) : ServerCallResult()
    data class NetworkError(val message: String) : ServerCallResult()
}

/**
 * Hardware-backed encrypted storage + Admin-Server-controlled Ed25519 lease
 * manager for GamePad Pro.
 *
 * - Supports `gpp://activate?server=<url>&key=<GPP1-...>` URI parsing.
 * - Real-time SSE revoke stream (`/api/v1/stream`) + periodic heartbeat.
 * - Instant wipe & lockout when owner revokes/suspends/kicks/bans on PC Admin Panel.
 */
class LicenseStore(private val context: Context) {
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private val _state = MutableStateFlow(loadAndVerifyLocal())
    val state: StateFlow<LicenseState> = _state.asStateFlow()

    val serverUrl: String
        get() = prefs.getString(KEY_SERVER_URL, null)?.takeIf { it.isNotBlank() } ?: DEFAULT_SERVER_URL

    fun setServerUrl(url: String) {
        val clean = url.trim().trimEnd('/')
        if (clean.isNotEmpty()) {
            prefs.edit().putString(KEY_SERVER_URL, clean).apply()
        }
    }

    @SuppressLint("HardwareIds")
    fun deviceId(): String {
        val existing = prefs.getString(KEY_DEVICE_ID, null)
        if (!existing.isNullOrBlank()) return existing
        val androidId = runCatching {
            Settings.Secure.getString(context.contentResolver, Settings.Secure.ANDROID_ID)
        }.getOrNull().orEmpty()
        val id = if (androidId.isNotBlank()) "and-$androidId" else "and-${UUID.randomUUID()}"
        prefs.edit().putString(KEY_DEVICE_ID, id).apply()
        return id
    }

    private fun deviceAad(): ByteArray = "gamepad-pro-lic:${deviceId()}".toByteArray(Charsets.UTF_8)

    @Synchronized
    fun activate(rawInput: String): LicenseResult {
        val parsed = parseActivationInput(rawInput)
        if (!parsed.serverUrl.isNullOrBlank()) {
            setServerUrl(parsed.serverUrl)
        }
        val rawKey = parsed.key
        val nowDay = LicenseVerifier.currentDay()
        val highWater = prefs.getInt(KEY_HIGH_WATER_DAY, 0)
        val localRes = LicenseVerifier.verify(rawKey, nowDay = nowDay, highWaterDay = highWater)
        if (localRes is LicenseResult.Invalid) {
            _state.value = _state.value.copy(error = localRes.reason)
            return localRes
        }
        val valid = localRes as LicenseResult.Valid
        if (serverUrl.isBlank()) {
            val err = "License server is not configured in this build"
            _state.value = _state.value.copy(error = err)
            return LicenseResult.Invalid(err)
        }

        val remote = when (val call = postServer("/api/v1/activate", valid.rawKey)) {
            is ServerCallResult.Ok -> call.json
            is ServerCallResult.NetworkError -> {
                val err = "Cannot reach license server: ${call.message}"
                _state.value = _state.value.copy(error = err)
                return LicenseResult.Invalid(err)
            }
        }
        if (!remote.optBoolean("ok", false)) {
            val err = remote.optString("error", "License rejected by server")
            _state.value = LicenseState(isActivated = false, payload = null, error = err)
            return LicenseResult.Invalid(err)
        }

        val lease = remote.optString("lease", "")
        val leaseSig = remote.optString("lease_sig", "")
        if (!LicenseVerifier.verifyLease(lease, leaseSig, valid.payload.licenseIdHex, deviceId())) {
            val err = "Invalid server lease signature"
            _state.value = _state.value.copy(error = err)
            return LicenseResult.Invalid(err)
        }

        val encKey = runCatching { encryptWithKeystore(valid.rawKey) }.getOrElse { err ->
            val msg = "Secure storage error: ${err.message}"
            _state.value = _state.value.copy(error = msg)
            return LicenseResult.Invalid(msg)
        }
        val plan = remote.optString("plan", "pro").ifBlank { "pro" }
        val leaseTtl = remote.optLong("lease_ttl_secs", 1800L)
        val copiesUsed = remote.optInt("copies_used", 1)
        val maxCopies = remote.optInt("max_copies", 3)
        val userLabel = remote.optString("user_label", "").ifBlank { null }

        prefs.edit()
            .putString(KEY_LICENSE_ENC, encKey)
            .putString(KEY_LEASE_BODY, lease)
            .putString(KEY_LEASE_SIG, leaseSig)
            .putString(KEY_PLAN, plan)
            .putLong(KEY_LEASE_TTL, leaseTtl)
            .putInt(KEY_COPIES_USED, copiesUsed)
            .putInt(KEY_MAX_COPIES, maxCopies)
            .putInt(KEY_HIGH_WATER_DAY, maxOf(highWater, nowDay))
            .apply()

        _state.value = LicenseState(
            isActivated = true,
            payload = valid.payload,
            error = null,
            plan = plan,
            copiesUsed = copiesUsed,
            maxCopies = maxCopies,
            userLabel = userLabel,
            leaseTtlSecs = leaseTtl
        )
        return valid
    }

    @Synchronized
    fun forceLock(reason: String) {
        prefs.edit()
            .remove(KEY_LEASE_BODY)
            .remove(KEY_LEASE_SIG)
            .apply()
        _state.value = LicenseState(isActivated = false, payload = null, error = reason)
    }

    @Synchronized
    fun heartbeatAndReverify(): LicenseState {
        val local = loadAndVerifyLocal()
        val enc = prefs.getString(KEY_LICENSE_ENC, null) ?: return local
        val rawKey = runCatching { decryptWithKeystore(enc) }.getOrNull() ?: return local
        val remote = when (val call = postServer("/api/v1/heartbeat", rawKey)) {
            is ServerCallResult.Ok -> call.json
            is ServerCallResult.NetworkError -> return local
        }

        if (!remote.optBoolean("ok", false)) {
            val err = remote.optString("error", "License revoked or suspended")
            prefs.edit().remove(KEY_LEASE_BODY).remove(KEY_LEASE_SIG).apply()
            val locked = LicenseState(isActivated = false, payload = null, error = err)
            _state.value = locked
            return locked
        }

        val payload = local.payload ?: when (val v = LicenseVerifier.verify(rawKey)) {
            is LicenseResult.Valid -> v.payload
            is LicenseResult.Invalid -> return local
        }
        val lease = remote.optString("lease", "")
        val leaseSig = remote.optString("lease_sig", "")
        if (LicenseVerifier.verifyLease(lease, leaseSig, payload.licenseIdHex, deviceId())) {
            val plan = remote.optString("plan", "pro").ifBlank { "pro" }
            val leaseTtl = remote.optLong("lease_ttl_secs", 1800L)
            val copiesUsed = remote.optInt("copies_used", 1)
            val maxCopies = remote.optInt("max_copies", 3)
            prefs.edit()
                .putString(KEY_LEASE_BODY, lease)
                .putString(KEY_LEASE_SIG, leaseSig)
                .putString(KEY_PLAN, plan)
                .putLong(KEY_LEASE_TTL, leaseTtl)
                .putInt(KEY_COPIES_USED, copiesUsed)
                .putInt(KEY_MAX_COPIES, maxCopies)
                .apply()
            val refreshed = LicenseState(
                isActivated = true,
                payload = payload,
                error = null,
                plan = plan,
                copiesUsed = copiesUsed,
                maxCopies = maxCopies,
                userLabel = remote.optString("user_label", "").ifBlank { null },
                leaseTtlSecs = leaseTtl
            )
            _state.value = refreshed
            return refreshed
        }
        return local
    }

    /**
     * Blocking SSE loop for instant revoke/suspend/ban push from PC Admin Panel.
     * Call from a cancellable IO coroutine. Returns on revoke or disconnect.
     */
    fun listenRevokeStreamOnce(licenseIdHex: String, isStillActive: () -> Boolean) {
        val encId = URLEncoder.encode(deviceId(), "UTF-8")
        val urlStr = "$serverUrl/api/v1/stream?license_id=$licenseIdHex&device_id=$encId"
        var conn: HttpURLConnection? = null
        try {
            conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 6_000
                readTimeout = 45_000
                setRequestProperty("Accept", "text/event-stream")
            }
            if (conn.responseCode !in 200..299) return
            BufferedReader(InputStreamReader(conn.inputStream, Charsets.UTF_8)).use { reader ->
                var currentEvent = ""
                while (isStillActive()) {
                    val line = reader.readLine() ?: break
                    when {
                        line.startsWith("event:") -> currentEvent = line.removePrefix("event:").trim()
                        line.startsWith("data:") && currentEvent == "revoke" -> {
                            val json = runCatching { JSONObject(line.removePrefix("data:").trim()) }.getOrNull()
                            val reason = json?.optString("reason")
                                ?.takeIf { it.isNotBlank() }
                                ?: "Access blocked by administrator"
                            forceLock(reason)
                            return
                        }
                        line.isEmpty() -> currentEvent = ""
                    }
                }
            }
        } catch (_: Exception) {
            // Reconnect handled by caller loop
        } finally {
            runCatching { conn?.disconnect() }
        }
    }

    @Synchronized
    fun deactivate() {
        val enc = prefs.getString(KEY_LICENSE_ENC, null)
        val rawKey = enc?.let { runCatching { decryptWithKeystore(it) }.getOrNull() }
        if (rawKey != null) {
            runCatching { postServer("/api/v1/deactivate", rawKey) }
        }
        prefs.edit()
            .remove(KEY_LICENSE_ENC)
            .remove(KEY_LEASE_BODY)
            .remove(KEY_LEASE_SIG)
            .apply()
        _state.value = LicenseState(isActivated = false, payload = null, error = null)
    }

    @Synchronized
    fun reverify(): LicenseState {
        val next = loadAndVerifyLocal()
        _state.value = next
        return next
    }

    /**
     * Current server-issued lease body and signature, or null when not
     * activated or the stored lease no longer verifies (including expiry).
     * Re-verified on each call so a lease that expired since the last state
     * update is not handed out.
     */
    @Synchronized
    fun currentLease(): Pair<String, String>? {
        val current = _state.value
        if (!current.isActivated) return null
        val payload = current.payload ?: return null
        val leaseBody = prefs.getString(KEY_LEASE_BODY, null)
        val leaseSig = prefs.getString(KEY_LEASE_SIG, null)
        if (leaseBody.isNullOrBlank() || leaseSig.isNullOrBlank()) return null
        if (!LicenseVerifier.verifyLease(leaseBody, leaseSig, payload.licenseIdHex, deviceId())) {
            return null
        }
        return leaseBody to leaseSig
    }

    private fun loadAndVerifyLocal(): LicenseState {
        val enc = prefs.getString(KEY_LICENSE_ENC, null) ?: return LicenseState()
        val rawKey = runCatching { decryptWithKeystore(enc) }.getOrElse {
            return LicenseState(
                isActivated = false,
                payload = null,
                error = "Stored license could not be decrypted. Please re-enter your key."
            )
        }
        val nowDay = LicenseVerifier.currentDay()
        val highWater = prefs.getInt(KEY_HIGH_WATER_DAY, 0)
        if (nowDay > highWater) {
            prefs.edit().putInt(KEY_HIGH_WATER_DAY, nowDay).apply()
        }
        val res = LicenseVerifier.verify(rawKey, nowDay = nowDay, highWaterDay = highWater)
        if (res is LicenseResult.Invalid) {
            return LicenseState(isActivated = false, payload = null, error = res.reason)
        }
        val valid = res as LicenseResult.Valid
        val leaseBody = prefs.getString(KEY_LEASE_BODY, null)
        val leaseSig = prefs.getString(KEY_LEASE_SIG, null)
        if (leaseBody.isNullOrBlank() || leaseSig.isNullOrBlank() ||
            !LicenseVerifier.verifyLease(leaseBody, leaseSig, valid.payload.licenseIdHex, deviceId())
        ) {
            return LicenseState(
                isActivated = false,
                payload = null,
                error = "License lease expired — connect online to verify activation."
            )
        }
        return LicenseState(
            isActivated = true,
            payload = valid.payload,
            error = null,
            plan = prefs.getString(KEY_PLAN, "pro"),
            copiesUsed = prefs.getInt(KEY_COPIES_USED, 1),
            maxCopies = prefs.getInt(KEY_MAX_COPIES, 3),
            leaseTtlSecs = prefs.getLong(KEY_LEASE_TTL, 1800L)
        )
    }

    private fun postServer(path: String, keyStr: String): ServerCallResult {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL("$serverUrl$path").openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 6_000
                readTimeout = 8_000
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
            }
            val payload = JSONObject().apply {
                put("key", keyStr)
                put("device_id", deviceId())
                put("platform", "android")
                put("device_name", "${Build.MANUFACTURER} ${Build.MODEL}".trim())
                put("app_version", BuildConfig.VERSION_NAME)
            }
            conn.outputStream.use { it.write(payload.toString().toByteArray(Charsets.UTF_8)) }
            val stream = if (conn.responseCode in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            if (text.isBlank()) ServerCallResult.NetworkError("Empty server response (HTTP ${conn.responseCode})")
            else ServerCallResult.Ok(JSONObject(text))
        } catch (e: Exception) {
            ServerCallResult.NetworkError(e.message ?: e.javaClass.simpleName)
        } finally {
            runCatching { conn?.disconnect() }
        }
    }

    private fun getOrCreateKey(): SecretKey {
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        (ks.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        gen.init(spec)
        return gen.generateKey()
    }

    private fun encryptWithKeystore(plaintext: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        cipher.updateAAD(deviceAad())
        val iv = cipher.iv
        val ct = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        val combined = ByteArray(iv.size + ct.size)
        System.arraycopy(iv, 0, combined, 0, iv.size)
        System.arraycopy(ct, 0, combined, iv.size, ct.size)
        return Base64.encodeToString(combined, Base64.NO_WRAP)
    }

    private fun decryptWithKeystore(encoded: String): String {
        val combined = Base64.decode(encoded, Base64.NO_WRAP)
        require(combined.size > 12) { "Corrupt ciphertext" }
        val iv = combined.copyOfRange(0, 12)
        val ct = combined.copyOfRange(12, combined.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(128, iv))
        cipher.updateAAD(deviceAad())
        return String(cipher.doFinal(ct), Charsets.UTF_8)
    }

    companion object {
        val DEFAULT_SERVER_URL: String
            get() = BuildConfig.LICENSE_SERVER_URL.trim().trimEnd('/')
        private const val PREFS_NAME = "gamepad_pro_license"
        private const val KEY_LICENSE_ENC = "license_key_enc"
        private const val KEY_LEASE_BODY = "license_lease_body"
        private const val KEY_LEASE_SIG = "license_lease_sig"
        private const val KEY_PLAN = "license_plan"
        private const val KEY_LEASE_TTL = "license_lease_ttl"
        private const val KEY_COPIES_USED = "license_copies_used"
        private const val KEY_MAX_COPIES = "license_max_copies"
        private const val KEY_HIGH_WATER_DAY = "high_water_day"
        private const val KEY_DEVICE_ID = "device_id"
        private const val KEY_SERVER_URL = "license_server_url"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val KEY_ALIAS = "gamepad_pro_license_aes_v1"

        fun parseActivationInput(raw: String): ParsedActivationInput {
            val trimmed = raw.trim()
            if (trimmed.startsWith("gpp://activate", ignoreCase = true)) {
                val uri = runCatching { Uri.parse(trimmed) }.getOrNull()
                val key = uri?.getQueryParameter("key")?.trim().orEmpty()
                val server = uri?.getQueryParameter("server")?.trim()?.trimEnd('/')
                if (key.isNotEmpty()) return ParsedActivationInput(key, server)
            }
            return ParsedActivationInput(trimmed, null)
        }
    }
}
