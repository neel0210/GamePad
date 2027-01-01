package com.gamepad.remote.security

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.SystemClock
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
import java.util.concurrent.atomic.AtomicLong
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
    val key: String
)

private data class VaultRecord(
    val key: String? = null,
    val leaseBody: String? = null,
    val leaseSig: String? = null,
    val plan: String = "pro",
    val leaseTtlSecs: Long = 1800L,
    val copiesUsed: Int = 1,
    val maxCopies: Int = 3,
    val userLabel: String? = null,
    val highWaterDay: Int = 0,
    val highWaterUnix: Long = 0L
)

private sealed class ServerCallResult {
    data class Ok(val json: JSONObject) : ServerCallResult()
    data class NetworkError(val message: String) : ServerCallResult()
}

/**
 * Hardware-backed Android Keystore AES-256-GCM vault + pinned HTTPS Ed25519
 * lease manager for GamePad Pro.
 *
 * - Entire license + signed lease + high-water rollback counters are sealed
 *   inside a single AES-256-GCM ciphertext blob bound to [deviceAad].
 * - Server endpoint is strictly pinned to build-time [DEFAULT_SERVER_URL]
 *   (HTTPS required; `server=` query parameters in `gpp://activate` are ignored).
 * - Monotonic uptime + persisted `highWaterUnix` prevents clock rollback.
 */
class LicenseStore(private val context: Context) {
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private val bootWallUnix: Long = System.currentTimeMillis() / 1000L
    private val bootElapsedMs: Long = SystemClock.elapsedRealtime()
    private val highWaterUnix = AtomicLong(0L)

    val serverUrl: String
        get() = pinnedServerUrl()

    private val _state = MutableStateFlow(loadAndVerifyLocal())
    val state: StateFlow<LicenseState> = _state.asStateFlow()

