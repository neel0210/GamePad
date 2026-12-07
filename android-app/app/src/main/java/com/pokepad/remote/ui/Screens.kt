package com.pokepad.remote.ui

import android.app.Activity
import android.content.pm.ActivityInfo
import android.view.Choreographer
import android.view.WindowManager
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.rounded.SportsEsports
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.pokepad.remote.R
import com.pokepad.remote.discovery.DiscoveredHost
import com.pokepad.remote.discovery.QrPairingParser
import com.pokepad.remote.discovery.TransportType
import com.pokepad.remote.gamepad.ConsoleLayoutType
import com.pokepad.remote.gamepad.ControlElementId
import com.pokepad.remote.gamepad.GamepadOverlay
import com.pokepad.remote.gamepad.PokemonProfileCatalog
import com.pokepad.remote.service.ConnectionState
import com.pokepad.remote.ui.theme.PokePalette
import com.pokepad.remote.ui.theme.PokeballBadge
import com.pokepad.remote.ui.theme.PokedexHeaderDots

sealed class NavRoute(val route: String, val label: String) {
    data object Home : NavRoute("home", "Home")
    data object Pairing : NavRoute("pairing/{hostName}/{address}/{port}", "Pairing") {
        fun create(host: DiscoveredHost) = "pairing/${host.name}/${host.address}/${host.port}"
    }
    data object QrScanner : NavRoute("qr_scanner", "Scan QR")
    data object Remote : NavRoute("remote", "Remote")
    data object Settings : NavRoute("settings", "Settings")
    data object About : NavRoute("about", "About")
    data object Troubleshooting : NavRoute("troubleshooting", "Help")
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun HomeScreen(
    viewModel: MainViewModel,
    onPairHost: (DiscoveredHost) -> Unit,
    onOpenQrScanner: () -> Unit = {},
    onOpenRemote: () -> Unit,
    onOpenHelp: () -> Unit = {}
) {
    val hosts by viewModel.hosts.collectAsState()
    val localWifiIp by viewModel.localWifiIp.collectAsState()
    val connState by viewModel.connectionState.collectAsState()
    var manualIp by remember { mutableStateOf("") }
    var manualPort by remember { mutableStateOf("47890") }
    var showOnboarding by remember { mutableStateOf(viewModel.getTrustedHosts().isEmpty()) }

    DisposableEffect(Unit) {
        viewModel.startDiscovery()
        onDispose { viewModel.stopDiscovery() }
    }

    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        val isLandscape = maxWidth > maxHeight
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .then(if (isLandscape) Modifier.widthIn(max = 760.dp) else Modifier)
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            item {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    PokedexScreenHeader(
                        title = stringResource(R.string.app_name),
                        subtitle = if (connState == ConnectionState.CONNECTED) {
                            "Link Active • Ready to Play"
                        } else {
                            "Pokédex Controller • Local WiFi & BLE"
                        },
                        connected = connState == ConnectionState.CONNECTED
                    )
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Button(onClick = onOpenQrScanner) { Text("Scan QR", maxLines = 1) }
                        OutlinedButton(onClick = onOpenHelp) { Text("Help", maxLines = 1) }
                        if (connState == ConnectionState.CONNECTED) {
                            Button(
                                onClick = onOpenRemote,
                                colors = ButtonDefaults.buttonColors(containerColor = PokePalette.PokeEmerald, contentColor = Color(0xFF04261B))
                            ) {
                                Icon(
                                    imageVector = Icons.Rounded.SportsEsports,
                                    contentDescription = "Remote mode",
                                    modifier = Modifier.size(18.dp)
                                )
                                Spacer(Modifier.width(6.dp))
                                Text("Remote", maxLines = 1, fontWeight = FontWeight.Bold)
                            }
                        }
                    }
                }
            }

            if (showOnboarding) {
                item {
                    PokedexCard(borderColor = PokePalette.PokeGold.copy(alpha = 0.45f)) {
                        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(
                                stringResource(R.string.onboarding_title),
                                style = MaterialTheme.typography.titleSmall,
                                color = PokePalette.PokeGold,
                                fontWeight = FontWeight.SemiBold
                            )
                            Text(stringResource(R.string.onboarding_body), style = MaterialTheme.typography.bodySmall)
                            OutlinedButton(onClick = { showOnboarding = false }) { Text("Got it", maxLines = 1) }
                        }
                    }
                }
            }

            val savedHosts = viewModel.getTrustedHosts()
            if (savedHosts.isNotEmpty()) {
                item {
                    Text(
                        "Paired Hosts",
                        style = MaterialTheme.typography.titleMedium,
                        color = PokePalette.PokeGold,
                        fontWeight = FontWeight.SemiBold
                    )
                }
                items(savedHosts, key = { "saved:${it.id}" }) { saved ->
                    PokedexCard {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(12.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Row(
                                modifier = Modifier.weight(1f),
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                PokeballBadge(size = 24.dp)
                                Column {
                                    Text(saved.name, style = MaterialTheme.typography.titleSmall, maxLines = 1)
                                    Text(
                                        "Trusted • WIFI • ${saved.address}:${saved.port}",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = PokePalette.PokeEmeraldBright,
                                        maxLines = 1
                                    )
                                }
                            }
                            Spacer(Modifier.width(8.dp))
                            Button(onClick = {
                                viewModel.connectToHost(
                                    DiscoveredHost(saved.id, saved.name, saved.address, saved.port, TransportType.WIFI)
                                )
                                onOpenRemote()
                            }) { Text("Play", maxLines = 1) }
                        }
                    }
                }
            }

            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            "WiFi & Bluetooth Devices",
                            style = MaterialTheme.typography.titleMedium,
                            color = PokePalette.TextPrimary,
                            fontWeight = FontWeight.SemiBold
                        )
                        localWifiIp?.let {
                            Text("Phone IP: $it", style = MaterialTheme.typography.bodySmall, color = PokePalette.TextMuted)
                        }
                    }
                    Spacer(Modifier.width(8.dp))
                    OutlinedButton(onClick = { viewModel.refreshWifiDevices() }) {
                        Text("Scan WiFi", maxLines = 1)
                    }
                }
            }

            items(hosts, key = { it.id }) { host ->
                PokedexCard {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(12.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(host.name, style = MaterialTheme.typography.titleSmall, maxLines = 1)
                            Text(
                                "${host.transport.name} • ${host.address}${if (host.port > 0) ":${host.port}" else ""}",
                                style = MaterialTheme.typography.bodySmall,
                                color = PokePalette.TextMuted,
                                maxLines = 1
                            )
                        }
                        Spacer(Modifier.width(8.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedButton(onClick = { onPairHost(host) }) { Text("Pair", maxLines = 1) }
                            Button(onClick = {
                                viewModel.connectToHost(host)
                                onOpenRemote()
                            }) { Text("Play", maxLines = 1) }
                        }
                    }
                }
            }

            if (hosts.isEmpty()) {
                item {
                    Text(
                        "Scanning via Bonjour, WiFi LAN, and BLE…",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }

            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    OutlinedTextField(
                        value = manualIp,
                        onValueChange = { manualIp = it },
                        label = { Text("Host IP", maxLines = 1) },
                        modifier = Modifier.weight(1f),
                        singleLine = true
                    )
                    OutlinedTextField(
                        value = manualPort,
                        onValueChange = { manualPort = it },
                        label = { Text("Port", maxLines = 1) },
                        modifier = Modifier.width(96.dp),
                        singleLine = true
                    )
                    Button(
                        enabled = QrPairingParser.isValidIpOrHost(manualIp),
                        onClick = {
                            val port = manualPort.toIntOrNull() ?: 47890
                            onPairHost(
                                DiscoveredHost(
                                    id = "manual:$manualIp:$port",
                                    name = manualIp.trim(),
                                    address = manualIp.trim(),
                                    port = port,
                                    transport = TransportType.WIFI
                                )
                            )
                        }
                    ) { Text("Pair", maxLines = 1) }
                }
            }
        }
    }
}

