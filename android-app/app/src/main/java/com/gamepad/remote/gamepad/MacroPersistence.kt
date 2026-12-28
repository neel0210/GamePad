package com.gamepad.remote.gamepad

import android.content.Context

/**
 * SharedPreferences backing for [MacroEngine] persistence (recorded macro,
 * turbo set/rate, macro loop/bind). The payload is the compact string from
 * [AssistCodec]; kept in its own prefs file so it never collides with the
 * settings or layout stores.
 */
class SharedPrefsMacroStore(context: Context) : MacroStore {
    private val prefs = context.getSharedPreferences("gamepad_assist", Context.MODE_PRIVATE)

    override fun load(): String? = prefs.getString(KEY, null)

    override fun save(text: String) {
        prefs.edit().putString(KEY, text).apply()
    }

    private companion object {
        const val KEY = "assist_v1"
    }
}
