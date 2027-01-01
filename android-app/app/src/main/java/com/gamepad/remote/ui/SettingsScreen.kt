package com.gamepad.remote.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.gamepad.remote.data.RemoteTheme
import com.gamepad.remote.gamepad.paletteForTheme
import com.gamepad.remote.gamepad.accentBackdropRes
import com.gamepad.remote.input.GyroActivation
import com.gamepad.remote.input.GyroTarget
import com.gamepad.remote.security.LicenseResult
import com.gamepad.remote.ui.theme.AppPalette
import com.gamepad.remote.update.UpdateState
import kotlin.math.roundToInt

private enum class SettingsCategory(val title: String, val subtitle: String, val isPro: Boolean = false) {
    CONTROLLER("Controller", "Feel, dead zone, gyro aiming, skins", isPro = true),
    SOUND_HAPTICS("Sound & Haptics", "Vibration feedback and strength"),
    DISPLAY("Display", "Keep screen on, FPS counter, left-handed"),
    CONNECTION("Connection", "Auto-reconnect, clipboard sync"),
    PRO("GamePad Pro", "License status and Pro features"),
    UPDATES("Updates", "Check for new releases"),
    HELP("Help", "FAQ, license & repository")
}

@Composable
fun SettingsScreen(viewModel: MainViewModel) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Box(modifier = Modifier.widthIn(max = 560.dp)) {
            SettingsBottomSheetContent(viewModel = viewModel)
        }
    }
}

