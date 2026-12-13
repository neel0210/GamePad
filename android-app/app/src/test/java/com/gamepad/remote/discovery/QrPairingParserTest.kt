package com.gamepad.remote.discovery

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class QrPairingParserTest {

    @Test
    fun parse_acceptsV2QrWith128BitSecret() {
        val payload = QrPairingParser.parse(
            "gamepad://pair?v=2&name=GamingPC&host=192.168.1.42&port=47890&secret=00112233445566778899aabbccddeeff" // gitleaks:allow
        )
        assertNotNull(payload)
        assertEquals("GamingPC", payload!!.name)
        assertEquals("192.168.1.42", payload.host)
        assertEquals(47890, payload.port)
        assertEquals("00112233445566778899aabbccddeeff", payload.secretHex)
    }

    @Test
    fun parse_rejectsLegacyPinOnlyAndInvalidSecrets() {
        assertNull(QrPairingParser.parse("gamepad://pair?name=Mac&host=192.168.1.5&port=47890&pin=123456"))
        assertNull(QrPairingParser.parse("gamepad://pair?v=2&secret=123456"))
        assertNull(QrPairingParser.parse("gamepad://pair?secret=00112233445566778899aabbccddeeff")) // gitleaks:allow
    }

    @Test
    fun isValidIpOrHost_acceptsValidAndRejectsEmpty() {
        assertTrue(QrPairingParser.isValidIpOrHost("192.168.1.42"))
        assertTrue(QrPairingParser.isValidIpOrHost("macbook.local"))
        assertFalse(QrPairingParser.isValidIpOrHost(""))
        assertFalse(QrPairingParser.isValidIpOrHost("   "))
    }
}
