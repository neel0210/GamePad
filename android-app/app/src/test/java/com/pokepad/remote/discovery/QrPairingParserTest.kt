package com.pokepad.remote.discovery

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class QrPairingParserTest {

    @Test
    fun isValidIpOrHost_acceptsValidAndRejectsEmpty() {
        assertTrue(QrPairingParser.isValidIpOrHost("192.168.1.42"))
        assertTrue(QrPairingParser.isValidIpOrHost("macbook.local"))
        assertFalse(QrPairingParser.isValidIpOrHost(""))
        assertFalse(QrPairingParser.isValidIpOrHost("   "))
    }
}
