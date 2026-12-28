package com.gamepad.remote.diagnostics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class UsbDiagnosticsTest {

    @Test
    fun log_isBoundedRingBuffer() {
        val log = DiagnosticsLog(capacity = 3)
        log.add("one", nowMs = 0L)
        log.add("two", nowMs = 1_000L)
        log.add("three", nowMs = 2_000L)
        log.add("four", nowMs = 3_000L)
        val entries = log.entries()
        assertEquals(3, entries.size)
        assertTrue(entries.first().endsWith("two"))
        assertTrue(entries.last().endsWith("four"))
    }

    @Test
    fun report_containsAllSections() {
        val report = UsbDiagnosticsReport.build(
            generatedAt = "2026-12-15 13:15:00",
            appVersion = "0.21",
            interfaces = listOf("rndis0 up=true loopback=false addresses=192.168.42.129/24"),
            usbStatus = "USB tethering not detected",
            chosenTransport = "USB_TETHER",
            probeResults = listOf("192.168.42.1:47890 no answer (ConnectException: Connection refused)"),
            logEntries = listOf("13:15:01 Connect via USB tapped")
        )
        assertTrue(report.contains("GamePad USB diagnostics"))
        assertTrue(report.contains("rndis0"))
        assertTrue(report.contains("USB_TETHER"))
        assertTrue(report.contains("192.168.42.1:47890"))
        assertTrue(report.contains("Connect via USB tapped"))
    }

    @Test
    fun report_handlesEmptySections() {
        val report = UsbDiagnosticsReport.build(
            generatedAt = "2026-12-15 13:15:00",
            appVersion = "0.21",
            interfaces = emptyList(),
            usbStatus = "Idle",
            chosenTransport = "WIFI",
            probeResults = emptyList(),
            logEntries = emptyList()
        )
        assertTrue(report.contains("(no probe run yet)"))
        assertTrue(report.contains("(empty)"))
    }
}
