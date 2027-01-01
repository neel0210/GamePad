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
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.SportsEsports
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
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
import com.gamepad.remote.ui.theme.Motion
import com.gamepad.remote.ui.theme.rememberReducedMotion
import com.gamepad.remote.ui.AboutScreen
import com.gamepad.remote.ui.AppToast
import com.gamepad.remote.ui.GlassTabBar
import com.gamepad.remote.ui.LocalSheetRecede
import com.gamepad.remote.ui.TabItem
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
    var toastMessage by remember { mutableStateOf<String?>(null) }
    var wasConnected by remember { mutableStateOf(false) }

    LaunchedEffect(connState) {
        if (connState == ConnectionState.CONNECTED && !wasConnected) {
            toastMessage = "Connected"
        }
        wasConnected = connState == ConnectionState.CONNECTED
    }
    LaunchedEffect(toastMessage) {
        if (toastMessage != null) {
            kotlinx.coroutines.delay(2600)
            toastMessage = null
        }
    }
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
    val showTabBar = currentRoute in listOf(
        NavRoute.Home.route, NavRoute.Settings.route, NavRoute.About.route
    )
    val selectedTab = when (currentRoute) {
        NavRoute.Home.route -> 0
        NavRoute.Remote.route -> 1
        NavRoute.Settings.route, NavRoute.About.route -> 2
        else -> -1
    }
    val sheetRecede = remember { mutableFloatStateOf(0f) }
    val reducedMotionRoot = rememberReducedMotion()
    val smoothRecede by animateFloatAsState(
        targetValue = if (reducedMotionRoot) 0f else sheetRecede.floatValue,
        animationSpec = Motion.small(),
        label = "stackRecede"
    )
    CompositionLocalProvider(LocalSheetRecede provides sheetRecede) {
    Box(modifier = Modifier.fillMaxSize().background(Color.Black)) {
    Scaffold(
        modifier = Modifier.graphicsLayer {
            val s = 1f - (0.08f * smoothRecede)
            scaleX = s
            scaleY = s
            shape = RoundedCornerShape((18f * smoothRecede).dp)
            clip = smoothRecede > 0.01f
            alpha = 1f - (0.14f * smoothRecede)
        },
        containerColor = MaterialTheme.colorScheme.background,
        bottomBar = {
            if (showTabBar) {
                GlassTabBar(
                    tabs = listOf(
                        TabItem("Home", Icons.Rounded.Home),
                        TabItem("Remote", Icons.Rounded.SportsEsports),
                        TabItem("Settings", Icons.Rounded.Settings)
                    ),
                    selectedIndex = selectedTab,
                    onSelect = { index ->
                        when (index) {
                            0 -> navController.navigate(NavRoute.Home.route) {
                                launchSingleTop = true
                                popUpTo(NavRoute.Home.route) { inclusive = false }
                            }
                            1 -> {
                                if (connState == ConnectionState.CONNECTED) {
                                    navController.navigate(NavRoute.Remote.route) { launchSingleTop = true }
                                } else {
                                    toastMessage = "Pair a computer first"
                                    navController.navigate(NavRoute.Home.route) { launchSingleTop = true }
                                }
                            }
                            2 -> navController.navigate(NavRoute.Settings.route) { launchSingleTop = true }
                        }
                    }
                )
            }
        }
    ) { innerPadding ->
        Box(modifier = Modifier.fillMaxSize()) {
        val reducedMotion = rememberReducedMotion()
        fun tabOrder(route: String?): Int = when (route) {
            NavRoute.Home.route -> 0
            NavRoute.Remote.route -> 1
            NavRoute.Settings.route, NavRoute.About.route, NavRoute.Troubleshooting.route -> 2
            else -> 0
        }
        NavHost(
            navController = navController,
            startDestination = NavRoute.Home.route,
            enterTransition = {
                val dir = if (tabOrder(targetState.destination.route) >= tabOrder(initialState.destination.route)) 1 else -1
                if (reducedMotion) fadeIn(tween(Motion.REDUCED_FADE_MS))
                else slideInHorizontally(Motion.small()) { w -> (w * 0.14f * dir).toInt() } + fadeIn(tween(Motion.FADE_MS))
            },
            exitTransition = {
                val dir = if (tabOrder(targetState.destination.route) >= tabOrder(initialState.destination.route)) 1 else -1
                if (reducedMotion) fadeOut(tween(Motion.REDUCED_FADE_MS))
                else slideOutHorizontally(Motion.small()) { w -> (-w * 0.10f * dir).toInt() } + fadeOut(tween(Motion.FADE_MS))
            },
            popEnterTransition = {
                if (reducedMotion) fadeIn(tween(Motion.REDUCED_FADE_MS))
                else slideInHorizontally(Motion.small()) { w -> (-w * 0.14f).toInt() } + fadeIn(tween(Motion.FADE_MS))
            },
            popExitTransition = {
                if (reducedMotion) fadeOut(tween(Motion.REDUCED_FADE_MS))
                else slideOutHorizontally(Motion.small()) { w -> (w * 0.14f).toInt() } + fadeOut(tween(Motion.FADE_MS))
            },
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
        AppToast(
            message = toastMessage,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = if (showTabBar) 96.dp else 28.dp)
        )
        }
    }
    }
    }
}
