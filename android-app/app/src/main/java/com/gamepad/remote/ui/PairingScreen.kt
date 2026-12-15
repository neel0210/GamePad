package com.gamepad.remote.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import android.app.Activity
import android.view.WindowManager
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.gamepad.remote.ui.theme.AppPalette
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue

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

    // Keep the PIN off screenshots/recordings while pairing.
    val activity = LocalContext.current as? Activity
    DisposableEffect(Unit) {
        activity?.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        onDispose {
            activity?.window?.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            viewModel.cancelPairing()
        }
    }

    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(
            modifier = Modifier
                .widthIn(max = 480.dp)
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            GamePadHeader(title = "Pair with $hostName", statusText = "$address:$port")
            SectionCard {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    val submitPin: () -> Unit = {
                        if (pin.length == 6 && !isPairing) {
                            isPairing = true
                            errorMsg = null
                            val submittedPin = pin
                            pin = ""
                            viewModel.pairWithHost(address, port, submittedPin, hostName) { result ->
                                isPairing = false
                                result.onSuccess {
                                    onDone()
                                }.onFailure { err ->
                                    errorMsg = err.message ?: "Pairing failed"
                                }
                            }
                        }
                    }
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
                        visualTransformation = PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Number,
                            imeAction = ImeAction.Done
                        ),
                        keyboardActions = KeyboardActions(onDone = { submitPin() }),
                        modifier = Modifier.fillMaxWidth()
                    )
                    errorMsg?.let {
                        Text(it, color = AppPalette.AccentRed, style = MaterialTheme.typography.bodySmall)
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        OutlinedButton(onClick = {
                            viewModel.cancelPairing()
                            onDone()
                        }) { Text("Cancel", maxLines = 1) }
                        Button(
                            enabled = pin.length == 6 && !isPairing,
                            onClick = submitPin
                        ) {
                            Text(if (isPairing) "Pairing…" else "Verify", maxLines = 1)
                        }
                    }
                }
            }
        }
    }
}