@Composable
fun SettingsBottomSheetContent(
    viewModel: MainViewModel,
    onDone: (() -> Unit)? = null,
    onOpenHelpAndAbout: (() -> Unit)? = null
) {
    val settings by viewModel.settings.collectAsState()
    val profile by viewModel.controllerProfile.collectAsState()
    val updateState by viewModel.updateState.collectAsState()
    val buildSha = remember { viewModel.currentBuildSha() }
    val ctx = LocalContext.current
    val versionName = remember(ctx) {
        runCatching { ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName }.getOrNull() ?: "0.10"
    }

    var showClipboardDialog by remember { mutableStateOf(false) }
    var showActivationDialog by remember { mutableStateOf(false) }
    var clipboardInput by remember { mutableStateOf("") }
    var activeCategory by remember { mutableStateOf<SettingsCategory?>(null) }
    BackHandler(enabled = activeCategory != null) { activeCategory = null }
    val licenseState by viewModel.licenseState.collectAsState()
    val proUnlocked = licenseState.isActivated && (licenseState.payload?.hasAccentThemesFlag == true)
    val gyroProUnlocked = licenseState.isActivated && licenseState.payload != null

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 18.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        // Header row
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                if (activeCategory != null) {
                    Surface(
                        shape = RoundedCornerShape(10.dp),
                        color = MaterialTheme.colorScheme.surfaceContainerHigh,
                        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
                        modifier = Modifier.clickable { activeCategory = null }
                    ) {
                        Text(
                            "‹ Back",
                            color = MaterialTheme.colorScheme.primary,
                            fontWeight = FontWeight.SemiBold,
                            style = MaterialTheme.typography.titleSmall,
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp)
                        )
                    }
                }
                Text(
                    activeCategory?.title ?: "Settings",
                    style = MaterialTheme.typography.titleLarge,
                    color = MaterialTheme.colorScheme.onSurface
                )
                if (activeCategory == null) {
                    Surface(
                        shape = CircleShape,
                        color = MaterialTheme.colorScheme.surfaceContainerHigh,
                        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
                    ) {
                        Text(
                            text = "v$versionName",
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp)
                        )
                    }
                }
            }
            if (onDone != null) {
                Surface(
                    shape = RoundedCornerShape(10.dp),
                    color = MaterialTheme.colorScheme.surfaceContainerHigh,
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
                    modifier = Modifier.clickable(onClick = onDone)
                ) {
                    Text(
                        "Done",
                        color = MaterialTheme.colorScheme.primary,
                        fontWeight = FontWeight.SemiBold,
                        style = MaterialTheme.typography.titleSmall,
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 7.dp)
                    )
                }
            }
        }

        if (activeCategory == null) {
            SectionCard {
                Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) {
                    SettingsCategory.entries.forEachIndexed { idx, cat ->
                        if (idx > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .defaultMinSize(minHeight = 60.dp)
                                .clickable {
                                    if (cat == SettingsCategory.HELP && onOpenHelpAndAbout != null) {
                                        onOpenHelpAndAbout()
                                    } else {
                                        activeCategory = cat
                                    }
                                }
                                .padding(vertical = 8.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(modifier = Modifier.weight(1f).padding(end = 12.dp)) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                                ) {
                                    Text(
                                        text = cat.title,
                                        style = MaterialTheme.typography.bodyLarge,
                                        fontWeight = FontWeight.SemiBold,
                                        color = MaterialTheme.colorScheme.onSurface
                                    )
                                    if (cat.isPro) {
                                        Surface(
                                            shape = RoundedCornerShape(4.dp),
                                            color = AppPalette.IndigoShell,
                                            border = BorderStroke(1.dp, AppPalette.IndigoPill)
                                        ) {
                                            Text(
                                                text = "PRO",
                                                style = MaterialTheme.typography.labelSmall,
                                                fontWeight = FontWeight.Bold,
                                                color = Color.White,
                                                modifier = Modifier.padding(horizontal = 5.dp, vertical = 1.dp)
                                            )
                                        }
                                    }
                                }
                                Text(
                                    text = cat.subtitle,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            Text(
                                text = "›",
                                style = MaterialTheme.typography.titleLarge,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }
            }
        }

        if (activeCategory == SettingsCategory.SOUND_HAPTICS) {
        // Sound & Haptics
        SettingsGroupHeader("Sound & Haptics")
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                SettingToggleRow(
                    title = "Haptic feedback",
                    subtitle = if (settings.vibrationDisabled) "Disabled" else "Vibrate on button press",
                    checked = !settings.vibrationDisabled,
                    onCheckedChange = { viewModel.setVibrationDisabled(!it) }
                )
                if (!settings.vibrationDisabled) {
                    HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                    SettingSliderRow(
                        label = "Vibration strength",
                        valueText = "${(settings.hapticStrength * 100).roundToInt()}%",
                        value = settings.hapticStrength,
                        onValueChange = viewModel::setHapticStrength,
                        range = 0.1f..1f
                    )
                }
            }
        }
        }

        if (activeCategory == SettingsCategory.CONTROLLER) {
        // Feel & Tuning
        SettingsGroupHeader("Controller Feel")
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                SettingSliderRow(
                    label = "Stick & D-Pad dead zone",
                    valueText = "${(settings.stickDeadzone * 100).roundToInt()}%",
                    value = settings.stickDeadzone,
                    onValueChange = {
                        viewModel.setStickDeadzone(it)
                        viewModel.setDeadZone(it)
                    },
                    range = 0.05f..0.35f
                )
                HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                SettingSliderRow(
                    label = "Stick sensitivity",
                    valueText = "${"%.1f".format(settings.stickSensitivity)}×",
                    value = settings.stickSensitivity,
                    onValueChange = viewModel::setStickSensitivity,
                    range = 0.5f..2.0f
                )
            }
        }

        // Gyro aiming
        SettingsGroupHeader("Gyro Aiming", isPro = true)
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                if (!viewModel.gyroAvailable) {
                    Text(
                        text = "No gyroscope on this device",
                        style = MaterialTheme.typography.bodyMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier.padding(vertical = 8.dp)
                    )
                    Text(
                        text = "Gyro aiming needs a gyroscope (or rotation-vector sensor), " +
                            "which this phone does not report. Everything else works as usual.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(bottom = 8.dp)
                    )
                } else {
                    SettingToggleRow(
                        title = "Gyro aiming",
                        subtitle = when {
                            !settings.gyroEnabled -> "Tilt and turn the phone to aim"
                            viewModel.gyroUsesRotationVectorFallback ->
                                "On — using rotation sensor (no gyroscope on this device)"
                            else -> "On — active while connected"
                        },
                        checked = settings.gyroEnabled,
                        onCheckedChange = viewModel::setGyroEnabled
                    )
                    if (settings.gyroEnabled) {
                        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                        SettingChoiceRow(
                            label = "Gyro controls",
                            options = GyroTarget.entries,
                            selected = settings.gyroTarget,
                            optionLabel = { it.label },
                            onSelect = viewModel::setGyroTarget
                        )
                        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                        SettingChoiceRow(
                            label = "Active",
                            options = GyroActivation.entries,
                            selected = settings.gyroActivation,
                            optionLabel = { it.label },
                            onSelect = viewModel::setGyroActivation
                        )
                        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                        SettingSliderRow(
                            label = "Gyro sensitivity",
                            valueText = "${"%.1f".format(settings.gyroSensitivity)}×",
                            value = settings.gyroSensitivity,
                            onValueChange = viewModel::setGyroSensitivity,
                            range = 0.2f..3.0f
                        )
                        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                        SettingSliderRow(
                            label = "Gyro dead zone",
                            valueText = "${(settings.gyroDeadzone * 57.3f).roundToInt()}°/s",
                            value = settings.gyroDeadzone,
                            onValueChange = viewModel::setGyroDeadzone,
                            range = 0f..0.15f
                        )
                        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                        SettingSliderRow(
                            label = "Gyro smoothing",
                            valueText = "${(settings.gyroSmoothing * 100).roundToInt()}%",
                            value = settings.gyroSmoothing,
                            onValueChange = viewModel::setGyroSmoothing,
                            range = 0f..0.9f
                        )
                        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                        SettingToggleRow(
                            title = "Invert gyro X",
                            subtitle = "Flip left/right aiming",
                            checked = settings.gyroInvertX,
                            onCheckedChange = viewModel::setGyroInvertX
                        )
                        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                        SettingToggleRow(
                            title = "Invert gyro Y",
                            subtitle = "Flip up/down aiming",
                            checked = settings.gyroInvertY,
                            onCheckedChange = viewModel::setGyroInvertY
                        )
                        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .defaultMinSize(minHeight = 56.dp)
                                .clickable { viewModel.recenterGyro() }
                                .padding(vertical = 8.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(modifier = Modifier.weight(1f).padding(end = 12.dp)) {
                                Text(
                                    text = "Recenter gyro",
                                    style = MaterialTheme.typography.bodyMedium,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MaterialTheme.colorScheme.onSurface
                                )
                                Text(
                                    text = "Zero drift — hold the phone still, then tap (while connected)",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            Text(
                                text = "Recenter ›",
                                style = MaterialTheme.typography.bodyMedium,
                                fontWeight = FontWeight.SemiBold,
                                color = MaterialTheme.colorScheme.primary
                            )
                        }
                    }
                }
            }
        }

        // Controller skin (Phase 5 + 10 Pokémon Editions): palette applies to
        // the remote overlay and is captured into layout presets.
        SettingsGroupHeader("Controller Skin")
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp)) {
                Text(
                    text = "Core Skins",
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(bottom = 8.dp)
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    RemoteTheme.CORE_THEMES.forEach { theme ->
                        ThemeSwatch(
                            theme = theme,
                            selected = settings.remoteTheme == theme,
                            enabled = true,
                            onSelect = { viewModel.setRemoteTheme(theme) },
                            modifier = Modifier.weight(1f)
                        )
                    }
                }
                if (proUnlocked) {
                    Spacer(Modifier.height(14.dp))
                    Text(
                        text = "Pokémon Editions (10)",
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(bottom = 8.dp)
                    )
                    RemoteTheme.ACCENT_THEMES.chunked(2).forEachIndexed { idx, pair ->
                        if (idx > 0) Spacer(Modifier.height(8.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            pair.forEach { theme ->
                                ThemeSwatch(
                                    theme = theme,
                                    selected = settings.remoteTheme == theme,
                                    enabled = true,
                                    unlocked = true,
                                    onSelect = { viewModel.setRemoteTheme(theme) },
                                    modifier = Modifier.weight(1f)
                                )
                            }
                            if (pair.size == 1) {
                                Spacer(Modifier.weight(1f))
                            }
                        }
                    }
                }
                Text(
                    text = "Applies to the controller overlay and is saved with layout presets.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 10.dp)
                )
            }
        }
        }

        if (activeCategory == SettingsCategory.PRO) {
        // Dedicated GamePad Pro section (showcases Pro features when not activated)
        SettingsGroupHeader("GamePad Pro")
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp)) {
                val payload = licenseState.payload
                if (licenseState.isActivated && payload != null) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            val planLabel = (licenseState.plan ?: if (payload.isLifetime) "lifetime" else "pro").uppercase()
                            val copiesText = if (licenseState.copiesUsed != null && licenseState.maxCopies != null) {
                                " · ${licenseState.copiesUsed}/${licenseState.maxCopies} devices"
                            } else ""
                            Text(
                                text = "Activated · $planLabel$copiesText",
                                style = MaterialTheme.typography.bodyMedium,
                                fontWeight = FontWeight.SemiBold,
                                color = MaterialTheme.colorScheme.primary
                            )
                            Text(
                                text = "ID: ${payload.licenseIdHex}",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                        OutlinedButton(onClick = { viewModel.deactivateLicense() }) {
                            Text("Deactivate")
                        }
                    }
                } else {
                    Text(
                        text = "What you get with GamePad Pro",
                        style = MaterialTheme.typography.bodyMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.colorScheme.onSurface
                    )
                    Spacer(Modifier.height(8.dp))
                    val proFeatures = listOf(
                        "P1–P4 Local Multiplayer" to "Connect up to 4 phones or tablets to one host",
                        "10 Custom Pokémon Themes" to "Exclusive skins & artwork across phone and host",
                        "One Key, Every Device" to "Unlocks iOS, iPadOS, Android, Windows & macOS",
                        "Seamless Updates" to "Keep your license and paired hosts across updates"
                    )
                    proFeatures.forEachIndexed { idx, (title, subtitle) ->
                        if (idx > 0) Spacer(Modifier.height(6.dp))
                        Text(
                            text = "• $title",
                            style = MaterialTheme.typography.bodySmall,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        Text(
                            text = "  $subtitle",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    Spacer(Modifier.height(12.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = "Free mode: P1 single-player",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        Button(onClick = { showActivationDialog = true }) {
                            Text("Activate Pro")
                        }
                    }
                }
            }
        }

        if (showActivationDialog) {
            Dialog(
                onDismissRequest = { showActivationDialog = false },
                properties = DialogProperties(usePlatformDefaultWidth = false)
            ) {
                ActivationScreen(
                    licenseState = licenseState,
                    onActivate = { raw, cb ->
                        viewModel.activateLicense(raw) { res ->
                            cb(res)
                            if (res is LicenseResult.Valid) {
                                showActivationDialog = false
                            }
                        }
                    },
                    onClose = { showActivationDialog = false }
                )
            }
        }
        }

        if (activeCategory == SettingsCategory.DISPLAY) {
        // Screen & Layout
        SettingsGroupHeader("Display & Layout")
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) {
                SettingToggleRow(
                    title = "Keep screen on",
                    subtitle = "Prevent sleep while controller is open",
                    checked = settings.keepScreenOn,
                    onCheckedChange = viewModel::setKeepScreenOn
                )
                HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                SettingToggleRow(
                    title = "Show FPS counter",
                    subtitle = "Display live frame rate in remote HUD",
                    checked = settings.showFpsBadge,
                    onCheckedChange = viewModel::setShowFpsBadge
                )
                HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                SettingToggleRow(
                    title = "Left-handed layout",
                    subtitle = "Mirror D-Pad and face buttons horizontally",
                    checked = profile.leftHanded,
                    onCheckedChange = viewModel::setLeftHanded
                )
            }
        }
        }

        if (activeCategory == SettingsCategory.CONNECTION) {
        // Connection
        SettingsGroupHeader("Connection")
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) {
                SettingToggleRow(
                    title = "Auto-reconnect",
                    subtitle = "Resume session automatically when host wakes",
                    checked = settings.autoReconnect,
                    onCheckedChange = viewModel::setAutoReconnect
                )
                HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                SettingToggleRow(
                    title = "Clipboard sync",
                    subtitle = "Opt-in text sharing to paired PC (4 KB max)",
                    checked = settings.clipboardSyncEnabled,
                    onCheckedChange = viewModel::setClipboardSyncEnabled
                )
                if (settings.clipboardSyncEnabled) {
                    HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .defaultMinSize(minHeight = 48.dp)
                            .clickable { showClipboardDialog = true },
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Send clipboard now", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
                        Text("Send ›", style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.primary)
                    }
                }
            }
        }
        }

        if (activeCategory == SettingsCategory.UPDATES) {
        // Updates
        SettingsGroupHeader("Updates")
        SectionCard {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = 52.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            "App updates",
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        val stText = when (val st = updateState) {
                            is UpdateState.Idle -> "Build $buildSha · GitHub Releases"
                            is UpdateState.Checking -> "Checking GitHub Releases…"
                            is UpdateState.UpToDate -> st.message
                            is UpdateState.Available -> "New version ready: ${st.label}"
                            is UpdateState.Downloading -> "Downloading APK (${(st.progress * 100).roundToInt()}%)…"
                            is UpdateState.InstallPrompted -> st.message
                            is UpdateState.Error -> st.message
                        }
                        val stColor = when (updateState) {
                            is UpdateState.UpToDate, is UpdateState.InstallPrompted -> AppPalette.AppEmeraldBright
                            is UpdateState.Available -> AppPalette.AppGold
                            is UpdateState.Error -> AppPalette.AccentRed
                            else -> MaterialTheme.colorScheme.onSurfaceVariant
                        }
                        Text(stText, style = MaterialTheme.typography.bodySmall, color = stColor)
                    }
                    when (val st = updateState) {
                        is UpdateState.Available -> {
                            Button(
                                onClick = { viewModel.installUpdate(st.downloadUrl) },
                                colors = ButtonDefaults.buttonColors(containerColor = AppPalette.AccentRed, contentColor = Color.White),
                                shape = RoundedCornerShape(10.dp)
                            ) {
                                Text("Install", maxLines = 1)
                            }
                        }
                        is UpdateState.Checking, is UpdateState.Downloading -> Unit
                        else -> {
                            Surface(
                                shape = RoundedCornerShape(10.dp),
                                color = MaterialTheme.colorScheme.surfaceContainerHigh,
                                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
                                modifier = Modifier.clickable { viewModel.checkForUpdates() }
                            ) {
                                Text(
                                    "Check",
                                    style = MaterialTheme.typography.bodySmall,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp)
                                )
                            }
                        }
                    }
                }
                if (updateState is UpdateState.Downloading) {
                    val prog = (updateState as UpdateState.Downloading).progress
                    LinearProgressIndicator(
                        progress = { prog },
                        modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp)
                    )
                }
            }
        }

        }

        Spacer(Modifier.height(12.dp))
    }

    if (showClipboardDialog) {
        AlertDialog(
            onDismissRequest = { showClipboardDialog = false },
            title = { Text("Send clipboard to computer") },
            text = {
                OutlinedTextField(
                    value = clipboardInput,
                    onValueChange = { clipboardInput = it },
                    label = { Text("Text") },
                    modifier = Modifier.fillMaxWidth()
                )
            },
            confirmButton = {
                Button(
                    enabled = clipboardInput.isNotBlank(),
                    onClick = {
                        viewModel.sendClipboard(clipboardInput)
                        clipboardInput = ""
                        showClipboardDialog = false
                    }
                ) { Text("Send") }
            },
            dismissButton = {
                TextButton(onClick = { showClipboardDialog = false }) { Text("Cancel") }
            }
        )
    }
}

