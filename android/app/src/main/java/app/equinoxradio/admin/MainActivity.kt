package app.equinoxradio.admin

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ShowChart
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.currentStateAsState
import androidx.lifecycle.compose.LocalLifecycleOwner
import app.equinoxradio.admin.monitor.StreamMonitor
import app.equinoxradio.admin.ui.CoverArt
import app.equinoxradio.admin.ui.debug.DebugScreen
import app.equinoxradio.admin.ui.live.LiveScreen
import app.equinoxradio.admin.ui.producer.ProducerScreen
import app.equinoxradio.admin.ui.settings.SettingsScreen
import app.equinoxradio.admin.ui.setup.SetupScreen
import app.equinoxradio.admin.ui.stats.StatsScreen
import app.equinoxradio.admin.ui.theme.Brand
import app.equinoxradio.admin.ui.theme.EquinoxTheme
import app.equinoxradio.admin.ui.theme.brandScreen
import androidx.compose.runtime.saveable.rememberSaveable
import kotlinx.coroutines.launch

class MainActivity : FragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // Keeps station details out of the recents thumbnail and screenshots by other apps (iOS PrivacyCover).
        if (!BuildConfig.DEBUG) window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        val startTab = intent.getStringExtra("startTab")?.takeIf { BuildConfig.DEBUG }
        if (BuildConfig.DEBUG && intent.getBooleanExtra("skipAppLock", false)) services.lock.bypassForDevelopment()
        setContent { EquinoxTheme { Root(this, startTab) } }
    }
}

enum class Tab(val label: String, val icon: ImageVector) {
    Live("Live", Icons.Filled.Sensors),
    Producer("Producer", Icons.Filled.Tune),
    Stats("Stats", Icons.AutoMirrored.Filled.ShowChart),
    Debug("Debug", Icons.Filled.HealthAndSafety),
    Settings("Settings", Icons.Filled.Settings),
}

@Composable
private fun Root(activity: FragmentActivity, startTab: String?) {
    val s = activity.services
    val lock = s.lock
    var tab by rememberSaveable { mutableStateOf(Tab.entries.firstOrNull { it.name.equals(startTab, true) } ?: Tab.Live) }
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val resumed = lifecycle.isAtLeast(Lifecycle.State.RESUMED)
    val active = resumed && lock.isUnlocked

    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { lock.onBackground() }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { lock.onForeground() }
    LaunchedEffect(resumed, lock.isUnlocked) { if (resumed && !lock.isUnlocked) lock.unlock(activity) }

    if (!lock.isUnlocked) { LockScreen(activity); return }
    if (s.setup.isPresented) {
        BackHandler(enabled = s.settings.isStationConfigured) { s.setup.isPresented = false }
        SetupScreen(s.setup, s.settings, s.access, s.client)
        LaunchedEffect(Unit) { tab = Tab.Live }
        return
    }

    val openSettings = { tab = Tab.Settings }
    Scaffold(
        containerColor = Brand.indigoDeep,
        contentWindowInsets = WindowInsets(0),
        bottomBar = {
            Column {
                MiniPlayer(s.monitor, s.settings)
                NavigationBar(containerColor = Brand.indigo) {
                    Tab.entries.forEach { t ->
                        NavigationBarItem(
                            selected = tab == t, onClick = { tab = t },
                            icon = { Icon(t.icon, null) }, label = { Text(t.label, maxLines = 1) },
                            colors = NavigationBarItemDefaults.colors(selectedIconColor = Brand.pink, selectedTextColor = Brand.pink, indicatorColor = Brand.indigoRaised, unselectedIconColor = Brand.muted, unselectedTextColor = Brand.muted),
                        )
                    }
                }
            }
        },
    ) { pad ->
        Box(Modifier.padding(pad).fillMaxSize()) {
            when (tab) {
                Tab.Live -> LiveScreen(active, openSettings)
                Tab.Producer -> ProducerScreen(active, openSettings)
                Tab.Stats -> StatsScreen(active, openSettings)
                Tab.Debug -> DebugScreen(active, openSettings)
                Tab.Settings -> SettingsScreen()
            }
        }
    }
    NotificationPermission()
}

