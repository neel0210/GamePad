package com.gamepad.remote.data

import android.content.Context
import com.gamepad.remote.input.GyroActivation
import com.gamepad.remote.input.GyroTarget
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import javax.inject.Inject
import javax.inject.Singleton

data class AppSettings(
    val vibrationDisabled: Boolean = false,
    val hapticStrength: Float = 0.7f,
    val keepScreenOn: Boolean = true,
    val immersiveFullscreen: Boolean = true,
    val showFpsBadge: Boolean = false,
    val autoReconnect: Boolean = true,
    val clipboardSyncEnabled: Boolean = false,
    val dynamicColor: Boolean = false,
    val remoteTheme: RemoteTheme = RemoteTheme.DEFAULT,
    val stickDeadzone: Float = 0.10f,
    val stickSensitivity: Float = 1.0f,
    // Gyro aiming (Phase 2). Off by default; ZL-held gate by default so it
    // never fights the physical right stick until the user opts in.
    val gyroEnabled: Boolean = false,
    val gyroSensitivity: Float = 1.0f,
    /** Angular-rate dead zone in rad/s (0.03 ≈ 1.7°/s). */
    val gyroDeadzone: Float = 0.03f,
    /** Low-pass amount, 0 = none, approaching 1 = heavy. */
    val gyroSmoothing: Float = 0.35f,
    val gyroInvertX: Boolean = false,
    val gyroInvertY: Boolean = false,
    val gyroActivation: GyroActivation = GyroActivation.ZL,
    val gyroTarget: GyroTarget = GyroTarget.RIGHT_STICK
) {
    fun effectiveTheme(accentAllowed: Boolean): RemoteTheme =
        if (remoteTheme.isAccent && !accentAllowed) RemoteTheme.DEFAULT else remoteTheme
}

@Singleton
class SettingsRepository @Inject constructor(context: Context) {
    private val prefs = context.getSharedPreferences("gamepad_settings", Context.MODE_PRIVATE)

    private val _settings = MutableStateFlow(load())
    val settings: StateFlow<AppSettings> = _settings.asStateFlow()

    private fun load(): AppSettings {
        // fromStoredName migrates the pre-rename default skin's stored
        // value to EMERALD and falls back to the default for unknown names.
        val remoteTheme = RemoteTheme.fromStoredName(prefs.getString("remoteTheme", null))
        val savedGyroActivation = prefs.getString("gyroActivation", GyroActivation.ZL.name)
        val gyroActivation = GyroActivation.entries.firstOrNull { it.name == savedGyroActivation }
            ?: GyroActivation.ZL
        val savedGyroTarget = prefs.getString("gyroTarget", GyroTarget.RIGHT_STICK.name)
        val gyroTarget = GyroTarget.entries.firstOrNull { it.name == savedGyroTarget }
            ?: GyroTarget.RIGHT_STICK
        return AppSettings(
            vibrationDisabled = prefs.getBoolean("vibrationDisabled", false),
            hapticStrength = prefs.getFloat("hapticStrength", 0.7f),
            keepScreenOn = prefs.getBoolean("keepScreenOn", true),
            immersiveFullscreen = prefs.getBoolean("immersiveFullscreen", true),
            showFpsBadge = prefs.getBoolean("showFpsBadge", false),
            autoReconnect = prefs.getBoolean("autoReconnect", true),
            clipboardSyncEnabled = prefs.getBoolean("clipboardSyncEnabled", false),
            dynamicColor = prefs.getBoolean("dynamicColor", false),
            remoteTheme = remoteTheme,
            stickDeadzone = prefs.getFloat("stickDeadzone", 0.10f),
            stickSensitivity = prefs.getFloat("stickSensitivity", 1.0f),
            gyroEnabled = prefs.getBoolean("gyroEnabled", false),
            gyroSensitivity = prefs.getFloat("gyroSensitivity", 1.0f),
            gyroDeadzone = prefs.getFloat("gyroDeadzone", 0.03f),
            gyroSmoothing = prefs.getFloat("gyroSmoothing", 0.35f),
            gyroInvertX = prefs.getBoolean("gyroInvertX", false),
            gyroInvertY = prefs.getBoolean("gyroInvertY", false),
            gyroActivation = gyroActivation,
            gyroTarget = gyroTarget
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
            .putBoolean("dynamicColor", next.dynamicColor)
            .putString("remoteTheme", next.remoteTheme.name)
            .putFloat("stickDeadzone", next.stickDeadzone)
            .putFloat("stickSensitivity", next.stickSensitivity)
            .putBoolean("gyroEnabled", next.gyroEnabled)
            .putFloat("gyroSensitivity", next.gyroSensitivity)
            .putFloat("gyroDeadzone", next.gyroDeadzone)
            .putFloat("gyroSmoothing", next.gyroSmoothing)
            .putBoolean("gyroInvertX", next.gyroInvertX)
            .putBoolean("gyroInvertY", next.gyroInvertY)
            .putString("gyroActivation", next.gyroActivation.name)
            .putString("gyroTarget", next.gyroTarget.name)
            .apply()
    }
}