@Composable
private fun SettingsGroupHeader(title: String, isPro: Boolean = false) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier.padding(horizontal = 4.dp)
    ) {
        Text(
            text = title.uppercase(),
            style = MaterialTheme.typography.labelSmall,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        if (isPro) {
            Surface(
                shape = RoundedCornerShape(4.dp),
                color = AppPalette.IndigoShell,
                border = BorderStroke(1.dp, AppPalette.IndigoPill)
            ) {
                Text(
                    text = "PRO",
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.Bold,
                    color = Color.White,
                    modifier = Modifier.padding(horizontal = 5.dp, vertical = 1.dp)
                )
            }
        }
    }
}

@Composable
private fun SettingToggleRow(
    title: String,
    subtitle: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 56.dp)
            .clickable { onCheckedChange(!checked) }
            .padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(modifier = Modifier.weight(1f).padding(end = 12.dp)) {
            Text(
                text = title,
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurface
            )
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}

@Composable
private fun SettingSliderRow(
    label: String,
    valueText: String,
    value: Float,
    onValueChange: (Float) -> Unit,
    range: ClosedFloatingPointRange<Float>
) {
    Column(modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                text = label,
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurface
            )
            Surface(
                shape = RoundedCornerShape(8.dp),
                color = MaterialTheme.colorScheme.surfaceContainerHigh,
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
            ) {
                Text(
                    text = valueText,
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp)
                )
            }
        }
        Slider(
            value = value,
            onValueChange = onValueChange,
            valueRange = range
        )
    }
}

