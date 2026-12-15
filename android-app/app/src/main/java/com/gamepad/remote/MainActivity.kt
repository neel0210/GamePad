package com.gamepad.remote

import android.annotation.SuppressLint
import android.os.Bundle
import android.view.KeyEvent
import android.view.MotionEvent
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.gamepad.remote.discovery.QrPairingPayload
import com.gamepad.remote.discovery.QrScannerScreen
import com.gamepad.remote.service.ConnectionState
import com.gamepad.remote.ui.AboutScreen
import com.gamepad.remote.ui.HomeScreen
import com.gamepad.remote.ui.MainViewModel
import com.gamepad.remote.ui.NavRoute
import com.gamepad.remote.ui.PairingScreen
import com.gamepad.remote.ui.RemoteViewScreen
import com.gamepad.remote.ui.SettingsScreen
import com.gamepad.remote.ui.TroubleshootingScreen
import com.gamepad.remote.ui.theme.GamePadTheme
import dagger.hilt.android.AndroidEntryPoint

@AndroidEntryPoint
class MainActivity : ComponentActivity() {
    private val viewModel: MainViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        )
        setContent {
            val settings by viewModel.settings.collectAsState()
            GamePadTheme(dynamicColor = settings.dynamicColor) {
                GamePadApp(viewModel)
            }
        }
    }

    @SuppressLint("RestrictedApi")
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (viewModel.physicalMapper.onKeyEvent(event)) return true
        return super.dispatchKeyEvent(event)
    }

    override fun onGenericMotionEvent(event: MotionEvent): Boolean {
        if (viewModel.physicalMapper.onMotionEvent(event)) return true
        return super.onGenericMotionEvent(event)
    }
}

@Composable
fun GamePadApp(viewModel: MainViewModel = hiltViewModel()) {
    val navController = rememberNavController()
    val backStack by navController.currentBackStackEntryAsState()
    val currentRoute = backStack?.destination?.route
    val connState by viewModel.connectionState.collectAsState()
    var pendingOpenRemote by remember { mutableStateOf(false) }
    var sawConnecting by remember { mutableStateOf(false) }
    var pendingQrPairing by remember { mutableStateOf<QrPairingPayload?>(null) }

    LaunchedEffect(connState, currentRoute, pendingOpenRemote) {
        if (pendingOpenRemote) {
            when (connState) {
                ConnectionState.CONNECTED -> {
                    pendingOpenRemote = false
                    sawConnecting = false
                    navController.navigate(NavRoute.Remote.route) {
                        launchSingleTop = true
                        popUpTo(NavRoute.Home.route)
                    }
                }
                ConnectionState.CONNECTING, ConnectionState.RECONNECTING -> {
                    sawConnecting = true
                }
                ConnectionState.DISCONNECTED -> {
                    if (sawConnecting) {
                        pendingOpenRemote = false
                        sawConnecting = false
                        viewModel.reportConnectionFailed("Could not reach host over Wi-Fi. Check host app & IP.")
                    }
                }
            }
        }
    }

    Scaffold(
        containerColor = MaterialTheme.colorScheme.background
    ) { innerPadding ->
        NavHost(
            navController = navController,
            startDestination = NavRoute.Home.route,
            modifier = Modifier.padding(innerPadding)
        ) {
            composable(NavRoute.Home.route) {
                HomeScreen(
                    viewModel = viewModel,
                    onPairHost = { host -> navController.navigate(NavRoute.Pairing.create(host)) },
                    onOpenQrScanner = { navController.navigate(NavRoute.QrScanner.route) },
                    onOpenRemote = {
                        if (connState == ConnectionState.CONNECTED) {
                            navController.navigate(NavRoute.Remote.route) { launchSingleTop = true }
                        } else {
                            pendingOpenRemote = true
                            sawConnecting = false
                        }
                    },
                    onOpenHelp = { navController.navigate(NavRoute.About.route) }
                )
            }
            composable(NavRoute.QrScanner.route) {
                QrScannerScreen(
                    // Never pair straight from a scan: show a consent sheet
                    // naming the host first (see pendingQrPairing below).
                    onQrScanned = { qr -> pendingQrPairing = qr },
                    onCancel = { navController.popBackStack() }
                )
            }
            composable(
                route = NavRoute.Pairing.route,
                arguments = listOf(
                    navArgument("hostName") { type = NavType.StringType },
                    navArgument("address") { type = NavType.StringType },
                    navArgument("port") { type = NavType.IntType }
                )
            ) { entry ->
                PairingScreen(
                    viewModel = viewModel,
                    hostName = entry.arguments?.getString("hostName") ?: "Host",
                    address = entry.arguments?.getString("address") ?: "",
                    port = entry.arguments?.getInt("port") ?: 47890,
                    onDone = { navController.popBackStack() }
                )
            }
            composable(NavRoute.Remote.route) {
                RemoteViewScreen(
                    viewModel = viewModel,
                    onExit = { navController.popBackStack() }
                )
            }
            composable(NavRoute.Settings.route) { SettingsScreen(viewModel) }
            composable(NavRoute.About.route) {
                AboutScreen(
                    viewModel = viewModel,
                    onOpenTroubleshooting = { navController.navigate(NavRoute.Troubleshooting.route) }
                )
            }
            composable(NavRoute.Troubleshooting.route) {
                TroubleshootingScreen(onBack = { navController.popBackStack() })
            }
        }

        pendingQrPairing?.let { qr ->
            AlertDialog(
                onDismissRequest = { pendingQrPairing = null },
                title = { Text("Pair with this host?") },
                text = {
                    Text(
                        "\"${qr.name}\" at ${qr.host}:${qr.port}\n\n" +
                            "Pairing lets this host receive keyboard, mouse, and " +
                            "gamepad input from your phone. Only continue if you " +
                            "scanned the code shown on your own computer."
                    )
                },
                confirmButton = {
                    TextButton(onClick = {
                        pendingQrPairing = null
                        val hostIp = qr.host
                        if (!hostIp.isNullOrBlank()) {
                            viewModel.pairWithQrSecret(hostIp, qr.port, qr.secretHex, qr.name) { res ->
                                res.onSuccess {
                                    pendingOpenRemote = true
                                    sawConnecting = false
                                    navController.popBackStack(NavRoute.Home.route, inclusive = false)
                                }.onFailure {
                                    navController.popBackStack(NavRoute.Home.route, inclusive = false)
                                }
                            }
                        }
                    }) { Text("Pair") }
                },
                dismissButton = {
                    TextButton(onClick = { pendingQrPairing = null }) { Text("Cancel") }
                }
            )
        }
    }
}
