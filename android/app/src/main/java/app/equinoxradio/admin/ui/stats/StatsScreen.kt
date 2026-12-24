package app.equinoxradio.admin.ui.stats

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.equinoxradio.admin.data.StatsResponse
import app.equinoxradio.admin.monitor.StreamMonitor
import app.equinoxradio.admin.net.CountryLookup
import app.equinoxradio.admin.services
import app.equinoxradio.admin.ui.live.AdminBanner
import app.equinoxradio.admin.ui.live.ScreenTitle
import app.equinoxradio.admin.ui.theme.*
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import java.util.Locale

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StatsScreen(pollingActive: Boolean, openSettings: () -> Unit) {
    val s = LocalContext.current.services
    val model = s.stats
    val scope = rememberCoroutineScope()
    var refreshing by remember { mutableStateOf(false) }

    LaunchedEffect(pollingActive, s.access.canPoll, s.settings.apiBase, model.range) {
        if (pollingActive && s.access.canPoll) model.run()
    }

    PullToRefreshBox(refreshing, onRefresh = { scope.launch { refreshing = true; model.load(); refreshing = false } }, modifier = Modifier.brandScreen()) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            ScreenTitle("Stats")
            AdminBanner(openSettings)
            // One filter row; it scopes everything below.
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                StatsModel.Range.entries.forEachIndexed { i, r ->
                    SegmentedButton(model.range == r, { model.range = r }, SegmentedButtonDefaults.itemShape(i, StatsModel.Range.entries.size), icon = {},
                        colors = SegmentedButtonDefaults.colors(activeContainerColor = Brand.indigoRaised, activeContentColor = Brand.ink, inactiveContainerColor = Brand.indigo, inactiveContentColor = Brand.inkSoft)) { Text(r.label, fontSize = 13.sp) }
                }
            }
            model.errors.forEach { Text(it, color = Brand.amber, fontSize = 13.sp) }
            // Refetch keeps the frame: dim the old render, don't blank it.
            Column(Modifier.alpha(if (model.isLoading && model.loadedRange != model.range) 0.5f else 1f), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                ListenersSection(model)
                AudienceSection(model)
                if (s.access.allows(app.equinoxradio.admin.net.TokenScope.Admin)) ConnectionsSection(model, s.countries)
                InteractionsSection(model)
                BrainSection(model.stats)
            }
        }
    }
}

@Composable
private fun ListenersSection(model: StatsModel) {
    val points = model.listenerSeries
    val peak = model.listenerPeak
    val range = model.loadedRange ?: model.range
    BrandCard("Listeners", Icons.Filled.Headphones) {
        Row {
            StatTile("Now", model.listeners?.current?.toString() ?: "—", Modifier.weight(1f))
            StatTile(if (range.listenersTruncated) "Peak, last 7 d" else "Peak, ${range.label}", peak?.count?.toString() ?: "—", Modifier.weight(1f),
                peak?.let { if (range.spansDays) model.clock.dayAndTime(it.t) else model.clock.time(it.t) })
        }
        if (points.isEmpty()) QuietText(if (model.listeners == null) "Loading…" else "No samples in this range.")
        else {
            ListenerChart(points, peak, model.clock, range.spansDays)
            val bucket = when { range.bucketSeconds >= 3600 -> "hour"; range.bucketSeconds >= 300 -> "5 min"; else -> "minute" }
            Text("Highest count in each $bucket. Drag across the chart to read a time." + if (range.listenersTruncated) " Listener history keeps 7 days, so this shows the last 7." else "",
                color = Brand.muted, fontSize = 12.sp)
            DataTable(tableRows(points, range, model))
        }
    }
}

/** A readable table twin: hourly or daily peaks, not every bucket. */
private fun tableRows(points: List<StatsModel.ListenerPoint>, range: StatsModel.Range, model: StatsModel): List<Pair<String, String>> {
    val zone = model.clock.zone
    val byDay = range.spansDays
    val peaks = HashMap<Long, Int>()
    for (p in points) {
        val z = Instant.ofEpochMilli(p.t).atZone(zone)
        val key = (if (byDay) z.truncatedTo(ChronoUnit.DAYS) else z.truncatedTo(ChronoUnit.HOURS)).toInstant().toEpochMilli()
        peaks[key] = maxOf(peaks[key] ?: 0, p.count)
    }
    return peaks.entries.sortedByDescending { it.key }.map { (if (byDay) model.clock.dayAndTime(it.key) else model.clock.time(it.key)) to "${it.value}" }
}