@Composable
fun PairingScreen(
    viewModel: MainViewModel,
    hostName: String,
    address: String,
    port: Int,
    onDone: () -> Unit
) {
    var pin by remember { mutableStateOf("") }
    var isPairing by remember { mutableStateOf(false) }
    var errorMsg by remember { mutableStateOf<String?>(null) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        PokedexScreenHeader(title = "Pair with $hostName", subtitle = "$address:$port")
        PokedexCard {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(
                    value = pin,
                    onValueChange = {
                        if (it.length <= 6 && it.all(Char::isDigit)) {
                            pin = it
                            errorMsg = null
                        }
                    },
                    label = { Text("6-Digit PIN from Host") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                errorMsg?.let {
                    Text(it, color = PokePalette.PokeRed, style = MaterialTheme.typography.bodySmall)
                }
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedButton(enabled = !isPairing, onClick = onDone) { Text("Cancel", maxLines = 1) }
                    Button(
                        enabled = pin.length == 6 && !isPairing,
                        onClick = {
                            isPairing = true
                            errorMsg = null
                            viewModel.pairWithHost(address, port, pin, hostName) { result ->
                                isPairing = false
                                result.onSuccess {
                                    onDone()
                                }.onFailure { err ->
                                    errorMsg = err.message ?: "Pairing failed"
                                }
                            }
                        }
                    ) {
                        Text(if (isPairing) "Pairing…" else "Verify & Save", maxLines = 1)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun RemoteViewScreen(
    viewModel: MainViewModel,
    onExit: () -> Unit
) {
    val settings by viewModel.settings.collectAsState()
    val context = LocalContext.current
    val activity = context as? Activity

    DisposableEffect(settings.showFpsBadge) {
        if (!settings.showFpsBadge) return@DisposableEffect onDispose {}
        var frameCount = 0
        var lastWindowNs = System.nanoTime()
        val choreographer = Choreographer.getInstance()
        val callback = object : Choreographer.FrameCallback {
            override fun doFrame(frameTimeNanos: Long) {
                frameCount++
                val elapsedNs = frameTimeNanos - lastWindowNs
                if (elapsedNs >= 500_000_000L) {
                    val liveFps = ((frameCount * 1_000_000_000.0) / elapsedNs).toInt().coerceAtLeast(1)
                    viewModel.updateLiveFps(liveFps)
                    frameCount = 0
                    lastWindowNs = frameTimeNanos
                }
                choreographer.postFrameCallback(this)
            }
        }
        choreographer.postFrameCallback(callback)
        onDispose {
            choreographer.removeFrameCallback(callback)
        }
    }

    DisposableEffect(settings.keepScreenOn, settings.immersiveFullscreen) {
        val prevOrientation = activity?.requestedOrientation
        activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        val window = activity?.window
        if (window != null) {
            if (settings.keepScreenOn) {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
            if (settings.immersiveFullscreen) {
                val controller = WindowCompat.getInsetsController(window, window.decorView)
                controller.systemBarsBehavior =
                    WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                controller.hide(WindowInsetsCompat.Type.systemBars())
            }
        }
        onDispose {
            if (prevOrientation != null) {
                activity?.requestedOrientation = prevOrientation
            } else {
                activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            }
            if (window != null) {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                WindowCompat.getInsetsController(window, window.decorView)
                    .show(WindowInsetsCompat.Type.systemBars())
            }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(
                Brush.radialGradient(
                    colors = listOf(PokePalette.HeaderBg, PokePalette.BgDeep)
                )
            )
    ) {
        PokeballBadge(
            modifier = Modifier.align(Alignment.Center),
            size = 240.dp,
            alpha = 0.07f
        )
        val controllerProfile by viewModel.controllerProfile.collectAsState()
        val pokemonProfile by viewModel.activePokemonProfile.collectAsState()
        val cheatCodes by viewModel.cheatCodes.collectAsState()
        val clipboard = LocalClipboardManager.current
        var showCheatDialog by remember { mutableStateOf(false) }
        var editLayoutMode by remember { mutableStateOf(false) }
        GamepadOverlay(
            profile = controllerProfile,
            macroEngine = viewModel.macroEngine,
            activeGameProfile = pokemonProfile,
            activeCheatCount = cheatCodes.count { it.active },
            editMode = editLayoutMode,
            onOpenCheats = { showCheatDialog = true },
            onPlacementMoved = viewModel::moveControlPlacement,
            onButtonMaskChanged = viewModel::sendButtonMask,
            onStickChanged = viewModel::sendStickAxes,
            onMouseMove = viewModel::sendMouseMove,
            onMouseClick = viewModel::sendMouseClick,
            onNdsTouch = viewModel::sendNdsTouch,
            onHaptic = { viewModel.triggerHaptic() }
        )

        if (editLayoutMode) {
            Button(
                onClick = { editLayoutMode = false },
                colors = ButtonDefaults.buttonColors(containerColor = PokePalette.PokeGold, contentColor = Color(0xFF1F1600)),
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(12.dp)
            ) {
                Text("Done Editing", fontWeight = FontWeight.Bold, maxLines = 1)
            }
        }

        val stats by viewModel.transportStats.collectAsState()
        val discoveredHosts by viewModel.hosts.collectAsState()
        var showDebugOverlay by remember { mutableStateOf(false) }
        var showRemoteSettings by remember { mutableStateOf(false) }

        if (!stats.hostAlive) {
            Row(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 12.dp)
                    .background(PokePalette.PokeRedBtn.copy(alpha = 0.92f), RoundedCornerShape(10.dp))
                    .border(1.dp, PokePalette.PokeGold.copy(alpha = 0.45f), RoundedCornerShape(10.dp))
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    "Host not responding — re-scan QR if host restarted",
                    color = Color.White,
                    style = MaterialTheme.typography.labelMedium
                )
            }
        } else if (stats.activeTransport == TransportType.BLUETOOTH) {
            Row(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 12.dp)
                    .background(Color(0xCC7B1FA2), RoundedCornerShape(10.dp))
                    .border(1.dp, Color.White.copy(alpha = 0.25f), RoundedCornerShape(10.dp))
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    "Bluetooth Input-Only Mode",
                    color = Color.White,
                    style = MaterialTheme.typography.labelMedium
                )
                if (discoveredHosts.any { it.transport == TransportType.WIFI }) {
                    Button(onClick = { viewModel.switchToWifiIfAvailable() }) {
                        Text("Switch to WiFi", maxLines = 1)
                    }
                }
            }
        }

        if (showDebugOverlay) {
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 12.dp)
                    .background(PokePalette.HeaderBg.copy(alpha = 0.90f), RoundedCornerShape(10.dp))
                    .border(1.dp, PokePalette.CardBorder, RoundedCornerShape(10.dp))
                    .padding(horizontal = 12.dp, vertical = 6.dp)
            ) {
                Text(
                    text = "Transport: ${stats.activeTransport.name} | WiFi RTT: ${"%.1f".format(stats.wifiRttMs)}ms | BT RTT: ${"%.1f".format(stats.btRttMs)}ms",
                    color = PokePalette.PokeEmeraldBright,
                    style = MaterialTheme.typography.labelSmall
                )
                Text(
                    text = "Input Latency: ${"%.1f".format(stats.inputLatencyMs)}ms | Loss: ${"%.1f".format(stats.packetLossPct)}%",
                    color = PokePalette.PokeEmeraldBright,
                    style = MaterialTheme.typography.labelSmall
                )
            }
        }

        Row(
            modifier = Modifier
                .align(Alignment.TopEnd)
                .padding(12.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (settings.showFpsBadge) {
                Text(
                    text = "${stats.fps} FPS",
                    color = PokePalette.PokeEmeraldBright,
                    style = MaterialTheme.typography.labelMedium,
                    modifier = Modifier
                        .background(PokePalette.HeaderBg.copy(alpha = 0.88f), RoundedCornerShape(50))
                        .border(1.dp, PokePalette.CardBorder, RoundedCornerShape(50))
                        .padding(horizontal = 10.dp, vertical = 6.dp)
                )
            }
            IconButton(
                onClick = { showRemoteSettings = true },
                modifier = Modifier
                    .clip(CircleShape)
                    .background(PokePalette.HeaderBg.copy(alpha = 0.85f))
                    .border(1.dp, PokePalette.CardBorder, CircleShape)
            ) {
                Icon(
                    imageVector = Icons.Default.Settings,
                    contentDescription = "Remote Settings",
                    tint = PokePalette.TextPrimary
                )
            }
            OutlinedButton(
                onClick = { showDebugOverlay = !showDebugOverlay },
                border = BorderStroke(1.dp, PokePalette.CardBorder)
            ) {
                Text(if (showDebugOverlay) "Hide Stats" else "Stats", maxLines = 1, color = PokePalette.TextPrimary)
            }
            Button(
                onClick = {
                    viewModel.disconnect()
                    onExit()
                },
                colors = ButtonDefaults.buttonColors(containerColor = PokePalette.PokeRedBtn, contentColor = Color.White)
            ) {
                Text("Exit", maxLines = 1)
            }
        }

        if (showCheatDialog) {
            var cheatName by remember { mutableStateOf("") }
            var cheatValue by remember { mutableStateOf("") }
            var cheatTab by remember { mutableStateOf(0) } // 0 = Saved, 1 = Add
            Dialog(
                onDismissRequest = { showCheatDialog = false },
                properties = DialogProperties(usePlatformDefaultWidth = false)
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth(0.92f)
                        .fillMaxHeight(0.88f)
                        .background(PokePalette.CardSurface, RoundedCornerShape(16.dp))
                        .border(1.dp, PokePalette.CardBorder, RoundedCornerShape(16.dp))
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    // Header + Tab Switcher
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            PokeballBadge(size = 20.dp)
                            Text(
                                text = "Cheat Codes",
                                style = MaterialTheme.typography.titleMedium,
                                color = PokePalette.PokeGold,
                                fontWeight = FontWeight.Bold
                            )
                            FilterChip(
                                selected = cheatTab == 0,
                                onClick = { cheatTab = 0 },
                                label = { Text("Saved (${cheatCodes.size} • ${cheatCodes.count { it.active }} on)", maxLines = 1) }
                            )
                            FilterChip(
                                selected = cheatTab == 1,
                                onClick = { cheatTab = 1 },
                                label = { Text("+ Add New", maxLines = 1) }
                            )
                            FilterChip(
                                selected = cheatTab == 2,
                                onClick = { cheatTab = 2 },
                                label = { Text("NX Guide", maxLines = 1) }
                            )
                        }
                        Button(
                            onClick = { showCheatDialog = false },
                            colors = ButtonDefaults.buttonColors(
                                containerColor = PokePalette.PokeRedBtn,
                                contentColor = Color.White
                            )
                        ) {
                            Text("Done", maxLines = 1)
                        }
                    }

                    if (cheatTab == 0) {
                        // Full-width Saved Cheats Page
                        if (cheatCodes.isEmpty()) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .weight(1f)
                                    .background(PokePalette.CardInset, RoundedCornerShape(12.dp)),
                                contentAlignment = Alignment.Center
                            ) {
                                Text(
                                    text = "No saved cheats yet — tap + Add New",
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = PokePalette.TextMuted
                                )
                            }
                        } else {
                            LazyColumn(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .weight(1f),
                                verticalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                items(cheatCodes, key = { it.id }) { cheat ->
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .background(PokePalette.CardInset, RoundedCornerShape(10.dp))
                                            .border(
                                                1.dp,
                                                if (cheat.active) PokePalette.PokeEmerald else PokePalette.CardBorder,
                                                RoundedCornerShape(10.dp)
                                            )
                                            .padding(horizontal = 12.dp, vertical = 8.dp),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Column(
                                            modifier = Modifier.weight(1f),
                                            verticalArrangement = Arrangement.spacedBy(2.dp)
                                        ) {
                                            Row(
                                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                                verticalAlignment = Alignment.CenterVertically
                                            ) {
                                                Text(
                                                    text = cheat.name,
                                                    style = MaterialTheme.typography.bodyMedium,
                                                    fontWeight = FontWeight.Bold,
                                                    color = PokePalette.TextPrimary,
                                                    maxLines = 1
                                                )
                                                Text(
                                                    text = if (cheat.active) "ENABLED" else "OFF",
                                                    style = MaterialTheme.typography.labelSmall,
                                                    fontWeight = FontWeight.Bold,
                                                    color = if (cheat.active) PokePalette.PokeEmeraldBright else PokePalette.TextMuted
                                                )
                                            }
                                            Text(
                                                text = cheat.code,
                                                style = MaterialTheme.typography.bodySmall,
                                                color = if (cheat.active) PokePalette.PokeEmeraldBright else PokePalette.TextMuted,
                                                maxLines = 1
                                            )
                                        }
                                        Spacer(Modifier.width(10.dp))
                                        Row(
                                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                                            verticalAlignment = Alignment.CenterVertically
                                        ) {
                                            OutlinedButton(onClick = { clipboard.setText(AnnotatedString(cheat.code)) }) {
                                                Text("Copy", maxLines = 1)
                                            }
                                            OutlinedButton(onClick = { viewModel.removeCheatCode(cheat.id) }) {
                                                Text("Del", maxLines = 1)
                                            }
                                            Switch(
                                                checked = cheat.active,
                                                onCheckedChange = { viewModel.toggleCheatCode(cheat.id) }
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    } else if (cheatTab == 1) {
                        // Add Cheat Page
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f)
                                .background(PokePalette.CardInset, RoundedCornerShape(12.dp))
                                .border(1.dp, PokePalette.CardBorder, RoundedCornerShape(12.dp))
                                .padding(14.dp)
                                .verticalScroll(rememberScrollState()),
                            verticalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            OutlinedTextField(
                                value = cheatName,
                                onValueChange = { cheatName = it },
                                label = { Text("Cheat Name (e.g. Rare Candy)", maxLines = 1) },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth()
                            )
                            OutlinedTextField(
                                value = cheatValue,
                                onValueChange = { cheatValue = it },
                                label = { Text("Cheat Code / Value", maxLines = 1) },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth()
                            )
                            Button(
                                enabled = cheatName.isNotBlank() && cheatValue.isNotBlank(),
                                onClick = {
                                    viewModel.addCheatCode(cheatName, cheatValue)
                                    cheatName = ""
                                    cheatValue = ""
                                    cheatTab = 0
                                },
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = PokePalette.PokeRedBtn,
                                    contentColor = Color.White
                                ),
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Text("Add & Activate", maxLines = 1)
                            }
                        }
                    } else {
                        // NX Setup Guide Page
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f)
                                .background(PokePalette.CardInset, RoundedCornerShape(12.dp))
                                .border(1.dp, PokePalette.CardBorder, RoundedCornerShape(12.dp))
                                .padding(14.dp)
                                .verticalScroll(rememberScrollState()),
                            verticalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            Text(
                                text = "How to Enable Cheats in NX (Switch Emulator)",
                                style = MaterialTheme.typography.titleSmall,
                                color = PokePalette.PokeGold,
                                fontWeight = FontWeight.Bold
                            )
                            Text(
                                text = "PokePad is a wireless gamepad/mouse remote — it cannot patch emulator RAM directly. NX loads Atmosphere .txt cheats from your Mods folder:",
                                style = MaterialTheme.typography.bodySmall,
                                color = PokePalette.TextMuted
                            )
                            Text(
                                text = "1. Violet Title ID: 01008F6008C5E000  |  Build ID (v3.0.1/4.0.0): 709BFD6611529864\n" +
                                    "2. In NX: Right-click Pokemon Violet -> Manage Cheats (or Open Mods Dir)\n" +
                                    "3. Put cheats in: 01008F6008C5E000/cheats/709BFD6611529864.txt\n" +
                                    "4. Match hex codes to your exact game patch, then check the cheat box in NX.",
                                style = MaterialTheme.typography.bodySmall,
                                color = PokePalette.TextPrimary
                            )
                            Button(
                                onClick = {
                                    val txt = cheatCodes
                                        .filter { it.active }
                                        .joinToString("\n\n") { "[${it.name}]\n${it.code}" }
                                        .ifBlank { "[No active cheats]\nEnable a cheat first." }
                                    clipboard.setText(AnnotatedString(txt))
                                },
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = PokePalette.PokeRedBtn,
                                    contentColor = Color.White
                                )
                            ) {
                                Text("Copy Active as NX .txt", maxLines = 1)
                            }
                        }
                    }
                }
            }
        }

        if (showRemoteSettings) {
            AlertDialog(
                onDismissRequest = { showRemoteSettings = false },
                containerColor = PokePalette.CardSurface,
                title = {
                    Text(
                        "Remote Settings",
                        color = PokePalette.PokeGold,
                        fontWeight = FontWeight.Bold
                    )
                },
                text = {
                    Column(
                        modifier = Modifier.verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Disable vibration")
                            Switch(
                                checked = settings.vibrationDisabled,
                                onCheckedChange = viewModel::setVibrationDisabled
                            )
                        }
                        if (!settings.vibrationDisabled) {
                            Text("Vibration strength: ${(settings.hapticStrength * 100).toInt()}%")
                            Slider(
                                value = settings.hapticStrength,
                                onValueChange = viewModel::setHapticStrength,
                                valueRange = 0f..1f
                            )
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Keep screen on")
                            Switch(
                                checked = settings.keepScreenOn,
                                onCheckedChange = viewModel::setKeepScreenOn
                            )
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Show FPS on remote")
                            Switch(
                                checked = settings.showFpsBadge,
                                onCheckedChange = viewModel::setShowFpsBadge
                            )
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Edit button layout")
                            Switch(
                                checked = editLayoutMode,
                                onCheckedChange = {
                                    editLayoutMode = it
                                    if (it) showRemoteSettings = false
                                }
                            )
                        }
                        OutlinedButton(
                            onClick = { viewModel.resetLayout() },
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text("Reset Default Layout", maxLines = 1)
                        }
                        Text("Game Profile", style = MaterialTheme.typography.titleSmall)
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp)
                        ) {
                            PokemonProfileCatalog.allProfiles.forEach { gp ->
                                FilterChip(
                                    selected = pokemonProfile?.id == gp.id,
                                    onClick = { viewModel.selectPokemonGame(gp.title) },
                                    label = { Text(gp.title, maxLines = 1) }
                                )
                            }
                        }
                    }
                },
                confirmButton = {
                    Button(onClick = { showRemoteSettings = false }) { Text("Done", maxLines = 1) }
                }
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SettingsScreen(viewModel: MainViewModel) {
    val settings by viewModel.settings.collectAsState()
    val profile by viewModel.controllerProfile.collectAsState()
    val activeProfile by viewModel.activePokemonProfile.collectAsState()
    var selectedControl by remember { mutableStateOf<ControlElementId?>(null) }

    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        val isLandscape = maxWidth > maxHeight
        Column(
            modifier = Modifier
                .fillMaxSize()
                .then(if (isLandscape) Modifier.widthIn(max = 760.dp) else Modifier)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            PokedexScreenHeader(
                title = "Settings & Controls",
                subtitle = activeProfile?.title ?: "Controller & Profile"
            )

            PokedexCard {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        "Haptics & Display",
                        style = MaterialTheme.typography.titleSmall,
                        color = PokePalette.PokeGold,
                        fontWeight = FontWeight.SemiBold
                    )
                    // Haptics & Screen
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Disable vibration")
                        Switch(checked = settings.vibrationDisabled, onCheckedChange = viewModel::setVibrationDisabled)
                    }
                    if (!settings.vibrationDisabled) {
                        Text("Vibration strength: ${(settings.hapticStrength * 100).toInt()}%")
                        Slider(
                            value = settings.hapticStrength,
                            onValueChange = { viewModel.setHapticStrength(it) },
                            valueRange = 0f..1f
                        )
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Keep screen always on")
                        Switch(checked = settings.keepScreenOn, onCheckedChange = viewModel::setKeepScreenOn)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Immersive fullscreen mode")
                        Switch(checked = settings.immersiveFullscreen, onCheckedChange = viewModel::setImmersiveFullscreen)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Show FPS on remote")
                        Switch(checked = settings.showFpsBadge, onCheckedChange = viewModel::setShowFpsBadge)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Auto-reconnect to last host")
                        Switch(checked = settings.autoReconnect, onCheckedChange = viewModel::setAutoReconnect)
                    }
                }
            }

            PokedexCard {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    // Controller Layout & Pokemon Profile (merged from Controls tab)
                    Text(
                        "Console Layout",
                        style = MaterialTheme.typography.titleSmall,
                        color = PokePalette.PokeGold,
                        fontWeight = FontWeight.SemiBold
                    )
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        val shortNames = mapOf(
                            ConsoleLayoutType.GB_GBC to "GB / GBC",
                            ConsoleLayoutType.GBA to "GBA",
                            ConsoleLayoutType.NDS to "NDS / 3DS",
                            ConsoleLayoutType.SWITCH to "Switch"
                        )
                        ConsoleLayoutType.entries.forEach { layout ->
                            FilterChip(
                                selected = profile.consoleType == layout,
                                onClick = { viewModel.setConsoleLayout(layout) },
                                label = { Text(shortNames[layout] ?: layout.name, maxLines = 1) }
                            )
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Left-handed mode")
                        Switch(checked = profile.leftHanded, onCheckedChange = viewModel::setLeftHanded)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Mirrored layout")
                        Switch(checked = profile.mirrored, onCheckedChange = viewModel::setMirrored)
                    }

                    Text("Stick / D-Pad Dead Zone: ${(profile.deadZone * 100).toInt()}%")
                    Slider(
                        value = profile.deadZone,
                        onValueChange = viewModel::setDeadZone,
                        valueRange = 0.05f..0.40f
                    )

                    Text(
                        "Pokemon Game Profile",
                        style = MaterialTheme.typography.titleSmall,
                        color = PokePalette.PokeGold,
                        fontWeight = FontWeight.SemiBold
                    )
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        PokemonProfileCatalog.allProfiles.forEach { gp ->
                            FilterChip(
                                selected = activeProfile?.id == gp.id,
                                onClick = { viewModel.selectPokemonGame(gp.title) },
                                label = { Text(gp.title, maxLines = 1) }
                            )
                        }
                    }
                }
            }

            Text(
                "Drag Controls to Customize",
                style = MaterialTheme.typography.titleSmall,
                color = PokePalette.PokeGold,
                fontWeight = FontWeight.SemiBold
            )
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(220.dp)
                    .background(PokePalette.CardInset, RoundedCornerShape(14.dp))
                    .border(1.dp, PokePalette.CardBorder, RoundedCornerShape(14.dp))
            ) {
                PokeballBadge(
                    modifier = Modifier.align(Alignment.Center),
                    size = 130.dp,
                    alpha = 0.07f
                )
                GamepadOverlay(
                    profile = profile,
                    macroEngine = viewModel.macroEngine,
                    activeGameProfile = activeProfile,
                    editMode = true,
                    onPlacementMoved = viewModel::moveControlPlacement,
                    onControlSelected = { selectedControl = it }
                )
            }

            selectedControl?.let { id ->
                val current = profile.placements.firstOrNull { it.id == id }
                if (current != null) {
                    Text("Editing ${id.label} (Scale: ${"%.1f".format(current.scale)}, Opacity: ${(current.opacity * 100).toInt()}%)")
                    Slider(
                        value = current.scale,
                        onValueChange = { viewModel.updateControlScaleAndOpacity(id, it, current.opacity) },
                        valueRange = 0.6f..1.6f
                    )
                    Slider(
                        value = current.opacity,
                        onValueChange = { viewModel.updateControlScaleAndOpacity(id, current.scale, it) },
                        valueRange = 0.2f..1.0f
                    )
                }
            }
        }
    }
}