/** Media playback shows a notification; ask once, when the monitor first plays. */
@Composable
private fun NotificationPermission() {
    val context = LocalContext.current
    val s = context.services
    val launcher = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) {}
    LaunchedEffect(s.monitor.isActive) {
        if (s.monitor.isActive && Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
}

@Composable
private fun LockScreen(activity: FragmentActivity) {
    val lock = activity.services.lock
    val scope = rememberCoroutineScope()
    Column(Modifier.brandScreen().systemBarsPadding().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Spacer(Modifier.weight(1f))
        Box(Modifier.size(140.dp).border(14.dp, Brand.pink.copy(alpha = 0.8f), CircleShape), contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.Fingerprint, null, tint = Brand.ink, modifier = Modifier.size(52.dp))
        }
        Spacer(Modifier.height(24.dp))
        Text("SubWave Admin", color = Brand.ink, fontSize = 28.sp, fontWeight = FontWeight.Black)
        lock.problem?.let { Spacer(Modifier.height(12.dp)); Text(it, color = Brand.amber, fontSize = 13.sp, textAlign = TextAlign.Center) }
        Spacer(Modifier.weight(1f))
        Button(onClick = { scope.launch { lock.unlock(activity) } }, enabled = !lock.isAuthenticating,
            colors = ButtonDefaults.buttonColors(containerColor = Brand.violet), modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
            Icon(Icons.Filled.LockOpen, null); Spacer(Modifier.width(8.dp)); Text("Unlock", fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
        }
        if (BuildConfig.DEBUG && lock.canBypass) TextButton(onClick = { lock.bypassForDevelopment() }) {
            Text("Continue without a screen lock (debug build)", color = Brand.inkSoft, fontSize = 13.sp)
        }
    }
}

/** The Monitor bar, pinned above the tab bar on every tab. */
@Composable
private fun MiniPlayer(monitor: StreamMonitor, settings: AppSettings) {
    val phase = monitor.phase
    val (caption, captionTint) = when (phase) {
        StreamMonitor.Phase.Stopped -> "MONITOR" to Brand.muted
        StreamMonitor.Phase.Connecting -> "CONNECTING…" to Brand.muted
        is StreamMonitor.Phase.Failed -> "MONITOR STOPPED" to Brand.bad
        StreamMonitor.Phase.Playing -> (monitor.lagSeconds?.let { "YOU'RE HEARING · ~${it.toInt()} S BEHIND LIVE" } ?: "YOU'RE HEARING") to Brand.pink
    }
    val primary = when (phase) {
        StreamMonitor.Phase.Stopped -> "Listen to the live stream"
        is StreamMonitor.Phase.Failed -> phase.message
        else -> listOfNotNull(monitor.heard?.title, monitor.heard?.artist).joinToString(" · ").ifEmpty { "Live stream" }
    }
    Row(
        Modifier.padding(horizontal = 12.dp, vertical = 6.dp).fillMaxWidth()
            .background(Brand.indigo.copy(alpha = 0.95f), RoundedCornerShape(18.dp)).border(1.dp, Brand.indigoRaised, RoundedCornerShape(18.dp))
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        CoverArt(settings.coverURL(monitor.heard?.subsonicId), 44.dp)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(caption, color = captionTint, fontSize = 10.sp, fontWeight = FontWeight.SemiBold)
            Text(primary, color = Brand.ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (phase == StreamMonitor.Phase.Stopped) Text("Also wakes a paused DJ", color = Brand.inkSoft, fontSize = 12.sp)
        }
        Box(
            Modifier.size(48.dp).border(3.dp, Brand.pink.copy(alpha = 0.8f), CircleShape).clickable { monitor.toggle() }
                .semantics { contentDescription = if (monitor.isActive) "Stop monitor" else "Play live stream" },
            contentAlignment = Alignment.Center,
        ) {
            if (phase == StreamMonitor.Phase.Connecting) CircularProgressIndicator(Modifier.size(22.dp), color = Brand.ink, strokeWidth = 2.dp)
            else Icon(if (monitor.isActive) Icons.Filled.Stop else Icons.Filled.PlayArrow, null, tint = Brand.ink)
        }
    }
}
