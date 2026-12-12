package com.pokepad.remote.ui

import android.app.Activity
import android.content.pm.ActivityInfo
import android.os.Build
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
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.SportsEsports
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.pokepad.remote.R
import com.pokepad.remote.data.RemoteTheme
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
import com.pokepad.remote.ui.theme.RayquazaPalette
import com.pokepad.remote.update.UpdateState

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
    val savedHosts by viewModel.trustedHosts.collectAsState()
    val connError by viewModel.connectionError.collectAsState()
    val localWifiIp by viewModel.localWifiIp.collectAsState()
    val connState by viewModel.connectionState.collectAsState()
    val settings by viewModel.settings.collectAsState()
    val updateState by viewModel.updateState.collectAsState()
    var manualIp by remember { mutableStateOf("") }
    var manualPort by remember { mutableStateOf("47890") }
    var showOnboarding by remember { mutableStateOf(savedHosts.isEmpty()) }

    LaunchedEffect(hosts, settings.autoReconnect) {
        viewModel.attemptAutoReconnect()
    }

    DisposableEffect(Unit) {
        viewModel.startDiscovery()
        onDispose { viewModel.stopDiscovery() }
    }

    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        val wide = maxWidth >= 600.dp

        if (wide) {
            Row(
                modifier = Modifier
                    .widthIn(max = 960.dp)
                    .fillMaxSize()
                    .padding(16.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                Column(
                    modifier = Modifier
                        .weight(0.42f)
                        .fillMaxHeight()
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    HomePrimaryColumn(
                        appName = stringResource(R.string.app_name),
                        connState = connState,
                        connError = connError,
                        showOnboarding = showOnboarding,
                        savedHosts = savedHosts,
                        onOpenQrScanner = onOpenQrScanner,
                        onOpenHelp = onOpenHelp,
                        onOpenRemote = onOpenRemote,
                        onDismissError = viewModel::clearConnectionError,
                        onDismissOnboarding = { showOnboarding = false },
                        onForgetHost = viewModel::forgetTrustedHost,
                        onConnectHost = { host ->
                            viewModel.connectToHost(host)
                            onOpenRemote()
                        }
                    )
                    UpdateAvailableBannerCard(
                        updateState = updateState,
                        onInstall = viewModel::installUpdate
                    )
                }

                LazyColumn(
                    modifier = Modifier
                        .weight(0.58f)
                        .fillMaxHeight(),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    item {
                        WifiDevicesHeader(
                            localWifiIp = localWifiIp,
                            onRefresh = viewModel::refreshWifiDevices
                        )
                    }
                    items(hosts, key = { it.id }) { host ->
                        DiscoveredHostCard(
                            host = host,
                            onPair = { onPairHost(host) },
                            onPlay = {
                                viewModel.connectToHost(host)
                                onOpenRemote()
                            }
                        )
                    }
                    if (hosts.isEmpty()) {
                        item {
                            Text(
                                "Scanning local Wi-Fi…",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                    item {
                        ManualPairRow(
                            manualIp = manualIp,
                            manualPort = manualPort,
                            onIpChange = { manualIp = it },
                            onPortChange = { manualPort = it },
                            onPair = {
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
                        )
                    }
                }
            }
        } else {
            LazyColumn(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                item {
                    HomePrimaryHeaderAndActions(
                        appName = stringResource(R.string.app_name),
                        connState = connState,
                        connError = connError,
                        onOpenQrScanner = onOpenQrScanner,
                        onOpenHelp = onOpenHelp,
                        onOpenRemote = onOpenRemote,
                        onDismissError = viewModel::clearConnectionError
                    )
                }
                if (updateState is UpdateState.Available || updateState is UpdateState.Downloading) {
                    item {
                        UpdateAvailableBannerCard(
                            updateState = updateState,
                            onInstall = viewModel::installUpdate
                        )
                    }
                }
                if (showOnboarding) {
                    item {
                        OnboardingCard(onDismiss = { showOnboarding = false })
                    }
                }
                if (savedHosts.isNotEmpty()) {
                    item {
                        Text("Paired hosts", style = MaterialTheme.typography.titleMedium)
                    }
                    items(savedHosts, key = { "saved:${it.id}" }) { saved ->
                        val host = DiscoveredHost(saved.id, saved.name, saved.address, saved.port, TransportType.WIFI)
                        SavedHostCard(
                            name = saved.name,
                            address = saved.address,
                            port = saved.port,
                            onForget = { viewModel.forgetTrustedHost(saved.id) },
                            onPlay = {
                                viewModel.connectToHost(host)
                                onOpenRemote()
                            }
                        )
                    }
                }
                item {
                    WifiDevicesHeader(
                        localWifiIp = localWifiIp,
                        onRefresh = viewModel::refreshWifiDevices
                    )
                }
                items(hosts, key = { it.id }) { host ->
                    DiscoveredHostCard(
                        host = host,
                        onPair = { onPairHost(host) },
                        onPlay = {
                            viewModel.connectToHost(host)
                            onOpenRemote()
                        }
                    )
                }
                if (hosts.isEmpty()) {
                    item {
                        Text(
                            "Scanning local Wi-Fi…",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
                item {
                    ManualPairRow(
                        manualIp = manualIp,
                        manualPort = manualPort,
                        onIpChange = { manualIp = it },
                        onPortChange = { manualPort = it },
                        onPair = {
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
                    )
                }
            }
        }
    }
}

@Composable
private fun HomePrimaryColumn(
    appName: String,
    connState: ConnectionState,
    connError: String?,
    showOnboarding: Boolean,
    savedHosts: List<com.pokepad.remote.security.TrustedHost>,
    onOpenQrScanner: () -> Unit,
    onOpenHelp: () -> Unit,
    onOpenRemote: () -> Unit,
    onDismissError: () -> Unit,
    onDismissOnboarding: () -> Unit,
    onForgetHost: (String) -> Unit,
    onConnectHost: (DiscoveredHost) -> Unit
) {
    HomePrimaryHeaderAndActions(
        appName = appName,
        connState = connState,
        connError = connError,
        onOpenQrScanner = onOpenQrScanner,
        onOpenHelp = onOpenHelp,
        onOpenRemote = onOpenRemote,
        onDismissError = onDismissError
    )
    if (showOnboarding) {
        OnboardingCard(onDismiss = onDismissOnboarding)
    }
    if (savedHosts.isNotEmpty()) {
        Text("Paired hosts", style = MaterialTheme.typography.titleMedium)
        savedHosts.forEach { saved ->
            SavedHostCard(
                name = saved.name,
                address = saved.address,
                port = saved.port,
                onForget = { onForgetHost(saved.id) },
                onPlay = {
                    onConnectHost(DiscoveredHost(saved.id, saved.name, saved.address, saved.port, TransportType.WIFI))
                }
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun HomePrimaryHeaderAndActions(
    appName: String,
    connState: ConnectionState,
    connError: String?,
    onOpenQrScanner: () -> Unit,
    onOpenHelp: () -> Unit,
    onOpenRemote: () -> Unit,
    onDismissError: () -> Unit
) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        PokePadHeader(
            title = appName,
            statusText = when (connState) {
                ConnectionState.CONNECTED -> "Connected"
                ConnectionState.CONNECTING -> "Connecting"
                ConnectionState.RECONNECTING -> "Reconnecting"
                ConnectionState.DISCONNECTED -> null
            },
            connected = connState == ConnectionState.CONNECTED
        )
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Button(onClick = onOpenQrScanner) {
                Icon(
                    imageVector = Icons.Rounded.QrCodeScanner,
                    contentDescription = null,
                    modifier = Modifier.size(18.dp)
                )
                Spacer(Modifier.width(6.dp))
                Text("Scan QR", maxLines = 1)
            }
            FilledTonalButton(onClick = onOpenHelp) { Text("Help", maxLines = 1) }
            if (connState == ConnectionState.CONNECTED) {
                Button(
                    onClick = onOpenRemote,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = MaterialTheme.colorScheme.tertiary,
                        contentColor = MaterialTheme.colorScheme.onTertiary
                    )
                ) {
                    Icon(
                        imageVector = Icons.Rounded.SportsEsports,
                        contentDescription = "Remote mode",
                        modifier = Modifier.size(18.dp)
                    )
                    Spacer(Modifier.width(6.dp))
                    Text("Remote", maxLines = 1)
                }
            }
        }
        if (connError != null) {
            Surface(
                color = MaterialTheme.colorScheme.errorContainer,
                shape = MaterialTheme.shapes.medium,
                modifier = Modifier.fillMaxWidth()
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = connError,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onErrorContainer,
                        modifier = Modifier.weight(1f)
                    )
                    Spacer(Modifier.width(8.dp))
                    OutlinedButton(onClick = onDismissError) {
                        Text("Dismiss", maxLines = 1)
                    }
                }
            }
        }
        if (connState == ConnectionState.CONNECTING || connState == ConnectionState.RECONNECTING) {
            Surface(
                color = MaterialTheme.colorScheme.surfaceContainer,
                shape = MaterialTheme.shapes.medium,
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Text(
                        text = if (connState == ConnectionState.CONNECTING) "Connecting…" else "Reconnecting…",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    LinearProgressIndicator(
                        modifier = Modifier.fillMaxWidth(),
                        color = MaterialTheme.colorScheme.primary,
                        trackColor = MaterialTheme.colorScheme.surfaceContainerHighest
                    )
                }
            }
        }
    }
}

@Composable
private fun OnboardingCard(onDismiss: () -> Unit) {
    SectionCard {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.onboarding_title), style = MaterialTheme.typography.titleSmall)
            Text(
                stringResource(R.string.onboarding_body),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            OutlinedButton(onClick = onDismiss) { Text("Got it", maxLines = 1) }
        }
    }
}

@Composable
private fun UpdateAvailableBannerCard(
    updateState: UpdateState,
    onInstall: (String) -> Unit
) {
    when (updateState) {
        is UpdateState.Available -> {
            SectionCard {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(12.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("Update available", style = MaterialTheme.typography.titleSmall)
                        Text(
                            updateState.label,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.primary
                        )
                    }
                    Spacer(Modifier.width(8.dp))
                    Button(onClick = { onInstall(updateState.downloadUrl) }) {
                        Text("Install", maxLines = 1)
                    }
                }
            }
        }
        is UpdateState.Downloading -> {
            SectionCard {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Text(
                        "Downloading update (${(updateState.progress * 100).toInt()}%)…",
                        style = MaterialTheme.typography.bodySmall
                    )
                    LinearProgressIndicator(
                        progress = { updateState.progress },
                        modifier = Modifier.fillMaxWidth()
                    )
                }
            }
        }
        else -> Unit
    }
}

@Composable
private fun SavedHostCard(
    name: String,
    address: String,
    port: Int,
    onForget: () -> Unit,
    onPlay: () -> Unit
) {
    SectionCard {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(12.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(name, style = MaterialTheme.typography.titleSmall, maxLines = 1)
                Text(
                    "$address:$port",
                    style = MaterialTheme.typography.bodySmall,
                    color = PokePalette.PokeEmerald,
                    maxLines = 1
                )
            }
            Spacer(Modifier.width(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = onForget) { Text("Forget", maxLines = 1) }
                Button(onClick = onPlay) { Text("Play", maxLines = 1) }
            }
        }
    }
}

