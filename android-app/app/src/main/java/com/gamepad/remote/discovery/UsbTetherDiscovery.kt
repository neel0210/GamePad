package com.gamepad.remote.discovery

import android.content.Context
import android.net.ConnectivityManager
import com.gamepad.remote.protocol.ProtocolConstants
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.withContext
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket

/**
 * Pure candidate computation for USB-tethering host discovery.
 *
 * The phone's tethering subnet varies by device (commonly 192.168.42.x, but
 * never assume it): candidates are derived from the phone's own address and
 * prefix length on the tethering interface. No Android framework deps here so
 * this stays unit-testable.
 */
object TetherCandidates {
    const val MAX_CANDIDATES = 30

    private val TETHER_NAME_PREFIXES = listOf("rndis", "usb", "ncm", "eth")
    private val EXCLUDED_NAME_PREFIXES = listOf(
        "lo", "wlan", "swlan", "rmnet", "ccmni", "pdp", "tun", "ppp",
        "dummy", "p2p", "v4-", "clat", "464xlat", "ip6tnl", "sit", "gre"
    )
    private val HOTSPOT_NAME = Regex("^ap\\d+$")

    fun parseIpv4(address: String): Long? {
        val parts = address.trim().split('.')
        if (parts.size != 4) return null
        var value = 0L
        for (part in parts) {
            if (part.isEmpty() || part.length > 3 || !part.all { it.isDigit() }) return null
            val octet = part.toInt()
            if (octet > 255) return null
            value = (value shl 8) or octet.toLong()
        }
        return value
    }

    fun formatIpv4(value: Long): String =
        "${(value shr 24) and 0xFF}.${(value shr 16) and 0xFF}.${(value shr 8) and 0xFF}.${value and 0xFF}"

    /** RFC1918 private ranges. */
    fun isPrivateIpv4(value: Long): Boolean {
        val a = (value shr 24) and 0xFF
        val b = (value shr 16) and 0xFF
        return a == 10L || (a == 172L && b in 16L..31L) || (a == 192L && b == 168L)
    }

    fun isLinkLocalIpv4(value: Long): Boolean =
        ((value shr 24) and 0xFF) == 169L && ((value shr 16) and 0xFF) == 254L

    fun isTetherInterfaceName(name: String): Boolean {
        val lower = name.lowercase()
        return TETHER_NAME_PREFIXES.any { lower.startsWith(it) }
    }

    fun isExcludedInterfaceName(name: String): Boolean {
        val lower = name.lowercase()
        if (HOTSPOT_NAME.matches(lower)) return true
        return EXCLUDED_NAME_PREFIXES.any { lower.startsWith(it) }
    }

    /**
     * Ordered host candidates on the tethering subnet, capped at [cap].
     * Order: gateway first, then low subnet addresses (typical DHCP leases),
     * then neighbours of our own address, then ascending. Excludes our own
     * address and the network/broadcast addresses (except /31 point-to-point,
     * where both addresses are usable).
     */
    fun candidates(
        ownAddress: String,
        prefixLength: Int,
        gateway: String? = null,
        cap: Int = MAX_CANDIDATES
    ): List<String> {
        val own = parseIpv4(ownAddress) ?: return emptyList()
        if (prefixLength !in 0..32 || cap <= 0) return emptyList()
        val mask = if (prefixLength == 0) 0L else (0xFFFFFFFFL shl (32 - prefixLength)) and 0xFFFFFFFFL
        val network = own and mask
        val broadcast = network or (mask.inv() and 0xFFFFFFFFL)

        fun usable(addr: Long): Boolean = when {
            addr == own -> false
            prefixLength >= 31 -> addr in network..broadcast
            else -> addr > network && addr < broadcast
        }

        val ordered = LinkedHashSet<Long>()
        gateway?.let { parseIpv4(it) }?.let { if (usable(it) && (it and mask) == network) ordered.add(it) }
        for (offset in 1L..16L) {
            val addr = network + offset
            if (usable(addr)) ordered.add(addr)
        }
        for (delta in 1L..3L) {
            if (usable(own - delta)) ordered.add(own - delta)
            if (usable(own + delta)) ordered.add(own + delta)
        }
        var next = network + 17
        while (ordered.size < cap && next < broadcast) {
            if (usable(next)) ordered.add(next)
            next++
        }
        return ordered.take(cap).map { formatIpv4(it) }
    }
}

data class TetherInterfaceInfo(
    val name: String,
    val address: String,
    val prefixLength: Int,
    val gateway: String?
)

data class ProbeResult(
    val address: String,
    val port: Int,
    val reachable: Boolean,
    val error: String? = null
)

data class TetherDiscoveryResult(
    val interfaceInfo: TetherInterfaceInfo?,
    val candidates: List<String>,
    val probes: List<ProbeResult>,
    val host: DiscoveredHost?
)

