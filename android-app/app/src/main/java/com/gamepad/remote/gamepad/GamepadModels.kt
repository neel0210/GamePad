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
    fun viewportScale(widthDp: Float, heightDp: Float, editMode: Boolean): Float {
        val fit = if (widthDp >= heightDp) {
            minOf(widthDp / 760f, heightDp / 390f).coerceIn(0.66f, 1.04f)
        } else {
            (widthDp / 400f).coerceIn(0.66f, 1.0f)
        }
        return if (editMode) minOf(widthDp / 760f, heightDp / 390f).coerceIn(0.42f, fit) else fit
    }

    fun controlSizeDp(
        id: ControlElementId,
        placementScale: Float,
        viewportScale: Float
    ): Pair<Float, Float> {
        val baseSize = when (id) {
            ControlElementId.DPAD -> 114f
            ControlElementId.LEFT_STICK, ControlElementId.RIGHT_STICK -> 86f
            ControlElementId.NDS_TOUCH -> 196f
            ControlElementId.START, ControlElementId.SELECT,
            ControlElementId.L3, ControlElementId.R3,
            ControlElementId.HOME,
            ControlElementId.FAST_FORWARD, ControlElementId.SAVE_STATE,
            ControlElementId.LOAD_STATE -> 46f
            else -> 56f
        }
        val effectiveScale = placementScale * viewportScale
        val isPill = id == ControlElementId.START ||
            id == ControlElementId.SELECT ||
            id == ControlElementId.L ||
            id == ControlElementId.R ||
            ControlElementId.ZL == id ||
            id == ControlElementId.ZR
        val compact = viewportScale < 0.78f
        val pillWidthMul = if (id == ControlElementId.START || id == ControlElementId.SELECT) 1.56f else 1.40f
        val rawW = if (isPill) baseSize * effectiveScale * pillWidthMul else baseSize * effectiveScale
        val minSide = if (compact) 23f else 34f
        val w = rawW.coerceAtLeast(minSide)
        val h = when {
            id == ControlElementId.NDS_TOUCH -> (142f * effectiveScale).coerceAtLeast(64f)
            isPill -> (baseSize * effectiveScale * 0.62f).coerceAtLeast(26f)
            else -> w
        }
        return w to h
    }

    fun defaultPlacements(type: ConsoleLayoutType, portrait: Boolean = false): List<ControlPlacement> {
        val isDualStick = type == ConsoleLayoutType.SWITCH ||
            type == ConsoleLayoutType.PLAYSTATION ||
            type == ConsoleLayoutType.PC_XBOX

        val base = mutableListOf(
            ControlPlacement(
                ControlElementId.DPAD,
                if (portrait) 0.22f else 0.14f,
                if (portrait) 0.66f else 0.62f,
                if (portrait) 0.88f else 0.96f
            ),
            ControlPlacement(
                ControlElementId.A,
                if (portrait) 0.88f else 0.93f,
                if (portrait) 0.54f else 0.53f,
                if (portrait) 0.90f else 0.94f
            ),
            ControlPlacement(
                ControlElementId.B,
                if (portrait) 0.77f else 0.84f,
                if (portrait) 0.64f else 0.66f,
                if (portrait) 0.90f else 0.94f
            ),
            ControlPlacement(
                ControlElementId.SELECT,
                if (portrait) 0.28f else 0.37f,
                if (portrait) 0.92f else 0.89f,
                0.84f
            ),
            ControlPlacement(
                ControlElementId.START,
                if (portrait) 0.72f else 0.63f,
                if (portrait) 0.92f else 0.89f,
                0.84f
            ),
            ControlPlacement(
                ControlElementId.SAVE_STATE,
                if (portrait) 0.30f else 0.40f,
                if (portrait) 0.13f else 0.22f,
                0.76f
            ),
            ControlPlacement(
                ControlElementId.FAST_FORWARD,
                0.50f,
                if (portrait) 0.13f else 0.22f,
                0.76f
            ),
            ControlPlacement(
                ControlElementId.LOAD_STATE,
                if (portrait) 0.70f else 0.60f,
                if (portrait) 0.13f else 0.22f,
                0.76f
            )
        )
        if (type == ConsoleLayoutType.GBA || type == ConsoleLayoutType.NDS || isDualStick) {
            base.add(ControlPlacement(ControlElementId.L, if (portrait) 0.12f else 0.08f, if (portrait) 0.22f else 0.23f, 0.88f))
            base.add(ControlPlacement(ControlElementId.R, if (portrait) 0.88f else 0.92f, if (portrait) 0.22f else 0.23f, 0.88f))
        }
        if (type == ConsoleLayoutType.NDS || isDualStick) {
            base.add(
                ControlPlacement(
                    ControlElementId.X,
                    if (portrait) 0.77f else 0.84f,
                    if (portrait) 0.44f else 0.40f,
                    if (portrait) 0.90f else 0.94f
                )
            )
            base.add(
                ControlPlacement(
                    ControlElementId.Y,
                    if (portrait) 0.66f else 0.75f,
                    if (portrait) 0.54f else 0.53f,
                    if (portrait) 0.90f else 0.94f
                )
            )
        }
        if (type == ConsoleLayoutType.NDS) {
            base.add(
                ControlPlacement(
                    ControlElementId.NDS_TOUCH,
                    0.50f,
                    if (portrait) 0.36f else 0.56f,
                    if (portrait) 0.80f else 0.84f,
                    0.35f
                )
            )
        }
        if (isDualStick) {
            base.removeAll { it.id == ControlElementId.DPAD }
            if (type == ConsoleLayoutType.PLAYSTATION) {
                base.add(ControlPlacement(ControlElementId.DPAD, if (portrait) 0.16f else 0.12f, if (portrait) 0.52f else 0.48f, if (portrait) 0.84f else 0.92f))
                base.add(ControlPlacement(ControlElementId.LEFT_STICK, if (portrait) 0.29f else 0.26f, if (portrait) 0.76f else 0.73f, if (portrait) 0.88f else 0.92f))
            } else {
                base.add(ControlPlacement(ControlElementId.LEFT_STICK, if (portrait) 0.16f else 0.12f, if (portrait) 0.50f else 0.48f, if (portrait) 0.90f else 0.96f))
                base.add(ControlPlacement(ControlElementId.DPAD, if (portrait) 0.27f else 0.25f, if (portrait) 0.76f else 0.73f, if (portrait) 0.82f else 0.86f))
            }
            base.add(ControlPlacement(ControlElementId.RIGHT_STICK, if (portrait) 0.73f else 0.72f, if (portrait) 0.77f else 0.76f, if (portrait) 0.88f else 0.90f))
            base.add(ControlPlacement(ControlElementId.ZL, if (portrait) 0.33f else 0.21f, if (portrait) 0.22f else 0.23f, 0.84f))
            base.add(ControlPlacement(ControlElementId.ZR, if (portrait) 0.67f else 0.79f, if (portrait) 0.22f else 0.23f, 0.84f))
            base.add(ControlPlacement(ControlElementId.HOME, 0.50f, if (portrait) 0.92f else 0.89f, 0.76f))
            base.add(ControlPlacement(ControlElementId.L3, if (portrait) 0.42f else 0.40f, if (portrait) 0.66f else 0.63f, 0.74f))
            base.add(ControlPlacement(ControlElementId.R3, if (portrait) 0.58f else 0.57f, if (portrait) 0.66f else 0.63f, 0.74f))
        }
        return base
    }

    /**
     * Overlays user placements onto a layout's defaults: elements present in
     * both keep the user's position/scale/opacity, elements only in the
     * defaults keep their default spot, and user elements the layout does not
     * have are dropped from the result (callers snapshot per console type so
     * they come back when switching back). Used when switching console/game
     * layouts and when decoding saved/imported placements, so a layout switch
     * never silently resets the user's edits.
     */
    fun mergePlacements(
        defaults: List<ControlPlacement>,
        userPlacements: List<ControlPlacement>
    ): List<ControlPlacement> {
        if (userPlacements.isEmpty()) return defaults
        val byId = userPlacements.associateBy { it.id }
        return defaults.map { byId[it.id] ?: it }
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
