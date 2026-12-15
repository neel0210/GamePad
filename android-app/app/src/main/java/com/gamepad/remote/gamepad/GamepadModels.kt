package com.gamepad.remote.gamepad

import com.gamepad.remote.protocol.ButtonMask
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot

enum class ConsoleLayoutType(val label: String) {
    SWITCH("Switch / Dual Stick"),
    PLAYSTATION("PlayStation"),
    PC_XBOX("PC / Xbox"),
    NDS("DS / 3DS"),
    GBA("GBA"),
    GB_GBC("GB / GBC")
}

enum class ControlElementId(val label: String, val buttonMask: Int) {
    DPAD("D-Pad", 0),
    LEFT_STICK("L-Stick", 0),
    RIGHT_STICK("R-Stick", 0),
    A("A", ButtonMask.A),
    B("B", ButtonMask.B),
    X("X", ButtonMask.X),
    Y("Y", ButtonMask.Y),
    L("L", ButtonMask.L),
    R("R", ButtonMask.R),
    ZL("ZL", ButtonMask.ZL),
    ZR("ZR", ButtonMask.ZR),
    START("START", ButtonMask.START),
    SELECT("SELECT", ButtonMask.SELECT),
    L3("L3", ButtonMask.L3),
    R3("R3", ButtonMask.R3),
    HOME("HOME", ButtonMask.HOME),
    NDS_TOUCH("Touch Screen", 0),
    FAST_FORWARD("FF", 0),
    SAVE_STATE("Save", ButtonMask.SAVE_STATE),
    LOAD_STATE("Load", ButtonMask.LOAD_STATE),
    SCREENSHOT("Shot", ButtonMask.SCREENSHOT),
    MENU("Menu", ButtonMask.MENU)
}

data class ControlPlacement(
    val id: ControlElementId,
    val xNorm: Float, // 0f..1f center X
    val yNorm: Float, // 0f..1f center Y
    val scale: Float = 1.0f,
    val opacity: Float = 0.75f
)

data class ControllerProfileConfig(
    val consoleType: ConsoleLayoutType,
    val leftHanded: Boolean = false,
    val mirrored: Boolean = false,
    val deadZone: Float = 0.15f,
    val hapticsEnabled: Boolean = true,
    val placements: List<ControlPlacement>
)

object ControllerLayoutEngine {
    fun defaultPlacements(type: ConsoleLayoutType, portrait: Boolean = false): List<ControlPlacement> {
        val base = mutableListOf(
            ControlPlacement(ControlElementId.DPAD, if (portrait) 0.24f else 0.14f, if (portrait) 0.77f else 0.66f, if (portrait) 0.88f else 1.0f),
            ControlPlacement(ControlElementId.A, if (portrait) 0.89f else 0.92f, if (portrait) 0.58f else 0.52f, 1.0f),
            ControlPlacement(ControlElementId.B, if (portrait) 0.78f else 0.84f, if (portrait) 0.68f else 0.64f, 1.0f),
            ControlPlacement(ControlElementId.SELECT, 0.42f, if (portrait) 0.90f else 0.89f, 0.85f),
            ControlPlacement(ControlElementId.START, 0.58f, if (portrait) 0.90f else 0.89f, 0.85f),
            ControlPlacement(ControlElementId.SAVE_STATE, 0.38f, 0.18f, 0.78f),
            ControlPlacement(ControlElementId.FAST_FORWARD, 0.48f, 0.18f, 0.78f),
            ControlPlacement(ControlElementId.LOAD_STATE, 0.58f, 0.18f, 0.78f)
        )
        val isDualStick = type == ConsoleLayoutType.SWITCH ||
            type == ConsoleLayoutType.PLAYSTATION ||
            type == ConsoleLayoutType.PC_XBOX
        if (type == ConsoleLayoutType.GBA || type == ConsoleLayoutType.NDS || isDualStick) {
            base.add(ControlPlacement(ControlElementId.L, if (portrait) 0.10f else 0.09f, if (portrait) 0.27f else 0.20f, 0.9f))
            base.add(ControlPlacement(ControlElementId.R, if (portrait) 0.90f else 0.91f, if (portrait) 0.27f else 0.20f, 0.9f))
        }
        if (type == ConsoleLayoutType.NDS || isDualStick) {
            base.add(ControlPlacement(ControlElementId.X, if (portrait) 0.78f else 0.84f, if (portrait) 0.48f else 0.40f, 1.0f))
            base.add(ControlPlacement(ControlElementId.Y, if (portrait) 0.67f else 0.76f, if (portrait) 0.58f else 0.52f, 1.0f))
        }
        if (type == ConsoleLayoutType.NDS) {
            base.add(ControlPlacement(ControlElementId.NDS_TOUCH, 0.50f, if (portrait) 0.42f else 0.52f, 1.0f, 0.35f))
        }
        if (isDualStick) {
            base.removeAll { it.id == ControlElementId.DPAD }
            if (type == ConsoleLayoutType.PLAYSTATION) {
                base.add(ControlPlacement(ControlElementId.DPAD, if (portrait) 0.18f else 0.13f, if (portrait) 0.54f else 0.48f, if (portrait) 0.92f else 0.98f))
                base.add(ControlPlacement(ControlElementId.LEFT_STICK, if (portrait) 0.28f else 0.27f, if (portrait) 0.78f else 0.75f, if (portrait) 0.92f else 0.95f))
            } else {
                base.add(ControlPlacement(ControlElementId.LEFT_STICK, if (portrait) 0.18f else 0.13f, if (portrait) 0.54f else 0.48f, if (portrait) 1.0f else 1.05f))
                base.add(ControlPlacement(ControlElementId.DPAD, if (portrait) 0.24f else 0.24f, if (portrait) 0.77f else 0.74f, 0.88f))
            }
            base.add(ControlPlacement(ControlElementId.RIGHT_STICK, if (portrait) 0.71f else 0.71f, if (portrait) 0.78f else 0.75f, if (portrait) 0.88f else 0.92f))
            base.add(ControlPlacement(ControlElementId.ZL, if (portrait) 0.23f else 0.21f, if (portrait) 0.27f else 0.20f, 0.85f))
            base.add(ControlPlacement(ControlElementId.ZR, if (portrait) 0.77f else 0.79f, if (portrait) 0.27f else 0.20f, 0.85f))
            base.add(ControlPlacement(ControlElementId.HOME, 0.50f, if (portrait) 0.90f else 0.89f, 0.75f))
            base.add(ControlPlacement(ControlElementId.L3, if (portrait) 0.38f else 0.36f, if (portrait) 0.77f else 0.75f, 0.72f))
            base.add(ControlPlacement(ControlElementId.R3, if (portrait) 0.58f else 0.59f, if (portrait) 0.77f else 0.75f, 0.72f))
        }
        return base
    }

