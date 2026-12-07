package com.pokepad.remote.input

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.math.roundToInt

enum class HapticType { FACE, TRIGGER, DPAD }

@Singleton
class HapticFeedbackManager @Inject constructor(context: Context) {
    private val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
    } else {
        @Suppress("DEPRECATION")
        context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
    }

    fun triggerButtonPress(strength: Float, type: HapticType = HapticType.FACE) {
        if (strength <= 0.01f) return
        val vib = vibrator ?: return
        if (!vib.hasVibrator()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && strength >= 0.45f) {
            val effectId = when (type) {
                HapticType.FACE -> VibrationEffect.EFFECT_CLICK
                HapticType.TRIGGER -> VibrationEffect.EFFECT_HEAVY_CLICK
                HapticType.DPAD -> VibrationEffect.EFFECT_TICK
            }
            vib.vibrate(VibrationEffect.createPredefined(effectId))
            return
        }
        val durationMs = when (type) {
            HapticType.DPAD -> 10L
            HapticType.FACE -> 14L
            HapticType.TRIGGER -> 20L
        }
        val amplitude = (strength.coerceIn(0f, 1f) * 255f).roundToInt().coerceIn(1, 255)
        vib.vibrate(VibrationEffect.createOneShot(durationMs, amplitude))
    }
}
