package com.gamepad.remote.discovery

import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.SocketTimeoutException
import java.net.UnknownHostException

/**
 * User-visible state of the USB wired path. Every state carries a message and,
 * where something is wrong, a one-line fix. [showChecklist] asks the UI to
 * render the in-app USB checklist under the status line.
 */
sealed class UsbStatus(
    val message: String,
    val fixHint: String? = null,
    val showChecklist: Boolean = false
) {
    data object Idle : UsbStatus("")

    data object NotDetected : UsbStatus(
        message = "USB tethering not detected",
        fixHint = "Plug in the cable and turn on USB tethering (Settings → Network → Hotspot & tethering), " +
            "or use USB debugging with the host app open.",
        showChecklist = true
    )

    data class Searching(val detail: String) : UsbStatus(detail)

    data class HostFound(val address: String) : UsbStatus(
        "USB host found at $address — connecting…"
    )

    data class PairingNeeded(val detail: String) : UsbStatus(
        message = detail,
        fixHint = "Pair first: click New PIN on the host (or scan its QR code), then enter the PIN here. " +
            "After pairing once, USB connects automatically.",
        showChecklist = true
    )

    data class Connected(val transport: TransportType, val detail: String) : UsbStatus(detail)

    data class Reconnecting(val attempt: Int, val secondsLeft: Int) : UsbStatus(
        message = "USB connection lost — reconnecting (attempt $attempt, ${secondsLeft}s left)…",
        fixHint = "Check the cable is plugged in and USB tethering is still on."
    )

    data class Error(val kind: UsbErrorKind, val detail: String, val fix: String) : UsbStatus(
        message = detail,
        fixHint = fix,
        showChecklist = true
    )
}

enum class UsbErrorKind {
    CONNECTION_REFUSED,
    TIMEOUT,
    PAIRING_REJECTED,
    AUTH_FAILURE,
    UNREACHABLE,
    UNKNOWN
}

/**
 * Classifies USB connect/handshake failures so the UI can show the real reason
 * and only route pairing problems to the pairing screen. Pure logic: exception
 * types plus the handshake error strings produced by RemoteSessionClient.
 */
object UsbErrorClassifier {

    fun classify(error: Throwable?): UsbErrorKind {
        if (error == null) return UsbErrorKind.UNKNOWN
        val message = (error.message ?: "").lowercase()
        return when {
            // Protocol-shape errors are not pairing problems; surface them as-is.
            message.startsWith("unexpected") || message.startsWith("malformed") ||
                message.startsWith("invalid tcp frame") -> UsbErrorKind.UNKNOWN

            // Auth/trust failures: host answered but does not trust us (or vice versa).
            message.contains("mac mismatch") ||
                message.contains("re-auth") ||
                message.contains("revoked trust") ||
                message.contains("identity mismatch") ||
                message.contains("ack mismatch") ||
                message.contains("confirmation mac") -> UsbErrorKind.AUTH_FAILURE

            // Pairing-window / PIN problems.
            message.contains("pairing rejected") ||
                message.contains("pairing window") ||
                message.contains("wrong pin") ||
                message.contains("pin expired") ||
                message.contains("too many attempts") ||
                message.contains("re-pair") ||
                message.contains("not paired") -> UsbErrorKind.PAIRING_REJECTED

            error is SocketTimeoutException ||
                message.contains("timed out") ||
                message.contains("timeout") -> UsbErrorKind.TIMEOUT

            error is NoRouteToHostException ||
                error is UnknownHostException ||
                message.contains("unreachable") ||
                message.contains("no route") -> UsbErrorKind.UNREACHABLE

            error is ConnectException && message.contains("refused") ->
                UsbErrorKind.CONNECTION_REFUSED

            error is ConnectException -> UsbErrorKind.UNREACHABLE

            else -> UsbErrorKind.UNKNOWN
        }
    }

    /** Only pairing/auth problems should open the pairing screen. */
    fun needsPairing(kind: UsbErrorKind): Boolean =
        kind == UsbErrorKind.PAIRING_REJECTED || kind == UsbErrorKind.AUTH_FAILURE

    /** Network-level failures will not be fixed by trying another trusted host. */
    fun isNetworkFailure(kind: UsbErrorKind): Boolean =
        kind == UsbErrorKind.CONNECTION_REFUSED ||
            kind == UsbErrorKind.TIMEOUT ||
            kind == UsbErrorKind.UNREACHABLE

    fun describe(error: Throwable?, kind: UsbErrorKind, transport: TransportType): String {
        val raw = error?.message?.takeIf { it.isNotBlank() }
        return when (kind) {
            UsbErrorKind.CONNECTION_REFUSED -> when (transport) {
                TransportType.USB_ADB ->
                    "USB tunnel not ready (connection refused) — the host app is not reachable through the cable."
                else ->
                    "USB host refused the connection — the GamePad Host app may not be running on the PC."
            }
            UsbErrorKind.TIMEOUT ->
                "USB connection timed out — the host did not answer."
            UsbErrorKind.UNREACHABLE ->
                "USB host unreachable — no network route over the cable."
            UsbErrorKind.PAIRING_REJECTED, UsbErrorKind.AUTH_FAILURE, UsbErrorKind.UNKNOWN ->
                raw ?: "USB connection failed."
        }
    }

    fun fixHint(kind: UsbErrorKind, transport: TransportType): String = when (kind) {
        UsbErrorKind.CONNECTION_REFUSED, UsbErrorKind.TIMEOUT, UsbErrorKind.UNREACHABLE ->
            when (transport) {
                TransportType.USB_ADB ->
                    "Open GamePad Host on the PC, set USB mode to File transfer, keep USB debugging on, " +
                        "and accept the debugging authorization prompt on this phone."
                TransportType.USB_TETHER ->
                    "Open GamePad Host on the PC and allow it through the PC firewall on private networks; " +
                        "keep USB tethering on."
                TransportType.WIFI ->
                    "Make sure the PC and phone are on the same network and GamePad Host is open."
            }
        UsbErrorKind.PAIRING_REJECTED ->
            "Click New PIN on the host and pair again."
        UsbErrorKind.AUTH_FAILURE ->
            "The host no longer trusts this phone — pair again with a new PIN or QR code."
        UsbErrorKind.UNKNOWN ->
            "Check the cable and that GamePad Host is open on the PC, then try again."
    }
}
