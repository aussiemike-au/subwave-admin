package app.equinoxradio.admin.ui.live

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.HelpOutline
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.equinoxradio.admin.AppSettings
import app.equinoxradio.admin.data.*
import app.equinoxradio.admin.monitor.StreamMonitor
import app.equinoxradio.admin.net.AdminAccess
import app.equinoxradio.admin.net.CountryLookup
import app.equinoxradio.admin.net.TokenScope
import app.equinoxradio.admin.services
import app.equinoxradio.admin.ui.CoverArt
import app.equinoxradio.admin.ui.PersonaAvatar
import app.equinoxradio.admin.ui.TakeoverTiming
import app.equinoxradio.admin.ui.isMetered
import app.equinoxradio.admin.ui.setup.SetupFlow
import app.equinoxradio.admin.ui.theme.*
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LiveScreen(pollingActive: Boolean, openSettings: () -> Unit) {
    val s = LocalContext.current.services
    val model = s.live
    val scope = rememberCoroutineScope()
    var refreshing by remember { mutableStateOf(false) }

    LaunchedEffect(pollingActive, s.settings.apiBase, s.access.canPoll) { if (pollingActive) model.run() }

    PullToRefreshBox(refreshing, onRefresh = { scope.launch { refreshing = true; model.refreshAll(); refreshing = false } }, modifier = Modifier.brandScreen()) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            ScreenTitle("Live") { EndpointChip(s.settings) }
            AdminBanner(openSettings)
            StatusStrip(model)
            ShowCard(model, s.settings, s.access)
            NowPlayingCard(model, s.settings)
            SeamsCard(model, s.access)
            WhyPanel(model, s.settings, s.access, pollingActive)
            QueueCard(model, s.settings)
            BoothFeedCard(model)
            ListenersCard(model, s.access, s.monitor, s.countries)
        }
    }
}

/** Large left-aligned screen title, as on iOS. */
@Composable
fun ScreenTitle(title: String, trailing: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().statusBarsPadding().padding(top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = Brand.ink, fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        trailing()
    }
}

@Composable
private fun EndpointChip(settings: AppSettings) =
    Badge(settings.endpoint.label, if (settings.endpoint == AppSettings.Endpoint.Lan) Icons.Filled.Home else Icons.Filled.Public,
        if (settings.endpoint == AppSettings.Endpoint.Lan) Brand.amber else Brand.violet)

// ---------------------------------------------------------------- banner

/** Explains why station panels are empty, and never offers an automatic retry. */
@Composable
fun AdminBanner(openSettings: () -> Unit) {
    val s = LocalContext.current.services
    val access = s.access
    val setup = s.setup
    val now = rememberNow()
    when {
        !s.settings.isStationConfigured -> Banner(Icons.Filled.Podcasts, Brand.violet, "Add your station", "Tell the app where your SUB/WAVE station is, then pair this phone.") { setup.open(SetupFlow.Step.Station) }
        access.isLockedOut -> Banner(Icons.Filled.Lock, Brand.bad, "Admin access locked out",
            "Too many failed sign-ins. Nothing will be sent until it clears in ${Durations.countdown(access.lockoutUntil ?: 0, now)}.", openSettings)
        access.credentialState == AdminAccess.CredentialState.None -> Banner(Icons.Filled.PhonelinkRing, Brand.violet, "Pair this phone",
            "Seams, jingles, countries and slot timing need this phone paired with the station. Takes a minute.") { setup.open(SetupFlow.Step.Pair) }
        access.credentialState == AdminAccess.CredentialState.Unverified -> Banner(Icons.Filled.Key, Brand.amber, "Verify sign-in",
            "It's saved but hasn't been checked yet. Station panels stay off until it is.", openSettings)
        access.credentialState == AdminAccess.CredentialState.Rejected && access.usesToken -> Banner(Icons.Filled.Warning, Brand.bad, "Phone unpaired by the station",
            "Its key was refused, probably removed in the web admin. Tap to pair again.") { setup.open(SetupFlow.Step.Pair) }
        access.credentialState == AdminAccess.CredentialState.Rejected -> Banner(Icons.Filled.Warning, Brand.bad, "Admin password rejected",
            "Admin polling has stopped. Re-enter the credentials in Settings, or pair this phone instead.", openSettings)
        else -> Unit
    }
}

