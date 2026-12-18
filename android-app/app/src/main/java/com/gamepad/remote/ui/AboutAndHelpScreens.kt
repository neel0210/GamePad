package com.gamepad.remote.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.gamepad.remote.BuildConfig
import com.gamepad.remote.R
import com.gamepad.remote.ui.theme.AppPalette
import com.gamepad.remote.update.UpdateState
import androidx.compose.runtime.getValue

internal const val GAMEPAD_REPO_URL = "https://github.com/neel0210/GamePad"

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
            GamePadHeader(title = "About")
            SectionCard {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("GamePad Remote ${BuildConfig.VERSION_NAME} ($buildSha)", style = MaterialTheme.typography.titleSmall)
                    Text(
                        "Open-source, non-profit Wi-Fi gamepad remote encrypted with SPAKE2-P256 and ChaCha20-Poly1305. Zero ads, telemetry, or accounts.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    Text(
                        "Developer: Neel (Neel0210)",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurface
                    )
                    OutlinedButton(onClick = { uriHandler.openUri(GAMEPAD_REPO_URL) }) {
                        Text("GitHub: github.com/neel0210/GamePad", maxLines = 1)
                    }
                }
            }
            if (viewModel.updaterEnabled) {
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
                                    color = AppPalette.AppEmeraldBright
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
                                    color = AppPalette.AppEmeraldBright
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
                        if (viewModel.updaterEnabled) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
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
                    GamePadHeader(title = stringResource(R.string.trouble_title))
                }
                Spacer(Modifier.width(8.dp))
                OutlinedButton(onClick = onBack) { Text("Back", maxLines = 1) }
            }
            TroubleCard(stringResource(R.string.trouble_cant_find_mac_q), stringResource(R.string.trouble_cant_find_mac_a))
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
