package com.pokepad.remote.gamepad

import com.pokepad.remote.protocol.ButtonMask
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot

enum class ConsoleLayoutType(val label: String) {
    GB_GBC("Game Boy / GBC"),
    GBA("Game Boy Advance"),
    NDS("Nintendo DS"),
    SWITCH("Switch / Dual Stick")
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
    HOME("HOME", ButtonMask.HOME),
    NDS_TOUCH("Touch Screen", 0),
    FAST_FORWARD("FF", 0),
    SAVE_STATE("Save", ButtonMask.SAVE_STATE),
    LOAD_STATE("Load", ButtonMask.LOAD_STATE),
    SCREENSHOT("Shot", ButtonMask.SCREENSHOT),
    MENU("Menu", ButtonMask.MENU)
}

data class CheatCode(
    val id: String,
    val name: String,
    val code: String,
    val active: Boolean = true
)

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
            ControlPlacement(ControlElementId.DPAD, if (portrait) 0.22f else 0.14f, if (portrait) 0.72f else 0.66f, 1.05f),
            ControlPlacement(ControlElementId.A, if (portrait) 0.87f else 0.90f, if (portrait) 0.64f else 0.60f, 1.0f),
            ControlPlacement(ControlElementId.B, if (portrait) 0.73f else 0.79f, if (portrait) 0.76f else 0.74f, 1.0f),
            ControlPlacement(ControlElementId.SELECT, 0.42f, if (portrait) 0.88f else 0.87f, 0.85f),
            ControlPlacement(ControlElementId.START, 0.58f, if (portrait) 0.88f else 0.87f, 0.85f),
            ControlPlacement(ControlElementId.SAVE_STATE, 0.40f, 0.24f, 0.78f),
            ControlPlacement(ControlElementId.FAST_FORWARD, 0.50f, 0.24f, 0.78f),
            ControlPlacement(ControlElementId.LOAD_STATE, 0.60f, 0.24f, 0.78f)
        )
        if (type == ConsoleLayoutType.GBA || type == ConsoleLayoutType.NDS || type == ConsoleLayoutType.SWITCH) {
            base.add(ControlPlacement(ControlElementId.L, 0.10f, 0.29f, 0.9f))
            base.add(ControlPlacement(ControlElementId.R, 0.90f, 0.29f, 0.9f))
        }
        if (type == ConsoleLayoutType.NDS || type == ConsoleLayoutType.SWITCH) {
            base.add(ControlPlacement(ControlElementId.X, if (portrait) 0.73f else 0.80f, if (portrait) 0.54f else 0.44f, 1.0f))
            base.add(ControlPlacement(ControlElementId.Y, if (portrait) 0.59f else 0.71f, if (portrait) 0.64f else 0.56f, 1.0f))
        }
        if (type == ConsoleLayoutType.NDS) {
            base.add(ControlPlacement(ControlElementId.NDS_TOUCH, 0.50f, if (portrait) 0.44f else 0.52f, 1.0f, 0.35f))
        }
        if (type == ConsoleLayoutType.SWITCH) {
            base.add(ControlPlacement(ControlElementId.ZL, 0.22f, 0.29f, 0.85f))
            base.add(ControlPlacement(ControlElementId.ZR, 0.78f, 0.29f, 0.85f))
            base.add(ControlPlacement(ControlElementId.LEFT_STICK, 0.26f, 0.82f, 0.95f))
            base.add(ControlPlacement(ControlElementId.RIGHT_STICK, 0.70f, 0.83f, 0.95f))
            base.add(ControlPlacement(ControlElementId.HOME, 0.50f, 0.87f, 0.75f))
        }
        return base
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
    fun applyRadialDeadZone(x: Float, y: Float, deadZone: Float): Pair<Short, Short> {
        val mag = hypot(x, y)
        if (mag <= deadZone || mag < 1e-5f) return 0.toShort() to 0.toShort()
        val scaled = ((mag - deadZone) / (1f - deadZone)).coerceIn(0f, 1f)
        val nx = (x / mag) * scaled
        val ny = (y / mag) * scaled
        return (nx * Short.MAX_VALUE).toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort() to
            (ny * Short.MAX_VALUE).toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
    }

    fun isWithinDeadZone(value: Float, deadZone: Float): Boolean = abs(value) < deadZone
}
