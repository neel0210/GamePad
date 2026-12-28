package com.gamepad.remote.gamepad

import com.gamepad.remote.protocol.ButtonMask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MacroEngineTest {

    @Test
    fun gameProfileCatalog_autoDetectsLatestGenGames() {
        val usum = GameProfileCatalog.detectForGameTitle("Game - Ultra Sun (USA).3ds")
        assertNotNull(usum)
        assertEquals(ConsoleLayoutType.NDS, usum?.consoleType)

        val sv = GameProfileCatalog.detectForGameTitle("Game Violet.nsp")
        assertNotNull(sv)
        assertEquals(ConsoleLayoutType.SWITCH, sv?.consoleType)

        val gen9 = GameProfileCatalog.detectForGameTitle("Gen 9 Violate")
        assertEquals("gen9_sv", gen9?.id)

        val pla = GameProfileCatalog.detectForGameTitle("Game Legends Arceus.xci")
        assertNotNull(pla)
        assertEquals(ConsoleLayoutType.SWITCH, pla?.consoleType)
    }

    @Test
    fun macroEngine_recordsStepsAndAppliesAutoRunAndTurboA() {
        var fakeTime = 1000L
        val engine = MacroEngine(clockMs = { fakeTime })

        engine.startRecording()
        engine.recordInputSample(ButtonMask.A)
        fakeTime += 120L
        engine.recordInputSample(0)
        fakeTime += 80L
        engine.recordInputSample(ButtonMask.DPAD_UP)
        fakeTime += 150L
        engine.stopRecording()

        val steps = engine.getRecordedSteps()
        assertEquals(3, steps.size)
        assertEquals(ButtonMask.A, steps[0].buttonMask)
        assertEquals(120L, steps[0].durationMs)

        engine.toggleAutoRun()
        assertTrue((engine.composeEffectiveMask(0) and ButtonMask.B) != 0)

        engine.toggleDashL3()
        assertTrue((engine.composeEffectiveMask(0) and ButtonMask.L3) != 0)

        engine.toggleTurboA()
        fakeTime = 0L // turbo phase on at t=0
        assertTrue((engine.composeEffectiveMask(0) and ButtonMask.A) != 0)
        fakeTime = 83L // 6 Hz half-period elapsed: phase off
        assertEquals(0, engine.composeEffectiveMask(0) and ButtonMask.A)
    }

    @Test
    fun turbo_pulsesConfiguredButtonsOnly_andMasksLiveHold() {
        var fakeTime = 0L
        val engine = MacroEngine(clockMs = { fakeTime })
        engine.toggleTurboButton(ButtonMask.X)
        engine.toggleTurboButton(ButtonMask.R)
        engine.toggleTurboButton(ButtonMask.A) // remove default A
        engine.toggleTurbo()

        val onPhase = engine.composeEffectiveMask(ButtonMask.B)
        assertTrue((onPhase and ButtonMask.X) != 0)
        assertTrue((onPhase and ButtonMask.R) != 0)
        assertTrue((onPhase and ButtonMask.B) != 0)
        assertEquals(0, onPhase and ButtonMask.A)

        // Physically holding a turbo button pulses it instead of pinning it on.
        fakeTime = 83L
        val offPhase = engine.composeEffectiveMask(ButtonMask.X or ButtonMask.B)
        assertEquals(0, offPhase and ButtonMask.X)
        assertTrue((offPhase and ButtonMask.B) != 0)

        // Last turbo button cannot be removed (pill would become a no-op).
        engine.toggleTurboButton(ButtonMask.X)
        engine.toggleTurboButton(ButtonMask.R)
        assertEquals(setOf(ButtonMask.R), engine.assistState.value.turboButtons)
    }

    @Test
    fun turboPhase_rateScalesHalfPeriod() {
        assertTrue(MacroEngine.turboPhaseOnAt(0L, 6))
        assertTrue(!MacroEngine.turboPhaseOnAt(83L, 6))
        assertTrue(MacroEngine.turboPhaseOnAt(166L, 6))
        // 12 Hz: half-period 41 ms.
        assertTrue(!MacroEngine.turboPhaseOnAt(41L, 12))
        assertTrue(MacroEngine.turboPhaseOnAt(82L, 12))
    }

    @Test
    fun toggleHeld_anyButtonComposesAndReleases() {
        val engine = MacroEngine(clockMs = { 0L })
        engine.toggleHeldButton(ButtonMask.ZL)
        engine.toggleHeldButton(ButtonMask.Y)
        val held = engine.composeEffectiveMask(ButtonMask.A)
        assertTrue((held and ButtonMask.ZL) != 0)
        assertTrue((held and ButtonMask.Y) != 0)
        assertTrue((held and ButtonMask.A) != 0)

        engine.toggleHeldButton(ButtonMask.ZL)
        assertEquals(0, engine.composeEffectiveMask(0) and ButtonMask.ZL)
        // Legacy pills are views over the same set.
        engine.toggleAutoRun()
        assertTrue(engine.assistState.value.autoRunHoldB)
        engine.toggleDashL3()
        assertTrue(engine.assistState.value.autoDashHoldL3)
        // Multi-bit / zero masks are rejected.
        engine.toggleHeldButton(ButtonMask.A or ButtonMask.B)
        engine.toggleHeldButton(0)
        assertEquals(setOf(ButtonMask.Y, ButtonMask.B, ButtonMask.L3), engine.assistState.value.heldButtons)
    }

    @Test
    fun assistCodec_roundTripsAndToleratesGarbage() {
        val original = AssistCodec.Persisted(
            steps = listOf(MacroStep(ButtonMask.A, 120), MacroStep(0, 80), MacroStep(ButtonMask.DPAD_UP or ButtonMask.B, 200)),
            turboButtons = setOf(ButtonMask.X, ButtonMask.R),
            turboRateHz = 10,
            macroLoop = false,
            macroBindMask = ButtonMask.R3
        )
        assertEquals(original, AssistCodec.decode(AssistCodec.encode(original)))
        assertEquals(AssistCodec.Persisted(), AssistCodec.decode(null))
        assertEquals(AssistCodec.Persisted(), AssistCodec.decode("garbage"))
        assertEquals(AssistCodec.Persisted(), AssistCodec.decode("v9|6|1|0|1|1:100"))
        // Malformed fields fall back individually; valid steps survive.
        val partial = AssistCodec.decode("v1|x|1|3|bad|1:100,broken,2:50")
        assertEquals(AssistState.DEFAULT_TURBO_RATE_HZ, partial.turboRateHz)
        assertEquals(0, partial.macroBindMask)
        assertEquals(listOf(MacroStep(1, 100), MacroStep(2, 50)), partial.steps)
    }

    @Test
    fun macroAndConfig_surviveRestart_viaStore() {
        var saved: String? = null
        val store = object : MacroStore {
            override fun load(): String? = saved
            override fun save(text: String) { saved = text }
        }
        var fakeTime = 1000L
        val first = MacroEngine(clockMs = { fakeTime }, store = store)
        first.startRecording()
        first.recordInputSample(ButtonMask.A)
        fakeTime += 120L
        first.recordInputSample(0)
        fakeTime += 80L
        first.stopRecording()
        first.toggleTurboButton(ButtonMask.Y)
        first.setTurboRateHz(8)
        first.setMacroLoop(false)
        first.setMacroBind(ButtonMask.L3)
        first.toggleHeldButton(ButtonMask.B) // session-only: must not persist

        val second = MacroEngine(clockMs = { fakeTime }, store = store)
        assertEquals(first.getRecordedSteps(), second.getRecordedSteps())
        assertEquals(1, second.assistState.value.recordedStepCount)
        assertEquals(setOf(ButtonMask.A, ButtonMask.Y), second.assistState.value.turboButtons)
        assertEquals(8, second.assistState.value.turboRateHz)
        assertEquals(false, second.assistState.value.macroLoop)
        assertEquals(ButtonMask.L3, second.assistState.value.macroBindMask)
        assertTrue(second.assistState.value.heldButtons.isEmpty())
        assertTrue(!second.assistState.value.turboEnabled)
    }

    @Test
    fun playbackSchedule_holdsThenReleasesEachStep() {
        val schedule = MacroEngine.playbackSchedule(
            listOf(MacroStep(ButtonMask.A, 120), MacroStep(ButtonMask.B, 8))
        )
        assertEquals(
            listOf(ButtonMask.A to 120L, 0 to 24L, ButtonMask.B to 16L, 0 to 24L),
            schedule
        )
    }

    @Test
    fun turboRate_cyclesThroughPresets() {
        val engine = MacroEngine(clockMs = { 0L })
        assertEquals(6, engine.assistState.value.turboRateHz)
        engine.cycleTurboRate(); assertEquals(8, engine.assistState.value.turboRateHz)
        engine.cycleTurboRate(); assertEquals(10, engine.assistState.value.turboRateHz)
        engine.cycleTurboRate(); assertEquals(12, engine.assistState.value.turboRateHz)
        engine.cycleTurboRate(); assertEquals(4, engine.assistState.value.turboRateHz)
    }
}