@Composable
fun AboutScreen(onOpenTroubleshooting: () -> Unit = {}) {
    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        val isLandscape = maxWidth > maxHeight
        Column(
            modifier = Modifier
                .fillMaxSize()
                .then(if (isLandscape) Modifier.widthIn(max = 760.dp) else Modifier)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            PokedexScreenHeader(
                title = "About PokePad Remote",
                subtitle = "Version 0.1.0 • Local WiFi + Bluetooth Controller"
            )
            PokedexCard {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        "Privacy & Security",
                        style = MaterialTheme.typography.titleSmall,
                        color = PokePalette.PokeEmerald,
                        fontWeight = FontWeight.SemiBold
                    )
                    Text(
                        "Zero analytics, zero cloud servers, zero accounts. All pairing and input traffic is encrypted with ChaCha20-Poly1305 and stays strictly on your local network or direct Bluetooth link.",
                        style = MaterialTheme.typography.bodySmall
                    )
                }
            }
            PokedexCard {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        "Legal Notice",
                        style = MaterialTheme.typography.titleSmall,
                        color = PokePalette.PokeGold,
                        fontWeight = FontWeight.SemiBold
                    )
                    Text(
                        "PokePad Remote is a remote-control tool only. It does not include, bundle, or link to any emulators, ROMs, BIOS files, or Nintendo/Pokemon assets.",
                        style = MaterialTheme.typography.bodySmall,
                        color = PokePalette.TextMuted
                    )
                }
            }
            Button(onClick = onOpenTroubleshooting) {
                Text(stringResource(R.string.trouble_title), maxLines = 1)
            }
        }
    }
}

