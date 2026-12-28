package com.gamepad.remote.gamepad

import com.gamepad.remote.protocol.ButtonMask
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Assist state (Phase 3: haptics/macros/turbo).
 *
 * Generalized model:
 * - [turboButtons] is the persisted set of button masks that auto-fire while
 *   [turboEnabled] is on, pulsing at [turboRateHz]. Defaults to {A} at 6 Hz
 *   (83 ms half-period), matching the old fixed Turbo A behaviour.
 * - [heldButtons] is the set of button masks currently toggle-held. Session
 *   only (like the old Auto-Run/Dash pills): a held button never surprises the
 *   user on the next launch.
 * - [macroLoop] and [macroBindMask] (0 = unbound) configure recorded-macro
 *   playback; both persist with the recorded steps.
 *
 * [autoRunHoldB], [autoDashHoldL3] and [turboA] are derived views kept for the
 * existing assist-bar pills; they are recomputed on every state change.
 */
data class AssistState(
    val turboEnabled: Boolean = false,
    val turboButtons: Set<Int> = setOf(ButtonMask.A),
    val turboRateHz: Int = DEFAULT_TURBO_RATE_HZ,
    val heldButtons: Set<Int> = emptySet(),
    val macroLoop: Boolean = true,
    val macroBindMask: Int = 0,
    val fastForward: Boolean = false,
    val isRecordingMacro: Boolean = false,
    val isPlayingMacro: Boolean = false,
    val recordedStepCount: Int = 0
) {
    val autoRunHoldB: Boolean get() = ButtonMask.B in heldButtons
    val autoDashHoldL3: Boolean get() = ButtonMask.L3 in heldButtons
    val turboA: Boolean get() = turboEnabled

    companion object {
        const val DEFAULT_TURBO_RATE_HZ = 6
        val TURBO_RATE_PRESETS_HZ = listOf(4, 6, 8, 10, 12)
    }
}

/** Persistence seam for assist config + recorded macro. Pure; see MacroPersistence.kt. */
interface MacroStore {
    fun load(): String?
    fun save(text: String)
}

/**
 * Compact single-string codec for everything that survives a restart:
 * recorded steps, turbo set/rate, macro loop and macro bind button.
 * Format: `v1|rateHz|loop|bindMask|turboCsv|mask:durationMs,...`
 * Decoding is tolerant: anything malformed falls back to defaults field by
 * field instead of failing the whole load.
 */
object AssistCodec {
    data class Persisted(
        val steps: List<MacroStep> = emptyList(),
        val turboButtons: Set<Int> = setOf(ButtonMask.A),
        val turboRateHz: Int = AssistState.DEFAULT_TURBO_RATE_HZ,
        val macroLoop: Boolean = true,
        val macroBindMask: Int = 0
    )

    private const val MAX_STEPS = 512

    fun encode(p: Persisted): String {
        val turbo = p.turboButtons.sorted().joinToString(",")
        val steps = p.steps.joinToString(",") { "${it.buttonMask}:${it.durationMs}" }
        return "v1|${p.turboRateHz}|${if (p.macroLoop) 1 else 0}|${p.macroBindMask}|$turbo|$steps"
    }

    fun decode(text: String?): Persisted {
        if (text.isNullOrBlank()) return Persisted()
        val parts = text.split("|")
        if (parts.size != 6 || parts[0] != "v1") return Persisted()
        val rate = parts[1].toIntOrNull()?.coerceIn(1, 30) ?: AssistState.DEFAULT_TURBO_RATE_HZ
        val loop = parts[2] != "0"
        val bind = parts[3].toIntOrNull()?.takeIf { it >= 0 && Integer.bitCount(it) <= 1 } ?: 0
        val turbo = parts[4].split(",")
            .mapNotNull { it.toIntOrNull() }
            .filter { it > 0 && Integer.bitCount(it) == 1 }
            .toSet()
        val steps = if (parts[5].isEmpty()) emptyList() else parts[5].split(",")
            .take(MAX_STEPS)
            .mapNotNull { entry ->
                val kv = entry.split(":")
                if (kv.size != 2) return@mapNotNull null
                val mask = kv[0].toIntOrNull()?.takeIf { it >= 0 } ?: return@mapNotNull null
                val duration = kv[1].toLongOrNull()?.coerceIn(16L, 60_000L) ?: return@mapNotNull null
                MacroStep(mask, duration)
            }
        return Persisted(
            steps = steps,
            turboButtons = turbo.ifEmpty { setOf(ButtonMask.A) },
            turboRateHz = rate,
            macroLoop = loop,
            macroBindMask = bind
        )
    }
}

