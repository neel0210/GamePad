package com.gamepad.remote.security

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

data class TrustedHost(
    val id: String,
    val name: String,
    val address: String,
    val port: Int,
    val deviceIdHex: String,
    val rootPskBase64: String
)

class TrustedHostStore(context: Context) {
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    @Volatile
    var storageError: String? = null
        private set

    init {
        // Remove any legacy unencrypted fallback stores from v1 installs.
        runCatching { context.deleteSharedPreferences("pokepad_trusted_hosts_fallback") }
        runCatching { context.deleteSharedPreferences("pokepad_trusted_hosts") }
        runCatching { context.deleteSharedPreferences("gamepad_trusted_hosts_fallback") }
        runCatching { context.deleteSharedPreferences("gamepad_trusted_hosts") }
    }

    var autoReconnect: Boolean
        get() = prefs.getBoolean(KEY_AUTO_RECONNECT, true)
        set(value) = prefs.edit().putBoolean(KEY_AUTO_RECONNECT, value).apply()

    var lastHostId: String?
        get() = prefs.getString(KEY_LAST_HOST_ID, null)
        set(value) = prefs.edit().putString(KEY_LAST_HOST_ID, value).apply()

    @Synchronized
    fun getTrustedHosts(): List<TrustedHost> {
        val rawEnc = prefs.getString(KEY_HOSTS_ENC, null) ?: return emptyList()
        val jsonStr = runCatching { decryptWithKeystore(rawEnc) }.getOrElse { err ->
            storageError = "Keystore decrypt failed: ${err.message}. Re-pair to restore trust."
            return emptyList()
        }
        storageError = null
        val arr = runCatching { JSONArray(jsonStr) }.getOrNull() ?: return emptyList()
        val out = mutableListOf<TrustedHost>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val id = o.optString("id")
            val name = o.optString("name")
            val address = o.optString("address")
            val port = o.optInt("port", -1)
            val deviceIdHex = o.optString("deviceIdHex")
            val rootPskBase64 = o.optString("rootPskBase64")
            if (id.isNotEmpty() && address.isNotEmpty() && port > 0 &&
                deviceIdHex.length == 32 && rootPskBase64.isNotEmpty()
            ) {
                out.add(
                    TrustedHost(
                        id = id,
                        name = name,
                        address = address,
                        port = port,
                        deviceIdHex = deviceIdHex,
                        rootPskBase64 = rootPskBase64
                    )
                )
            }
        }
        return out
    }

    @Synchronized
    fun saveTrustedHost(host: TrustedHost) {
        // If the stored blob exists but cannot be decrypted, refuse to
        // overwrite it: silently replacing it would destroy the only copy
        // of existing trust records. The user must clear/re-pair first.
        if (prefs.contains(KEY_HOSTS_ENC)) {
            val existingRaw = prefs.getString(KEY_HOSTS_ENC, null)
            val decryptable = existingRaw != null &&
                runCatching { decryptWithKeystore(existingRaw) }.isSuccess
            if (!decryptable) {
                val msg = "Stored trusted hosts cannot be decrypted; refusing to overwrite. " +
                    "Clear trusted hosts and re-pair."
                storageError = msg
                throw IllegalStateException(msg)
            }
        }
        val existing = getTrustedHosts()
        val list = existing.filterNot { it.id == host.id }.toMutableList()
        list.add(host)
        persist(list)
        lastHostId = host.id
    }

    @Synchronized
    fun removeTrustedHost(id: String) {
        val remaining = getTrustedHosts().filterNot { it.id == id }
        persist(remaining)
        if (lastHostId == id) lastHostId = null
    }

    @Synchronized
    fun clearAllTrustedHosts() {
        prefs.edit().remove(KEY_HOSTS_ENC).remove(KEY_LAST_HOST_ID).commit()
        storageError = null
    }

    private fun persist(list: List<TrustedHost>) {
        val arr = JSONArray()
        list.forEach { h ->
            arr.put(
                JSONObject().apply {
                    put("id", h.id)
                    put("name", h.name)
                    put("address", h.address)
                    put("port", h.port)
                    put("deviceIdHex", h.deviceIdHex)
                    put("rootPskBase64", h.rootPskBase64)
                }
            )
        }
        val encrypted = runCatching { encryptWithKeystore(arr.toString()) }.getOrElse { err ->
            val msg = "Keystore encrypt failed: ${err.message}"
            storageError = msg
            throw IllegalStateException(msg, err)
        }
        storageError = null
        // Trust changes are committed synchronously so a process death
        // right after pairing/revoking cannot resurrect stale trust.
        check(prefs.edit().putString(KEY_HOSTS_ENC, encrypted).commit()) {
            "Failed to persist trusted hosts"
        }
    }

    private fun getOrCreateKey(): SecretKey {
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val existing = ks.getKey(KEY_ALIAS, null) as? SecretKey
        if (existing != null) return existing
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
            .build()
        gen.init(spec)
        return gen.generateKey()
    }

    private fun encryptWithKeystore(plaintext: String): String {
        val key = getOrCreateKey()
        val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val iv = cipher.iv
        require(iv.size == GCM_IV_LEN) { "Unexpected GCM IV length" }
        val ct = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        val packed = ByteArray(1 + iv.size + ct.size)
        packed[0] = iv.size.toByte()
        System.arraycopy(iv, 0, packed, 1, iv.size)
        System.arraycopy(ct, 0, packed, 1 + iv.size, ct.size)
        return Base64.encodeToString(packed, Base64.NO_WRAP)
    }

    private fun decryptWithKeystore(encoded: String): String {
        val packed = Base64.decode(encoded, Base64.DEFAULT)
        require(packed.size > 1 + GCM_IV_LEN + 16) { "Corrupt keystore blob" }
        val ivLen = packed[0].toInt() and 0xFF
        require(ivLen == GCM_IV_LEN && packed.size > 1 + ivLen + 16) { "Invalid GCM IV length" }
        val iv = packed.copyOfRange(1, 1 + ivLen)
        val ct = packed.copyOfRange(1 + ivLen, packed.size)
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val key = (ks.getKey(KEY_ALIAS, null) as? SecretKey)
            ?: throw IllegalStateException("Keystore key missing")
        val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
        val pt = cipher.doFinal(ct)
        return String(pt, Charsets.UTF_8)
    }

    companion object {
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val KEY_ALIAS = "gamepad_trusted_hosts_aes_v2"
        private const val AES_GCM_TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_IV_LEN = 12
        private const val GCM_TAG_BITS = 128

        private const val PREFS_NAME = "gamepad_trusted_hosts_v2"
        private const val KEY_HOSTS_ENC = "trusted_hosts_enc"
        private const val KEY_AUTO_RECONNECT = "auto_reconnect"
        private const val KEY_LAST_HOST_ID = "last_host_id"
    }
}
