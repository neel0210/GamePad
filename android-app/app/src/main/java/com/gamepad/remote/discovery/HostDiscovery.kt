package com.gamepad.remote.discovery

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import com.gamepad.remote.protocol.ProtocolConstants
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.net.URI
import java.net.URLDecoder

enum class TransportType { WIFI, USB_TETHER, USB_ADB }

data class DiscoveredHost(
    val id: String,
    val name: String,
    val address: String,
    val port: Int,
    val transport: TransportType
)

data class QrPairingPayload(
    val name: String,
    val host: String?,
    val port: Int,
    val secretHex: String
)

object QrPairingParser {
    private val HEX_128_REGEX = Regex("^[0-9a-fA-F]{32}$")

    fun parse(raw: String): QrPairingPayload? {
        val uri = runCatching { URI(raw.trim()) }.getOrNull() ?: return null
        if (uri.scheme != "gamepad" || uri.host != "pair") return null
        val params = parseQuery(uri.rawQuery)
        if (params["v"] != "2") return null
        val secretHex = params["secret"]?.trim() ?: return null
        if (!HEX_128_REGEX.matches(secretHex)) return null
        val name = params["name"]?.takeIf { it.isNotBlank() } ?: "Host"
        val host = params["host"]?.takeIf { it.isNotBlank() }
        val port = params["port"]?.toIntOrNull()?.takeIf { it in 1..65535 } ?: ProtocolConstants.DEFAULT_HOST_PORT
        return QrPairingPayload(
            name = name,
            host = host,
            port = port,
            secretHex = secretHex.lowercase()
        )
    }

    private fun parseQuery(rawQuery: String?): Map<String, String> {
        if (rawQuery.isNullOrBlank()) return emptyMap()
        val map = mutableMapOf<String, String>()
        for (pair in rawQuery.split('&')) {
            val idx = pair.indexOf('=')
            if (idx <= 0) continue
            val key = URLDecoder.decode(pair.substring(0, idx), "UTF-8")
            val value = URLDecoder.decode(pair.substring(idx + 1), "UTF-8")
            map[key] = value
        }
        return map
    }

    fun isValidIpOrHost(input: String): Boolean {
        val trimmed = input.trim()
        if (trimmed.isEmpty()) return false
        val ipv4 = Regex("^((25[0-5]|2[0-4]\\d|[01]?\\d\\d?)\\.){3}(25[0-5]|2[0-4]\\d|[01]?\\d\\d?)$")
        val hostname = Regex("^[a-zA-Z0-9.-]{1,253}$")
        return ipv4.matches(trimmed) || hostname.matches(trimmed)
    }
}

/**
 * Pure matching for QR codes that carry no host= address: pick the
 * discovered host to pair with, or null when it would be a guess.
 * Pairing secrets are attempt-limited, so never auto-pair against an
 * ambiguous set: a unique name match wins, otherwise a single discovered
 * host is unambiguous, anything else needs the user to choose/rescan.
 */
object QrHostMatcher {
    fun match(qrName: String, discovered: List<DiscoveredHost>): DiscoveredHost? {
        val wifi = discovered.filter { it.transport == TransportType.WIFI }
        val byName = wifi.filter { it.name.equals(qrName.trim(), ignoreCase = true) }
        if (byName.size == 1) return byName.single()
        if (byName.size > 1) return null
        return wifi.singleOrNull()
    }
}

class HostDiscoveryManager(private val context: Context) {
    companion object {
        const val SERVICE_TYPE = "_gamepad._tcp."
    }

    private val nsdManager = context.getSystemService(Context.NSD_SERVICE) as? NsdManager

    private val _hosts = MutableStateFlow<List<DiscoveredHost>>(emptyList())
    val hosts: StateFlow<List<DiscoveredHost>> = _hosts.asStateFlow()

    private val _localWifiIp = MutableStateFlow<String?>(null)
    val localWifiIp: StateFlow<String?> = _localWifiIp.asStateFlow()

    private val _isScanning = MutableStateFlow(false)
    val isScanning: StateFlow<Boolean> = _isScanning.asStateFlow()

    private val scanScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @OptIn(ExperimentalCoroutinesApi::class)
    private val scanDispatcher = Dispatchers.IO.limitedParallelism(32)
    private var subnetScanJob: Job? = null
    private val hostsLock = Any()
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    fun startDiscovery() {
        startNsd()
        scanWifiSubnet()
    }

