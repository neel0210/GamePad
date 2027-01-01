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
import com.gamepad.remote.discovery.QrScannerScreen
import com.gamepad.remote.protocol.ProtocolConstants
import com.gamepad.remote.service.ConnectionState
import com.gamepad.remote.ui.AboutScreen
import com.gamepad.remote.ui.ActivationScreen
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

    override fun onResume() {
        super.onResume()
        viewModel.refreshLicenseHeartbeat()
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

    val isImmersiveRoute = currentRoute == NavRoute.Remote.route || currentRoute == NavRoute.QrScanner.route
    Scaffold(
        containerColor = MaterialTheme.colorScheme.background
    ) { innerPadding ->
        NavHost(
            navController = navController,
            startDestination = NavRoute.Home.route,
            modifier = if (isImmersiveRoute) Modifier else Modifier.padding(innerPadding)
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
                        // Host-less QRs are resolved against discovered
                        // hosts inside pairWithQr (with an explanatory
                        // error on Home if none matches) instead of
                        // silently popping back.
                        viewModel.pairWithQr(qr) { res ->
                            res.onSuccess {
                                pendingOpenRemote = true
                                sawConnecting = false
                            }
                            navController.popBackStack(NavRoute.Home.route, inclusive = false)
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
                    port = entry.arguments?.getInt("port") ?: ProtocolConstants.DEFAULT_HOST_PORT,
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
