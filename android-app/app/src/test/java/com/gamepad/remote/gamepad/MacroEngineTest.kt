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
        engine.tickTurboPhase()
        assertTrue((engine.composeEffectiveMask(0) and ButtonMask.A) != 0)
    }
}
