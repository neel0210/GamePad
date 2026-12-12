package com.pokepad.remote.data

import android.content.Context
import com.pokepad.remote.video.ConsoleAspectPreset
import com.pokepad.remote.video.ScalingMode
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import javax.inject.Inject
import javax.inject.Singleton

enum class RemoteTheme(val label: String) {
    RAYQUAZA("Rayquaza"),
    CLASSIC("Classic")
}

data class AppSettings(
    val vibrationDisabled: Boolean = false,
    val hapticStrength: Float = 0.6f,
    val keepScreenOn: Boolean = true,
    val immersiveFullscreen: Boolean = true,
    val showFpsBadge: Boolean = true,
    val scalingMode: ScalingMode = ScalingMode.FIT,
    val aspectPreset: ConsoleAspectPreset = ConsoleAspectPreset.AUTO,
    val autoReconnect: Boolean = true,
    val target720p: Boolean = true,
    val dynamicColor: Boolean = false,
    val remoteTheme: RemoteTheme = RemoteTheme.RAYQUAZA,
    val stickDeadzone: Float = 0.08f,
    val stickSensitivity: Float = 1.0f
)

@Singleton
class SettingsRepository @Inject constructor(context: Context) {
    private val prefs = context.getSharedPreferences("pokepad_settings", Context.MODE_PRIVATE)

    private val _settings = MutableStateFlow(load())
    val settings: StateFlow<AppSettings> = _settings.asStateFlow()

    private fun load(): AppSettings {
        val scaling = runCatching {
            ScalingMode.valueOf(prefs.getString("scalingMode", ScalingMode.FIT.name)!!)
        }.getOrDefault(ScalingMode.FIT)
        val preset = runCatching {
            ConsoleAspectPreset.valueOf(prefs.getString("aspectPreset", ConsoleAspectPreset.AUTO.name)!!)
        }.getOrDefault(ConsoleAspectPreset.AUTO)
        val remoteTheme = runCatching {
            RemoteTheme.valueOf(prefs.getString("remoteTheme", RemoteTheme.RAYQUAZA.name)!!)
        }.getOrDefault(RemoteTheme.RAYQUAZA)
        return AppSettings(
            vibrationDisabled = prefs.getBoolean("vibrationDisabled", false),
            hapticStrength = prefs.getFloat("hapticStrength", 0.6f),
            keepScreenOn = prefs.getBoolean("keepScreenOn", true),
            immersiveFullscreen = prefs.getBoolean("immersiveFullscreen", true),
            showFpsBadge = prefs.getBoolean("showFpsBadge", true),
            scalingMode = scaling,
            aspectPreset = preset,
            autoReconnect = prefs.getBoolean("autoReconnect", true),
            target720p = prefs.getBoolean("target720p", true),
            dynamicColor = prefs.getBoolean("dynamicColor", false),
            remoteTheme = remoteTheme,
            stickDeadzone = prefs.getFloat("stickDeadzone", 0.08f),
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
            .putString("scalingMode", next.scalingMode.name)
            .putString("aspectPreset", next.aspectPreset.name)
            .putBoolean("autoReconnect", next.autoReconnect)
            .putBoolean("target720p", next.target720p)
            .putBoolean("dynamicColor", next.dynamicColor)
            .putString("remoteTheme", next.remoteTheme.name)
            .putFloat("stickDeadzone", next.stickDeadzone)
            .putFloat("stickSensitivity", next.stickSensitivity)
            .apply()
    }
}