@Composable
private fun Banner(icon: ImageVector, tint: Color, title: String, detail: String, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).background(tint.copy(alpha = 0.15f), RoundedCornerShape(16.dp))
            .border(1.dp, tint.copy(alpha = 0.6f), RoundedCornerShape(16.dp)).padding(14.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(24.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(title, color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
            Text(detail, color = Brand.inkSoft, fontSize = 15.sp)
        }
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = Brand.muted)
    }
}

// ---------------------------------------------------------------- status strip

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun StatusStrip(model: LiveModel) {
    val now = rememberNow()
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            when (model.status) {
                LiveModel.StationStatus.Unknown -> Badge("Connecting…", Icons.Filled.Sensors, Brand.muted)
                LiveModel.StationStatus.Restarting -> Badge("Controller restarting", Icons.Filled.Refresh, Brand.amber)
                is LiveModel.StationStatus.Unreachable -> Badge("Unreachable", Icons.Filled.WifiOff, Brand.bad)
                LiveModel.StationStatus.Ok -> Unit
            }
            model.nowPlaying?.streamOnline?.let { online ->
                if (online) Badge("On air", Icons.Filled.Podcasts, Brand.good) else Badge("Off air", Icons.Filled.PortableWifiOff, Brand.bad)
            }
            when (model.djPause) {
                LiveModel.DJPause.StreamIdle -> Badge("Paused, nobody listening", Icons.Filled.PauseCircle, Brand.amber)
                LiveModel.DJPause.NoListeners -> Badge("DJ paused, nobody listening", Icons.Filled.PauseCircle, Brand.amber)
                LiveModel.DJPause.ProbablyNoListeners -> Badge("DJ probably paused, nobody listening", Icons.Filled.PauseCircle, Brand.amber)
                LiveModel.DJPause.None -> Unit
            }
            if (model.state?.musicStarved == true) {
                val since = model.state?.musicStarvedSince?.let { " since ${model.clock.time(it.epochMs)}" } ?: ""
                Badge("Emergency loop$since", Icons.Filled.Report, Brand.bad)
            }
            model.nowPlaying?.listeners?.let { l -> l.current?.let { c -> Badge("$c listening${l.peak?.let { " · peak $it" } ?: ""}", Icons.Filled.Headphones, Brand.violet) } }
            model.takeover?.expiresAt?.epochMs?.let { ends -> Badge("Takeover · ${Durations.countdown(ends, now)} left", Icons.Filled.Bolt, Brand.pink) }
        }
        (model.status as? LiveModel.StationStatus.Unreachable)?.let { Text(it.message, color = Brand.inkSoft, fontSize = 13.sp) }
    }
}

