package com.pokepad.remote.security

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import org.json.JSONArray
import org.json.JSONObject

data class TrustedHost(
    val id: String,
    val name: String,
    val address: String,
    val port: Int,
    val sessionKeyBase64: String
)

class TrustedHostStore(context: Context) {
    private val prefs: SharedPreferences

    init {
        prefs = runCatching {
            val masterKey = MasterKey.Builder(context)
                .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
                .build()
            EncryptedSharedPreferences.create(
                context,
                "pokepad_trusted_hosts",
                masterKey,
                EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
            )
        }.getOrElse {
            context.deleteSharedPreferences("pokepad_trusted_hosts")
            context.getSharedPreferences("pokepad_trusted_hosts_fallback", Context.MODE_PRIVATE)
        }
    }

    var autoReconnect: Boolean
        get() = prefs.getBoolean(KEY_AUTO_RECONNECT, true)
        set(value) = prefs.edit().putBoolean(KEY_AUTO_RECONNECT, value).apply()

    var lastHostId: String?
        get() = prefs.getString(KEY_LAST_HOST_ID, null)
        set(value) = prefs.edit().putString(KEY_LAST_HOST_ID, value).apply()

    fun getTrustedHosts(): List<TrustedHost> {
        val raw = prefs.getString(KEY_HOSTS, null) ?: return emptyList()
        val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        val out = mutableListOf<TrustedHost>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val id = o.optString("id")
            val name = o.optString("name")
            val address = o.optString("address")
            val port = o.optInt("port", -1)
            val key = o.optString("sessionKeyBase64")
            if (id.isNotEmpty() && address.isNotEmpty() && port > 0 && key.isNotEmpty()) {
                out.add(TrustedHost(id = id, name = name, address = address, port = port, sessionKeyBase64 = key))
            }
        }
        return out
    }

    fun saveTrustedHost(host: TrustedHost) {
        val list = getTrustedHosts().filterNot { it.id == host.id }.toMutableList()
        list.add(host)
        persist(list)
        lastHostId = host.id
    }

    fun removeTrustedHost(id: String) {
        val remaining = getTrustedHosts().filterNot { it.id == id }
        persist(remaining)
        if (lastHostId == id) lastHostId = null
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
                    put("sessionKeyBase64", h.sessionKeyBase64)
                }
            )
        }
        prefs.edit().putString(KEY_HOSTS, arr.toString()).apply()
    }

    companion object {
        private const val KEY_HOSTS = "trusted_hosts_json"
        private const val KEY_AUTO_RECONNECT = "auto_reconnect"
        private const val KEY_LAST_HOST_ID = "last_host_id"
    }
}
