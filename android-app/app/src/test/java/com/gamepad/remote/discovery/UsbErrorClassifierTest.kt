package com.gamepad.remote.discovery

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.SocketTimeoutException

class UsbErrorClassifierTest {

    @Test
    fun classify_connectionRefused() {
        val err = ConnectException("Connection refused")
        assertEquals(UsbErrorKind.CONNECTION_REFUSED, UsbErrorClassifier.classify(err))
        assertFalse(UsbErrorClassifier.needsPairing(UsbErrorKind.CONNECTION_REFUSED))
        assertTrue(UsbErrorClassifier.isNetworkFailure(UsbErrorKind.CONNECTION_REFUSED))
    }

    @Test
    fun classify_timeout() {
        assertEquals(
            UsbErrorKind.TIMEOUT,
            UsbErrorClassifier.classify(SocketTimeoutException("Read timed out"))
        )
        assertEquals(
            UsbErrorKind.TIMEOUT,
            UsbErrorClassifier.classify(RuntimeException("connect timed out"))
        )
        assertFalse(UsbErrorClassifier.needsPairing(UsbErrorKind.TIMEOUT))
    }

    @Test
    fun classify_unreachable() {
        assertEquals(
            UsbErrorKind.UNREACHABLE,
            UsbErrorClassifier.classify(NoRouteToHostException("No route to host"))
        )
        assertEquals(
            UsbErrorKind.UNREACHABLE,
            UsbErrorClassifier.classify(ConnectException("Network is unreachable"))
        )
    }

    @Test
    fun classify_authFailuresRouteToPairing() {
        val messages = listOf(
            "Host revoked trust for this device. Please re-pair.",
            "Host re-auth MAC mismatch",
            "Session re-auth rejected by host",
            "Host identity mismatch; re-pair required",
            "Host re-auth ack mismatch"
        )
        for (message in messages) {
            val kind = UsbErrorClassifier.classify(IllegalStateException(message))
            assertEquals(message, UsbErrorKind.AUTH_FAILURE, kind)
            assertTrue(UsbErrorClassifier.needsPairing(kind))
            assertFalse(UsbErrorClassifier.isNetworkFailure(kind))
        }
    }

    @Test
    fun classify_pairingRejectedRoutesToPairing() {
        val messages = listOf(
            "Pairing rejected by host (wrong PIN/QR or locked out)",
            "Pairing window closed — click New PIN on host",
            "PIN expired or rejected — click New PIN on host",
            "Too many attempts — wait 30s and retry"
        )
        for (message in messages) {
            val kind = UsbErrorClassifier.classify(IllegalStateException(message))
            assertEquals(message, UsbErrorKind.PAIRING_REJECTED, kind)
            assertTrue(UsbErrorClassifier.needsPairing(kind))
        }
    }

    @Test
    fun classify_unknownKeepsRealText() {
        val err = IllegalStateException("Unexpected re-auth challenge")
        assertEquals(UsbErrorKind.UNKNOWN, UsbErrorClassifier.classify(err))

        val other = RuntimeException("Invalid TCP frame size: 99999")
        val kind = UsbErrorClassifier.classify(other)
        assertEquals(UsbErrorKind.UNKNOWN, kind)
        assertFalse(UsbErrorClassifier.needsPairing(kind))
        assertEquals(
            "Invalid TCP frame size: 99999",
            UsbErrorClassifier.describe(other, kind, TransportType.USB_TETHER)
        )
        assertEquals(UsbErrorKind.UNKNOWN, UsbErrorClassifier.classify(null))
    }

    @Test
    fun describeAndFixHintPerTransport() {
        val refused = ConnectException("Connection refused")
        val kind = UsbErrorClassifier.classify(refused)
        assertTrue(
            UsbErrorClassifier.describe(refused, kind, TransportType.USB_ADB)
                .contains("USB tunnel not ready")
        )
        assertTrue(
            UsbErrorClassifier.fixHint(kind, TransportType.USB_ADB)
                .contains("authorization prompt")
        )
        assertTrue(
            UsbErrorClassifier.fixHint(kind, TransportType.USB_TETHER)
                .contains("firewall")
        )
    }

    @Test
    fun statusMapping_messagesFixesAndChecklist() {
        assertEquals("", UsbStatus.Idle.message)
        assertFalse(UsbStatus.Idle.showChecklist)

        assertTrue(UsbStatus.NotDetected.showChecklist)
        assertTrue(UsbStatus.NotDetected.fixHint!!.contains("USB tethering"))

        val searching = UsbStatus.Searching("Looking for USB tethering…")
        assertEquals("Looking for USB tethering…", searching.message)
        assertFalse(searching.showChecklist)

        assertTrue(UsbStatus.HostFound("192.168.42.2").message.contains("192.168.42.2"))

        val pairing = UsbStatus.PairingNeeded("Pair first")
        assertTrue(pairing.showChecklist)
        assertTrue(pairing.fixHint!!.contains("Pair first"))

        val connected = UsbStatus.Connected(TransportType.USB_TETHER, "Connected over USB tethering")
        assertEquals(TransportType.USB_TETHER, connected.transport)
        assertFalse(connected.showChecklist)

        val reconnecting = UsbStatus.Reconnecting(attempt = 3, secondsLeft = 24)
        assertTrue(reconnecting.message.contains("attempt 3"))
        assertTrue(reconnecting.message.contains("24s"))

        val error = UsbStatus.Error(UsbErrorKind.TIMEOUT, "timed out", "check cable")
        assertEquals(UsbErrorKind.TIMEOUT, error.kind)
        assertEquals("check cable", error.fixHint)
        assertTrue(error.showChecklist)
    }
}
