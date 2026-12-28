package com.gamepad.remote.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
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

    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(
            modifier = Modifier
                .widthIn(max = 480.dp)
                .fillMaxSize()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            GamePadHeader(title = "Pair with $hostName", statusText = "$address:$port")
            StepperIndicator(
                steps = listOf("Enter PIN", "Verify", "Done"),
                currentStep = when {
                    isPairing -> 1
                    pin.length == 6 -> 1
                    else -> 0
                },
                modifier = Modifier.padding(horizontal = 8.dp)
            )
            SectionCard {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    val submitPin: () -> Unit = {
                        if (pin.length == 6 && !isPairing) {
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
                        OutlinedButton(enabled = !isPairing, onClick = onDone) { Text("Cancel", maxLines = 1) }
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
