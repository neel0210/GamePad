package com.gamepad.remote.ui.theme

import android.provider.Settings
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext

/**
 * One feel for the whole app. Springs for anything a finger touches:
 * small things settle in ~300 ms, large things in ~500 ms, almost no bounce.
 * Compose springs are interruptible: a new target starts from the current
 * value and velocity, so nothing ever waits for an old movement.
 */
object Motion {
    const val PRESS_SCALE = 0.97f
    const val FADE_MS = 200
    const val STAGGER_MS = 50
    const val SKELETON_GATE_MS = 200L
    const val REDUCED_FADE_MS = 150

    fun <T> small(): FiniteAnimationSpec<T> = spring(dampingRatio = 0.9f, stiffness = 700f)
    fun <T> large(): FiniteAnimationSpec<T> = spring(dampingRatio = 0.92f, stiffness = Spring.StiffnessLow + 60f)
    fun <T> press(): FiniteAnimationSpec<T> = spring(dampingRatio = 1f, stiffness = 1400f)
    fun <T> fade(reduced: Boolean = false): FiniteAnimationSpec<T> = tween(if (reduced) REDUCED_FADE_MS else FADE_MS)
}

/** True when the user turned animations off (Developer options / Accessibility "Remove animations"). */
@Composable
fun rememberReducedMotion(): Boolean {
    val ctx = LocalContext.current
    return remember(ctx) {
        runCatching {
            Settings.Global.getFloat(ctx.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
        }.getOrDefault(false)
    }
}
