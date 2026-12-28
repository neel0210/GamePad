package com.gamepad.remote.input

import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.sin

/** When gyro aiming is live. ZL/ZR mean "only while that trigger is held". */
enum class GyroActivation(val label: String) {
    ALWAYS("Always"),
    ZL("ZL held"),
    ZR("ZR held")
}

/** Where gyro output goes: added to the right stick, or sent as mouse deltas. */
enum class GyroTarget(val label: String) {
    RIGHT_STICK("Right stick"),
    MOUSE("Mouse")
}

/**
 * Tuning for [GyroProcessor]. Rates are in rad/s in stick coordinates
 * (x = aim right, y = aim down), already remapped from device axes by
 * [GyroMath.mapDeviceRates].
 */
data class GyroConfig(
    val sensitivity: Float = 1.0f,
    /** Radial dead zone on angular rate, rad/s. ~0.03 rad/s ≈ 1.7°/s. */
    val deadzoneRadPerSec: Float = 0.03f,
    /** 0 = no smoothing, approaching 1 = heavy low-pass. */
    val smoothing: Float = 0.35f,
    val invertX: Boolean = false,
    val invertY: Boolean = false,
    val activation: GyroActivation = GyroActivation.ZL,
    val target: GyroTarget = GyroTarget.RIGHT_STICK
)

/**
 * One processed gyro sample. Stick fields are a deflection in -1..1 to add to
 * the physical right stick; mouse fields are whole-pixel deltas for this
 * sample (fractional remainder is carried inside the processor). Only the
 * pair matching [GyroConfig.target] is non-zero.
 */
data class GyroOutput(
    val stickX: Float = 0f,
    val stickY: Float = 0f,
    val mouseDx: Int = 0,
    val mouseDy: Int = 0
) {
    companion object {
        val ZERO = GyroOutput()
    }
}

object GyroMath {
    /** Stick deflection per rad/s at sensitivity 1: ~2.5 rad/s (≈143°/s) is full deflection. */
    const val STICK_DEFLECTION_PER_RAD_PER_SEC = 0.40f

    /** Mouse pixels per radian of turn at sensitivity 1: a 90° turn ≈ 1410 px. */
    const val MOUSE_PIXELS_PER_RAD = 900f

    /** Per-sample mouse delta cap, so a sensor hiccup cannot fling the pointer. */
    const val MAX_MOUSE_DELTA_PX = 512

    /**
     * Remaps raw gyroscope rates (device axes: x right, y up, z out of the
     * screen, in the phone's natural portrait orientation) into aim rates in
     * stick coordinates (x right, y down) for the given display rotation.
     *
     * Derivation: aim-x is rotation about the screen-up axis (negated, since
     * positive rotation about up turns the view left), aim-y is rotation
     * about the screen-right axis (negated, since positive rotation about
     * right pitches the view up and stick/mouse y is down-positive). Screen
     * axes in device coordinates per rotation follow the same convention as
     * SensorManager.remapCoordinateSystem (ROTATION_90: screen-right = +y,
     * screen-up = -x; ROTATION_270: screen-right = -y, screen-up = +x).
     * Sign conventions are unverified on hardware; the invert settings exist
     * precisely so a flipped axis is a user fix, not a code fix.
     */
    fun mapDeviceRates(omegaX: Float, omegaY: Float, displayRotationDegrees: Int): Pair<Float, Float> =
        when (displayRotationDegrees) {
            90 -> omegaX to -omegaY
            180 -> omegaY to omegaX
            270 -> -omegaX to omegaY
            else -> -omegaY to -omegaX
        }

    /** True when [activation] is satisfied by the current button [mask]. */
    fun isActivationHeld(activation: GyroActivation, mask: Int, zlMask: Int, zrMask: Int): Boolean =
        when (activation) {
            GyroActivation.ALWAYS -> true
            GyroActivation.ZL -> mask and zlMask != 0
            GyroActivation.ZR -> mask and zrMask != 0
        }

    /** Smallest signed difference `to - from` for angles in radians (wraps at ±π). */
    fun wrapAngleDelta(from: Float, to: Float): Float {
        val d = (to - from).toDouble()
        return atan2(sin(d), cos(d)).toFloat()
    }
}

/**
 * Pure gyro signal chain: bias removal → radial dead zone → low-pass
 * smoothing → inversion/sensitivity → stick deflection or mouse delta.
 * No Android dependencies; [GyroAimController] feeds it sensor samples.
 *
 * Stick mode is rate-based: deflection is proportional to how fast the
 * phone is turning, so holding a steady turn holds the stick over. Mouse
 * mode integrates rate over time into pixel deltas.
 *
 * All entry points are synchronized: samples arrive on the sensor thread
 * while recenter/config changes come from the UI thread.
 */
class GyroProcessor(initialConfig: GyroConfig = GyroConfig()) {

    private var config: GyroConfig = initialConfig

    private var filteredX = 0f
    private var filteredY = 0f
    private var biasX = 0f
    private var biasY = 0f
    private var lastRawX = 0f
    private var lastRawY = 0f
    private var remainderX = 0.0
    private var remainderY = 0.0

