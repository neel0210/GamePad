package com.gamepad.remote.gamepad

import com.gamepad.remote.protocol.ButtonMask
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

data class AssistState(
    val autoRunHoldB: Boolean = false,
    val autoDashHoldL3: Boolean = false,
    val turboA: Boolean = false,
    val fastForward: Boolean = false,
    val isRecordingMacro: Boolean = false,
    val isPlayingMacro: Boolean = false,
    val recordedStepCount: Int = 0
)

class MacroEngine(
    private val clockMs: () -> Long = { System.currentTimeMillis() }
) {
    private val _assistState = MutableStateFlow(AssistState())
    val assistState: StateFlow<AssistState> = _assistState.asStateFlow()

    private val recordedSteps = mutableListOf<MacroStep>()
    private var lastMask = 0
    private var lastStepTimeMs = 0L
    private var playbackJob: Job? = null
    private var macroOverrideMask = 0
    private var turboPhaseOn = false

    fun toggleAutoRun() {
        _assistState.value = _assistState.value.copy(autoRunHoldB = !_assistState.value.autoRunHoldB)
    }

    fun toggleDashL3() {
        _assistState.value = _assistState.value.copy(autoDashHoldL3 = !_assistState.value.autoDashHoldL3)
    }

    fun toggleTurboA() {
        _assistState.value = _assistState.value.copy(turboA = !_assistState.value.turboA)
    }

    fun setFastForward(enabled: Boolean) {
        _assistState.value = _assistState.value.copy(fastForward = enabled)
    }

    fun toggleFastForward() {
        _assistState.value = _assistState.value.copy(fastForward = !_assistState.value.fastForward)
    }

    fun startRecording() {
        stopPlayback()
        recordedSteps.clear()
        lastMask = 0
        lastStepTimeMs = clockMs()
        _assistState.value = _assistState.value.copy(isRecordingMacro = true, recordedStepCount = 0)
    }

    fun stopRecording() {
        if (!_assistState.value.isRecordingMacro) return
        val now = clockMs()
        val elapsed = (now - lastStepTimeMs).coerceAtLeast(16L)
        if (lastMask != 0) {
            recordedSteps.add(MacroStep(lastMask, elapsed))
        }
        _assistState.value = _assistState.value.copy(
            isRecordingMacro = false,
            recordedStepCount = recordedSteps.size
        )
    }

    fun recordInputSample(buttonMask: Int) {
        if (!_assistState.value.isRecordingMacro) return
        if (buttonMask == lastMask) return
        val now = clockMs()
        val elapsed = (now - lastStepTimeMs).coerceAtLeast(16L)
        if (recordedSteps.isNotEmpty() || lastMask != 0) {
            recordedSteps.add(MacroStep(lastMask, elapsed))
        }
        lastMask = buttonMask
        lastStepTimeMs = now
        _assistState.value = _assistState.value.copy(recordedStepCount = recordedSteps.size)
    }

    fun getRecordedSteps(): List<MacroStep> = recordedSteps.toList()

    fun playSteps(
        scope: CoroutineScope,
        steps: List<MacroStep>,
        loop: Boolean,
        onMaskUpdated: (Int) -> Unit
    ) {
        stopPlayback()
        if (steps.isEmpty()) return
        _assistState.value = _assistState.value.copy(isPlayingMacro = true)
        playbackJob = scope.launch {
            try {
                do {
                    for (step in steps) {
                        if (!isActive) break
                        macroOverrideMask = step.buttonMask
                        onMaskUpdated(step.buttonMask)
                        delay(step.durationMs.coerceAtLeast(16L))
                        macroOverrideMask = 0
                        onMaskUpdated(0)
                        delay(24L)
                    }
                } while (loop && isActive)
            } finally {
                macroOverrideMask = 0
                onMaskUpdated(0)
                _assistState.value = _assistState.value.copy(isPlayingMacro = false)
            }
        }
    }

    fun stopPlayback() {
        playbackJob?.cancel()
        playbackJob = null
        macroOverrideMask = 0
        _assistState.value = _assistState.value.copy(isPlayingMacro = false)
    }

    fun tickTurboPhase() {
        turboPhaseOn = !turboPhaseOn
    }

    fun resetTurboPhase() {
        turboPhaseOn = false
    }

    /**
     * Combines live user buttons with Auto-Run (hold B), Turbo A, and active macro playback.
     */
    fun composeEffectiveMask(liveMask: Int): Int {
        var mask = liveMask or macroOverrideMask
        val s = _assistState.value
        if (s.autoRunHoldB) {
            mask = mask or ButtonMask.B
        }
        if (s.autoDashHoldL3) {
            mask = mask or ButtonMask.L3
        }
        if (s.turboA && turboPhaseOn) {
            mask = mask or ButtonMask.A
        }
        return mask
    }
}
