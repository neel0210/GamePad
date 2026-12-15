package com.gamepad.remote.data

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import javax.inject.Inject
import javax.inject.Singleton

enum class RemoteTheme(val label: String) {
    CLASSIC("Indigo"),
    RAYQUAZA("Rayquaza")
}

data class AppSettings(
    val vibrationDisabled: Boolean = false,
    val hapticStrength: Float = 0.7f,
    val keepScreenOn: Boolean = true,
    val immersiveFullscreen: Boolean = true,
    val showFpsBadge: Boolean = false,
    val autoReconnect: Boolean = true,
    val clipboardSyncEnabled: Boolean = false,
    val autoUpdateCheck: Boolean = false,
    val dynamicColor: Boolean = false,
    val remoteTheme: RemoteTheme = RemoteTheme.RAYQUAZA,
    val stickDeadzone: Float = 0.10f,
    val stickSensitivity: Float = 1.0f
)

@Singleton
class SettingsRepository @Inject constructor(context: Context) {
    private val prefs = context.getSharedPreferences("gamepad_settings", Context.MODE_PRIVATE)

    private val _settings = MutableStateFlow(load())
    val settings: StateFlow<AppSettings> = _settings.asStateFlow()

    private fun load(): AppSettings {
        val savedTheme = prefs.getString("remoteTheme", RemoteTheme.RAYQUAZA.name)
        val remoteTheme = RemoteTheme.entries.firstOrNull { it.name == savedTheme } ?: RemoteTheme.RAYQUAZA
        return AppSettings(
            vibrationDisabled = prefs.getBoolean("vibrationDisabled", false),
            hapticStrength = prefs.getFloat("hapticStrength", 0.7f),
            keepScreenOn = prefs.getBoolean("keepScreenOn", true),
            immersiveFullscreen = prefs.getBoolean("immersiveFullscreen", true),
            showFpsBadge = prefs.getBoolean("showFpsBadge", false),
            autoReconnect = prefs.getBoolean("autoReconnect", true),
            clipboardSyncEnabled = prefs.getBoolean("clipboardSyncEnabled", false),
            autoUpdateCheck = prefs.getBoolean("autoUpdateCheck", false),
            dynamicColor = prefs.getBoolean("dynamicColor", false),
            remoteTheme = remoteTheme,
            stickDeadzone = prefs.getFloat("stickDeadzone", 0.10f),
            stickSensitivity = prefs.getFloat("stickSensitivity", 1.0f)
        )
    }

    fun update(transform: (AppSettings) -> AppSettings) {
        val next = transform(_settings.value)
        _settings.value = next
        prefs.edit()
            .putBoolean("vibrationDisabled", next.vibrationDisabled)
            .putFloat("hapticStrength", next.hapticStrength)
            .putBoolean("keepScreenOn", next.keepScreenOn)
            .putBoolean("immersiveFullscreen", next.immersiveFullscreen)
            .putBoolean("showFpsBadge", next.showFpsBadge)
            .putBoolean("autoReconnect", next.autoReconnect)
            .putBoolean("clipboardSyncEnabled", next.clipboardSyncEnabled)
            .putBoolean("autoUpdateCheck", next.autoUpdateCheck)
            .putBoolean("dynamicColor", next.dynamicColor)
            .putString("remoteTheme", next.remoteTheme.name)
            .putFloat("stickDeadzone", next.stickDeadzone)
            .putFloat("stickSensitivity", next.stickSensitivity)
            .apply()
    }
}