// ---------------------------------------------------------------- show

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ShowCard(model: LiveModel, settings: AppSettings, access: AdminAccess) {
    val now = rememberNow()
    BrandCard {
        val show = model.nowPlaying?.activeShow
        Row(verticalAlignment = Alignment.Top) {
            PersonaAvatar(show?.persona?.avatar?.let(settings::apiURL), show?.persona?.name ?: model.nowPlaying?.dj?.name, 56.dp)
            Spacer(Modifier.width(14.dp))
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                val name = if (model.takeover != null && model.takeover?.showId == null) "Default programming" else show?.name ?: model.nowPlaying?.session?.show ?: "—"
                Text(name, color = Brand.ink, fontWeight = FontWeight.Bold, fontSize = 20.sp)
                (show?.persona?.name ?: model.nowPlaying?.dj?.name)?.let { host ->
                    val guests = show?.guests?.mapNotNull { it.name } ?: emptyList()
                    Text(if (guests.isEmpty()) "with $host" else "with $host and ${guests.joinToString(", ")}", color = Brand.inkSoft, fontSize = 15.sp)
                }
                model.nowPlaying?.context?.activeShow?.topic?.takeIf { it.isNotEmpty() }?.let {
                    Text(it, color = Brand.muted, fontSize = 13.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        show?.guests?.takeIf { it.isNotEmpty() }?.let { guests ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { guests.forEach { PersonaAvatar(it.avatar?.let(settings::apiURL), it.name, 30.dp) } }
        }
        HorizontalDivider(color = Brand.indigoRaised)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(if (model.takeover == null) "Slot ends in" else "Takeover ends in", color = Brand.muted, fontSize = 12.sp)
                val end = model.slotEndsAtMs
                if (end != null && end > now) Text(Durations.countdown(end, now), color = Brand.ink, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
                else Text(if (access.canPoll) "—" else "Needs this phone paired", color = Brand.inkSoft, fontSize = 15.sp)
            }
            if (model.state?.pickerBusy == true) {
                CircularProgressIndicator(Modifier.size(14.dp), color = Brand.amber, strokeWidth = 2.dp)
                Spacer(Modifier.width(6.dp)); Text("Picking…", color = Brand.amber, fontSize = 12.sp)
            }
        }
        val ends = model.takeover?.expiresAt?.epochMs
        val track = model.currentTrackEnd
        if (ends != null && track != null) TakeoverTiming.overrunMs(track.second, ends)?.let { over ->
            Text("The current track runs until ${model.clock.time(track.second)}, so this takeover overruns by about ${Durations.short(over / 1000.0)}.", color = Brand.amber, fontSize = 13.sp)
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (model.state?.autoPick == true && model.djPause != LiveModel.DJPause.None) Badge("AI picking paused", Icons.Filled.PauseCircle, Brand.amber)
            else ToggleBadge("AI picking", model.state?.autoPick)
            ToggleBadge("DJ links", model.state?.autoLink)
        }
    }
}

@Composable
private fun ToggleBadge(name: String, on: Boolean?) = when (on) {
    true -> Badge("$name on", Icons.Filled.CheckCircle, Brand.good)
    false -> Badge("$name off", Icons.Filled.Cancel, Brand.amber)
    null -> Badge("$name —", null, Brand.muted)
}

// ---------------------------------------------------------------- now playing

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun NowPlayingCard(model: LiveModel, settings: AppSettings) {
    BrandCard("Now playing", Icons.Filled.GraphicEq) {
        val track = model.nowPlaying?.nowPlaying
        if (track == null) {
            QuietText(if (model.status == LiveModel.StationStatus.Unknown) "Loading…" else "Nothing reported as playing.")
            return@BrandCard
        }
        Row(verticalAlignment = Alignment.Top) {
            CoverArt(settings.coverURL(track.subsonicId), 112.dp)
            Spacer(Modifier.width(14.dp))
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(track.title ?: "Unknown title", color = Brand.ink, fontWeight = FontWeight.Bold, fontSize = 20.sp)
                Text(track.artist ?: "Unknown artist", color = Brand.inkSoft, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                Text(listOfNotNull(track.album, track.year?.toString()).joinToString(" · "), color = Brand.muted, fontSize = 15.sp)
            }
        }
        val current = model.state?.current?.takeIf { c -> c.subsonicId == null || track.subsonicId == null || c.subsonicId == track.subsonicId }
        // The operator view is the live edge, so bufferSeconds isn't subtracted.
        val duration = track.duration
        val started = current?.startedAt?.epochMs
        if (duration != null && duration > 0 && started != null) {
            val now = rememberNow()
            val elapsed = ((now - started) / 1000.0).coerceIn(0.0, duration)
            LinearProgressIndicator(progress = { (elapsed / duration).toFloat() }, color = Brand.pink, trackColor = Brand.indigoRaised, modifier = Modifier.fillMaxWidth())
            Row { Text(Durations.clock(elapsed), color = Brand.muted, fontSize = 12.sp); Spacer(Modifier.weight(1f)); Text("-" + Durations.clock(duration - elapsed), color = Brand.muted, fontSize = 12.sp) }
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            current?.let { c ->
                SourceBadge(c)
                c.block?.let { Badge(it.label ?: "Block", Icons.Filled.Layers, Brand.violet) }
                if (c.stemSeam == true) Badge("Stem blend", Icons.Filled.Waves, Brand.pink)
            }
            track.genre?.let { Badge(it, null, Brand.indigoRaised) }
            track.bpm?.let { Badge("${Math.round(it)} BPM", null, Brand.indigoRaised) }
            track.musicalKey?.let { Badge("Key $it", null, Brand.indigoRaised) }
            track.energy?.let { Badge("${it.replaceFirstChar(Char::uppercase)} energy", null, Brand.indigoRaised) }
            track.moods?.forEach { Badge(it, null, Brand.indigoRaised) }
        }
        model.state?.nextTransition?.takeIf { it.isNotEmpty() }?.let { Text("Next transition: $it", color = Brand.inkSoft, fontSize = 13.sp) }
    }
}

@Composable
fun SourceBadge(item: QueueItem) {
    fun requested(label: String) = item.requestedBy?.takeIf { it.isNotEmpty() }?.let { "$label · $it" } ?: label
    when (item.source) {
        "ai" -> Badge("AI pick", Icons.Filled.AutoAwesome, Brand.violet)
        "auto" -> Badge("Auto playlist", Icons.Filled.Shuffle, Brand.muted)
        "request" -> Badge(requested("Request"), Icons.Filled.RecordVoiceOver, Brand.pink)
        "studio" -> Badge("Studio", Icons.Filled.Tune, Brand.amber)
        "block" -> Badge("Block", Icons.Filled.Layers, Brand.violet)
        null -> if (item.requestedBy != null) Badge(requested("Request"), Icons.Filled.RecordVoiceOver, Brand.pink)
        else -> Badge(item.source, null, Brand.muted)
    }
}

// ---------------------------------------------------------------- why this track

@Composable
private fun WhyPanel(model: LiveModel, settings: AppSettings, access: AdminAccess, pollingActive: Boolean) {
    val context = LocalContext.current
    var showDebug by remember { mutableStateOf(false) }
    val current = model.state?.current
    val isAIPick = current?.source == "ai" || current?.source == null
    BrandCard("Why this track", Icons.AutoMirrored.Filled.HelpOutline) {
        val explanation = when (current?.source) {
            "auto" -> when (model.djPause) {
                LiveModel.DJPause.StreamIdle, LiveModel.DJPause.NoListeners -> "Auto playlist: AI picking is paused because nobody's listening"
                LiveModel.DJPause.ProbablyNoListeners -> "Auto playlist: AI picking is probably paused because nobody's listening"
                LiveModel.DJPause.None -> if (model.state?.autoPick == false) "Auto playlist: AI picking is switched off" else "Auto playlist fallback"
            }
            "request" -> current.requestedBy?.let { "Listener request from $it" } ?: "Listener request"
            "studio" -> "Queued from the studio"
            "block" -> "Part of the block ${current.block?.label ?: ""}".trim()
            "ai", null -> null
            else -> "Source: ${current.source}"
        }
        explanation?.let { Text(it, color = Brand.amber, fontWeight = FontWeight.SemiBold, fontSize = 15.sp) }
        val notes = model.pickNotes
        if (notes.current.isEmpty()) QuietText(if (isAIPick) "No picker notes for this track in the recent log." else "No picker notes: the DJ didn't choose this track.")
        notes.current.forEach { Note(it, model) }
        if (notes.upcoming.isNotEmpty()) { Text("For Up next", color = Brand.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold); notes.upcoming.take(2).forEach { Note(it, model) } }
        if (notes.earlier.isNotEmpty()) { Text("Earlier picks", color = Brand.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold); notes.earlier.take(if (isAIPick) 2 else 3).forEach { Note(it, model, dimmed = true) } }

        TextButton(onClick = { showDebug = !showDebug }, contentPadding = PaddingValues(0.dp)) {
            Text("Intent and intro script", color = Brand.inkSoft, fontWeight = FontWeight.SemiBold)
            Icon(if (showDebug) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore, null, tint = Brand.inkSoft)
        }
        if (showDebug) {
            val allowed = access.canPoll(TokenScope.Admin) && (!isMetered(context) || settings.debugOnMetered)
            when {
                !access.canPoll(TokenScope.Admin) -> QuietText("Needs the admin scope (the debug read includes private station details).")
                !allowed -> QuietText("Paused on mobile data: /debug is about 1.2 MB per call. You can allow it in Settings.")
                else -> {
                    LaunchedEffect(pollingActive, settings.debugPollSeconds) { if (pollingActive) model.runDebug() }
                    val dc = model.debug?.queue?.current
                    when {
                        dc != null -> {
                            if (dc.title != model.nowPlaying?.nowPlaying?.title && dc.title != null) Text("For “${dc.title}” (the queue has moved on)", color = Brand.amber, fontSize = 12.sp)
                            Labelled("Intent", dc.intent); Labelled("Intro script", dc.introScript)
                        }
                        model.debugError != null -> QuietText(model.debugError!!)
                        else -> CircularProgressIndicator(Modifier.size(20.dp), color = Brand.inkSoft)
                    }
                }
            }
        }
    }
}

@Composable
private fun Note(e: DJLogEntry, model: LiveModel, dimmed: Boolean = false) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row { Text(e.kind ?: "", color = if (dimmed) Brand.muted else Brand.amber, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f)); Text(model.clock.time(e.t?.epochMs), color = Brand.muted, fontSize = 12.sp) }
        Text(e.message ?: "", color = if (dimmed) Brand.inkSoft else Brand.ink, fontSize = 15.sp)
        e.meta["reason"].str?.let { Text(it, color = if (dimmed) Brand.muted else Brand.inkSoft, fontSize = 13.sp) }
    }
}

