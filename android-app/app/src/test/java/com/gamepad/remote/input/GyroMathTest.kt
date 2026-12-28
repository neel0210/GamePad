package com.gamepad.remote.input

import com.gamepad.remote.protocol.ButtonMask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs

class GyroMathTest {

    /** No dead zone / no smoothing unless a test opts in, so scale math is exact. */
    private fun processor(
        sensitivity: Float = 1f,
        deadzone: Float = 0f,
        smoothing: Float = 0f,
        invertX: Boolean = false,
        invertY: Boolean = false,
        target: GyroTarget = GyroTarget.RIGHT_STICK
    ) = GyroProcessor(
        GyroConfig(
            sensitivity = sensitivity,
            deadzoneRadPerSec = deadzone,
            smoothing = smoothing,
            invertX = invertX,
            invertY = invertY,
            target = target
        )
    )

    @Test
    fun deadzone_zeroesSlowDriftAndShrinksFasterRates() {
        val p = processor(deadzone = 0.1f)
        // Below the dead zone: stillness.
        assertEquals(GyroOutput.ZERO, p.process(0.05f, 0f, dtSeconds = 0.01f, active = true))
        assertEquals(GyroOutput.ZERO, p.process(0.07f, 0.07f, dtSeconds = 0.01f, active = true))
        // Above it: magnitude shrinks by the dead zone (0.3 - 0.1 = 0.2 rad/s
        // → 0.2 * 0.40 deflection per rad/s = 0.08).
        val out = p.process(0.3f, 0f, dtSeconds = 0.01f, active = true)
        assertEquals(0.08f, out.stickX, 0.001f)
        assertEquals(0f, out.stickY, 0.001f)
    }

    @Test
    fun sensitivity_scalesDeflectionLinearly() {
        val base = processor(sensitivity = 1f).process(1f, 0f, 0.01f, active = true)
        val doubled = processor(sensitivity = 2f).process(1f, 0f, 0.01f, active = true)
        val halved = processor(sensitivity = 0.5f).process(1f, 0f, 0.01f, active = true)
        assertEquals(GyroMath.STICK_DEFLECTION_PER_RAD_PER_SEC, base.stickX, 0.001f)
        assertEquals(base.stickX * 2f, doubled.stickX, 0.001f)
        assertEquals(base.stickX / 2f, halved.stickX, 0.001f)
    }

    @Test
    fun inversion_flipsEachAxisIndependently() {
        val plain = processor().process(0.5f, 0.5f, 0.01f, active = true)
        val invX = processor(invertX = true).process(0.5f, 0.5f, 0.01f, active = true)
        val invY = processor(invertY = true).process(0.5f, 0.5f, 0.01f, active = true)
        assertTrue(plain.stickX > 0f && plain.stickY > 0f)
        assertEquals(-plain.stickX, invX.stickX, 0.001f)
        assertEquals(plain.stickY, invX.stickY, 0.001f)
        assertEquals(plain.stickX, invY.stickX, 0.001f)
        assertEquals(-plain.stickY, invY.stickY, 0.001f)
    }

    @Test
    fun clamp_capsDeflectionAtFullStick() {
        val p = processor(sensitivity = 3f)
        val out = p.process(10f, -10f, 0.01f, active = true)
        assertEquals(1f, out.stickX, 0.001f)
        assertEquals(-1f, out.stickY, 0.001f)
    }

    @Test
    fun smoothing_convergesToSteadyRateWithoutOvershoot() {
        val p = processor(smoothing = 0.5f)
        val target = GyroMath.STICK_DEFLECTION_PER_RAD_PER_SEC // 1 rad/s at sensitivity 1
        var previous = 0f
        var out = GyroOutput.ZERO
        repeat(200) {
            out = p.process(1f, 0f, dtSeconds = 0.01f, active = true)
            assertTrue("monotonic approach", out.stickX >= previous - 1e-6f)
            assertTrue("no overshoot", out.stickX <= target + 1e-6f)
            previous = out.stickX
        }
        assertEquals(target, out.stickX, 0.001f)

        // First smoothed step is only part-way there (unlike smoothing = 0).
        val first = processor(smoothing = 0.5f).process(1f, 0f, 0.01f, active = true)
        assertTrue(first.stickX > 0f && first.stickX < target)
    }

    @Test
    fun recenter_zeroesCurrentRateAsBias() {
        val p = processor()
        val before = p.process(0.5f, 0.25f, 0.01f, active = true)
        assertTrue(before.stickX > 0f && before.stickY > 0f)

        p.recenter()
        // Same physical rate now reads as centre.
        assertEquals(GyroOutput.ZERO, p.process(0.5f, 0.25f, 0.01f, active = true))
        // Only the excess over the bias counts (0.7 - 0.5 = 0.2 rad/s → 0.08).
        val excess = p.process(0.7f, 0.25f, 0.01f, active = true)
        assertEquals(0.08f, excess.stickX, 0.001f)
        assertEquals(0f, excess.stickY, 0.001f)
    }

    @Test
    fun reset_clearsBiasAndFilter() {
        val p = processor()
        p.process(0.5f, 0f, 0.01f, active = true)
        p.recenter()
        p.reset()
        val out = p.process(0.5f, 0f, 0.01f, active = true)
        assertEquals(0.5f * GyroMath.STICK_DEFLECTION_PER_RAD_PER_SEC, out.stickX, 0.001f)
    }