    private fun effectiveNowEpochSecs(): Long {
        val wall = System.currentTimeMillis() / 1000L
        val monoDelta = ((SystemClock.elapsedRealtime() - bootElapsedMs).coerceAtLeast(0L)) / 1000L
        val mono = bootWallUnix + monoDelta
        val candidate = maxOf(wall, mono)
        return highWaterUnix.updateAndGet { prev -> maxOf(prev, candidate) }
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

    private fun deviceAad(): ByteArray = "gp-vault-v2:${deviceId()}".toByteArray(Charsets.UTF_8)

    private fun readVault(): VaultRecord {
        val encV2 = prefs.getString(KEY_VAULT_ENC, null)
        if (!encV2.isNullOrBlank()) {
            val jsonStr = decryptWithKeystore(encV2)
            val obj = JSONObject(jsonStr)
            val rec = VaultRecord(
                key = obj.optString("k", "").takeIf { it.isNotBlank() },
                leaseBody = obj.optString("lb", "").takeIf { it.isNotBlank() },
                leaseSig = obj.optString("ls", "").takeIf { it.isNotBlank() },
                plan = obj.optString("p", "pro").ifBlank { "pro" },
                leaseTtlSecs = obj.optLong("ttl", 1800L),
                copiesUsed = obj.optInt("cu", 1),
                maxCopies = obj.optInt("mc", 3),
                userLabel = obj.optString("ul", "").takeIf { it.isNotBlank() },
                highWaterDay = obj.optInt("hwd", 0),
                highWaterUnix = obj.optLong("hwu", 0L)
            )
            if (rec.highWaterUnix > 0L) {
                highWaterUnix.updateAndGet { prev -> maxOf(prev, rec.highWaterUnix) }
            }
            return rec
        }

        // One-time migration from pre-v2 prefs -> encrypted v2 vault + scrub plaintext keys
        val legacyEncKey = prefs.getString(LEGACY_KEY_LICENSE_ENC, null)
        if (!legacyEncKey.isNullOrBlank()) {
            val rawKey = runCatching { decryptWithKeystore(legacyEncKey) }.getOrNull()
            val migrated = VaultRecord(
                key = rawKey,
                leaseBody = prefs.getString(LEGACY_KEY_LEASE_BODY, null),
                leaseSig = prefs.getString(LEGACY_KEY_LEASE_SIG, null),
                plan = prefs.getString(LEGACY_KEY_PLAN, "pro") ?: "pro",
                leaseTtlSecs = prefs.getLong(LEGACY_KEY_LEASE_TTL, 1800L),
                copiesUsed = prefs.getInt(LEGACY_KEY_COPIES_USED, 1),
                maxCopies = prefs.getInt(LEGACY_KEY_MAX_COPIES, 3),
                highWaterDay = prefs.getInt(LEGACY_KEY_HIGH_WATER_DAY, 0),
                highWaterUnix = 0L
            )
            runCatching { writeVault(migrated) }
            scrubLegacyPlaintextPrefs()
            return migrated
        }
        scrubLegacyPlaintextPrefs()
        return VaultRecord()
    }

    private fun scrubLegacyPlaintextPrefs() {
        prefs.edit()
            .remove(LEGACY_KEY_LICENSE_ENC)
            .remove(LEGACY_KEY_LEASE_BODY)
            .remove(LEGACY_KEY_LEASE_SIG)
            .remove(LEGACY_KEY_PLAN)
            .remove(LEGACY_KEY_LEASE_TTL)
            .remove(LEGACY_KEY_COPIES_USED)
            .remove(LEGACY_KEY_MAX_COPIES)
            .remove(LEGACY_KEY_HIGH_WATER_DAY)
            .remove(LEGACY_KEY_SERVER_URL)
            .apply()
    }

    private fun writeVault(rec: VaultRecord) {
        val obj = JSONObject().apply {
            rec.key?.let { put("k", it) }
            rec.leaseBody?.let { put("lb", it) }
            rec.leaseSig?.let { put("ls", it) }
            put("p", rec.plan)
            put("ttl", rec.leaseTtlSecs)
            put("cu", rec.copiesUsed)
            put("mc", rec.maxCopies)
            rec.userLabel?.let { put("ul", it) }
            put("hwd", rec.highWaterDay)
            put("hwu", rec.highWaterUnix)
        }
        val sealed = encryptWithKeystore(obj.toString())
        prefs.edit().putString(KEY_VAULT_ENC, sealed).apply()
    }

    @Synchronized
    fun activate(rawInput: String): LicenseResult {
        val parsed = parseActivationInput(rawInput)
        val rawKey = parsed.key
        val vault = runCatching { readVault() }.getOrDefault(VaultRecord())
        val nowUnix = effectiveNowEpochSecs()
        val nowDay = LicenseVerifier.currentDay(nowUnix)
        val highWater = maxOf(vault.highWaterDay, nowDay)
        val localRes = LicenseVerifier.verify(rawKey, nowDay = nowDay, highWaterDay = highWater)
        if (localRes is LicenseResult.Invalid) {
            _state.value = _state.value.copy(error = localRes.reason)
            return localRes
        }
        val valid = localRes as LicenseResult.Valid
        val base = serverUrl
        if (base.isBlank()) {
            val err = "License server is not configured in this build"
            _state.value = _state.value.copy(error = err)
            return LicenseResult.Invalid(err)
        }

        val remote = when (val call = postServer(base, "/api/v1/activate", valid.rawKey)) {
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
        val leaseFlags = LicenseVerifier.verifyLeaseWithFlags(
            leaseBody = lease,
            leaseSigHex = leaseSig,
            expectedLicenseId = valid.payload.licenseIdHex,
            expectedDeviceId = deviceId(),
            nowEpochSecs = effectiveNowEpochSecs()
        )
        if (leaseFlags == null) {
            val err = "Invalid server lease signature"
            _state.value = _state.value.copy(error = err)
            return LicenseResult.Invalid(err)
        }

        val effectivePayload = valid.payload.copy(flags = valid.payload.flags and leaseFlags)
        val plan = remote.optString("plan", "pro").ifBlank { "pro" }
        val leaseTtl = remote.optLong("lease_ttl_secs", 1800L)
        val copiesUsed = remote.optInt("copies_used", 1)
        val maxCopies = remote.optInt("max_copies", 3)
        val userLabel = remote.optString("user_label", "").ifBlank { null }

        val updatedVault = VaultRecord(
            key = valid.rawKey,
            leaseBody = lease,
            leaseSig = leaseSig,
            plan = plan,
            leaseTtlSecs = leaseTtl,
            copiesUsed = copiesUsed,
            maxCopies = maxCopies,
            userLabel = userLabel,
            highWaterDay = highWater,
            highWaterUnix = maxOf(vault.highWaterUnix, nowUnix)
        )
        runCatching { writeVault(updatedVault) }.onFailure { err ->
            val msg = "Secure storage error: ${err.message}"
            _state.value = _state.value.copy(error = msg)
            return LicenseResult.Invalid(msg)
        }

        _state.value = LicenseState(
            isActivated = true,
            payload = effectivePayload,
            error = null,
            plan = plan,
            copiesUsed = copiesUsed,
            maxCopies = maxCopies,
            userLabel = userLabel,
            leaseTtlSecs = leaseTtl
        )
        return LicenseResult.Valid(effectivePayload, valid.rawKey)
    }

    @Synchronized
    fun forceLock(reason: String) {
        val cur = runCatching { readVault() }.getOrDefault(VaultRecord())
        runCatching {
            writeVault(cur.copy(leaseBody = null, leaseSig = null, highWaterUnix = effectiveNowEpochSecs()))
        }
        _state.value = LicenseState(isActivated = false, payload = null, error = reason)
    }

    @Synchronized
    fun heartbeatAndReverify(): LicenseState {
        val local = loadAndVerifyLocal()
        val vault = runCatching { readVault() }.getOrNull() ?: return local
        val rawKey = vault.key ?: return local
        val base = serverUrl
        if (base.isBlank()) return local

        val remote = when (val call = postServer(base, "/api/v1/heartbeat", rawKey)) {
            is ServerCallResult.Ok -> call.json
            is ServerCallResult.NetworkError -> return local
        }

        val nowUnix = effectiveNowEpochSecs()
        val nowDay = LicenseVerifier.currentDay(nowUnix)
        if (!remote.optBoolean("ok", false)) {
            val err = remote.optString("error", "License revoked or suspended")
            runCatching {
                writeVault(
                    vault.copy(
                        leaseBody = null,
                        leaseSig = null,
                        highWaterDay = maxOf(vault.highWaterDay, nowDay),
                        highWaterUnix = maxOf(vault.highWaterUnix, nowUnix)
                    )
                )
            }
            val locked = LicenseState(isActivated = false, payload = null, error = err)
            _state.value = locked
            return locked
        }

        val basePayload = when (
            val v = LicenseVerifier.verify(
                rawKey,
                nowDay = nowDay,
                highWaterDay = maxOf(vault.highWaterDay, nowDay)
            )
        ) {
            is LicenseResult.Valid -> v.payload
            is LicenseResult.Invalid -> return local
        }
        val lease = remote.optString("lease", "")
        val leaseSig = remote.optString("lease_sig", "")
        val leaseFlags = LicenseVerifier.verifyLeaseWithFlags(
            leaseBody = lease,
            leaseSigHex = leaseSig,
            expectedLicenseId = basePayload.licenseIdHex,
            expectedDeviceId = deviceId(),
            nowEpochSecs = nowUnix
        )
        if (leaseFlags != null) {
            val effectivePayload = basePayload.copy(flags = basePayload.flags and leaseFlags)
            val plan = remote.optString("plan", "pro").ifBlank { "pro" }
            val leaseTtl = remote.optLong("lease_ttl_secs", 1800L)
            val copiesUsed = remote.optInt("copies_used", 1)
            val maxCopies = remote.optInt("max_copies", 3)
            val userLabel = remote.optString("user_label", "").ifBlank { null }
            runCatching {
                writeVault(
                    vault.copy(
                        leaseBody = lease,
                        leaseSig = leaseSig,
                        plan = plan,
                        leaseTtlSecs = leaseTtl,
                        copiesUsed = copiesUsed,
                        maxCopies = maxCopies,
                        userLabel = userLabel,
                        highWaterDay = maxOf(vault.highWaterDay, nowDay),
                        highWaterUnix = maxOf(vault.highWaterUnix, nowUnix)
                    )
                )
            }
            val refreshed = LicenseState(
                isActivated = true,
                payload = effectivePayload,
                error = null,
                plan = plan,
                copiesUsed = copiesUsed,
                maxCopies = maxCopies,
                userLabel = userLabel,
                leaseTtlSecs = leaseTtl
            )
            _state.value = refreshed
            return refreshed
        }
        return local
    }

    /**
     * Blocking SSE loop for instant revoke/suspend/ban push from Admin Server.
     */
    fun listenRevokeStreamOnce(licenseIdHex: String, isStillActive: () -> Boolean) {
        val base = serverUrl
        if (base.isBlank()) return
        val encId = URLEncoder.encode(deviceId(), "UTF-8")
        val urlStr = "$base/api/v1/stream?license_id=$licenseIdHex&device_id=$encId"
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
        val vault = runCatching { readVault() }.getOrNull()
        val rawKey = vault?.key
        val base = serverUrl
        if (rawKey != null && base.isNotBlank()) {
            runCatching { postServer(base, "/api/v1/deactivate", rawKey) }
        }
        val hwDay = vault?.highWaterDay ?: 0
        val hwUnix = maxOf(vault?.highWaterUnix ?: 0L, effectiveNowEpochSecs())
        runCatching {
            writeVault(VaultRecord(highWaterDay = hwDay, highWaterUnix = hwUnix))
        }.onFailure {
            prefs.edit().remove(KEY_VAULT_ENC).apply()
        }
        _state.value = LicenseState(isActivated = false, payload = null, error = null)
    }

    @Synchronized
    fun reverify(): LicenseState {
        val next = loadAndVerifyLocal()
        _state.value = next
        return next
    }

    @Synchronized
    fun currentLease(): Pair<String, String>? {
        val current = _state.value
        if (!current.isActivated) return null
        val payload = current.payload ?: return null
        val vault = runCatching { readVault() }.getOrNull() ?: return null
        val leaseBody = vault.leaseBody
        val leaseSig = vault.leaseSig
        if (leaseBody.isNullOrBlank() || leaseSig.isNullOrBlank()) return null
        if (LicenseVerifier.verifyLeaseWithFlags(
                leaseBody = leaseBody,
                leaseSigHex = leaseSig,
                expectedLicenseId = payload.licenseIdHex,
                expectedDeviceId = deviceId(),
                nowEpochSecs = effectiveNowEpochSecs()
            ) == null
        ) {
            return null
        }
        return leaseBody to leaseSig
    }

    private fun loadAndVerifyLocal(): LicenseState {
        val vault = runCatching { readVault() }.getOrElse {
            return LicenseState(
                isActivated = false,
                payload = null,
                error = "Stored license could not be decrypted. Please re-enter your key."
            )
        }
        val rawKey = vault.key ?: return LicenseState()
        val nowUnix = effectiveNowEpochSecs()
        val nowDay = LicenseVerifier.currentDay(nowUnix)
        val highWaterDay = maxOf(vault.highWaterDay, nowDay)
        val highWaterSec = maxOf(vault.highWaterUnix, nowUnix)
        if (highWaterDay > vault.highWaterDay || highWaterSec > vault.highWaterUnix) {
            runCatching {
                writeVault(vault.copy(highWaterDay = highWaterDay, highWaterUnix = highWaterSec))
            }
        }
        val res = LicenseVerifier.verify(rawKey, nowDay = nowDay, highWaterDay = highWaterDay)
        if (res is LicenseResult.Invalid) {
            return LicenseState(isActivated = false, payload = null, error = res.reason)
        }
        val valid = res as LicenseResult.Valid
        val leaseBody = vault.leaseBody
        val leaseSig = vault.leaseSig
        val leaseFlags = if (!leaseBody.isNullOrBlank() && !leaseSig.isNullOrBlank()) {
            LicenseVerifier.verifyLeaseWithFlags(
                leaseBody = leaseBody,
                leaseSigHex = leaseSig,
                expectedLicenseId = valid.payload.licenseIdHex,
                expectedDeviceId = deviceId(),
                nowEpochSecs = nowUnix
            )
        } else {
            null
        }
        if (leaseFlags == null) {
            return LicenseState(
                isActivated = false,
                payload = null,
                error = "License lease expired — connect online to verify activation."
            )
        }
        val effectivePayload = valid.payload.copy(flags = valid.payload.flags and leaseFlags)
        return LicenseState(
            isActivated = true,
            payload = effectivePayload,
            error = null,
            plan = vault.plan,
            copiesUsed = vault.copiesUsed,
            maxCopies = vault.maxCopies,
            userLabel = vault.userLabel,
            leaseTtlSecs = vault.leaseTtlSecs
        )
    }

    private fun postServer(baseUrl: String, path: String, keyStr: String): ServerCallResult {
        if (!isAllowedServerUrl(baseUrl)) {
            return ServerCallResult.NetworkError("Insecure license server URL rejected")
        }
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL("$baseUrl$path").openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 6_000
                readTimeout = 8_000
                instanceFollowRedirects = false
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
            }
            val payload = JSONObject().apply {
                put("key", keyStr)
                put("device_id", deviceId())
                put("platform", "android")
                put("device_name", "${Build.MANUFACTURER} ${Build.MODEL}".trim())
                put("device_model", "${Build.BRAND} ${Build.DEVICE} (${Build.MODEL})".trim())
                put("os_version", "Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})")
                put("arch", Build.SUPPORTED_ABIS.firstOrNull().orEmpty())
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

        internal fun isAllowedServerUrl(url: String): Boolean {
            val clean = url.trim()
            if (clean.startsWith("https://") && clean.length > "https://".length) return true
            if (BuildConfig.DEBUG) {
                return clean.startsWith("http://127.0.0.1") ||
                    clean.startsWith("http://10.0.2.2") ||
                    clean.startsWith("http://localhost")
            }
            return false
        }

        private fun pinnedServerUrl(): String {
            val candidate = DEFAULT_SERVER_URL
            return if (isAllowedServerUrl(candidate)) candidate else ""
        }

        private const val PREFS_NAME = "gamepad_pro_license"
        private const val KEY_VAULT_ENC = "lic_vault_v2"
        private const val KEY_DEVICE_ID = "device_id"
        private const val LEGACY_KEY_LICENSE_ENC = "license_key_enc"
        private const val LEGACY_KEY_LEASE_BODY = "license_lease_body"
        private const val LEGACY_KEY_LEASE_SIG = "license_lease_sig"
        private const val LEGACY_KEY_PLAN = "license_plan"
        private const val LEGACY_KEY_LEASE_TTL = "license_lease_ttl"
        private const val LEGACY_KEY_COPIES_USED = "license_copies_used"
        private const val LEGACY_KEY_MAX_COPIES = "license_max_copies"
        private const val LEGACY_KEY_HIGH_WATER_DAY = "high_water_day"
        private const val LEGACY_KEY_SERVER_URL = "license_server_url"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val KEY_ALIAS = "gamepad_pro_license_aes_v1"

        /**
         * Extracts only the `key` parameter from `gpp://activate?key=...`.
         * Any `server=` parameter in the URI is deliberately ignored to prevent
         * license server hijacking or key exfiltration.
         */
        fun parseActivationInput(raw: String): ParsedActivationInput {
            val trimmed = raw.trim()
            if (trimmed.startsWith("gpp://activate", ignoreCase = true)) {
                val uri = runCatching { Uri.parse(trimmed) }.getOrNull()
                val key = uri?.getQueryParameter("key")?.trim().orEmpty()
                if (key.isNotEmpty()) return ParsedActivationInput(key)
            }
            return ParsedActivationInput(trimmed)
        }
    }
}