@Composable
private fun Labelled(label: String, value: String?) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(label, color = Brand.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        SelectionContainer { Text(value?.takeIf { it.isNotEmpty() } ?: "None", color = if (value.isNullOrEmpty()) Brand.muted else Brand.ink, fontSize = 15.sp) }
    }
}

// ---------------------------------------------------------------- queue and history

@Composable
private fun QueueCard(model: LiveModel, settings: AppSettings) {
    var showAll by remember { mutableStateOf(false) }
    BrandCard("Up next", Icons.AutoMirrored.Filled.QueueMusic) {
        val upcoming = model.state?.upcoming ?: emptyList()
        if (upcoming.isEmpty()) QuietText(if (model.djPause == LiveModel.DJPause.None) "Nothing queued yet." else "Nothing queued: DJ paused while nobody's listening.")
        upcoming.forEach { item -> TrackRow(item, settings.coverURL(item.subsonicId)) { if (item.sent == true) Icon(Icons.Filled.Lock, "Loaded into the mixer", tint = Brand.amber) } }
    }
    BrandCard("Recently played", Icons.Filled.History) {
        val history = model.state?.history ?: emptyList()
        if (history.isEmpty()) QuietText("No history yet.")
        history.take(if (showAll) history.size else 8).forEach { item ->
            TrackRow(item, settings.coverURL(item.subsonicId), showSource = false) { Text(model.clock.time(item.startedAt?.epochMs), color = Brand.muted, fontSize = 12.sp) }
        }
        if (history.size > 8) TextButton(onClick = { showAll = !showAll }) { Text(if (showAll) "Show fewer" else "Show all ${history.size}", color = Brand.pink, fontWeight = FontWeight.SemiBold) }
    }
}