    @Test
    fun activation_gatesOnChosenTrigger() {
        assertTrue(GyroMath.isActivationHeld(GyroActivation.ALWAYS, 0, ButtonMask.ZL, ButtonMask.ZR))
        assertTrue(
            GyroMath.isActivationHeld(
                GyroActivation.ZL, ButtonMask.ZL or ButtonMask.A, ButtonMask.ZL, ButtonMask.ZR
            )
        )
        assertFalse(GyroMath.isActivationHeld(GyroActivation.ZL, ButtonMask.ZR, ButtonMask.ZL, ButtonMask.ZR))
        assertFalse(GyroMath.isActivationHeld(GyroActivation.ZL, 0, ButtonMask.ZL, ButtonMask.ZR))
        assertTrue(GyroMath.isActivationHeld(GyroActivation.ZR, ButtonMask.ZR, ButtonMask.ZL, ButtonMask.ZR))
        assertFalse(GyroMath.isActivationHeld(GyroActivation.ZR, ButtonMask.ZL, ButtonMask.ZL, ButtonMask.ZR))
    }

    @Test
    fun inactive_emitsZeroAndRestartsFilterFromRest() {
        val p = processor(smoothing = 0.5f)
        repeat(50) { p.process(1f, 0f, 0.01f, active = true) }
        assertEquals(GyroOutput.ZERO, p.process(1f, 0f, 0.01f, active = false))
        // Re-activation starts from rest, not from the pre-release deflection.
        val resumed = p.process(1f, 0f, 0.01f, active = true)
        val fresh = processor(smoothing = 0.5f).process(1f, 0f, 0.01f, active = true)
        assertEquals(fresh.stickX, resumed.stickX, 0.001f)
    }

    @Test
    fun mouse_integratesRateOverTime() {
        val p = processor(target = GyroTarget.MOUSE)
        // 1 rad/s for 0.1 s at 900 px/rad = 90 px; stick fields stay zero.
        val out = p.process(1f, -0.5f, dtSeconds = 0.1f, active = true)
        assertEquals(90, out.mouseDx)
        assertEquals(-45, out.mouseDy)
        assertEquals(0f, out.stickX, 0.001f)
        assertEquals(0f, out.stickY, 0.001f)
    }

    @Test
    fun mouse_carriesFractionalRemainder() {
        val p = processor(target = GyroTarget.MOUSE)
        // 0.01 rad/s * 0.01 s * 900 px/rad = 0.09 px per sample: sub-pixel
        // samples must accumulate into whole pixels, not vanish.
        var totalDx = 0
        repeat(12) { totalDx += p.process(0.01f, 0f, dtSeconds = 0.01f, active = true).mouseDx }
        assertEquals(1, totalDx)
    }

    @Test
    fun mouse_capsHugeDeltas() {
        val p = processor(sensitivity = 3f, target = GyroTarget.MOUSE)
        val out = p.process(50f, 0f, dtSeconds = 0.1f, active = true)
        assertEquals(GyroMath.MAX_MOUSE_DELTA_PX, out.mouseDx)
    }

    @Test
    fun targetSwitch_dropsCarriedState() {
        val p = processor(target = GyroTarget.MOUSE)
        p.process(0.01f, 0f, dtSeconds = 0.01f, active = true) // banks 0.09 px
        p.updateConfig(GyroConfig(deadzoneRadPerSec = 0f, smoothing = 0f, target = GyroTarget.RIGHT_STICK))
        val stick = p.process(0f, 0f, dtSeconds = 0.01f, active = true)
        assertEquals(GyroOutput.ZERO, stick)
        p.updateConfig(GyroConfig(deadzoneRadPerSec = 0f, smoothing = 0f, target = GyroTarget.MOUSE))
        // Banked fraction was dropped, so one more sub-pixel sample is still 0.
        assertEquals(0, p.process(0.01f, 0f, dtSeconds = 0.01f, active = true).mouseDx)
    }

    @Test
    fun mapDeviceRates_remapsPerDisplayRotation() {
        // Portrait: aim-x from -omegaY, aim-y from -omegaX.
        assertEquals(-2f to -1f, GyroMath.mapDeviceRates(omegaX = 1f, omegaY = 2f, displayRotationDegrees = 0))
        // Landscape (ROTATION_90): aim-x from omegaX, aim-y from -omegaY.
        assertEquals(1f to -2f, GyroMath.mapDeviceRates(omegaX = 1f, omegaY = 2f, displayRotationDegrees = 90))
        assertEquals(2f to 1f, GyroMath.mapDeviceRates(omegaX = 1f, omegaY = 2f, displayRotationDegrees = 180))
        assertEquals(-1f to 2f, GyroMath.mapDeviceRates(omegaX = 1f, omegaY = 2f, displayRotationDegrees = 270))
    }

    @Test
    fun wrapAngleDelta_takesShortWayAcrossPi() {
        val nearPi = (PI - 0.1).toFloat()
        val nearMinusPi = (-PI + 0.1).toFloat()
        assertEquals(0.2f, GyroMath.wrapAngleDelta(nearPi, nearMinusPi), 0.001f)
        assertEquals(-0.2f, GyroMath.wrapAngleDelta(nearMinusPi, nearPi), 0.001f)
        assertEquals(0.3f, GyroMath.wrapAngleDelta(0.1f, 0.4f), 0.001f)
        assertTrue(abs(GyroMath.wrapAngleDelta(0f, (2 * PI).toFloat())) < 0.001f)
    }
}
