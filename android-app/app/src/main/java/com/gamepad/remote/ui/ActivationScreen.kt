package com.gamepad.remote.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.Groups
import androidx.compose.material.icons.rounded.Palette
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.VerifiedUser
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.gamepad.remote.discovery.QrScannerScreen
import com.gamepad.remote.security.LicenseResult
import com.gamepad.remote.security.LicenseState
import com.gamepad.remote.security.LicenseStore
import com.gamepad.remote.ui.theme.AppPalette
import com.gamepad.remote.ui.theme.LogoBadge

@Composable
fun ActivationScreen(
    licenseState: LicenseState,
    onActivate: (String, (LicenseResult) -> Unit) -> Unit,
    onClose: (() -> Unit)? = null
) {
    var keyInput by remember { mutableStateOf("") }
    var localError by remember(licenseState.error) { mutableStateOf(licenseState.error) }
    var activating by remember { mutableStateOf(false) }
    var scanningQr by remember { mutableStateOf(false) }
    val clipboard = LocalClipboardManager.current

    val parsedPreview = remember(keyInput) { LicenseStore.parseActivationInput(keyInput) }
    val normalizedPreview = parsedPreview.key.trim().uppercase()
    val looksLikeKey = normalizedPreview.startsWith("GPP1-") && normalizedPreview.length >= 24

    if (scanningQr) {
        QrScannerScreen(
            onQrScanned = {},
            onCancel = { scanningQr = false },
            onRawText = { raw ->
                val parsed = LicenseStore.parseActivationInput(raw)
                val trimmed = parsed.key.trim()
                if (!trimmed.uppercase().startsWith("GPP1")) {
                    false
                } else {
                    scanningQr = false
                    keyInput = trimmed
                    activating = true
                    localError = null
                    onActivate(raw) { res ->
                        activating = false
                        if (res is LicenseResult.Invalid) localError = res.reason
                    }
                    true
                }
            },
            rawErrorHint = "Not a valid GamePad Pro license QR"
        )
        return
    }

    Surface(
        modifier = Modifier.fillMaxSize(),
        color = AppPalette.BgDeep
    ) {
        Box(modifier = Modifier.fillMaxSize()) {
            if (onClose != null) {
                IconButton(
                    onClick = onClose,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .statusBarsPadding()
                        .padding(12.dp)
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Close,
                        contentDescription = "Close",
                        tint = AppPalette.TextSecondary
                    )
                }
            }
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .statusBarsPadding()
                    .navigationBarsPadding()
                    .imePadding()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 28.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center
            ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                LogoBadge(size = 40.dp)
                Surface(
                    shape = RoundedCornerShape(6.dp),
                    color = AppPalette.CardInset,
                    border = BorderStroke(1.dp, AppPalette.AppBlue)
                ) {
                    Text(
                        text = "PRO",
                        color = AppPalette.AppBlue,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold,
                        letterSpacing = 1.sp,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp)
                    )
                }
            }

            Spacer(Modifier.height(18.dp))

            Text(
                text = "Activate GamePad Pro",
                style = MaterialTheme.typography.titleLarge,
                color = AppPalette.TextPrimary,
                textAlign = TextAlign.Center
            )
            Spacer(Modifier.height(6.dp))
            Text(
                text = "Paste your license key or scan the activation QR code to unlock.",
                style = MaterialTheme.typography.bodyMedium,
                color = AppPalette.TextSecondary,
                textAlign = TextAlign.Center
            )

            Spacer(Modifier.height(22.dp))

            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(18.dp),
                color = AppPalette.CardSurface,
                border = BorderStroke(1.dp, AppPalette.CardBorder)
            ) {
                Column(modifier = Modifier.padding(18.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = "License Key",
                            style = MaterialTheme.typography.titleSmall,
                            color = AppPalette.TextPrimary
                        )
                        Surface(
                            shape = RoundedCornerShape(999.dp),
                            color = if (looksLikeKey) Color(0xFF123826) else AppPalette.CardSurfaceElevated,
                            border = BorderStroke(
                                1.dp,
                                if (looksLikeKey) AppPalette.AppEmerald else AppPalette.CardBorder
                            )
                        ) {
                            Row(
                                modifier = Modifier.padding(horizontal = 9.dp, vertical = 3.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp)
                            ) {
                                if (looksLikeKey) {
                                    Icon(
                                        imageVector = Icons.Rounded.CheckCircle,
                                        contentDescription = null,
                                        tint = AppPalette.AppEmeraldBright,
                                        modifier = Modifier.size(12.dp)
                                    )
                                }
                                Text(
                                    text = if (looksLikeKey) "Key detected" else "GPP1 format",
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = if (looksLikeKey) AppPalette.AppEmeraldBright else AppPalette.TextSecondary
                                )
                            }
                        }
                    }

                    Spacer(Modifier.height(10.dp))

                    OutlinedTextField(
                        value = keyInput,
                        onValueChange = {
                            keyInput = it
                            localError = null
                        },
                        placeholder = {
                            Text(
                                text = "GPP1-XXXXX-XXXXX-XXXXX-...",
                                fontFamily = FontFamily.Monospace,
                                fontSize = 12.sp,
                                color = AppPalette.TextMuted
                            )
                        },
                        trailingIcon = {
                            if (keyInput.isNotEmpty() && !activating) {
                                IconButton(onClick = {
                                    keyInput = ""
                                    localError = null
                                }) {
                                    Icon(
                                        imageVector = Icons.Rounded.Close,
                                        contentDescription = "Clear key",
                                        tint = AppPalette.TextSecondary,
                                        modifier = Modifier.size(18.dp)
                                    )
                                }
                            }
                        },
                        textStyle = MaterialTheme.typography.bodySmall.copy(
                            fontFamily = FontFamily.Monospace,
                            color = AppPalette.TextPrimary
                        ),
                        minLines = 3,
                        maxLines = 5,
                        isError = localError != null,
                        colors = OutlinedTextFieldDefaults.colors(
                            focusedContainerColor = AppPalette.CardInset,
                            unfocusedContainerColor = AppPalette.CardInset,
                            focusedBorderColor = AppPalette.IndigoBright,
                            unfocusedBorderColor = AppPalette.CardBorder,
                            errorBorderColor = AppPalette.AccentRed
                        ),
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(12.dp)
                    )

                    if (localError != null) {
                        Spacer(Modifier.height(10.dp))
                        Surface(
                            modifier = Modifier.fillMaxWidth(),
                            shape = RoundedCornerShape(10.dp),
                            color = Color(0xFF2B1418),
                            border = BorderStroke(1.dp, AppPalette.AccentRed.copy(alpha = 0.55f))
                        ) {
                            Text(
                                text = localError!!,
                                color = Color(0xFFFFB4B8),
                                style = MaterialTheme.typography.bodySmall,
                                modifier = Modifier.padding(horizontal = 12.dp, vertical = 9.dp)
                            )
                        }
                    }

                    Spacer(Modifier.height(14.dp))

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        OutlinedButton(
                            onClick = {
                                clipboard.getText()?.text?.let { raw ->
                                    val parsed = LicenseStore.parseActivationInput(raw)
                                    keyInput = parsed.key.ifBlank { raw.trim() }
                                    localError = null
                                }
                            },
                            enabled = !activating,
                            border = BorderStroke(1.dp, AppPalette.CardBorder),
                            shape = RoundedCornerShape(12.dp),
                            modifier = Modifier
                                .weight(1f)
                                .height(46.dp)
                        ) {
                            Icon(Icons.Rounded.ContentPaste, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("Paste")
                        }
                        OutlinedButton(
                            onClick = { scanningQr = true },
                            enabled = !activating,
                            border = BorderStroke(1.dp, AppPalette.CardBorder),
                            shape = RoundedCornerShape(12.dp),
                            modifier = Modifier
                                .weight(1f)
                                .height(46.dp)
                        ) {
                            Icon(Icons.Rounded.QrCodeScanner, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("Scan QR")
                        }
                    }

                    Spacer(Modifier.height(12.dp))

                    Button(
                        onClick = {
                            if (keyInput.isBlank()) {
                                localError = "Please enter or paste your license key"
                            } else {
                                activating = true
                                localError = null
                                onActivate(keyInput) { res ->
                                    activating = false
                                    if (res is LicenseResult.Invalid) localError = res.reason
                                }
                            }
                        },
                        enabled = !activating,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = AppPalette.TextPrimary,
                            contentColor = AppPalette.BgDeep
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(48.dp),
                        shape = RoundedCornerShape(10.dp)
                    ) {
                        if (activating) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(18.dp),
                                strokeWidth = 2.dp,
                                color = AppPalette.BgDeep
                            )
                        } else {
                            Text("Activate License", fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }

            Spacer(Modifier.height(16.dp))

            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp),
                color = AppPalette.CardSurface,
                border = BorderStroke(1.dp, AppPalette.CardBorder)
            ) {
                Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp)) {
                    ActivationFeatureRow(
                        icon = Icons.Rounded.Groups,
                        title = "P1–P4 Local Multiplayer",
                        subtitle = "Connect up to 4 phones or tablets to one host simultaneously"
                    )
                    HorizontalDivider(
                        color = AppPalette.CardBorder,
                        modifier = Modifier.padding(vertical = 10.dp)
                    )
                    ActivationFeatureRow(
                        icon = Icons.Rounded.Devices,
                        title = "One Key, Every Device",
                        subtitle = "Unlocks iOS, Android, Windows, and macOS seats"
                    )
                    HorizontalDivider(
                        color = AppPalette.CardBorder,
                        modifier = Modifier.padding(vertical = 10.dp)
                    )
                    ActivationFeatureRow(
                        icon = Icons.Rounded.Palette,
                        title = "All Themes & Layouts",
                        subtitle = "Includes console layouts, presets, and skins"
                    )
                    HorizontalDivider(
                        color = AppPalette.CardBorder,
                        modifier = Modifier.padding(vertical = 10.dp)
                    )
                    ActivationFeatureRow(
                        icon = Icons.Rounded.VerifiedUser,
                        title = "Hardware-Backed Keystore",
                        subtitle = "Encrypted on-device storage with instant seat sync"
                    )
                }
            }
        }
        }
    }
}

@Composable
private fun ActivationFeatureRow(
    icon: ImageVector,
    title: String,
    subtitle: String
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .background(AppPalette.CardSurfaceElevated, RoundedCornerShape(9.dp)),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = AppPalette.IndigoBright,
                modifier = Modifier.size(18.dp)
            )
        }
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleSmall,
                color = AppPalette.TextPrimary
            )
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = AppPalette.TextSecondary
            )
        }
    }
}