@Composable
private fun TrackRow(item: QueueItem, cover: String?, showSource: Boolean = true, trailing: @Composable () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        CoverArt(cover, 44.dp)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(item.title ?: "Unknown title", color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(item.artist ?: "Unknown artist", color = Brand.inkSoft, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (showSource) Box(Modifier.padding(top = 2.dp)) { SourceBadge(item) }
        }
        Spacer(Modifier.width(8.dp))
        trailing()
    }
}

// ---------------------------------------------------------------- booth feed

@Composable
private fun BoothFeedCard(model: LiveModel) {
    var showAll by remember { mutableStateOf(false) }
    var expanded by remember { mutableStateOf(false) }
    val messages = (model.session?.messages ?: emptyList()).reversed().let { all -> if (showAll) all else all.filter { it.isOnAir } }
    BrandCard("Booth feed", Icons.Filled.Mic) {
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            listOf(false to "On air", true to "Everything").forEachIndexed { i, (v, label) ->
                SegmentedButton(showAll == v, { showAll = v }, SegmentedButtonDefaults.itemShape(i, 2),
                    colors = SegmentedButtonDefaults.colors(activeContainerColor = Brand.indigoRaised, activeContentColor = Brand.ink, inactiveContainerColor = Brand.indigo, inactiveContentColor = Brand.inkSoft)) { Text(label) }
            }
        }
        if (messages.isEmpty()) QuietText(if (showAll) "No session messages." else "Nothing said on air this session yet.")
        messages.take(if (expanded) messages.size else 6).forEach { m ->
            Column(Modifier.padding(vertical = 2.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    m.speaker?.let { Text(it, color = Brand.pink, fontWeight = FontWeight.Bold, fontSize = 12.sp) }
                    if (showAll) m.role?.let { Text(it, color = Brand.violet, fontWeight = FontWeight.SemiBold, fontSize = 12.sp) }
                    m.kind?.let { Text(it, color = Brand.amber, fontSize = 12.sp) }
                    Spacer(Modifier.weight(1f))
                    Text(model.clock.time(m.t?.epochMs), color = Brand.muted, fontSize = 12.sp)
                }
                val say = m.meta["say"].str
                val text = if (m.role == "dj" && !say.isNullOrEmpty() && !showAll) say else m.text ?: ""
                SelectionContainer { Text(text, color = Brand.ink, fontSize = 15.sp) }
            }
        }
        if (messages.size > 6) TextButton(onClick = { expanded = !expanded }) { Text(if (expanded) "Show fewer" else "Show all ${messages.size}", color = Brand.pink, fontWeight = FontWeight.SemiBold) }
    }
}