@Composable
private fun AudienceSection(model: StatsModel) {
    BrandCard("Audience", Icons.Filled.Public) {
        val audience = model.audience
        if (audience == null) { QuietText("Loading…"); return@BrandCard }
        val range = model.loadedRange ?: model.range
        StatTile("Sessions, ${range.label}", (audience.sessions ?: 0).grouped())
        audience.days?.takeIf { it.size >= 3 }?.let { days ->
            SessionsByDayChart(days)
            DataTable(days.reversed().map { (it.date ?: "") to "${it.sessions ?: 0}" })
        }
        Section("Countries"); RankedBars((audience.countries ?: emptyList()).map { BarRow(countryName(it.country), it.count ?: 0) })
        Section("Referrers"); RankedBars((audience.referrers ?: emptyList()).map { BarRow(referrerName(it.source), it.count ?: 0) })
        Section("Pages"); RankedBars((audience.paths ?: emptyList()).map { BarRow(it.path ?: "—", it.count ?: 0) }, limit = 5)
        Text("Sub Wave player and apps only: the landing page doesn't send the session beacon yet. Days are UTC." + if (range == StatsModel.Range.SixtyDays) " Only 60 days are kept." else "",
            color = Brand.muted, fontSize = 12.sp)
    }
}

@Composable
private fun Section(title: String) = Text(title, color = Brand.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 6.dp))

private fun countryName(code: String?): String {
    if (code == null || code.length != 2) return code ?: "Unknown"
    val name = Locale("", code).getDisplayCountry(Locale.getDefault()).ifEmpty { code }
    return "${countryFlag(code)} $name"
}

private fun referrerName(source: String?): String = when {
    source == null -> "Unknown"
    source == "direct" -> "Direct"
    source == "app-ios" -> "iOS app"
    source == "app-android" -> "Android app"
    source == "desktop" -> "Desktop app"
    ListenerDisplay.isProxyHop(source) -> "Home network"
    else -> source
}

@Composable
private fun ConnectionsSection(model: StatsModel, countries: CountryLookup) {
    val context = LocalContext.current
    val rows = model.connections?.connections
    LaunchedEffect(rows?.mapNotNull { it.ip }) { countries.resolve(rows?.map { it.ip } ?: emptyList()) }
    BrandCard("Live connections", Icons.Filled.Sensors) {
        if (rows == null) { QuietText("Loading…"); return@BrandCard }
        if (rows.isEmpty()) QuietText("No open stream connections.")
        rows.forEach { row ->
            Row {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(ListenerDisplay.device(row.userAgent), color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                        if (StreamMonitor.isOwnConnection(context, row.userAgent)) Badge("You", Icons.Filled.Person, Brand.pink)
                    }
                    Text(listOfNotNull(row.mount, ListenerDisplay.address(row.ip), countries.country(row.ip)?.let { "${countryFlag(it)} $it" }).joinToString(" · "), color = Brand.inkSoft, fontSize = 12.sp)
                }
                Text(Durations.short(row.connectedSeconds ?: 0.0), color = Brand.muted, fontSize = 12.sp)
            }
        }
        Text(if (rows.any { countries.country(it.ip) != null }) CountryLookup.ATTRIBUTION + "." else "Countries come from the ops bridge once real addresses arrive.", color = Brand.muted, fontSize = 12.sp)
    }
}

@Composable
private fun InteractionsSection(model: StatsModel) {
    BrandCard("Interactions", Icons.Filled.RecordVoiceOver) {
        model.stats?.requests?.let { r ->
            Row {
                StatTile("Requests", (r.count ?: 0).grouped(), Modifier.weight(1f), "last ${r.window ?: 150}")
                StatTile("Picked", percent(r.successRate), Modifier.weight(1f), "${r.failed ?: 0} failed")
                StatTile("Typical wait", seconds(r.latency?.p50), Modifier.weight(1f), "p95 ${seconds(r.latency?.p95)}")
            }
            RankedBars((r.byPath ?: emptyList()).map { BarRow(requestPath(it.path), it.count ?: 0) }, limit = 5)
        }
        model.likes?.let { likes ->
            HorizontalDivider(color = Brand.indigoRaised)
            StatTile("Likes", (likes.totals?.total ?: 0).grouped(), note = "across ${likes.totals?.songs ?: 0} songs, all time")
            RankedBars((likes.top ?: emptyList()).take(5).map { BarRow(listOfNotNull(it.track?.title, it.track?.artist).joinToString(" · "), it.count ?: 0) }, limit = 5)
        }
        if (model.stats == null && model.likes == null) QuietText("Loading…")
    }
}

private fun requestPath(path: String?) = when (path) { "agent" -> "AI DJ"; "cascade" -> "Search fallback"; "more-like-this" -> "More like this"; null -> "Unknown"; else -> path }