class MacroEngine(
    private val clockMs: () -> Long = { System.currentTimeMillis() },
    private val store: MacroStore? = null
) {
    private val _assistState = MutableStateFlow(AssistState())
    val assistState: StateFlow<AssistState> = _assistState.asStateFlow()

    private val recordedSteps = mutableListOf<MacroStep>()
    private var lastMask = 0
    private var lastStepTimeMs = 0L
    private var playbackJob: Job? = null
    @Volatile
    private var macroOverrideMask = 0

    init {
        val persisted = AssistCodec.decode(store?.load())
        recordedSteps.addAll(persisted.steps)
        _assistState.value = AssistState(
            turboButtons = persisted.turboButtons,
            turboRateHz = persisted.turboRateHz,
            macroLoop = persisted.macroLoop,
            macroBindMask = persisted.macroBindMask,
            recordedStepCount = recordedSteps.size
        )
    }

    private fun persist() {
        val s = _assistState.value
        store?.save(
            AssistCodec.encode(
                AssistCodec.Persisted(
                    steps = recordedSteps.toList(),
                    turboButtons = s.turboButtons,
                    turboRateHz = s.turboRateHz,
                    macroLoop = s.macroLoop,
                    macroBindMask = s.macroBindMask
                )
            )
        )
    }

    // --- Toggle-hold (generalized Auto-Run / Dash) ---

    fun toggleHeldButton(buttonMask: Int) {
        if (buttonMask <= 0 || Integer.bitCount(buttonMask) != 1) return
        val held = _assistState.value.heldButtons
        _assistState.value = _assistState.value.copy(
            heldButtons = if (buttonMask in held) held - buttonMask else held + buttonMask
        )
    }

    fun toggleAutoRun() = toggleHeldButton(ButtonMask.B)

    fun toggleDashL3() = toggleHeldButton(ButtonMask.L3)

    // --- Turbo (generalized Turbo A) ---

    fun toggleTurbo() {
        _assistState.value = _assistState.value.copy(turboEnabled = !_assistState.value.turboEnabled)
    }

    fun toggleTurboA() = toggleTurbo()

    fun toggleTurboButton(buttonMask: Int) {
        if (buttonMask <= 0 || Integer.bitCount(buttonMask) != 1) return
        val buttons = _assistState.value.turboButtons
        val next = if (buttonMask in buttons) buttons - buttonMask else buttons + buttonMask
        // An empty set would make the Turbo pill a no-op; keep at least the
        // button the user just tapped off by refusing to empty the set.
        if (next.isEmpty()) return
        _assistState.value = _assistState.value.copy(turboButtons = next)
        persist()
    }

    fun setTurboRateHz(rateHz: Int) {
        _assistState.value = _assistState.value.copy(turboRateHz = rateHz.coerceIn(1, 30))
        persist()
    }

    fun cycleTurboRate() {
        val presets = AssistState.TURBO_RATE_PRESETS_HZ
        val current = _assistState.value.turboRateHz
        val next = presets.firstOrNull { it > current } ?: presets.first()
        setTurboRateHz(next)
    }

    /** Half-period of the turbo pulse: at 6 Hz the button toggles every ~83 ms. */
    fun turboHalfPeriodMs(): Long = (500L / _assistState.value.turboRateHz).coerceAtLeast(16L)

    fun setFastForward(enabled: Boolean) {
        _assistState.value = _assistState.value.copy(fastForward = enabled)
    }

    fun toggleFastForward() {
        _assistState.value = _assistState.value.copy(fastForward = !_assistState.value.fastForward)
    }

    // --- Macro record / bind / loop ---

    fun setMacroLoop(loop: Boolean) {
        _assistState.value = _assistState.value.copy(macroLoop = loop)
        persist()
    }

    fun toggleMacroLoop() = setMacroLoop(!_assistState.value.macroLoop)

    /** Binds recorded-macro playback to one button mask; 0 unbinds. */
    fun setMacroBind(buttonMask: Int) {
        if (buttonMask < 0 || Integer.bitCount(buttonMask) > 1) return
        _assistState.value = _assistState.value.copy(macroBindMask = buttonMask)
        persist()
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
        persist()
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

    /** Replaces the recorded macro, e.g. when applying a preset that carries one. */
    fun setRecordedSteps(steps: List<MacroStep>) {
        stopPlayback()
        recordedSteps.clear()
        recordedSteps.addAll(steps)
        lastMask = 0
        _assistState.value = _assistState.value.copy(
            isRecordingMacro = false,
            recordedStepCount = recordedSteps.size
        )
        persist()
    }

    /** Plays the recorded macro with the configured loop setting. Cancellable via [stopPlayback]. */
    fun playRecorded(scope: CoroutineScope, onMaskUpdated: (Int) -> Unit) {
        playSteps(scope, recordedSteps.toList(), loop = _assistState.value.macroLoop, onMaskUpdated)
    }

    fun playSteps(
        scope: CoroutineScope,
        steps: List<MacroStep>,
        loop: Boolean,
        onMaskUpdated: (Int) -> Unit
    ) {
        stopPlayback()
        if (steps.isEmpty()) return
        _assistState.value = _assistState.value.copy(isPlayingMacro = true)
        val schedule = playbackSchedule(steps)
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                do {
                    for ((mask, durationMs) in schedule) {
                        if (!isActive) break
                        macroOverrideMask = mask
                        onMaskUpdated(mask)
                        delay(durationMs)
                    }
                } while (loop && isActive)
            } finally {
                // Only the current playback may clear shared state; a superseded
                // job must not stomp the mask of the playback that replaced it.
                if (playbackJob === coroutineContext[Job]) {
                    macroOverrideMask = 0
                    onMaskUpdated(0)
                    _assistState.value = _assistState.value.copy(isPlayingMacro = false)
                }
            }
        }
        playbackJob = job
        job.start()
    }

    fun stopPlayback() {
        playbackJob?.cancel()
        playbackJob = null
        macroOverrideMask = 0
        _assistState.value = _assistState.value.copy(isPlayingMacro = false)
    }

    /**
     * Combines live user buttons with toggle-held buttons, turbo auto-fire,
     * and active macro playback.
     *
     * Turbo buttons are masked out of the live input first, so physically
     * holding a turbo button pulses it instead of pinning it on.
     */
    fun composeEffectiveMask(liveMask: Int, nowMs: Long = clockMs()): Int {
        val s = _assistState.value
        var mask = liveMask or macroOverrideMask
        for (held in s.heldButtons) {
            mask = mask or held
        }
        if (s.turboEnabled) {
            val turboMask = s.turboButtons.fold(0) { acc, bit -> acc or bit }
            mask = mask and turboMask.inv()
            if (turboPhaseOnAt(nowMs, s.turboRateHz)) {
                mask = mask or turboMask
            }
        }
        return mask
    }

    companion object {
        /** Pure turbo phase: on for the first half of each 1/rateHz period. */
        fun turboPhaseOnAt(nowMs: Long, rateHz: Int): Boolean {
            val halfPeriodMs = (500L / rateHz.coerceIn(1, 30)).coerceAtLeast(16L)
            return (nowMs / halfPeriodMs) % 2L == 0L
        }

        /**
         * Pure playback timing: each step holds its mask for its duration,
         * then releases to 0 for a 24 ms gap so repeated presses register as
         * distinct inputs on the host.
         */
        fun playbackSchedule(steps: List<MacroStep>): List<Pair<Int, Long>> =
            steps.flatMap { step ->
                listOf(step.buttonMask to step.durationMs.coerceAtLeast(16L), 0 to 24L)
            }
    }
}