// ---------------------------------------------------------------- listeners, requests, likes

@Composable
private fun ListenersCard(model: LiveModel, access: AdminAccess, monitor: StreamMonitor, countries: CountryLookup) {
    val context = LocalContext.current
    BrandCard("Listeners", Icons.Filled.Headphones) {
        model.nowPlaying?.listeners?.let { l ->
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.Bottom) {
                Stat("${l.current ?: 0}", if (monitor.isActive) "now, including you" else "now")
                Stat("${l.peak ?: 0}", "peak")
            }
        }
        if (!access.canPoll) {
            QuietText("Countries and connection details need this phone paired (or a verified admin login).")
        } else {
            CountryCounts(model)
            if (access.allows(TokenScope.Admin)) Connections(model, countries, context)
        }
    }
    if (access.canPoll) {
        if (access.allows(TokenScope.Admin)) BrandCard("Requests", Icons.Filled.RecordVoiceOver) { Requests(model) }
        BrandCard("Likes", Icons.Filled.Favorite) { Likes(model) }
    }
}

@Composable
private fun Stat(value: String, label: String) {
    Column { Text(value, color = Brand.ink, fontSize = 34.sp, fontWeight = FontWeight.Bold); Text(label, color = Brand.muted, fontSize = 12.sp) }
}