    @Synchronized
    fun updateConfig(next: GyroConfig) {
        if (next.target != config.target) {
            // Drop carried mouse fractions / stick deflection on mode switch
            // so the new target does not inherit a stale jump.
            filteredX = 0f
            filteredY = 0f
            remainderX = 0.0
            remainderY = 0.0
        }
        config = next
    }

    /** Clears filter, remainder and (by default) the recenter bias. */
    @Synchronized
    fun reset(clearBias: Boolean = true) {
        filteredX = 0f
        filteredY = 0f
        remainderX = 0.0
        remainderY = 0.0
        if (clearBias) {
            biasX = 0f
            biasY = 0f
        }
    }

    /**
     * Zeroes the reference: the most recent raw rate becomes the bias that
     * is subtracted from future samples (cancels sensor drift while the
     * phone is held still), and the output returns to centre immediately.
     */
    @Synchronized
    fun recenter() {
        biasX = lastRawX
        biasY = lastRawY
        filteredX = 0f
        filteredY = 0f
        remainderX = 0.0
        remainderY = 0.0
    }

    /**
     * Processes one sample. [rateX]/[rateY] are aim rates in rad/s (x right,
     * y down), [dtSeconds] the time since the previous sample, [active]
     * whether the activation gate is currently held. Inactive samples still
     * track the raw rate (so recenter works) but emit [GyroOutput.ZERO] and
     * decay the filter to centre, so re-activation starts from rest.
     */
    @Synchronized
    fun process(rateX: Float, rateY: Float, dtSeconds: Float, active: Boolean): GyroOutput {
        lastRawX = rateX
        lastRawY = rateY
        if (!active) {
            filteredX = 0f
            filteredY = 0f
            remainderX = 0.0
            remainderY = 0.0
            return GyroOutput.ZERO
        }

        val cfg = config
        var x = rateX - biasX
        var y = rateY - biasY

        // Radial dead zone: shrink the rate vector's magnitude by the dead
        // zone, preserving direction, so slow drift reads as stillness.
        val dz = cfg.deadzoneRadPerSec.coerceIn(0f, 1f)
        val mag = hypot(x, y)
        if (mag <= dz || mag < 1e-6f) {
            x = 0f
            y = 0f
        } else {
            val scale = (mag - dz) / mag
            x *= scale
            y *= scale
        }

        // Low-pass with a time constant derived from the smoothing setting,
        // so feel does not change with sensor sample rate.
        val dt = dtSeconds.coerceIn(0f, MAX_DT_SECONDS)
        val tau = cfg.smoothing.coerceIn(0f, 0.95f) * MAX_TAU_SECONDS
        val alpha = if (tau <= 0f) 1f else (1.0 - exp(-dt.coerceAtLeast(MIN_FILTER_DT_SECONDS) / tau)).toFloat()
        filteredX += alpha * (x - filteredX)
        filteredY += alpha * (y - filteredY)

        val sensitivity = cfg.sensitivity.coerceIn(0.05f, 5f)
        val signX = if (cfg.invertX) -1f else 1f
        val signY = if (cfg.invertY) -1f else 1f

        return when (cfg.target) {
            GyroTarget.RIGHT_STICK -> GyroOutput(
                stickX = (filteredX * GyroMath.STICK_DEFLECTION_PER_RAD_PER_SEC * sensitivity * signX)
                    .coerceIn(-1f, 1f),
                stickY = (filteredY * GyroMath.STICK_DEFLECTION_PER_RAD_PER_SEC * sensitivity * signY)
                    .coerceIn(-1f, 1f)
            )
            GyroTarget.MOUSE -> {
                val dxFloat = filteredX * dt * GyroMath.MOUSE_PIXELS_PER_RAD * sensitivity * signX + remainderX
                val dyFloat = filteredY * dt * GyroMath.MOUSE_PIXELS_PER_RAD * sensitivity * signY + remainderY
                val dx = dxFloat.toInt().coerceIn(-GyroMath.MAX_MOUSE_DELTA_PX, GyroMath.MAX_MOUSE_DELTA_PX)
                val dy = dyFloat.toInt().coerceIn(-GyroMath.MAX_MOUSE_DELTA_PX, GyroMath.MAX_MOUSE_DELTA_PX)
                // Carry the fractional part so slow, steady turns still move
                // the pointer; drop it when the cap clipped a huge delta.
                remainderX = if (abs(dx) >= GyroMath.MAX_MOUSE_DELTA_PX) 0.0 else dxFloat - dx
                remainderY = if (abs(dy) >= GyroMath.MAX_MOUSE_DELTA_PX) 0.0 else dyFloat - dy
                GyroOutput(mouseDx = dx, mouseDy = dy)
            }
        }
    }

    private companion object {
        /** Samples slower than this are treated as a pause, not a huge turn. */
        const val MAX_DT_SECONDS = 0.1f

        /** Filter time constant at smoothing = 1. */
        const val MAX_TAU_SECONDS = 0.12f

        /** Floor for the filter step so a 0 dt first sample still moves. */
        const val MIN_FILTER_DT_SECONDS = 0.004f
    }
}