@Composable
private fun WifiDevicesHeader(localWifiIp: String?, onRefresh: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text("Wi-Fi devices", style = MaterialTheme.typography.titleMedium)
            localWifiIp?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
        Spacer(Modifier.width(8.dp))
        OutlinedButton(onClick = onRefresh) {
            Text("Refresh", maxLines = 1)
        }
    }
}

@Composable
private fun DiscoveredHostCard(
    host: DiscoveredHost,
    onPair: () -> Unit,
    onPlay: () -> Unit
) {
    SectionCard {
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
                    "${host.address}${if (host.port > 0) ":${host.port}" else ""}",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1
                )
            }
            Spacer(Modifier.width(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = onPair) { Text("Pair", maxLines = 1) }
                Button(onClick = onPlay) { Text("Play", maxLines = 1) }
            }
        }
    }
}

@Composable
private fun ManualPairRow(
    manualIp: String,
    manualPort: String,
    onIpChange: (String) -> Unit,
    onPortChange: (String) -> Unit,
    onPair: () -> Unit
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        OutlinedTextField(
            value = manualIp,
            onValueChange = onIpChange,
            label = { Text("Host IP", maxLines = 1) },
            modifier = Modifier.weight(1f),
            singleLine = true
        )
        OutlinedTextField(
            value = manualPort,
            onValueChange = onPortChange,
            label = { Text("Port", maxLines = 1) },
            modifier = Modifier.width(88.dp),
            singleLine = true
        )
        Button(
            enabled = QrPairingParser.isValidIpOrHost(manualIp),
            onClick = onPair
        ) { Text("Pair", maxLines = 1) }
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

    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(
            modifier = Modifier
                .widthIn(max = 480.dp)
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            PokePadHeader(title = "Pair with $hostName", statusText = "$address:$port")
            SectionCard {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedTextField(
                        value = pin,
                        onValueChange = {
                            if (it.length <= 6 && it.all(Char::isDigit)) {
                                pin = it
                                errorMsg = null
                            }
                        },
                        label = { Text("6-digit PIN") },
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
                            Text(if (isPairing) "Pairing…" else "Verify", maxLines = 1)
                        }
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

    val isRayquaza = settings.remoteTheme == RemoteTheme.RAYQUAZA
    val remoteBg = if (isRayquaza) RayquazaPalette.BgDeep else PokePalette.BgDeep
    val hudBg = if (isRayquaza) RayquazaPalette.HeaderBg else PokePalette.HeaderBg
    val hudBorder = if (isRayquaza) RayquazaPalette.CardBorder else PokePalette.CardBorder
    val hudText = if (isRayquaza) RayquazaPalette.TextPrimary else PokePalette.TextPrimary
    val fpsColor = if (isRayquaza) RayquazaPalette.GoldRing else PokePalette.PokeEmeraldBright
    val exitBg = if (isRayquaza) RayquazaPalette.CrimsonFin else PokePalette.PokeRedBtn

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(remoteBg)
    ) {
        val controllerProfile by viewModel.controllerProfile.collectAsState()
        val pokemonProfile by viewModel.activePokemonProfile.collectAsState()
        val savedPresets by viewModel.savedPresets.collectAsState()
        var editLayoutMode by remember { mutableStateOf(false) }
        var showSavePresetDialog by remember { mutableStateOf(false) }
        var presetNameInput by remember { mutableStateOf("") }
        GamepadOverlay(
            profile = controllerProfile,
            macroEngine = viewModel.macroEngine,
            activeGameProfile = pokemonProfile,
            remoteTheme = settings.remoteTheme,
            editMode = editLayoutMode,
            onPlacementMoved = viewModel::moveControlPlacement,
            onButtonMaskChanged = viewModel::sendButtonMask,
            onStickChanged = viewModel::sendStickAxes,
            onMouseMove = viewModel::sendMouseMove,
            onMouseClick = viewModel::sendMouseClick,
            onNdsTouch = viewModel::sendNdsTouch,
            onHaptic = { viewModel.triggerHaptic() }
        )

        val stats by viewModel.transportStats.collectAsState()
        var showDebugOverlay by remember { mutableStateOf(false) }
        var showRemoteSettings by remember { mutableStateOf(false) }
        var confirmResetLayout by remember { mutableStateOf(false) }

        if (editLayoutMode) {
            Row(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(12.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Button(
                    onClick = { editLayoutMode = false },
                    colors = ButtonDefaults.buttonColors(containerColor = fpsColor, contentColor = Color(0xFF0A1B14))
                ) {
                    Text("Done", fontWeight = FontWeight.Bold, maxLines = 1)
                }
                OutlinedButton(
                    onClick = { showSavePresetDialog = true },
                    border = BorderStroke(1.dp, hudBorder)
                ) {
                    Text("Save preset", maxLines = 1, color = hudText)
                }
                OutlinedButton(
                    onClick = { confirmResetLayout = true },
                    border = BorderStroke(1.dp, exitBg.copy(alpha = 0.7f))
                ) {
                    Text("Reset", maxLines = 1, color = hudText)
                }
            }
        }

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
        }

        if (showDebugOverlay) {
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 12.dp)
                    .background(hudBg.copy(alpha = 0.90f), RoundedCornerShape(10.dp))
                    .border(1.dp, hudBorder, RoundedCornerShape(10.dp))
                    .padding(horizontal = 12.dp, vertical = 6.dp)
            ) {
                Text(
                    text = "Transport: Wi-Fi UDP | RTT: ${"%.1f".format(stats.wifiRttMs)} ms",
                    color = fpsColor,
                    style = MaterialTheme.typography.labelSmall
                )
                Text(
                    text = "Display: ${stats.fps} FPS | Link: ${if (stats.hostAlive) "Live" else "Lost"}",
                    color = hudText,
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
                    color = fpsColor,
                    style = MaterialTheme.typography.labelMedium,
                    modifier = Modifier
                        .background(hudBg.copy(alpha = 0.88f), RoundedCornerShape(50))
                        .border(1.dp, hudBorder, RoundedCornerShape(50))
                        .padding(horizontal = 10.dp, vertical = 6.dp)
                )
            }
            IconButton(
                onClick = { showRemoteSettings = true },
                modifier = Modifier
                    .clip(CircleShape)
                    .background(hudBg.copy(alpha = 0.85f))
                    .border(1.dp, hudBorder, CircleShape)
            ) {
                Icon(
                    imageVector = Icons.Default.Settings,
                    contentDescription = "Remote Settings",
                    tint = hudText
                )
            }
            OutlinedButton(
                onClick = { showDebugOverlay = !showDebugOverlay },
                border = BorderStroke(1.dp, hudBorder)
            ) {
                Text(if (showDebugOverlay) "Hide Stats" else "Stats", maxLines = 1, color = hudText)
            }
            Button(
                onClick = {
                    viewModel.disconnect()
                    onExit()
                },
                colors = ButtonDefaults.buttonColors(containerColor = exitBg, contentColor = Color.White)
            ) {
                Text("Exit", maxLines = 1)
            }
        }

        if (showRemoteSettings) {
            AlertDialog(
                onDismissRequest = { showRemoteSettings = false },
                containerColor = if (isRayquaza) RayquazaPalette.CardSurface else PokePalette.CardSurface,
                title = {
                    Text(
                        "Remote settings",
                        color = hudText,
                        fontWeight = FontWeight.SemiBold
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
                        Text("Remote theme", style = MaterialTheme.typography.labelMedium)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            RemoteTheme.entries.forEach { t ->
                                FilterChip(
                                    selected = settings.remoteTheme == t,
                                    onClick = { viewModel.setRemoteTheme(t) },
                                    label = { Text(t.label, maxLines = 1) }
                                )
                            }
                        }
                        Text("Stick Deadzone: ${(settings.stickDeadzone * 100).toInt()}%")
                        Slider(
                            value = settings.stickDeadzone,
                            onValueChange = viewModel::setStickDeadzone,
                            valueRange = 0f..0.35f
                        )
                        Text("Stick Sensitivity: ${"%.2f".format(settings.stickSensitivity)}x")
                        Slider(
                            value = settings.stickSensitivity,
                            onValueChange = viewModel::setStickSensitivity,
                            valueRange = 0.5f..2.0f
                        )
                        OutlinedButton(
                            onClick = {
                                val cm = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as? android.content.ClipboardManager
                                val clip = cm?.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString().orEmpty()
                                if (clip.isNotBlank()) viewModel.sendClipboard(clip)
                            },
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text("Sync Clipboard to Host", maxLines = 1)
                        }
                        LayoutPresetControls(
                            savedPresets = savedPresets,
                            onSaveClick = { showSavePresetDialog = true },
                            onResetClick = { confirmResetLayout = true },
                            onApplyPreset = viewModel::applyPreset,
                            onDeletePreset = viewModel::deletePreset
                        )
                        val uriHandler = LocalUriHandler.current
                        val buildSha = remember { viewModel.currentBuildSha() }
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
                        Text("About", style = MaterialTheme.typography.titleSmall)
                        Text(
                            "PokePad Remote 0.1.0 ($buildSha) · By Neel (Neel0210)",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        OutlinedButton(
                            onClick = { uriHandler.openUri(POKEPAD_REPO_URL) },
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text("GitHub: neel0210/PokePad", maxLines = 1)
                        }
                    }
                },
                confirmButton = {
                    Button(onClick = { showRemoteSettings = false }) { Text("Done", maxLines = 1) }
                }
            )
        }

        if (showSavePresetDialog) {
            AlertDialog(
                onDismissRequest = { showSavePresetDialog = false },
                containerColor = if (isRayquaza) RayquazaPalette.CardSurface else PokePalette.CardSurface,
                title = { Text("Save preset", color = hudText) },
                text = {
                    OutlinedTextField(
                        value = presetNameInput,
                        onValueChange = { presetNameInput = it },
                        label = { Text("Preset name") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                },
                confirmButton = {
                    Button(onClick = {
                        viewModel.savePreset(presetNameInput)
                        presetNameInput = ""
                        showSavePresetDialog = false
                    }) {
                        Text("Save", maxLines = 1)
                    }
                },
                dismissButton = {
                    OutlinedButton(onClick = { showSavePresetDialog = false }) {
                        Text("Cancel", maxLines = 1)
                    }
                }
            )
        }

        if (confirmResetLayout) {
            AlertDialog(
                onDismissRequest = { confirmResetLayout = false },
                title = { Text("Reset Button Layout?") },
                text = { Text("Restore default control positions for the active console layout.") },
                confirmButton = {
                    Button(onClick = {
                        viewModel.resetLayout()
                        confirmResetLayout = false
                    }) { Text("Reset") }
                },
                dismissButton = {
                    OutlinedButton(onClick = { confirmResetLayout = false }) { Text("Cancel") }
                }
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun LayoutPresetControls(
    savedPresets: List<MainViewModel.LayoutPreset>,
    onSaveClick: () -> Unit,
    onResetClick: () -> Unit,
    onApplyPreset: (String) -> Unit,
    onDeletePreset: (String) -> Unit
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = onSaveClick, modifier = Modifier.weight(1f)) {
                Text("Save preset", maxLines = 1)
            }
            OutlinedButton(onClick = onResetClick, modifier = Modifier.weight(1f)) {
                Text("Reset layout", maxLines = 1)
            }
        }
        if (savedPresets.isNotEmpty()) {
            Text("Saved presets", style = MaterialTheme.typography.titleSmall)
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                savedPresets.forEach { preset ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        FilterChip(
                            selected = false,
                            onClick = { onApplyPreset(preset.name) },
                            label = { Text(preset.name, maxLines = 1) }
                        )
                        IconButton(
                            onClick = { onDeletePreset(preset.name) },
                            modifier = Modifier.size(28.dp)
                        ) {
                            Text("×", color = MaterialTheme.colorScheme.error)
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SettingsScreen(viewModel: MainViewModel) {
    val settings by viewModel.settings.collectAsState()
    val profile by viewModel.controllerProfile.collectAsState()
    val activeProfile by viewModel.activePokemonProfile.collectAsState()
    val savedPresets by viewModel.savedPresets.collectAsState()
    var selectedControl by remember { mutableStateOf<ControlElementId?>(null) }
    var showSavePresetDialog by remember { mutableStateOf(false) }
    var presetNameInput by remember { mutableStateOf("") }
    var confirmResetLayout by remember { mutableStateOf(false) }

    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        val wide = maxWidth >= 640.dp
        val scroll = rememberScrollState()

        @Composable
        fun displayAndBehaviorCard() {
            SectionCard {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Behavior", style = MaterialTheme.typography.titleSmall)
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Disable vibration")
                        Switch(checked = settings.vibrationDisabled, onCheckedChange = viewModel::setVibrationDisabled)
                    }
                    if (!settings.vibrationDisabled) {
                        Text("Vibration strength: ${(settings.hapticStrength * 100).toInt()}%", style = MaterialTheme.typography.bodySmall)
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
                        Text("Keep screen on")
                        Switch(checked = settings.keepScreenOn, onCheckedChange = viewModel::setKeepScreenOn)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Fullscreen")
                        Switch(checked = settings.immersiveFullscreen, onCheckedChange = viewModel::setImmersiveFullscreen)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Show FPS")
                        Switch(checked = settings.showFpsBadge, onCheckedChange = viewModel::setShowFpsBadge)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Auto-reconnect")
                        Switch(checked = settings.autoReconnect, onCheckedChange = viewModel::setAutoReconnect)
                    }
                    Text("Theme", style = MaterialTheme.typography.titleSmall)
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        RemoteTheme.entries.forEach { t ->
                            FilterChip(
                                selected = settings.remoteTheme == t,
                                onClick = { viewModel.setRemoteTheme(t) },
                                label = { Text(t.label, maxLines = 1) }
                            )
                        }
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Dynamic color")
                            Switch(checked = settings.dynamicColor, onCheckedChange = viewModel::setDynamicColor)
                        }
                    }
                }
            }
        }

        @Composable
        fun layoutAndProfileCard() {
            SectionCard {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Layout", style = MaterialTheme.typography.titleSmall)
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
                        Text("Left-handed")
                        Switch(checked = profile.leftHanded, onCheckedChange = viewModel::setLeftHanded)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Mirrored")
                        Switch(checked = profile.mirrored, onCheckedChange = viewModel::setMirrored)
                    }

                    Text("Dead zone: ${(profile.deadZone * 100).toInt()}%", style = MaterialTheme.typography.bodySmall)
                    Slider(
                        value = profile.deadZone,
                        onValueChange = viewModel::setDeadZone,
                        valueRange = 0.05f..0.40f
                    )
                    Text("Stick sensitivity: ${"%.2f".format(settings.stickSensitivity)}x", style = MaterialTheme.typography.bodySmall)
                    Slider(
                        value = settings.stickSensitivity,
                        onValueChange = viewModel::setStickSensitivity,
                        valueRange = 0.5f..2.0f
                    )

                    Text("Game profile", style = MaterialTheme.typography.titleSmall)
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
        }

        @Composable
        fun layoutEditorBlock() {
            Text("Button positions", style = MaterialTheme.typography.titleSmall)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(220.dp)
                    .background(
                        if (settings.remoteTheme == RemoteTheme.RAYQUAZA) RayquazaPalette.BgDeep else PokePalette.BgDeep,
                        RoundedCornerShape(12.dp)
                    )
                    .border(
                        1.dp,
                        if (settings.remoteTheme == RemoteTheme.RAYQUAZA) RayquazaPalette.CardBorder else PokePalette.CardBorder,
                        RoundedCornerShape(12.dp)
                    )
            ) {
                GamepadOverlay(
                    profile = profile,
                    macroEngine = viewModel.macroEngine,
                    activeGameProfile = activeProfile,
                    remoteTheme = settings.remoteTheme,
                    editMode = true,
                    onPlacementMoved = viewModel::moveControlPlacement,
                    onControlSelected = { selectedControl = it }
                )
            }

            selectedControl?.let { id ->
                val current = profile.placements.firstOrNull { it.id == id }
                if (current != null) {
                    Text(
                        "${id.label} · Scale ${"%.1f".format(current.scale)} · Opacity ${(current.opacity * 100).toInt()}%",
                        style = MaterialTheme.typography.bodySmall
                    )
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
            LayoutPresetControls(
                savedPresets = savedPresets,
                onSaveClick = { showSavePresetDialog = true },
                onResetClick = { confirmResetLayout = true },
                onApplyPreset = viewModel::applyPreset,
                onDeletePreset = viewModel::deletePreset
            )
        }

        if (showSavePresetDialog) {
            AlertDialog(
                onDismissRequest = { showSavePresetDialog = false },
                title = { Text("Save preset") },
                text = {
                    OutlinedTextField(
                        value = presetNameInput,
                        onValueChange = { presetNameInput = it },
                        label = { Text("Preset name") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                },
                confirmButton = {
                    Button(onClick = {
                        viewModel.savePreset(presetNameInput)
                        presetNameInput = ""
                        showSavePresetDialog = false
                    }) { Text("Save", maxLines = 1) }
                },
                dismissButton = {
                    OutlinedButton(onClick = { showSavePresetDialog = false }) { Text("Cancel", maxLines = 1) }
                }
            )
        }

        if (confirmResetLayout) {
            AlertDialog(
                onDismissRequest = { confirmResetLayout = false },
                title = { Text("Reset Button Layout?") },
                text = { Text("Restore default control positions and sizes for the active layout.") },
                confirmButton = {
                    Button(onClick = {
                        viewModel.resetLayout()
                        confirmResetLayout = false
                    }) { Text("Reset", maxLines = 1) }
                },
                dismissButton = {
                    OutlinedButton(onClick = { confirmResetLayout = false }) { Text("Cancel", maxLines = 1) }
                }
            )
        }

        if (wide) {
            Column(
                modifier = Modifier
                    .widthIn(max = 960.dp)
                    .fillMaxSize()
                    .verticalScroll(scroll)
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                PokePadHeader(title = "Settings", statusText = activeProfile?.title)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                    verticalAlignment = Alignment.Top
                ) {
                    Column(
                        modifier = Modifier.weight(0.48f),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        displayAndBehaviorCard()
                    }
                    Column(
                        modifier = Modifier.weight(0.52f),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        layoutAndProfileCard()
                        layoutEditorBlock()
                    }
                }
            }
        } else {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(scroll)
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                PokePadHeader(title = "Settings", statusText = activeProfile?.title)
                displayAndBehaviorCard()
                layoutAndProfileCard()
                layoutEditorBlock()
            }
        }
    }
}

private const val POKEPAD_REPO_URL = "https://github.com/neel0210/PokePad"

@Composable
fun AboutScreen(
    viewModel: MainViewModel,
    onOpenTroubleshooting: () -> Unit = {}
) {
    val updateState by viewModel.updateState.collectAsState()
    val buildSha = remember { viewModel.currentBuildSha() }
    val uriHandler = LocalUriHandler.current

    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(
            modifier = Modifier
                .widthIn(max = 680.dp)
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            PokePadHeader(title = "About")
            SectionCard {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("PokePad Remote 0.1.0 ($buildSha)", style = MaterialTheme.typography.titleSmall)
                    Text(
                        "Open-source, non-profit Wi-Fi gamepad remote encrypted with X25519 and ChaCha20-Poly1305. Zero ads, telemetry, or accounts.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    Text(
                        "Developer: Neel (Neel0210)",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurface
                    )
                    OutlinedButton(onClick = { uriHandler.openUri(POKEPAD_REPO_URL) }) {
                        Text("GitHub: github.com/neel0210/PokePad", maxLines = 1)
                    }
                }
            }
            SectionCard {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Updates", style = MaterialTheme.typography.titleSmall)
                    when (val st = updateState) {
                        is UpdateState.Idle -> {
                            Text(
                                "Check GitHub Releases for newer APK builds.",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                        is UpdateState.Checking -> {
                            Text(
                                "Checking for updates...",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                        }
                        is UpdateState.UpToDate -> {
                            Text(
                                st.message,
                                style = MaterialTheme.typography.bodySmall,
                                color = PokePalette.PokeEmerald
                            )
                        }
                        is UpdateState.Available -> {
                            Text(
                                "Available: ${st.label}",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.primary
                            )
                        }
                        is UpdateState.Downloading -> {
                            Text(
                                "Downloading APK (${(st.progress * 100).toInt()}%)...",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            LinearProgressIndicator(
                                progress = { st.progress },
                                modifier = Modifier.fillMaxWidth()
                            )
                        }
                        is UpdateState.InstallPrompted -> {
                            Text(
                                st.message,
                                style = MaterialTheme.typography.bodySmall,
                                color = PokePalette.PokeEmerald
                            )
                        }
                        is UpdateState.Error -> {
                            Text(
                                st.message,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.error
                            )
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        val busy = updateState is UpdateState.Checking || updateState is UpdateState.Downloading
                        OutlinedButton(
                            onClick = { viewModel.checkForUpdates() },
                            enabled = !busy
                        ) {
                            Text("Check updates", maxLines = 1)
                        }
                        val available = updateState as? UpdateState.Available
                        if (available != null) {
                            Button(onClick = { viewModel.installUpdate(available.downloadUrl) }) {
                                Text("Install update", maxLines = 1)
                            }
                        }
                    }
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
    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(
            modifier = Modifier
                .widthIn(max = 680.dp)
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
                    PokePadHeader(title = stringResource(R.string.trouble_title))
                }
                Spacer(Modifier.width(8.dp))
                OutlinedButton(onClick = onBack) { Text("Back", maxLines = 1) }
            }
            TroubleCard(stringResource(R.string.trouble_cant_find_mac_q), stringResource(R.string.trouble_cant_find_mac_a))
            TroubleCard(stringResource(R.string.trouble_video_laggy_q), stringResource(R.string.trouble_video_laggy_a))
            TroubleCard(stringResource(R.string.trouble_buttons_q), stringResource(R.string.trouble_buttons_a))
        }
    }
}

@Composable
private fun TroubleCard(question: String, answer: String) {
    SectionCard {
        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(question, style = MaterialTheme.typography.titleSmall)
            Text(answer, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun PokePadHeader(
    title: String,
    statusText: String? = null,
    connected: Boolean = false
) {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        color = MaterialTheme.colorScheme.surfaceContainer,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 12.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Row(
                modifier = Modifier.weight(1f),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                PokeballBadge(size = 28.dp)
                Text(
                    text = title,
                    style = MaterialTheme.typography.titleLarge,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1
                )
            }
            if (!statusText.isNullOrBlank()) {
                Spacer(Modifier.width(8.dp))
                Text(
                    text = statusText,
                    style = MaterialTheme.typography.bodySmall,
                    color = if (connected) PokePalette.PokeEmerald else MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1
                )
            }
        }
    }
}

@Composable
private fun SectionCard(
    modifier: Modifier = Modifier,
    borderColor: Color = MaterialTheme.colorScheme.outline,
    content: @Composable ColumnScope.() -> Unit
) {
    Card(
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow),
        elevation = CardDefaults.cardElevation(defaultElevation = 0.dp),
        border = BorderStroke(1.dp, borderColor),
        content = content
    )
}
