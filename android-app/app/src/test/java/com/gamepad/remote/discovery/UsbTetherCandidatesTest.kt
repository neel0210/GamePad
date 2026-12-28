package com.gamepad.remote.discovery

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UsbTetherCandidatesTest {

    @Test
    fun candidates_gatewayFirstAndExcludesSelf() {
        val result = TetherCandidates.candidates(
            ownAddress = "192.168.42.129",
            prefixLength = 24,
            gateway = "192.168.42.1"
        )
        assertEquals("192.168.42.1", result.first())
        assertFalse(result.contains("192.168.42.129"))
        assertFalse(result.contains("192.168.42.0"))
        assertFalse(result.contains("192.168.42.255"))
        assertEquals(result.size, result.toSet().size)
    }

    @Test
    fun candidates_cappedAtThirtyByDefault() {
        val result = TetherCandidates.candidates("192.168.42.129", 24)
        assertEquals(TetherCandidates.MAX_CANDIDATES, result.size)
        // Low DHCP-style addresses are covered before the cap bites.
        assertTrue(result.contains("192.168.42.2"))
        assertTrue(result.contains("192.168.42.16"))
        // Neighbours of our own address are included too.
        assertTrue(result.contains("192.168.42.128"))
        assertTrue(result.contains("192.168.42.130"))
    }

    @Test
    fun candidates_respectsExplicitCap() {
        val result = TetherCandidates.candidates("10.0.0.5", 24, cap = 5)
        assertEquals(5, result.size)
        assertEquals("10.0.0.1", result.first())
    }

    @Test
    fun candidates_smallSubnetReturnsAllOtherHosts() {
        // /30: usable .1 and .2; we are .1, so only .2 remains.
        assertEquals(
            listOf("192.168.42.2"),
            TetherCandidates.candidates("192.168.42.1", 30)
        )
        // /29: usable .1-.6; we are .1.
        val result = TetherCandidates.candidates("192.168.42.1", 29)
        assertEquals(
            setOf("192.168.42.2", "192.168.42.3", "192.168.42.4", "192.168.42.5", "192.168.42.6"),
            result.toSet()
        )
    }

    @Test
    fun candidates_pointToPoint31ReturnsPeer() {
        assertEquals(
            listOf("192.168.42.1"),
            TetherCandidates.candidates("192.168.42.0", 31)
        )
    }

    @Test
    fun candidates_gatewayOutsideSubnetIgnored() {
        val result = TetherCandidates.candidates("192.168.42.129", 24, gateway = "10.0.0.1")
        assertFalse(result.contains("10.0.0.1"))
        assertEquals("192.168.42.1", result.first())
    }

    @Test
    fun candidates_invalidInputReturnsEmpty() {
        assertTrue(TetherCandidates.candidates("not-an-ip", 24).isEmpty())
        assertTrue(TetherCandidates.candidates("192.168.42.999", 24).isEmpty())
        assertTrue(TetherCandidates.candidates("192.168.42.1", 33).isEmpty())
        assertTrue(TetherCandidates.candidates("192.168.42.1", 24, cap = 0).isEmpty())
    }

    @Test
    fun candidates_nonStandardSubnetNotHardcoded() {
        // A phone using a different tether range still gets correct candidates.
        val result = TetherCandidates.candidates("172.20.10.1", 28)
        assertTrue(result.all { it.startsWith("172.20.10.") })
        assertFalse(result.contains("172.20.10.1"))
        assertFalse(result.contains("172.20.10.15"))
    }

    @Test
    fun ipv4ParseFormatRoundTrip() {
        assertEquals("192.168.42.129", TetherCandidates.formatIpv4(TetherCandidates.parseIpv4("192.168.42.129")!!))
        assertNull(TetherCandidates.parseIpv4("192.168.42"))
        assertNull(TetherCandidates.parseIpv4("192.168.42.1.5"))
        assertNull(TetherCandidates.parseIpv4(""))
    }

    @Test
    fun privateRanges() {
        assertTrue(TetherCandidates.isPrivateIpv4(TetherCandidates.parseIpv4("10.1.2.3")!!))
        assertTrue(TetherCandidates.isPrivateIpv4(TetherCandidates.parseIpv4("172.16.0.1")!!))
        assertTrue(TetherCandidates.isPrivateIpv4(TetherCandidates.parseIpv4("172.31.255.1")!!))
        assertTrue(TetherCandidates.isPrivateIpv4(TetherCandidates.parseIpv4("192.168.1.1")!!))
        assertFalse(TetherCandidates.isPrivateIpv4(TetherCandidates.parseIpv4("172.32.0.1")!!))
        assertFalse(TetherCandidates.isPrivateIpv4(TetherCandidates.parseIpv4("8.8.8.8")!!))
        assertTrue(TetherCandidates.isLinkLocalIpv4(TetherCandidates.parseIpv4("169.254.1.2")!!))
    }

    @Test
    fun interfaceNameClassification() {
        assertTrue(TetherCandidates.isTetherInterfaceName("rndis0"))
        assertTrue(TetherCandidates.isTetherInterfaceName("usb0"))
        assertTrue(TetherCandidates.isTetherInterfaceName("ncm0"))
        assertTrue(TetherCandidates.isTetherInterfaceName("eth0"))
        assertFalse(TetherCandidates.isTetherInterfaceName("wlan0"))

        assertTrue(TetherCandidates.isExcludedInterfaceName("wlan0"))
        assertTrue(TetherCandidates.isExcludedInterfaceName("rmnet_data0"))
        assertTrue(TetherCandidates.isExcludedInterfaceName("ccmni1"))
        assertTrue(TetherCandidates.isExcludedInterfaceName("ap0"))
        assertTrue(TetherCandidates.isExcludedInterfaceName("lo"))
        assertFalse(TetherCandidates.isExcludedInterfaceName("rndis0"))
        assertFalse(TetherCandidates.isExcludedInterfaceName("eth0"))
    }
}