@Composable
fun TroubleshootingScreen(onBack: () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(modifier = Modifier.weight(1f)) {
                PokedexScreenHeader(title = stringResource(R.string.trouble_title), subtitle = "Pokédex Diagnostics")
            }
            Spacer(Modifier.width(8.dp))
            OutlinedButton(onClick = onBack) { Text("Back", maxLines = 1) }
        }
        TroubleCard(stringResource(R.string.trouble_cant_find_mac_q), stringResource(R.string.trouble_cant_find_mac_a))
        TroubleCard(stringResource(R.string.trouble_video_laggy_q), stringResource(R.string.trouble_video_laggy_a))
        TroubleCard(stringResource(R.string.trouble_buttons_q), stringResource(R.string.trouble_buttons_a))
    }
}

@Composable
private fun TroubleCard(question: String, answer: String) {
    PokedexCard {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(question, style = MaterialTheme.typography.titleSmall, color = PokePalette.PokeGold)
            Text(answer, style = MaterialTheme.typography.bodySmall, color = PokePalette.TextMuted)
        }
    }
}

@Composable
private fun PokedexScreenHeader(
    title: String,
    subtitle: String? = null,
    connected: Boolean = false
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(PokePalette.HeaderBg, RoundedCornerShape(14.dp))
            .border(1.dp, PokePalette.CardBorder, RoundedCornerShape(14.dp))
            .padding(horizontal = 14.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Row(
            modifier = Modifier.weight(1f),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            PokeballBadge(size = 34.dp)
            Column {
                Text(
                    text = title,
                    style = MaterialTheme.typography.titleLarge,
                    color = PokePalette.TextPrimary,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1
                )
                if (subtitle != null) {
                    Text(
                        text = subtitle,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (connected) PokePalette.PokeEmerald else PokePalette.TextMuted,
                        maxLines = 1
                    )
                }
            }
        }
        Spacer(Modifier.width(8.dp))
        PokedexHeaderDots(connected = connected)
    }
}

@Composable
private fun PokedexCard(
    modifier: Modifier = Modifier,
    borderColor: Color = PokePalette.CardBorder,
    content: @Composable ColumnScope.() -> Unit
) {
    Card(
        modifier = modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
        colors = CardDefaults.cardColors(containerColor = PokePalette.CardSurface),
        border = BorderStroke(1.dp, borderColor),
        content = content
    )
}
