package com.pokepad.remote.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.SportsEsports
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.pokepad.remote.R
import com.pokepad.remote.discovery.DiscoveredHost
import com.pokepad.remote.discovery.QrPairingParser
import com.pokepad.remote.discovery.TransportType
import com.pokepad.remote.service.ConnectionState
import com.pokepad.remote.ui.theme.PokePalette
import com.pokepad.remote.update.UpdateState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue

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