/** Label plus a row of selectable chips, one per option (gyro target/activation). */
@Composable
private fun <T> SettingChoiceRow(
    label: String,
    options: List<T>,
    selected: T,
    optionLabel: (T) -> String,
    onSelect: (T) -> Unit
) {
    Column(modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
        Text(
            text = label,
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.padding(bottom = 8.dp)
        )
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            options.forEach { option ->
                val isSelected = option == selected
                Surface(
                    shape = RoundedCornerShape(10.dp),
                    color = if (isSelected) {
                        MaterialTheme.colorScheme.primary
                    } else {
                        MaterialTheme.colorScheme.surfaceContainerHigh
                    },
                    border = BorderStroke(
                        1.dp,
                        if (isSelected) MaterialTheme.colorScheme.primary
                        else MaterialTheme.colorScheme.outline
                    ),
                    modifier = Modifier
                        .weight(1f)
                        .clickable { onSelect(option) }
                ) {
                    Text(
                        text = optionLabel(option),
                        style = MaterialTheme.typography.bodySmall,
                        fontWeight = FontWeight.SemiBold,
                        color = if (isSelected) {
                            MaterialTheme.colorScheme.onPrimary
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 9.dp)
                    )
                }
            }
        }
    }
}

/** One selectable controller skin: backdrop tone, accent dots, and label. */
@Composable
private fun ThemeSwatch(
    theme: RemoteTheme,
    selected: Boolean,
    enabled: Boolean = true,
    unlocked: Boolean = enabled,
    onSelect: () -> Unit,
    modifier: Modifier = Modifier
) {
    val palette = paletteForTheme(theme)
    val bgRes = accentBackdropRes(theme)
    Surface(
        shape = RoundedCornerShape(14.dp),
        color = Color(palette.bgGlow).copy(alpha = if (unlocked) 1f else 0.55f),
        border = BorderStroke(
            width = if (selected) 2.dp else 1.dp,
            color = if (selected) {
                MaterialTheme.colorScheme.primary
            } else {
                MaterialTheme.colorScheme.outline.copy(alpha = if (unlocked) 0.9f else 0.45f)
            }
        ),
        modifier = modifier.clickable(enabled = enabled, onClick = onSelect)
    ) {
        Box(modifier = Modifier.fillMaxWidth()) {
            if (bgRes != null) {
                Image(
                    painter = painterResource(id = bgRes),
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .matchParentSize()
                        .alpha(if (unlocked) 0.52f else 0.25f)
                )
                Box(
                    modifier = Modifier
                        .matchParentSize()
                        .background(Color(palette.bgDeep).copy(alpha = 0.52f))
                )
            }
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 8.dp, vertical = 10.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(7.dp)
            ) {
                Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    listOf(palette.accent, palette.secondary, palette.highlight).forEach { argb ->
                        Box(
                            modifier = Modifier
                                .size(11.dp)
                                .clip(CircleShape)
                                .background(Color(argb).copy(alpha = if (unlocked) 1f else 0.45f))
                        )
                    }
                }
                Text(
                    text = theme.label,
                    style = MaterialTheme.typography.bodySmall,
                    fontWeight = if (selected) FontWeight.Bold else FontWeight.SemiBold,
                    color = Color(palette.textPrimary).copy(alpha = if (unlocked) 1f else 0.72f),
                    maxLines = 1,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis
                )
            }
        }
    }
}