/** "🇦🇺 3 · 🇩🇪 1": web-player sessions by country over the last hour (read scope, no addresses). */
@Composable
private fun CountryCounts(model: LiveModel) {
    val rows = (model.audience?.countries ?: emptyList()).mapNotNull { c ->
        val code = c.country?.takeIf { it.length == 2 } ?: return@mapNotNull null
        val n = c.count?.takeIf { it > 0 } ?: return@mapNotNull null
        code to n
    }.sortedByDescending { it.second }
    if (rows.isNotEmpty()) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(rows.joinToString(" · ") { "${countryFlag(it.first)} ${it.second}" }, color = Brand.ink, fontSize = 20.sp)
            Text("Sessions by country, last hour (web player)", color = Brand.muted, fontSize = 12.sp)
        }
    } else if (model.audience != null) QuietText("No web-player sessions in the last hour.")
}

@Composable
private fun Connections(model: LiveModel, countries: CountryLookup, context: android.content.Context) {
    val rows = model.connections?.connections
    LaunchedEffect(rows?.mapNotNull { it.ip }) { countries.resolve(rows?.map { it.ip } ?: emptyList()) }
    model.connectionsError?.let { Text(it, color = Brand.amber, fontSize = 13.sp) }
    if (rows == null) { if (model.connectionsError == null) CircularProgressIndicator(Modifier.size(20.dp), color = Brand.inkSoft); return }
    if (rows.isEmpty()) QuietText("No open stream connections.")
    rows.forEach { row ->
        Row(verticalAlignment = Alignment.Top) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(ListenerDisplay.device(row.userAgent), color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                    if (StreamMonitor.isOwnConnection(context, row.userAgent)) Badge("You · this phone", Icons.Filled.Person, Brand.pink)
                }
                val country = countries.country(row.ip)?.let { "${countryFlag(it)} $it" }
                Text(listOfNotNull(row.mount, ListenerDisplay.address(row.ip), country).joinToString(" · "), color = Brand.inkSoft, fontSize = 12.sp)
            }
            Text(Durations.short(row.connectedSeconds ?: 0.0), color = Brand.muted, fontSize = 12.sp)
        }
    }
    if (rows.any { countries.country(it.ip) != null }) Text(CountryLookup.ATTRIBUTION, color = Brand.muted, fontSize = 11.sp)
}

@Composable
private fun Requests(model: LiveModel) {
    val items = model.requests?.requests?.take(5) ?: emptyList()
    if (items.isEmpty()) QuietText(if (model.requests == null) "Loading…" else "No requests yet.")
    items.forEach { r ->
        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row { Text("“${r.text ?: ""}”", color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 2, modifier = Modifier.weight(1f)); Text(model.clock.dayAndTime(r.t?.epochMs), color = Brand.muted, fontSize = 12.sp) }
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                when (r.status) {
                    "resolved" -> Badge("Picked", Icons.Filled.Check, Brand.good)
                    "pending" -> Badge("Pending", Icons.Filled.HourglassTop, Brand.amber)
                    "failed" -> Badge("Failed", Icons.Filled.Close, Brand.bad)
                    else -> Badge(r.status ?: "Unknown", null, Brand.muted)
                }
                val t = r.track
                if (t?.title != null) Text("→ ${t.title}${t.artist?.let { " · $it" } ?: ""}", color = Brand.inkSoft, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                else r.message?.let { Text(it, color = Brand.inkSoft, fontSize = 13.sp, maxLines = 2) }
            }
        }
    }
}

@Composable
private fun Likes(model: LiveModel) {
    model.likes?.totals?.let { Text("${it.total ?: 0} likes across ${it.songs ?: 0} songs", color = Brand.inkSoft, fontSize = 15.sp) }
    val recent = model.likes?.recent?.take(5) ?: emptyList()
    if (recent.isEmpty()) QuietText(if (model.likes == null) "Loading…" else "No likes yet.")
    recent.forEach { like ->
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.Favorite, null, tint = Brand.pink, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Column(Modifier.weight(1f)) {
                Text(like.title ?: "Unknown", color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1)
                Text(like.artist ?: "", color = Brand.inkSoft, fontSize = 12.sp, maxLines = 1)
            }
            Text(model.clock.dayAndTime(like.likedAt?.epochMs), color = Brand.muted, fontSize = 12.sp)
        }
    }
}