/**
 * Finds the PC on the USB-tethering link: detect the tethering interface,
 * compute subnet candidates, then TCP-probe them in parallel (300 ms each).
 * The first reachable candidate in priority order wins.
 */
class UsbTetherDiscovery(private val context: Context? = null) {

    fun detectInterface(): TetherInterfaceInfo? {
        val ifaces = runCatching { NetworkInterface.getNetworkInterfaces() }.getOrNull() ?: return null
        val found = mutableListOf<Pair<Int, TetherInterfaceInfo>>()
        for (iface in ifaces) {
            if (!iface.isUp || iface.isLoopback) continue
            val name = iface.name ?: continue
            if (TetherCandidates.isExcludedInterfaceName(name)) continue
            for (ifaceAddr in iface.interfaceAddresses) {
                val addr = ifaceAddr.address as? Inet4Address ?: continue
                val hostAddress = addr.hostAddress ?: continue
                val value = TetherCandidates.parseIpv4(hostAddress) ?: continue
                if (!TetherCandidates.isPrivateIpv4(value) && !TetherCandidates.isLinkLocalIpv4(value)) continue
                val score = if (TetherCandidates.isTetherInterfaceName(name)) 0 else 1
                found.add(
                    score to TetherInterfaceInfo(
                        name = name,
                        address = hostAddress,
                        prefixLength = ifaceAddr.networkPrefixLength.toInt(),
                        gateway = gatewayFor(name)
                    )
                )
            }
        }
        return found.sortedWith(compareBy({ it.first }, { it.second.name })).firstOrNull()?.second
    }

    suspend fun discover(
        port: Int = ProtocolConstants.DEFAULT_HOST_PORT,
        log: (String) -> Unit = {}
    ): TetherDiscoveryResult = withContext(Dispatchers.IO) {
        val iface = detectInterface()
        if (iface == null) {
            log("USB tether: no tethering interface detected")
            return@withContext TetherDiscoveryResult(null, emptyList(), emptyList(), null)
        }
        log("USB tether: interface ${iface.name} ${iface.address}/${iface.prefixLength} gateway=${iface.gateway ?: "none"}")
        val candidates = TetherCandidates.candidates(iface.address, iface.prefixLength, iface.gateway)
        @OptIn(ExperimentalCoroutinesApi::class)
        val probeDispatcher = Dispatchers.IO.limitedParallelism(32)
        val probes = candidates.map { candidate ->
            async(probeDispatcher) { probe(candidate, port) }
        }.awaitAll()
        probes.filter { it.reachable }.forEach { log("USB tether: probe ${it.address}:$port reachable") }
        val winner = probes.firstOrNull { it.reachable }
        val host = winner?.let {
            DiscoveredHost(
                id = "usb-tether:${it.address}:$port",
                name = "USB Host (${it.address})",
                address = it.address,
                port = port,
                transport = TransportType.USB_TETHER
            )
        }
        if (host == null) log("USB tether: no host answered on ${candidates.size} candidates")
        TetherDiscoveryResult(iface, candidates, probes, host)
    }

    fun listInterfaceSummaries(): List<String> {
        val ifaces = runCatching { NetworkInterface.getNetworkInterfaces() }.getOrNull()
            ?: return listOf("(could not enumerate interfaces)")
        val lines = mutableListOf<String>()
        for (iface in ifaces) {
            val addresses = iface.interfaceAddresses.mapNotNull { ifaceAddr ->
                val addr = ifaceAddr.address ?: return@mapNotNull null
                "${addr.hostAddress}/${ifaceAddr.networkPrefixLength}"
            }
            lines.add(
                "${iface.name} up=${iface.isUp} loopback=${iface.isLoopback} " +
                    "addresses=${if (addresses.isEmpty()) "none" else addresses.joinToString(", ")}"
            )
        }
        return lines.ifEmpty { listOf("(no interfaces)") }
    }

    private fun probe(address: String, port: Int): ProbeResult {
        return try {
            Socket().use { socket ->
                socket.connect(InetSocketAddress(address, port), PROBE_TIMEOUT_MS)
            }
            ProbeResult(address, port, reachable = true)
        } catch (e: Exception) {
            ProbeResult(address, port, reachable = false, error = "${e.javaClass.simpleName}: ${e.message}")
        }
    }

    /** Default-route gateway for the named interface, via ConnectivityManager. */
    private fun gatewayFor(interfaceName: String): String? {
        val cm = context?.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return null
        return runCatching {
            for (network in cm.allNetworks) {
                val linkProps = cm.getLinkProperties(network) ?: continue
                if (linkProps.interfaceName != interfaceName) continue
                for (route in linkProps.routes) {
                    val gateway = route.gateway as? Inet4Address ?: continue
                    if (route.destination.toString().startsWith("0.0.0.0/0")) {
                        return@runCatching gateway.hostAddress
                    }
                }
            }
            null
        }.getOrNull()
    }

    private companion object {
        const val PROBE_TIMEOUT_MS = 300
    }
}
