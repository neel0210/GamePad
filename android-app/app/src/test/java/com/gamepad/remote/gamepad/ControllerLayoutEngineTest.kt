package com.gamepad.remote.gamepad

import com.gamepad.remote.protocol.ButtonMask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ControllerLayoutEngineTest {

    @Test
    fun dpadDiagonalSliding_resolves8DirectionsAndDeadZone() {
        assertEquals(0, ControllerLayoutEngine.resolveDpadMask(0.05f, 0.05f, deadZone = 0.2f))
        assertEquals(ButtonMask.DPAD_RIGHT, ControllerLayoutEngine.resolveDpadMask(0.9f, 0.0f))
        assertEquals(ButtonMask.DPAD_UP or ButtonMask.DPAD_RIGHT, ControllerLayoutEngine.resolveDpadMask(0.7f, -0.7f))
        assertEquals(ButtonMask.DPAD_DOWN or ButtonMask.DPAD_LEFT, ControllerLayoutEngine.resolveDpadMask(-0.7f, 0.7f))
    }

    @Test
    fun radialDeadZone_zeroesSmallInputsAndScalesFullDeflection() {
        assertEquals(0.toShort() to 0.toShort(), ControllerLayoutEngine.applyRadialDeadZone(0.1f, 0.05f, 0.15f))
        val (sx, sy) = ControllerLayoutEngine.applyRadialDeadZone(1.0f, 0.0f, 0.15f)
        assertTrue(sx > 32000)
        assertEquals(0.toShort(), sy)
    }

    @Test
    fun leftHandedTransform_flipsHorizontalCoordinates() {
        val gba = ControllerLayoutEngine.defaultPlacements(ConsoleLayoutType.GBA)
        val flipped = ControllerLayoutEngine.applyMirrorOrLeftHanded(gba, leftHanded = true, mirrored = false)
        val origDpad = gba.first { it.id == ControlElementId.DPAD }
        val flippedDpad = flipped.first { it.id == ControlElementId.DPAD }
        assertEquals(1f - origDpad.xNorm, flippedDpad.xNorm, 0.001f)
    }

    @Test
    fun switchLayout_includesNintendoDualSticksTriggersAndFaceDiamond() {
        val placements = ControllerLayoutEngine.defaultPlacements(ConsoleLayoutType.SWITCH)
        val ids = placements.map { it.id }.toSet()
        listOf(
            ControlElementId.LEFT_STICK,
            ControlElementId.RIGHT_STICK,
            ControlElementId.L,
            ControlElementId.R,
            ControlElementId.ZL,
            ControlElementId.ZR,
            ControlElementId.L3,
            ControlElementId.R3,
            ControlElementId.DPAD,
            ControlElementId.A,
            ControlElementId.B,
            ControlElementId.X,
            ControlElementId.Y
        ).forEach { expected ->
            assertTrue("Missing $expected in SWITCH layout", expected in ids)
        }
        val byId = placements.associateBy { it.id }
        // Nintendo diamond: A right, B bottom, X top, Y left
        assertTrue(byId.getValue(ControlElementId.A).xNorm > byId.getValue(ControlElementId.Y).xNorm)
        assertTrue(byId.getValue(ControlElementId.B).yNorm > byId.getValue(ControlElementId.X).yNorm)
        // Left stick ergonomic upper-left above D-Pad
        assertTrue(byId.getValue(ControlElementId.LEFT_STICK).yNorm < byId.getValue(ControlElementId.DPAD).yNorm)
    }
}
