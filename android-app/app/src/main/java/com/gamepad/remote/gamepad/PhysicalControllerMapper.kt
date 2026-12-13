package com.gamepad.remote.gamepad

import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import com.gamepad.remote.protocol.ButtonMask
import com.gamepad.remote.protocol.GamepadState

class PhysicalControllerMapper {
    private val keyMap = mutableMapOf(
        KeyEvent.KEYCODE_BUTTON_A to ButtonMask.A,
        KeyEvent.KEYCODE_BUTTON_B to ButtonMask.B,
        KeyEvent.KEYCODE_BUTTON_X to ButtonMask.X,
        KeyEvent.KEYCODE_BUTTON_Y to ButtonMask.Y,
        KeyEvent.KEYCODE_BUTTON_L1 to ButtonMask.L,
        KeyEvent.KEYCODE_BUTTON_R1 to ButtonMask.R,
        KeyEvent.KEYCODE_BUTTON_L2 to ButtonMask.ZL,
        KeyEvent.KEYCODE_BUTTON_R2 to ButtonMask.ZR,
        KeyEvent.KEYCODE_BUTTON_START to ButtonMask.START,
        KeyEvent.KEYCODE_BUTTON_SELECT to ButtonMask.SELECT,
        KeyEvent.KEYCODE_BUTTON_MODE to ButtonMask.HOME,
        KeyEvent.KEYCODE_BUTTON_THUMBL to ButtonMask.L3,
        KeyEvent.KEYCODE_BUTTON_THUMBR to ButtonMask.R3,
        KeyEvent.KEYCODE_DPAD_UP to ButtonMask.DPAD_UP,
        KeyEvent.KEYCODE_DPAD_DOWN to ButtonMask.DPAD_DOWN,
        KeyEvent.KEYCODE_DPAD_LEFT to ButtonMask.DPAD_LEFT,
        KeyEvent.KEYCODE_DPAD_RIGHT to ButtonMask.DPAD_RIGHT
    )

    private var pressedButtonsMask = 0
    private var hatDpadMask = 0
    private var leftStickX: Short = 0
    private var leftStickY: Short = 0
    private var rightStickX: Short = 0
    private var rightStickY: Short = 0
    private var leftTrigger = 0
    private var rightTrigger = 0

    var deadZone: Float = 0.15f
    var onStateChanged: ((GamepadState) -> Unit)? = null

    fun remap(androidKeyCode: Int, targetMask: Int) {
        keyMap[androidKeyCode] = targetMask
    }

    fun getCurrentMap(): Map<Int, Int> = keyMap.toMap()

    fun onKeyEvent(event: KeyEvent): Boolean {
        val isGamepad = (event.source and InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD ||
            (event.source and InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK ||
            (event.source and InputDevice.SOURCE_DPAD) == InputDevice.SOURCE_DPAD
        if (!isGamepad) return false
        val mask = keyMap[event.keyCode] ?: return false
        when (event.action) {
            KeyEvent.ACTION_DOWN -> pressedButtonsMask = pressedButtonsMask or mask
            KeyEvent.ACTION_UP -> pressedButtonsMask = pressedButtonsMask and mask.inv()
            else -> return false
        }
        onStateChanged?.invoke(snapshot())
        return true
    }

    fun onMotionEvent(event: MotionEvent): Boolean {
        if ((event.source and InputDevice.SOURCE_JOYSTICK) != InputDevice.SOURCE_JOYSTICK &&
            (event.source and InputDevice.SOURCE_GAMEPAD) != InputDevice.SOURCE_GAMEPAD
        ) {
            return false
        }
        val lx = event.getAxisValue(MotionEvent.AXIS_X)
        val ly = event.getAxisValue(MotionEvent.AXIS_Y)
        val (slx, sly) = ControllerLayoutEngine.applyRadialDeadZone(lx, ly, deadZone)
        leftStickX = slx
        leftStickY = sly

        val rxRaw = event.getAxisValue(MotionEvent.AXIS_Z)
        val ryRaw = event.getAxisValue(MotionEvent.AXIS_RZ)
        val rx = if (rxRaw != 0f || ryRaw != 0f) rxRaw else event.getAxisValue(MotionEvent.AXIS_RX)
        val ry = if (rxRaw != 0f || ryRaw != 0f) ryRaw else event.getAxisValue(MotionEvent.AXIS_RY)
        val (srx, sry) = ControllerLayoutEngine.applyRadialDeadZone(rx, ry, deadZone)
        rightStickX = srx
        rightStickY = sry

        val lt = maxOf(
            event.getAxisValue(MotionEvent.AXIS_LTRIGGER),
            event.getAxisValue(MotionEvent.AXIS_BRAKE)
        )
        val rt = maxOf(
            event.getAxisValue(MotionEvent.AXIS_RTRIGGER),
            event.getAxisValue(MotionEvent.AXIS_GAS)
        )
        leftTrigger = (lt.coerceIn(0f, 1f) * 255f).toInt()
        rightTrigger = (rt.coerceIn(0f, 1f) * 255f).toInt()

        val hatX = event.getAxisValue(MotionEvent.AXIS_HAT_X)
        val hatY = event.getAxisValue(MotionEvent.AXIS_HAT_Y)
        var dpad = 0
        if (hatX < -0.5f) dpad = dpad or ButtonMask.DPAD_LEFT
        if (hatX > 0.5f) dpad = dpad or ButtonMask.DPAD_RIGHT
        if (hatY < -0.5f) dpad = dpad or ButtonMask.DPAD_UP
        if (hatY > 0.5f) dpad = dpad or ButtonMask.DPAD_DOWN
        hatDpadMask = dpad
        onStateChanged?.invoke(snapshot())
        return true
    }

    fun snapshot(): GamepadState = GamepadState(
        buttons = pressedButtonsMask or hatDpadMask,
        leftStickX = leftStickX,
        leftStickY = leftStickY,
        rightStickX = rightStickX,
        rightStickY = rightStickY,
        leftTrigger = leftTrigger,
        rightTrigger = rightTrigger
    )
}
