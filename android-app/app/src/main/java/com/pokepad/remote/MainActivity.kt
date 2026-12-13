package com.pokepad.remote

import android.annotation.SuppressLint
import android.os.Bundle
import android.view.KeyEvent
import android.view.MotionEvent
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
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
import com.pokepad.remote.discovery.DiscoveredHost
import com.pokepad.remote.discovery.QrScannerScreen
import com.pokepad.remote.discovery.TransportType
import com.pokepad.remote.service.ConnectionState
import com.pokepad.remote.ui.AboutScreen
import com.pokepad.remote.ui.HomeScreen
import com.pokepad.remote.ui.MainViewModel
import com.pokepad.remote.ui.NavRoute
import com.pokepad.remote.ui.PairingScreen
import com.pokepad.remote.ui.RemoteViewScreen
import com.pokepad.remote.ui.SettingsScreen
import com.pokepad.remote.ui.TroubleshootingScreen
import com.pokepad.remote.ui.theme.PokePadTheme
import dagger.hilt.android.AndroidEntryPoint

@AndroidEntryPoint
class MainActivity : ComponentActivity() {
    private val viewModel: MainViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            val settings by viewModel.settings.collectAsState()
            PokePadTheme(
                dynamicColor = settings.dynamicColor,
                remoteTheme = settings.remoteTheme
            ) {
                PokePadApp(viewModel)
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
fun PokePadApp(viewModel: MainViewModel = hiltViewModel()) {
    val navController = rememberNavController()
    val backStack by navController.currentBackStackEntryAsState()
    val currentRoute = backStack?.destination?.route
    val connState by viewModel.connectionState.collectAsState()
    var pendingOpenRemote by remember { mutableStateOf(false) }
    var sawConnecting by remember { mutableStateOf(false) }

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
                    onQrScanned = { qr ->
                        val hostIp = qr.host
                        if (!hostIp.isNullOrBlank()) {
                            viewModel.pairWithHost(hostIp, qr.port, qr.pin, qr.name) { res ->
                                res.onSuccess {
                                    viewModel.connectToHost(
                                        DiscoveredHost(
                                            id = "wifi:$hostIp:${qr.port}",
                                            name = qr.name,
                                            address = hostIp,
                                            port = qr.port,
                                            transport = TransportType.WIFI
                                        )
                                    )
                                    pendingOpenRemote = true
                                    sawConnecting = false
                                    navController.popBackStack(NavRoute.Home.route, inclusive = false)
                                }
                            }
                        } else {
                            navController.popBackStack()
                        }
                    },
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
    }
}
