package com.pokepad.remote.discovery

import android.annotation.SuppressLint
import android.bluetooth.BluetoothManager
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.net.Uri
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.ParcelUuid
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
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
import java.util.UUID

enum class TransportType { WIFI, BLUETOOTH }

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
    val pin: String
)

object QrPairingParser {
    fun parse(raw: String): QrPairingPayload? {
        val uri = runCatching { Uri.parse(raw.trim()) }.getOrNull() ?: return null
        if (uri.scheme != "pokepad" || uri.host != "pair") return null
        val pin = uri.getQueryParameter("pin") ?: return null
        if (pin.length != 6 || !pin.all { it.isDigit() }) return null
        val name = uri.getQueryParameter("name") ?: "Mac"
        val host = uri.getQueryParameter("host")
        val port = uri.getQueryParameter("port")?.toIntOrNull() ?: 47890
        return QrPairingPayload(name = name, host = host, port = port, pin = pin)
    }

    fun isValidIpOrHost(input: String): Boolean {
        val trimmed = input.trim()
        if (trimmed.isEmpty()) return false
        val ipv4 = Regex("^((25[0-5]|2[0-4]\\d|[01]?\\d\\d?)\\.){3}(25[0-5]|2[0-4]\\d|[01]?\\d\\d?)$")
        val hostname = Regex("^[a-zA-Z0-9.-]{1,253}$")
        return ipv4.matches(trimmed) || hostname.matches(trimmed)
    }
}

class HostDiscoveryManager(private val context: Context) {
    companion object {
        const val SERVICE_TYPE = "_pokepad._tcp."
        val BLE_SERVICE_UUID: UUID = UUID.fromString("706F6B65-7061-6401-0000-000000000001")
    }

    private val nsdManager = context.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private val btManager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager

    private val _hosts = MutableStateFlow<List<DiscoveredHost>>(emptyList())
    val hosts: StateFlow<List<DiscoveredHost>> = _hosts.asStateFlow()

    private val _localWifiIp = MutableStateFlow<String?>(null)
    val localWifiIp: StateFlow<String?> = _localWifiIp.asStateFlow()

    private val scanScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var bleScanner: BluetoothLeScanner? = null
    private var bleCallback: ScanCallback? = null

    fun startDiscovery() {
        startNsd()
        startBleScan()
        scanWifiSubnet()
    }

    fun scanWifiSubnet(port: Int = 47890) {
        scanScope.launch {
            val localIp = findLocalWifiIpv4()
            _localWifiIp.value = localIp
            val prefix = localIp?.substringBeforeLast('.') ?: return@launch
            (1..254).map { hostByte ->
                async {
                    val candidate = "$prefix.$hostByte"
                    if (candidate == localIp) return@async
                    val reachable = runCatching {
                        Socket().use { s ->
                            s.connect(InetSocketAddress(candidate, port), 220)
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
        stopNsd()
        stopBleScan()
    }

    private fun startNsd() {
        val mgr = nsdManager ?: return
        if (discoveryListener != null) return
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                stopNsd()
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (!serviceInfo.serviceType.contains("_pokepad._tcp")) return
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
                _hosts.value = _hosts.value.filterNot {
                    it.transport == TransportType.WIFI && it.name == serviceInfo.serviceName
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
    }

    @SuppressLint("MissingPermission")
    private fun startBleScan() {
        val adapter = btManager?.adapter ?: return
        if (!adapter.isEnabled) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            context.checkSelfPermission(android.Manifest.permission.BLUETOOTH_SCAN) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val scanner = adapter.bluetoothLeScanner ?: return
        val filter = ScanFilter.Builder()
            .setServiceUuid(ParcelUuid(BLE_SERVICE_UUID))
            .build()
        val settings = ScanSettings.Builder()
            .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
            .build()
        val cb = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                val device = result.device ?: return
                val addr = device.address ?: return
                val name = result.scanRecord?.deviceName ?: "PokePad Mac (BLE)"
                upsertHost(
                    DiscoveredHost(
                        id = "ble:$addr",
                        name = name,
                        address = addr,
                        port = 0,
                        transport = TransportType.BLUETOOTH
                    )
                )
            }
        }
        bleScanner = scanner
        bleCallback = cb
        runCatching { scanner.startScan(listOf(filter), settings, cb) }
    }

    @SuppressLint("MissingPermission")
    private fun stopBleScan() {
        val cb = bleCallback ?: return
        runCatching { bleScanner?.stopScan(cb) }
        bleCallback = null
    }

    private fun upsertHost(host: DiscoveredHost) {
        val current = _hosts.value.toMutableList()
        val idx = current.indexOfFirst { it.id == host.id }
        if (idx >= 0) current[idx] = host else current.add(host)
        _hosts.value = current
    }
}
