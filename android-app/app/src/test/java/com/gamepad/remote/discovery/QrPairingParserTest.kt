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
    fun parse_rejectsPublicLoopbackAndHostnameHosts() {
        val secret = "00112233445566778899aabbccddeeff" // gitleaks:allow
        assertNull(QrPairingParser.parse("gamepad://pair?v=2&name=X&host=8.8.8.8&port=47890&secret=$secret"))
        assertNull(QrPairingParser.parse("gamepad://pair?v=2&name=X&host=127.0.0.1&port=47890&secret=$secret"))
        assertNull(QrPairingParser.parse("gamepad://pair?v=2&name=X&host=evil.example.com&port=47890&secret=$secret"))
        assertNull(QrPairingParser.parse("gamepad://pair?v=2&name=X&host=0177.0.0.1&port=47890&secret=$secret"))
        assertNotNull(QrPairingParser.parse("gamepad://pair?v=2&name=X&host=10.0.0.5&port=47890&secret=$secret"))
        assertNotNull(QrPairingParser.parse("gamepad://pair?v=2&name=X&host=172.16.0.5&port=47890&secret=$secret"))
        assertNotNull(QrPairingParser.parse("gamepad://pair?v=2&name=X&host=169.254.1.5&port=47890&secret=$secret"))
    }

    @Test
    fun parse_rejectsMissingOrInvalidPortAndSanitizesName() {
        val secret = "00112233445566778899aabbccddeeff" // gitleaks:allow
        assertNull(QrPairingParser.parse("gamepad://pair?v=2&name=X&host=192.168.1.5&secret=$secret"))
        assertNull(QrPairingParser.parse("gamepad://pair?v=2&name=X&host=192.168.1.5&port=0&secret=$secret"))
        assertNull(QrPairingParser.parse("gamepad://pair?v=2&name=X&host=192.168.1.5&port=99999&secret=$secret"))
        assertNull(QrPairingParser.parse("gamepad://pair?v=2&name=X&host=192.168.1.5&port=abc&secret=$secret"))
        val long = "A".repeat(80)
        val payload = QrPairingParser.parse(
            "gamepad://pair?v=2&name=$long&host=192.168.1.5&port=47890&secret=$secret"
        )
        assertEquals(48, payload!!.name.length)
    }

    @Test
    fun isValidIpOrHost_acceptsValidAndRejectsEmpty() {
        assertTrue(QrPairingParser.isValidIpOrHost("192.168.1.42"))
        assertTrue(QrPairingParser.isValidIpOrHost("macbook.local"))
        assertFalse(QrPairingParser.isValidIpOrHost(""))
        assertFalse(QrPairingParser.isValidIpOrHost("   "))
    }
}