@Composable
private fun BrainSection(stats: StatsResponse?) {
    BrandCard("Station brain", Icons.Filled.Psychology) {
        stats?.llm?.let { llm ->
            Text("LLM · ${llm.activeModel ?: "unknown model"}", color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
            Row {
                StatTile("Calls", (llm.count ?: 0).grouped(), Modifier.weight(1f), "${llm.failed ?: 0} failed")
                StatTile("Latency p50", seconds(llm.latency?.p50), Modifier.weight(1f), "p95 ${seconds(llm.latency?.p95)}")
                StatTile("Tokens", compact(llm.tokens?.total), Modifier.weight(1f), "in this window")
            }
            val p95 = llm.latency?.p95; val timeout = llm.agentTimeoutMs
            if (p95 != null && timeout != null && timeout > 0) {
                val f = p95 / timeout
                Meter("p95 latency vs ${seconds(timeout)} timeout", "${Math.round(f * 100)}%", f, if (f >= 0.9) MeterLevel.Danger else if (f >= 0.6) MeterLevel.Warning else MeterLevel.Ok)
            }
            llm.budget?.let { b ->
                val cap = b.cap
                if (b.enabled == true && cap != null && cap > 0) {
                    val f = (b.usedToday ?: 0).toDouble() / cap
                    val soft = (b.softPct ?: 80.0) / 100
                    Meter("Token budget today (UTC)", "${compact(b.usedToday)} of ${compact(cap)}", f, if (f >= 1) MeterLevel.Danger else if (f >= soft) MeterLevel.Warning else MeterLevel.Ok)
                } else Row { Text("Tokens today (UTC)", color = Brand.inkSoft, fontSize = 13.sp, modifier = Modifier.weight(1f)); Text("${compact(b.usedToday)} · no cap", color = Brand.ink, fontSize = 13.sp) }
            }
            RankedBars((llm.byKind ?: emptyList()).map { BarRow(llmKind(it.kind), it.count ?: 0) }, limit = 6)
        }
        stats?.tts?.let { tts ->
            HorizontalDivider(color = Brand.indigoRaised)
            Text("Voice (TTS)", color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
            Row {
                StatTile("Calls", (tts.count ?: 0).grouped(), Modifier.weight(1f), "${tts.failed ?: 0} failed")
                StatTile("Latency p50", seconds(tts.latency?.p50), Modifier.weight(1f), "p95 ${seconds(tts.latency?.p95)}")
                StatTile("Fell back", percent(tts.fallbackRate), Modifier.weight(1f), if ((tts.fellBack ?: 0) == 1) "1 call" else "${tts.fellBack ?: 0} calls")
            }
            tts.fallbackRate?.takeIf { it > 0 }?.let { rate ->
                Text("RunPod fell back to ElevenLabs on ${tts.fellBack ?: 0} of ${tts.count ?: 0} calls.", color = if (rate >= 0.1) Brand.bad else Brand.amber, fontSize = 13.sp)
            }
            RankedBars((tts.byEngine ?: emptyList()).map { BarRow(engineName(it.engine), it.count ?: 0) }, limit = 4)
        }
        if (stats != null) Text("LLM and voice figures cover the last 120 calls since the controller last restarted. The token budget is today's tally (UTC).", color = Brand.muted, fontSize = 12.sp)
        else QuietText("Loading…")
    }
}

private fun llmKind(kind: String?) = when (kind) {
    "djAgentPick" -> "Track picks"; "djAgentSegment" -> "Segments"; "generateStationId" -> "Station IDs"; "generatePersonaLink" -> "Links"
    "generateHourlyTime" -> "Time checks"; "generateProgrammeFeature" -> "Features"; "generateProgrammeIntro" -> "Show intros"; "generateProgrammePlan" -> "Show plans"
    null -> "Other"; else -> kind
}

private fun engineName(engine: String?) = when (engine) { "remote" -> "RunPod (remote)"; "cloud" -> "ElevenLabs (cloud)"; "piper" -> "Piper (local)"; null -> "Unknown"; else -> engine }

private fun seconds(ms: Double?): String {
    if (ms == null) return "—"
    val s = ms / 1000
    return if (s < 10) String.format(Locale.getDefault(), "%.1f s", s) else Durations.short(s)
}

private fun percent(rate: Double?): String = rate?.let { r ->
    val digits = if (r > 0 && r < 0.1) 1 else 0
    String.format(Locale.getDefault(), "%.${digits}f%%", r * 100)
} ?: "—"

private fun compact(n: Int?): String = when {
    n == null -> "—"
    n >= 1_000_000 -> String.format(Locale.getDefault(), "%.1fM", n / 1_000_000.0)
    n >= 10_000 -> "${n / 1000}K"
    n >= 1_000 -> String.format(Locale.getDefault(), "%.1fK", n / 1000.0)
    else -> "$n"
}