    /**
     * Scale applied to every control so normalized placements with fixed-dp
     * sizes stay overlap-free on shorter/narrower screens. Never scales up:
     * large screens keep the designed sizes.
     */
    fun responsiveControlScale(widthDp: Float, layoutHeightDp: Float): Float =
        minOf(1f, layoutHeightDp / 360f, widthDp / 760f).coerceAtLeast(0.55f)

    /** Rendered control size in dp (width to height) at the given scales. */
    fun controlSizeDp(id: ControlElementId, placementScale: Float, sizeScale: Float): Pair<Float, Float> {
        val base = when (id) {
            ControlElementId.DPAD -> 118f
            ControlElementId.LEFT_STICK, ControlElementId.RIGHT_STICK -> 88f
            ControlElementId.NDS_TOUCH -> 210f
            ControlElementId.START, ControlElementId.SELECT,
            ControlElementId.L3, ControlElementId.R3,
            ControlElementId.HOME,
            ControlElementId.FAST_FORWARD, ControlElementId.SAVE_STATE,
            ControlElementId.LOAD_STATE -> 48f
            else -> 58f
        }
        val isPill = id == ControlElementId.START ||
            id == ControlElementId.SELECT ||
            id == ControlElementId.L ||
            id == ControlElementId.R ||
            id == ControlElementId.ZL ||
            id == ControlElementId.ZR
        val effective = placementScale * sizeScale
        // Minimum size scales with the controls; a fixed 48dp floor would
        // inflate small buttons back into their neighbours.
        val minSize = 48f * sizeScale
        val width = (if (isPill) base * effective * 1.45f else base * effective).coerceAtLeast(minSize)
        val height = when {
            id == ControlElementId.NDS_TOUCH -> (155f * effective).coerceAtLeast(minSize)
            isPill -> (base * effective * 0.68f).coerceAtLeast(minSize)
            else -> width
        }
        return width to height
    }

    fun applyMirrorOrLeftHanded(
        placements: List<ControlPlacement>,
        leftHanded: Boolean,
        mirrored: Boolean
    ): List<ControlPlacement> {
        val flip = leftHanded xor mirrored
        if (!flip) return placements
        return placements.map { it.copy(xNorm = (1f - it.xNorm).coerceIn(0.05f, 0.95f)) }
    }

    /**
     * Resolves 8-way D-pad direction bitmask from normalized (-1..1, -1..1) offset,
     * supporting smooth diagonal sliding and configurable dead zone.
     */
    fun resolveDpadMask(dx: Float, dy: Float, deadZone: Float = 0.20f): Int {
        val mag = hypot(dx, dy)
        if (mag < deadZone) return 0
        val angleDeg = Math.toDegrees(atan2(dy.toDouble(), dx.toDouble())) // -180..180, +Y down
        var mask = 0
        // Right: -67.5..67.5, Left: >112.5 or <-112.5
        if (angleDeg in -67.5..67.5) mask = mask or ButtonMask.DPAD_RIGHT
        if (angleDeg > 112.5 || angleDeg < -112.5) mask = mask or ButtonMask.DPAD_LEFT
        // Down (+Y): 22.5..157.5, Up (-Y): -157.5..-22.5
        if (angleDeg in 22.5..157.5) mask = mask or ButtonMask.DPAD_DOWN
        if (angleDeg in -157.5..-22.5) mask = mask or ButtonMask.DPAD_UP
        return mask
    }

    /**
     * Applies radial dead zone to an analog stick axis pair (-1f..1f).
     */
    fun applyRadialDeadZone(x: Float, y: Float, deadZone: Float, sensitivity: Float = 1.0f): Pair<Short, Short> {
        val dz = deadZone.coerceIn(0f, 0.9f)
        val mag = hypot(x, y)
        if (mag <= dz || mag < 1e-5f) return 0.toShort() to 0.toShort()
        val scaled = (((mag - dz) / (1f - dz)) * sensitivity).coerceIn(0f, 1f)
        val nx = (x / mag) * scaled
        val ny = (y / mag) * scaled
        return (nx * Short.MAX_VALUE).toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort() to
            (ny * Short.MAX_VALUE).toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
    }

    fun isWithinDeadZone(value: Float, deadZone: Float): Boolean = abs(value) < deadZone
}
