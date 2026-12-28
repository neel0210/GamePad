package com.gamepad.remote.diagnostics

import java.text.SimpleDateFormat
import java.util.ArrayDeque
import java.util.Date
import java.util.Locale

/**
 * Bounded in-memory log for USB wired-mode events (discovery, probes, connect
 * attempts, errors). Oldest entries drop off past [capacity].
 */
class DiagnosticsLog(private val capacity: Int = 200) {
    private val entries = ArrayDeque<String>()
    private val timeFormat = SimpleDateFormat("HH:mm:ss", Locale.US)

    @Synchronized
    fun add(message: String, nowMs: Long = System.currentTimeMillis()) {
        entries.addLast("${timeFormat.format(Date(nowMs))} $message")
        while (entries.size > capacity) entries.removeFirst()
    }

    @Synchronized
    fun entries(): List<String> = entries.toList()

    @Synchronized
    fun clear() = entries.clear()
}

/**
 * Builds the shareable diagnostics text: interfaces, chosen transport, probe
 * results and recent log entries. Pure string assembly for unit tests.
 */
object UsbDiagnosticsReport {
    fun build(
        generatedAt: String,
        appVersion: String,
        interfaces: List<String>,
        usbStatus: String,
        chosenTransport: String,
        probeResults: List<String>,
        logEntries: List<String>
    ): String = buildString {
        appendLine("GamePad USB diagnostics")
        appendLine("Generated: $generatedAt")
        appendLine("App version: $appVersion")
        appendLine("USB status: $usbStatus")
        appendLine("Chosen transport: $chosenTransport")
        appendLine()
        appendLine("Network interfaces:")
        interfaces.forEach { appendLine("  $it") }
        appendLine()
        appendLine("USB tether probe results:")
        if (probeResults.isEmpty()) appendLine("  (no probe run yet)")
        else probeResults.forEach { appendLine("  $it") }
        appendLine()
        appendLine("Recent USB log:")
        if (logEntries.isEmpty()) appendLine("  (empty)")
        else logEntries.forEach { appendLine("  $it") }
    }
}
