package com.gamepad.remote.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.gamepad.remote.data.RemoteTheme
import com.gamepad.remote.discovery.DiscoveredHost
import com.gamepad.remote.discovery.QrPairingParser
import com.gamepad.remote.discovery.TransportType
import com.gamepad.remote.discovery.UsbStatus
import com.gamepad.remote.gamepad.ConsoleLayoutType
import com.gamepad.remote.gamepad.ControlElementId
import com.gamepad.remote.gamepad.GamepadOverlay
import com.gamepad.remote.protocol.ProtocolConstants
import com.gamepad.remote.service.ConnectionState
import com.gamepad.remote.ui.theme.AppPalette
import com.gamepad.remote.update.UpdateState
import kotlin.math.roundToInt

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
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
    val activeHostName by viewModel.activeHostName.collectAsState()
    val connError by viewModel.connectionError.collectAsState()
    val localWifiIp by viewModel.localWifiIp.collectAsState()
    val connState by viewModel.connectionState.collectAsState()
    val stats by viewModel.transportStats.collectAsState()
    val settings by viewModel.settings.collectAsState()
    val profile by viewModel.controllerProfile.collectAsState()
    val activeGameProfile by viewModel.activeGameProfile.collectAsState()
    val savedPresets by viewModel.savedPresets.collectAsState()
    val presetMessage by viewModel.presetMessage.collectAsState()
    val updateState by viewModel.updateState.collectAsState()
    val isScanningHosts by viewModel.isScanningHosts.collectAsState()
    val peerVersionNotice by viewModel.peerVersionNotice.collectAsState()
    val usbStatus by viewModel.usbStatus.collectAsState()
    val licenseState by viewModel.licenseState.collectAsState()

    var showSettingsSheet by remember { mutableStateOf(false) }
    var showPinChooser by remember { mutableStateOf(false) }
    var showConsoleDialog by remember { mutableStateOf(false) }
    var showLayoutEditor by remember { mutableStateOf(false) }
    var manualIp by remember { mutableStateOf("") }
    var manualPort by remember { mutableStateOf(ProtocolConstants.DEFAULT_HOST_PORT.toString()) }

    LaunchedEffect(hosts, settings.autoReconnect) {
        viewModel.attemptAutoReconnect()
    }

    DisposableEffect(Unit) {
        viewModel.startDiscovery()
        onDispose { viewModel.stopDiscovery() }
    }

    val primarySaved = savedHosts.firstOrNull()
    val isPaired = savedHosts.isNotEmpty() || connState != ConnectionState.DISCONNECTED

    BoxWithConstraints(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background),
        contentAlignment = Alignment.TopCenter
    ) {
        Column(
            modifier = Modifier
                .widthIn(max = 540.dp)
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 18.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            // Top bar: Title + Gear button
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Text(
                        text = "GamePad",
                        style = MaterialTheme.typography.titleLarge,
                        color = MaterialTheme.colorScheme.onBackground
                    )
                    if (licenseState.isActivated) {
                        Surface(
                            shape = RoundedCornerShape(6.dp),
                            color = AppPalette.IndigoShell,
                            border = BorderStroke(1.dp, AppPalette.IndigoPill)
                        ) {
                            Text(
                                text = "PRO",
                                color = Color.White,
                                fontSize = 10.5.sp,
                                fontWeight = FontWeight.Bold,
                                letterSpacing = 0.8.sp,
                                modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp)
                            )
                        }
                    }
                }
                Box {
                    IconButton(
                        onClick = { showSettingsSheet = true },
                        modifier = Modifier.size(48.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Settings,
                            contentDescription = "Settings",
                            tint = MaterialTheme.colorScheme.onBackground
                        )
                    }
                    if (updateState is UpdateState.Available) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .padding(top = 8.dp, end = 8.dp)
                                .size(9.dp)
                                .clip(CircleShape)
                                .background(AppPalette.AccentRed)
                        )
                    }
                }
            }

            if (connError != null) {
                SectionCard(borderColor = AppPalette.AccentRed.copy(alpha = 0.6f)) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = connError.orEmpty(),
                            style = MaterialTheme.typography.bodySmall,
                            color = AppPalette.AccentRed,
                            modifier = Modifier.weight(1f)
                        )
                        TextButton(onClick = { viewModel.clearConnectionError() }) {
                            Text("Dismiss", color = MaterialTheme.colorScheme.primary)
                        }
                    }
                }
            }

            if (peerVersionNotice != null) {
                val notice = peerVersionNotice!!
                SectionCard(borderColor = AppPalette.AppGold.copy(alpha = 0.7f)) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Text(
                            text = if (notice.localIsOlder) {
                                "Update Android Remote (v${notice.localVersion} < Host v${notice.peerVersion})"
                            } else {
                                "Host app is older (Host v${notice.peerVersion} < Remote v${notice.localVersion})"
                            },
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            if (notice.localIsOlder && licenseState.isActivated) {
                                // Pro updates come from Google Play, not the
                                // free flavor's GitHub self-updater.
                                Text(
                                    text = "Update GamePad Pro in Google Play to match.",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.weight(1f)
                                )
                            } else if (notice.localIsOlder) {
                                val avail = updateState as? UpdateState.Available
                                Button(
                                    onClick = {
                                        if (avail != null) viewModel.installUpdate(avail.downloadUrl)
                                        else viewModel.checkForUpdates()
                                    },
                                    colors = ButtonDefaults.buttonColors(
                                        containerColor = AppPalette.AccentRed,
                                        contentColor = Color.White
                                    )
                                ) {
                                    Text(if (avail != null) "Update Remote" else "Check Update")
                                }
                            } else {
                                Text(
                                    text = "Update GamePad Host on your computer to match.",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.weight(1f)
                                )
                            }
                            TextButton(onClick = { viewModel.dismissPeerVersionNotice() }) {
                                Text("Later")
                            }
                        }
                    }
                }
            }

            if (updateState is UpdateState.Available || updateState is UpdateState.Downloading || updateState is UpdateState.InstallPrompted) {
                SectionCard(borderColor = AppPalette.AppBlue.copy(alpha = 0.65f)) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        when (val st = updateState) {
                            is UpdateState.Available -> {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = "Remote update available (${st.label})",
                                            style = MaterialTheme.typography.titleSmall,
                                            fontWeight = FontWeight.SemiBold,
                                            color = MaterialTheme.colorScheme.onSurface
                                        )
                                        Text(
                                            text = "Install the latest verified GamePad Remote APK.",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant
                                        )
                                    }
                                    Button(
                                        onClick = { viewModel.installUpdate(st.downloadUrl) },
                                        colors = ButtonDefaults.buttonColors(
                                            containerColor = AppPalette.AccentRed,
                                            contentColor = Color.White
                                        )
                                    ) { Text("Update") }
                                }
                            }
                            is UpdateState.Downloading -> {
                                Text(
                                    text = "Downloading update (${(st.progress * 100).roundToInt()}%)…",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurface
                                )
                                LinearProgressIndicator(
                                    progress = { st.progress },
                                    modifier = Modifier.fillMaxWidth()
                                )
                            }
                            is UpdateState.InstallPrompted -> {
                                Text(
                                    text = st.message,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurface
                                )
                            }
                            else -> {}
                        }
                    }
                }
            }

            // Connected / paired computer card (hidden before pairing)
            if (isPaired) {
                val computerName = activeHostName ?: primarySaved?.name ?: "Computer"
                val dotColor = when (connState) {
                    ConnectionState.CONNECTED -> AppPalette.AppEmeraldBright
                    ConnectionState.CONNECTING, ConnectionState.RECONNECTING -> AppPalette.AppGold
                    ConnectionState.DISCONNECTED -> MaterialTheme.colorScheme.onSurfaceVariant
                }
                val transportLabel = when (stats.activeTransport) {
                    TransportType.WIFI -> "Wi-Fi"
                    TransportType.USB_TETHER -> "USB tethering"
                    TransportType.USB_ADB -> "USB (ADB)"
                }
                val rttMs = if (stats.activeTransport == TransportType.WIFI) stats.wifiRttMs else stats.usbRttMs
                val subtitle = when (connState) {
                    ConnectionState.CONNECTED -> "Ready · $transportLabel · ${rttMs.roundToInt()} ms"
                    ConnectionState.CONNECTING -> "Connecting over $transportLabel…"
                    ConnectionState.RECONNECTING -> "Reconnecting…"
                    ConnectionState.DISCONNECTED -> primarySaved?.let { "Saved · ${it.address}:${it.port}" } ?: "Standby"
                }

                SectionCard {
                    Column(
                        modifier = Modifier.padding(18.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Row(
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier.weight(1f)
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(10.dp)
                                        .clip(CircleShape)
                                        .background(dotColor)
                                )
                                Text(
                                    text = computerName,
                                    style = MaterialTheme.typography.titleMedium,
                                    color = if (connState == ConnectionState.CONNECTED) AppPalette.AppEmeraldBright else MaterialTheme.colorScheme.onSurface,
                                    maxLines = 1
                                )
                            }
                            if (primarySaved != null) {
                                TextButton(onClick = { viewModel.forgetTrustedHost(primarySaved.id) }) {
                                    Text("Forget", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }

                        Text(
                            text = subtitle,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )

                        if (connState == ConnectionState.CONNECTING || connState == ConnectionState.RECONNECTING) {
                            LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                        }

                        Button(
                            onClick = {
                                if (connState != ConnectionState.CONNECTED && primarySaved != null) {
                                    viewModel.connectToHost(
                                        DiscoveredHost(
                                            id = primarySaved.id,
                                            name = primarySaved.name,
                                            address = primarySaved.address,
                                            port = primarySaved.port,
                                            transport = TransportType.WIFI
                                        )
                                    )
                                }
                                onOpenRemote()
                            },
                            shape = RoundedCornerShape(12.dp),
                            colors = ButtonDefaults.buttonColors(
                                containerColor = AppPalette.AccentRed,
                                contentColor = Color.White
                            ),
                            modifier = Modifier
                                .fillMaxWidth()
                                .defaultMinSize(minHeight = 48.dp)
                        ) {
                            Text("Start playing", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }

            // Pair a computer card
            SectionCard {
                Column(
                    modifier = Modifier.padding(18.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Text(
                        text = "Pair a computer",
                        style = MaterialTheme.typography.titleMedium,
                        color = MaterialTheme.colorScheme.onSurface
                    )

                    Button(
                        onClick = onOpenQrScanner,
                        shape = RoundedCornerShape(12.dp),
                        colors = ButtonDefaults.buttonColors(
                            containerColor = if (!isPaired) AppPalette.AccentRed else AppPalette.IndigoShell,
                            contentColor = Color.White
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .defaultMinSize(minHeight = 48.dp)
                    ) {
                        Text("Scan QR code", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    }

                    Button(
                        onClick = { showPinChooser = true },
                        shape = RoundedCornerShape(12.dp),
                        colors = ButtonDefaults.buttonColors(
                            containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                            contentColor = MaterialTheme.colorScheme.onSurface
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .defaultMinSize(minHeight = 48.dp)
                    ) {
                        Text("Enter 6-digit PIN", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    }

                    OutlinedButton(
                        onClick = {
                            viewModel.connectViaUsb(
                                onConnected = onOpenRemote,
                                onNeedPairing = onPairHost
                            )
                        },
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .defaultMinSize(minHeight = 44.dp)
                    ) {
                        Text("Connect via USB", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Medium)
                    }

                    if (usbStatus !is UsbStatus.Idle) {
                        Text(
                            text = usbStatus.message,
                            style = MaterialTheme.typography.bodySmall,
                            color = if (usbStatus is UsbStatus.Error) {
                                AppPalette.AccentRed
                            } else {
                                MaterialTheme.colorScheme.onSurfaceVariant
                            }
                        )
                        usbStatus.fixHint?.let { hint ->
                            Text(
                                text = hint,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                        if (usbStatus.showChecklist) {
                            Text(
                                text = "USB checklist:\n" +
                                    "• Cable plugged into the PC\n" +
                                    "• USB tethering on (Settings → Network → Hotspot & tethering), or for the ADB path: " +
                                    "File transfer mode + USB debugging on + authorization prompt accepted\n" +
                                    "• GamePad Host open on the PC (allow it through the firewall on private networks)",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.End
                    ) {
                        TextButton(onClick = { viewModel.shareUsbDiagnostics() }) {
                            Text("Share USB diagnostics", style = MaterialTheme.typography.labelMedium)
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = if (isScanningHosts) "Scanning Wi-Fi…" else "${hosts.size} host(s) on Wi-Fi",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        TextButton(onClick = { viewModel.refreshWifiDevices() }) {
                            Text("Rescan", style = MaterialTheme.typography.labelMedium)
                        }
                    }
                    if (isScanningHosts) {
                        LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                    }
                }
            }

            // Game profile card
            SectionCard {
                Column(modifier = Modifier.padding(18.dp)) {
                    Text(
                        text = "Controller",
                        style = MaterialTheme.typography.titleMedium,
                        color = MaterialTheme.colorScheme.onSurface
                    )
                    Spacer(Modifier.height(10.dp))

                    val consoleLabel = when (profile.consoleType) {
                        ConsoleLayoutType.SWITCH -> "Switch"
                        ConsoleLayoutType.PLAYSTATION -> "PlayStation"
                        ConsoleLayoutType.PC_XBOX -> "PC / Xbox"
                        ConsoleLayoutType.NDS -> "DS / 3DS"
                        ConsoleLayoutType.GBA -> "GBA"
                        ConsoleLayoutType.GB_GBC -> "GB / GBC"
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .defaultMinSize(minHeight = 48.dp)
                            .clickable { showConsoleDialog = true },
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Console", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
                        Text(
                            "$consoleLabel ›",
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.primary
                        )
                    }

                    HorizontalDivider(color = MaterialTheme.colorScheme.outline)

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .defaultMinSize(minHeight = 48.dp)
                            .clickable { showLayoutEditor = true },
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Button layout", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
                        Text(
                            "Edit ›",
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.primary
                        )
                    }
                }
            }
        }
    }

    if (showSettingsSheet) {
        ModalBottomSheet(
            onDismissRequest = { showSettingsSheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = MaterialTheme.colorScheme.surface
        ) {
            SettingsBottomSheetContent(
                viewModel = viewModel,
                onDone = { showSettingsSheet = false },
                onOpenHelpAndAbout = {
                    showSettingsSheet = false
                    onOpenHelp()
                }
            )
        }
    }

    if (showPinChooser) {
        AlertDialog(
            onDismissRequest = { showPinChooser = false },
            title = { Text("Enter 6-digit PIN") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            localWifiIp ?: "Local Wi-Fi",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        TextButton(onClick = { viewModel.refreshWifiDevices() }) {
                            Text("Refresh")
                        }
                    }
                    if (hosts.isNotEmpty()) {
                        hosts.forEach { host ->
                            Surface(
                                color = MaterialTheme.colorScheme.surfaceVariant,
                                shape = RoundedCornerShape(10.dp),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        showPinChooser = false
                                        onPairHost(host)
                                    }
                            ) {
                                Row(
                                    modifier = Modifier.padding(12.dp),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(host.name, fontWeight = FontWeight.SemiBold)
                                        Text("${host.address}:${host.port}", style = MaterialTheme.typography.bodySmall)
                                    }
                                    Text("Pair ›", color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.SemiBold)
                                }
                            }
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = manualIp,
                            onValueChange = { manualIp = it },
                            label = { Text("Host IP") },
                            singleLine = true,
                            modifier = Modifier.weight(1f)
                        )
                        OutlinedTextField(
                            value = manualPort,
                            onValueChange = { manualPort = it },
                            label = { Text("Port") },
                            singleLine = true,
                            modifier = Modifier.width(86.dp)
                        )
                    }
                }
            },
            confirmButton = {
                Button(
                    enabled = QrPairingParser.isValidIpOrHost(manualIp),
                    onClick = {
                        val port = (manualPort.toIntOrNull() ?: ProtocolConstants.DEFAULT_HOST_PORT).coerceIn(1, 65535)
                        showPinChooser = false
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
                ) { Text("Continue") }
            },
            dismissButton = {
                TextButton(onClick = { showPinChooser = false }) { Text("Cancel") }
            }
        )
    }

    if (showConsoleDialog) {
        AlertDialog(
            onDismissRequest = { showConsoleDialog = false },
            title = { Text("Console layout") },
            text = {
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    val labels = mapOf(
                        ConsoleLayoutType.SWITCH to "Switch",
                        ConsoleLayoutType.PLAYSTATION to "PlayStation",
                        ConsoleLayoutType.PC_XBOX to "PC / Xbox",
                        ConsoleLayoutType.NDS to "DS / 3DS",
                        ConsoleLayoutType.GBA to "GBA",
                        ConsoleLayoutType.GB_GBC to "GB / GBC"
                    )
                    ConsoleLayoutType.entries.forEach { layout ->
                        FilterChip(
                            selected = profile.consoleType == layout,
                            onClick = {
                                viewModel.setConsoleLayout(layout)
                                showConsoleDialog = false
                            },
                            label = { Text(labels[layout] ?: layout.name) }
                        )
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showConsoleDialog = false }) { Text("Close") }
            }
        )
    }

    if (showLayoutEditor) {
        var selectedControl by remember { mutableStateOf<ControlElementId?>(null) }
        var presetNameInput by remember { mutableStateOf("") }
        var presetGameInput by remember { mutableStateOf("") }
        var showSavePreset by remember { mutableStateOf(false) }

        Dialog(
            onDismissRequest = { showLayoutEditor = false },
            properties = DialogProperties(usePlatformDefaultWidth = false)
        ) {
            Surface(
                color = MaterialTheme.colorScheme.surface,
                shape = RoundedCornerShape(18.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(16.dp)
            ) {
                Column(
                    modifier = Modifier
                        .verticalScroll(rememberScrollState())
                        .padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Button layout", style = MaterialTheme.typography.titleMedium)
                        TextButton(onClick = { showLayoutEditor = false }) { Text("Done", color = AppPalette.AccentRed) }
                    }

                    val editorBg = AppPalette.BgDeep
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(220.dp)
                            .background(editorBg, RoundedCornerShape(14.dp))
                    ) {
                        GamepadOverlay(
                            profile = profile,
                            macroEngine = viewModel.macroEngine,
                            activeGameProfile = activeGameProfile,
                            remoteTheme = settings.remoteTheme,
                            editMode = true,
                            onPlacementMoved = viewModel::moveControlPlacement,
                            onControlSelected = { selectedControl = it }
                        )
                    }

                    selectedControl?.let { id ->
                        val current = profile.placements.firstOrNull { it.id == id }
                        if (current != null) {
                            Text("${id.label} · Scale ${"%.1f".format(current.scale)} · Opacity ${(current.opacity * 100).toInt()}%")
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
                        onSaveClick = { showSavePreset = true },
                        onResetClick = { viewModel.resetLayout() },
                        onApplyPreset = viewModel::applyPreset,
                        onDeletePreset = viewModel::deletePreset,
                        presetMessage = presetMessage,
                        onDismissPresetMessage = viewModel::clearPresetMessage,
                        exportFileName = viewModel::presetExportFileName,
                        onExportPreset = viewModel::exportPreset,
                        onImportPreset = viewModel::importPreset
                    )
                }
            }
        }

        if (showSavePreset) {
            AlertDialog(
                onDismissRequest = { showSavePreset = false },
                title = { Text("Save preset") },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = presetNameInput,
                            onValueChange = { presetNameInput = it },
                            label = { Text("Preset name") },
                            singleLine = true
                        )
                        OutlinedTextField(
                            value = presetGameInput,
                            onValueChange = { presetGameInput = it },
                            label = { Text("Bind to game (optional)") },
                            supportingText = { Text("Auto-applies when this game is selected") },
                            singleLine = true
                        )
                    }
                },
                confirmButton = {
                    Button(onClick = {
                        viewModel.savePreset(presetNameInput, presetGameInput)
                        presetNameInput = ""
                        presetGameInput = ""
                        showSavePreset = false
                    }) { Text("Save") }
                },
                dismissButton = {
                    TextButton(onClick = { showSavePreset = false }) { Text("Cancel") }
                }
            )
        }
    }
}
