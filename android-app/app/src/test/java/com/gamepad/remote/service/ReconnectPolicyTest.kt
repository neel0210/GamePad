package com.gamepad.remote.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ReconnectPolicyTest {
    @Test
    fun delayForAttempt_doublesThenCapsAt16s() {
        assertEquals(1_000L, ReconnectPolicy.delayForAttempt(1))
        assertEquals(2_000L, ReconnectPolicy.delayForAttempt(2))
        assertEquals(4_000L, ReconnectPolicy.delayForAttempt(3))
        assertEquals(8_000L, ReconnectPolicy.delayForAttempt(4))
        assertEquals(16_000L, ReconnectPolicy.delayForAttempt(5))
        assertEquals(16_000L, ReconnectPolicy.delayForAttempt(10))
    }

    @Test
    fun shouldRetry_boundedByMaxAttempts() {
        assertTrue(ReconnectPolicy.shouldRetry(1))
        assertTrue(ReconnectPolicy.shouldRetry(ReconnectPolicy.MAX_ATTEMPTS))
        assertFalse(ReconnectPolicy.shouldRetry(ReconnectPolicy.MAX_ATTEMPTS + 1))
        assertFalse(ReconnectPolicy.shouldRetry(0))
    }
}
