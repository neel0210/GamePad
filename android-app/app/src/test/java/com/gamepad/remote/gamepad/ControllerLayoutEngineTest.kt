package com.gamepad.remote.gamepad

import com.gamepad.remote.protocol.ButtonMask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import kotlin.math.hypot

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

    @Test
    fun defaultLayouts_neverOverlapHudOrEachOther_atAnyScreenSize() {
        // Mirrors RemoteScreen/GamepadOverlay: 64dp reserved HUD strip on top,
        // controls laid out in the remaining height at responsiveControlScale.
        val topInset = 64f
        val round = setOf(
            ControlElementId.DPAD, ControlElementId.LEFT_STICK, ControlElementId.RIGHT_STICK,
            ControlElementId.A, ControlElementId.B, ControlElementId.X, ControlElementId.Y,
            ControlElementId.L3, ControlElementId.R3, ControlElementId.HOME,
            ControlElementId.FAST_FORWARD, ControlElementId.SAVE_STATE, ControlElementId.LOAD_STATE
        )
        // Landscape dp sizes: phones, foldable inner, tablets, narrow/short extremes.
        val sizes = listOf(
            800f to 360f, 915f to 412f, 740f to 360f, 640f to 360f, 700f to 320f,
            1000f to 340f, 841f to 673f, 1024f to 768f, 1280f to 800f, 1104f to 884f
        )
        for ((width, height) in sizes) {
            val layoutHeight = height - topInset
            val sizeScale = ControllerLayoutEngine.responsiveControlScale(width, layoutHeight)
            for (type in ConsoleLayoutType.entries) {
                // name to (cx, cy, w, h); HUD row top-right, 12dp padding, 48dp tall.
                val boxes = mutableListOf<Triple<String, FloatArray, Boolean>>()
                boxes.add(Triple("HUD", floatArrayOf(width - 212f, 36f, 400f, 48f), false))
                for (placement in ControllerLayoutEngine.defaultPlacements(type)) {
                    val (w, h) = ControllerLayoutEngine.controlSizeDp(placement.id, placement.scale, sizeScale)
                    val cx = placement.xNorm * width
                    val cy = topInset + placement.yNorm * layoutHeight
                    assertTrue(
                        "$type ${placement.id} off-screen at ${width}x$height",
                        cx - w / 2 >= -0.5f && cx + w / 2 <= width + 0.5f &&
                            cy - h / 2 >= topInset - 0.5f && cy + h / 2 <= height + 0.5f
                    )
                    boxes.add(Triple(placement.id.name, floatArrayOf(cx, cy, w, h), placement.id in round))
                }
                for (i in boxes.indices) {
                    for (j in i + 1 until boxes.size) {
                        val (nameA, a, roundA) = boxes[i]
                        val (nameB, b, roundB) = boxes[j]
                        val overlap = when {
                            roundA && roundB ->
                                hypot(a[0] - b[0], a[1] - b[1]) < (a[2] + b[2]) / 2 - 0.5f
                            roundA || roundB -> {
                                val circle = if (roundA) a else b
                                val rect = if (roundA) b else a
                                val nx = circle[0].coerceIn(rect[0] - rect[2] / 2, rect[0] + rect[2] / 2)
                                val ny = circle[1].coerceIn(rect[1] - rect[3] / 2, rect[1] + rect[3] / 2)
                                hypot(circle[0] - nx, circle[1] - ny) < circle[2] / 2 - 0.5f
                            }
                            else ->
                                kotlin.math.abs(a[0] - b[0]) < (a[2] + b[2]) / 2 - 0.5f &&
                                    kotlin.math.abs(a[1] - b[1]) < (a[3] + b[3]) / 2 - 0.5f
                        }
                        if (overlap) fail("$type $nameA overlaps $nameB at ${width}x$height (scale $sizeScale)")
                    }
                }
            }
        }
    }
}
