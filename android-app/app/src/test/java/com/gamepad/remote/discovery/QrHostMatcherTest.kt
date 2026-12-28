package com.gamepad.remote.discovery

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class QrHostMatcherTest {
    private fun host(name: String, addr: String, transport: TransportType = TransportType.WIFI) =
        DiscoveredHost(id = "wifi:$addr:47890", name = name, address = addr, port = 47890, transport = transport)

    @Test
    fun uniqueNameMatchWins() {
        val hosts = listOf(host("LivingRoomPC", "192.168.1.10"), host("OfficePC", "192.168.1.11"))
        assertEquals("192.168.1.11", QrHostMatcher.match("officepc", hosts)?.address)
    }

    @Test
    fun singleDiscoveredHostIsUnambiguous() {
        val hosts = listOf(host("WiFi Host (192.168.1.10)", "192.168.1.10"))
        assertEquals("192.168.1.10", QrHostMatcher.match("SomePC", hosts)?.address)
    }

    @Test
    fun ambiguousHostsAreNeverGuessed() {
        val hosts = listOf(host("PC-A", "192.168.1.10"), host("PC-B", "192.168.1.11"))
        assertNull(QrHostMatcher.match("SomePC", hosts))
        assertNull(QrHostMatcher.match("PC-A", hosts + host("PC-A", "192.168.1.12")))
        assertNull(QrHostMatcher.match("SomePC", emptyList()))
    }

    @Test
    fun nonWifiHostsIgnored() {
        val hosts = listOf(host("USB Host", "127.0.0.1", TransportType.USB_ADB))
        assertNull(QrHostMatcher.match("USB Host", hosts))
    }
}