    fun scanWifiSubnet(port: Int = ProtocolConstants.DEFAULT_HOST_PORT) {
        subnetScanJob?.cancel()
        subnetScanJob = scanScope.launch {
            _isScanning.value = true
            try {
                val localIp = findLocalWifiIpv4()
                _localWifiIp.value = localIp
                val prefix = localIp?.substringBeforeLast('.') ?: return@launch
                (1..254).map { hostByte ->
                    async(scanDispatcher) {
                        val candidate = "$prefix.$hostByte"
                        if (candidate == localIp) return@async
                        val reachable = runCatching {
                            Socket().use { s ->
                                s.connect(InetSocketAddress(candidate, port), 180)
                                true
                            }
                        }.getOrDefault(false)
                        if (reachable) {
                            upsertHost(
                                DiscoveredHost(
                                    id = "wifi:$candidate:$port",
                                    name = "WiFi Host ($candidate)",
                                    address = candidate,
                                    port = port,
                                    transport = TransportType.WIFI
                                )
                            )
                        }
                    }
                }.awaitAll()
            } finally {
                _isScanning.value = false
            }
        }
    }

    private fun findLocalWifiIpv4(): String? {
        val ifaces = runCatching { NetworkInterface.getNetworkInterfaces() }.getOrNull() ?: return null
        for (iface in ifaces) {
            if (!iface.isUp || iface.isLoopback) continue
            for (addr in iface.inetAddresses) {
                if (addr is Inet4Address && !addr.isLoopbackAddress && addr.isSiteLocalAddress) {
                    return addr.hostAddress
                }
            }
        }
        return null
    }

    fun stopDiscovery() {
        subnetScanJob?.cancel()
        subnetScanJob = null
        _isScanning.value = false
        stopNsd()
    }

    private fun startNsd() {
        val mgr = nsdManager ?: return
        if (discoveryListener != null) return
        acquireMulticastLock()
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                stopNsd()
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (!serviceInfo.serviceType.contains("_gamepad._tcp")) return
                @Suppress("DEPRECATION")
                mgr.resolveService(serviceInfo, object : NsdManager.ResolveListener {
                    override fun onResolveFailed(si: NsdServiceInfo, errorCode: Int) {}
                    override fun onServiceResolved(resolved: NsdServiceInfo) {
                        @Suppress("DEPRECATION")
                        val hostAddr = resolved.host?.hostAddress ?: return
                        val host = DiscoveredHost(
                            id = "wifi:$hostAddr:${resolved.port}",
                            name = resolved.serviceName,
                            address = hostAddr,
                            port = resolved.port,
                            transport = TransportType.WIFI
                        )
                        upsertHost(host)
                    }
                })
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                synchronized(hostsLock) {
                    _hosts.value = _hosts.value.filterNot {
                        it.transport == TransportType.WIFI && it.name == serviceInfo.serviceName
                    }
                }
            }
        }
        discoveryListener = listener
        runCatching {
            mgr.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        }
    }

    private fun stopNsd() {
        discoveryListener?.let { listener ->
            runCatching { nsdManager?.stopServiceDiscovery(listener) }
        }
        discoveryListener = null
        releaseMulticastLock()
    }

    /**
     * mDNS announcements are multicast; without a MulticastLock many
     * devices filter them out while the screen/radio dozes, so NSD
     * discovery silently finds nothing. Held only while discovering.
     * Requires CHANGE_WIFI_MULTICAST_STATE (declared in the manifest).
     */
    private fun acquireMulticastLock() {
        if (multicastLock?.isHeld == true) return
        val wm = context.applicationContext
            .getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
        multicastLock = runCatching {
            wm.createMulticastLock("GamePad:NsdDiscovery").apply {
                setReferenceCounted(false)
                acquire()
            }
        }.getOrNull()
    }

    private fun releaseMulticastLock() {
        runCatching { if (multicastLock?.isHeld == true) multicastLock?.release() }
        multicastLock = null
    }

    private fun upsertHost(host: DiscoveredHost) {
        synchronized(hostsLock) {
            val current = _hosts.value.toMutableList()
            val idx = current.indexOfFirst { it.id == host.id }
            if (idx >= 0) current[idx] = host else current.add(host)
            _hosts.value = current
        }
    }
}
