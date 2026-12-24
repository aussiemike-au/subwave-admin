package app.equinoxradio.admin.ui.debug

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.text.format.Formatter
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ListAlt
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.fragment.app.FragmentActivity
import app.equinoxradio.admin.data.*
import app.equinoxradio.admin.net.BridgeContainer
import app.equinoxradio.admin.services
import app.equinoxradio.admin.ui.isMetered
import app.equinoxradio.admin.ui.live.AdminBanner
import app.equinoxradio.admin.ui.live.ScreenTitle
import app.equinoxradio.admin.ui.theme.*
import kotlinx.coroutines.launch
import java.util.Locale

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun DebugScreen(pollingActive: Boolean, openSettings: () -> Unit) {
    val context = LocalContext.current
    val s = context.services
    val model = s.debug
    val scope = rememberCoroutineScope()
    var confirming by remember { mutableStateOf<LadderStep?>(null) }
    var confirmDoctor by remember { mutableStateOf(false) }
    var showLog by remember { mutableStateOf(false) }
    val debugAllowed = !isMetered(context) || s.settings.debugOnMetered

    LaunchedEffect(pollingActive, s.access.canPoll, s.settings.apiBase, debugAllowed, s.settings.debugPollSeconds) {
        if (pollingActive && s.access.canPoll) model.run(debugAllowed)
    }

    Column(Modifier.brandScreen().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        ScreenTitle("Debug")
        AdminBanner(openSettings)
        if (model.running != null || model.outcome != null) ActionStatusCard(model)
        HealthCard(model) { confirmDoctor = true }
        LadderCard(model, enabled = s.access.canPoll) { confirming = it }
        if (!debugAllowed) Text("The /debug panels are paused on mobile data (about 1.2 MB per refresh). You can allow it in Settings.", color = Brand.amber, fontSize = 13.sp)
        DebugPanels(model) { showLog = true }
    }

    confirming?.let { step ->
        ModalBottomSheet(onDismissRequest = { confirming = null }, containerColor = Brand.indigoDeep) {
            LadderConfirm(step) { confirming = null; scope.launch { model.perform(step) } }
        }
    }
    if (confirmDoctor) AlertDialog(
        onDismissRequest = { confirmDoctor = false }, containerColor = Brand.indigo,
        title = { Text("Run every Doctor check?", color = Brand.ink) },
        text = { Text("It overwrites the last report, discards the last AI review, and runs a live web search that uses paid API credit. Listeners aren't affected.", color = Brand.inkSoft) },
        confirmButton = { TextButton(onClick = { confirmDoctor = false; scope.launch { model.runDoctor() } }) { Text("Run Doctor", color = Brand.pink) } },
        dismissButton = { TextButton(onClick = { confirmDoctor = false }) { Text("Cancel", color = Brand.inkSoft) } },
    )
    if (showLog) LogDialog((model.debug?.liquidsoapLog ?: "").split('\n').filter { it.isNotEmpty() }) { showLog = false }
}

// ---------------------------------------------------------------- tiers

fun tierTint(tier: Int): Color = when (tier) { 1 -> Brand.good; 2 -> Brand.warn; else -> Brand.bad }

@Composable
fun TierChip(tier: Int) = Badge("Tier $tier", when { tier >= 3 -> Icons.Filled.Report; tier == 2 -> Icons.Filled.Warning; else -> Icons.Filled.VerifiedUser }, tierTint(tier))

private fun stepIcon(step: LadderStep): ImageVector = when (step) {
    LadderStep.RefreshPlaylist -> Icons.Filled.Sync
    LadderStep.ResetSubsonic -> Icons.Filled.Speed
    is LadderStep.AutoPick -> Icons.Filled.AutoAwesome
    is LadderStep.AutoLink -> Icons.Filled.Mic
    LadderStep.RestartMixer -> Icons.Filled.Tune
    LadderStep.StopStream -> Icons.Filled.StopCircle
    LadderStep.StartStream -> Icons.Filled.PlayCircle
    LadderStep.RestartTTSAdapter -> Icons.Filled.RecordVoiceOver
    LadderStep.RestartController -> Icons.Filled.Memory
    LadderStep.RestartBroadcastContainer -> Icons.Filled.PortableWifiOff
    LadderStep.RestartStack -> Icons.Filled.Layers
}

@Composable
private fun LadderCard(model: DebugModel, enabled: Boolean, choose: (LadderStep) -> Unit) {
    val steps = listOf(
        LadderStep.RefreshPlaylist, LadderStep.ResetSubsonic, LadderStep.AutoPick(model.autoPick == false), LadderStep.AutoLink(model.autoLink == false),
        LadderStep.RestartMixer, LadderStep.StopStream, LadderStep.StartStream,
    )
    BrandCard("Restart ladder", Icons.Filled.Stairs) {
        Text("Least to most disruptive. Every step asks first and says what listeners will hear.", color = Brand.muted, fontSize = 12.sp)
        steps.forEach { StepRow(it, enabled && model.running == null, choose) }
        // Container restarts need the optional Docker ops bridge (Settings → Advanced).
        if (model.bridgeConfigured) {
            HorizontalDivider(color = Brand.indigoRaised)
            Text("Container restarts (ops bridge, LAN only)", color = Brand.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            model.bridgeError?.let { Text(it, color = Brand.amber, fontSize = 12.sp) }
            listOf(LadderStep.RestartTTSAdapter, LadderStep.RestartController, LadderStep.RestartBroadcastContainer, LadderStep.RestartStack)
                .forEach { StepRow(it, model.running == null, choose) }
        }
    }
}

@Composable
private fun StepRow(step: LadderStep, enabled: Boolean, choose: (LadderStep) -> Unit) {
    val a = if (enabled) 1f else 0.45f
    Row(Modifier.fillMaxWidth().clickable(enabled = enabled) { choose(step) }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(stepIcon(step), null, tint = tierTint(step.tier).copy(alpha = a), modifier = Modifier.size(26.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(step.title, color = Brand.ink.copy(alpha = a), fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
            Text(step.listenerImpact, color = Brand.inkSoft.copy(alpha = a), fontSize = 12.sp, maxLines = 2)
        }
        Spacer(Modifier.width(8.dp))
        TierChip(step.tier)
    }
}

/** The step's confirmation. Tier 3+ needs the device lock first, then press-and-hold. */
@Composable
private fun LadderConfirm(step: LadderStep, confirm: () -> Unit) {
    val context = LocalContext.current
    val lock = context.services.lock
    val scope = rememberCoroutineScope()
    var authenticated by remember { mutableStateOf(false) }
    var authFailed by remember { mutableStateOf(false) }
    Column(Modifier.verticalScroll(rememberScrollState()).padding(20.dp).navigationBarsPadding(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(stepIcon(step), null, tint = tierTint(step.tier), modifier = Modifier.size(40.dp)); Spacer(Modifier.weight(1f)); TierChip(step.tier)
        }
        Text(step.title, color = Brand.ink, fontWeight = FontWeight.Bold, fontSize = 22.sp)
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("What listeners will hear", color = Brand.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            Text(step.listenerImpact, color = Brand.ink, fontSize = 16.sp)
        }
        step.note?.let { Row { Icon(Icons.Filled.Info, null, tint = Brand.inkSoft, modifier = Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)); Text(it, color = Brand.inkSoft, fontSize = 13.sp) } }
        Text(step.route, color = Brand.muted, fontSize = 12.sp, fontFamily = FontFamily.Monospace)

        when {
            step.needsStrongConfirmation && !authenticated -> {
                Button(onClick = {
                    val activity = context as? FragmentActivity ?: return@Button
                    scope.launch { authenticated = lock.confirm(activity, "Confirm ${step.title.lowercase()}"); authFailed = !authenticated }
                }, colors = ButtonDefaults.buttonColors(containerColor = Brand.violet), modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
                    Icon(Icons.Filled.Fingerprint, null); Spacer(Modifier.width(8.dp)); Text("Confirm with screen lock", fontWeight = FontWeight.SemiBold)
                }
                if (authFailed) Text("Not confirmed. Nothing was sent.", color = Brand.amber, fontSize = 13.sp)
            }
            step.needsStrongConfirmation -> HoldToConfirmButton("Hold to ${step.title.lowercase()}", tierTint(step.tier), confirm)
            else -> Button(onClick = confirm, colors = ButtonDefaults.buttonColors(containerColor = tierTint(step.tier), contentColor = Brand.indigoDeep), modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
                Text(step.title, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
            }
        }
        Spacer(Modifier.height(12.dp))
    }
}

/** Fires only after a continuous 1.5 s press. TalkBack users get a named action instead. */
@Composable
fun HoldToConfirmButton(title: String, tint: Color, action: () -> Unit) {
    val progress = remember { Animatable(0f) }
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    var done by remember { mutableStateOf(false) }
    fun fire() { if (!done) { done = true; haptics.performHapticFeedback(HapticFeedbackType.LongPress); action() } }
    Box(
        Modifier.fillMaxWidth().height(56.dp).clip(RoundedCornerShape(14.dp)).background(tint.copy(alpha = 0.2f))
            .semantics { contentDescription = "$title. Press and hold for a second and a half"; onClick(label = title) { fire(); true } }
            .pointerInput(Unit) {
                awaitEachGesture {
                    awaitFirstDown()
                    val job = scope.launch {
                        progress.animateTo(1f, tween(1500, easing = LinearEasing))
                        fire()
                    }
                    waitForUpOrCancellation()
                    if (!done) { job.cancel(); scope.launch { progress.animateTo(0f, tween(200)) } }
                }
            },
        contentAlignment = Alignment.CenterStart,
    ) {
        Box(Modifier.fillMaxHeight().fillMaxWidth(progress.value).background(tint))
        Text(title, color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 17.sp, modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
    }
}

// ---------------------------------------------------------------- result and recovery

@Composable
private fun ActionStatusCard(model: DebugModel) {
    BrandCard("Last action", Icons.Filled.MonitorHeart) {
        val running = model.running
        if (running != null && model.outcome == null) Row(verticalAlignment = Alignment.CenterVertically) {
            CircularProgressIndicator(Modifier.size(18.dp), color = Brand.inkSoft, strokeWidth = 2.dp); Spacer(Modifier.width(8.dp)); Text("${running.title}…", color = Brand.ink)
        }
        model.outcome?.let { ResultLine(it.ok, it.detail) }
        model.recovery?.let { snap ->
            val (ctext, ctint) = when (val c = snap.controller) {
                RecoverySnapshot.Controller.OnAir -> "On air" to Brand.good
                RecoverySnapshot.Controller.Starting -> "Coming back…" to Brand.amber
                is RecoverySnapshot.Controller.Unreachable -> "Unreachable: ${c.why}" to Brand.bad
            }
            KV("Controller", ctext, ctint)
            KV("Stream", snap.streamOnline?.let { if (it) "Online" else "Offline" } ?: "Unknown", if (snap.streamOnline == true) Brand.good else Brand.amber)
            snap.title?.let { KV("Now playing", it, Brand.inkSoft) }
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (model.isWatching) { CircularProgressIndicator(Modifier.size(12.dp), color = Brand.inkSoft, strokeWidth = 2.dp); Spacer(Modifier.width(6.dp)) }
                Text(if (model.isWatching) "Watching… (as of ${model.clock.time(snap.at)})" else "Checked ${model.clock.time(snap.at)}", color = Brand.muted, fontSize = 12.sp)
            }
        }
    }
}

// ---------------------------------------------------------------- health

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun HealthCard(model: DebugModel, runDoctor: () -> Unit) {
    BrandCard("Health", Icons.Filled.HealthAndSafety) {
        val s = model.summary
        if (s != null) {
            val tint = when { (s.counts?.fail ?: 0) > 0 -> Brand.bad; (s.counts?.warn ?: 0) > 0 -> Brand.warn; else -> Brand.good }
            Row(verticalAlignment = Alignment.Bottom) {
                Text((s.overall ?: "unknown").replaceFirstChar(Char::uppercase), color = tint, fontWeight = FontWeight.Bold, fontSize = 22.sp, modifier = Modifier.weight(1f))
                Text("Doctor ${model.clock.dayAndTime(s.t?.epochMs)}", color = Brand.muted, fontSize = 12.sp)
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Badge("${s.counts?.ok ?: 0} ok", Icons.Filled.Check, Brand.good)
                Badge("${s.counts?.warn ?: 0} warn", Icons.Filled.Warning, Brand.warn)
                Badge("${s.counts?.fail ?: 0} fail", Icons.Filled.Report, Brand.bad)
                Badge("${s.counts?.skip ?: 0} skipped", Icons.Filled.RemoveCircleOutline, Brand.muted)
            }
        } else QuietText("No Doctor summary yet.")
        model.navidrome?.let { n ->
            ResultLine(n.ok == true, if (n.ok == true) "Navidrome reachable" else "Navidrome unreachable${n.reason?.let { ": $it" } ?: ""}")
        }
        OutlinedButton(onClick = runDoctor, enabled = !model.doctorRunning, modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp)) {
            Icon(Icons.Filled.HealthAndSafety, null, tint = Brand.pink); Spacer(Modifier.width(6.dp)); Text(if (model.doctorRunning) "Running checks…" else "Run Doctor", color = Brand.pink)
        }
        model.doctorError?.let { Text(it, color = Brand.bad, fontSize = 13.sp) }
        model.doctorSections.forEach { DoctorSectionView(it) }
    }
}

@Composable
private fun DoctorSectionView(section: DoctorSection) {
    Column(Modifier.padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(section.name ?: "Checks", color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
        section.findings?.forEach { f ->
            val (icon, tint) = when (f.status) { "ok" -> Icons.Filled.CheckCircle to Brand.good; "warn" -> Icons.Filled.Warning to Brand.warn; "fail" -> Icons.Filled.Report to Brand.bad; else -> Icons.Filled.RemoveCircleOutline to Brand.muted }
            Row(verticalAlignment = Alignment.Top) {
                Icon(icon, f.status, tint = tint, modifier = Modifier.size(14.dp).padding(top = 2.dp)); Spacer(Modifier.width(6.dp))
                Column {
                    Text(f.label ?: "", color = Brand.inkSoft, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                    f.detail?.let { Text(it, color = Brand.muted, fontSize = 12.sp) }
                }
            }
        }
    }
}

// ---------------------------------------------------------------- panels

@Composable
private fun DebugPanels(model: DebugModel, openLog: () -> Unit) {
    val context = LocalContext.current
    model.debugError?.let { Text(it, color = Brand.amber, fontSize = 13.sp) }
    val d = model.debug

    Panel("Stream and mounts", Icons.Filled.Sensors, startOpen = true) {
        d?.nowPlaying?.let { np -> KV("Mixer playing", listOfNotNull(np.title, np.artist).joinToString(" · ")) }
        d?.icecast?.let { ice ->
            KV("Icecast title", ice.title); KV("Listeners", "${ice.listeners ?: 0} (peak ${ice.listenerPeak ?: 0})"); KV("Bitrate", ice.bitrate?.let { "$it kbps" })
        }
        d?.mounts?.list?.forEach { m ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(m.path ?: "", color = Brand.ink, fontSize = 13.sp, fontFamily = FontFamily.Monospace, modifier = Modifier.weight(1f))
                if (m.configured == true) Badge(if (m.live == true) "Live" else "Down", if (m.live == true) Icons.Filled.Sensors else Icons.Filled.Report, if (m.live == true) Brand.good else Brand.bad)
                else Text("Off", color = Brand.muted, fontSize = 12.sp)
            }
        }
    }

    Panel("LLM", Icons.Filled.Psychology) {
        KV("Model", d?.llm?.activeModel); KV("Voice", onOff(d?.llm?.voice?.enabled)); KV("Clock checks", onOff(d?.llm?.clock?.enabled))
        KV("Talk only between tracks", onOff(d?.llm?.talkAir?.onlyBetweenTracks)); KV("Handover offset", d?.llm?.handover?.offsetMinutes?.let { "$it min" })
        d?.llm?.budget?.let { b -> KV("Tokens today (UTC)", "${compact(b.usedToday)}${if (b.enabled == true) " of ${compact(b.cap)}" else " · no cap"}") }
        val calls = d?.llm?.recentCalls ?: emptyList()
        if (calls.isNotEmpty()) Subhead("Recent calls")
        calls.take(6).forEach { c -> CallRow(if (c.ok == false) Icons.Filled.Report else Icons.Filled.CheckCircleOutline, if (c.ok == false) Brand.bad else Brand.muted, c.kind ?: "", ms(c.ms)) }
    }

    Panel("Voice routing (TTS)", Icons.Filled.GraphicEq, startOpen = true) {
        d?.tts?.spoken?.let { sp ->
            if (sp.fellBack == true) Warning("Falling back: ${sp.requested ?: "the requested engine"} isn't answering, so ${sp.engine ?: "a fallback"} is speaking.${sp.warning?.let { " $it" } ?: ""}", Brand.bad)
            KV("Persona", d.tts?.effectivePersona?.name); KV("Requested", sp.requested?.let(::engineName)); KV("Speaking", sp.engine?.let(::engineName)); KV("Voice", sp.voice)
        }
        d?.tts?.fallback?.let { fb ->
            if (fb.enabled == false) Warning("Last-resort fallback is off: if RunPod and ElevenLabs both fail, the DJ goes silent.", Brand.warn)
            KV("Fallback", if (fb.enabled == true) "${fb.engine?.let(::engineName) ?: "on"}${if (fb.usable == false) " (not usable)" else ""}" else "Off")
        }
        KV("Jingles", d?.tts?.jingle?.engine?.let(::engineName))
        val calls = d?.tts?.recentCalls ?: emptyList()
        if (calls.isNotEmpty()) Subhead("Recent calls")
        calls.take(6).forEach { c ->
            CallRow(if (c.fellBack == true) Icons.Filled.UTurnLeft else if (c.ok == false) Icons.Filled.Report else Icons.Filled.CheckCircleOutline,
                if (c.fellBack == true) Brand.warn else if (c.ok == false) Brand.bad else Brand.muted, "${c.kind ?: ""} · ${c.engine?.let(::engineName) ?: ""}", ms(c.ms))
        }
    }

    Panel("Jingle rotate", Icons.Filled.Notifications) {
        d?.llm?.jingleRotate?.let { j ->
            KV("Rotated by", j.owner); KV("One jingle every", j.ratio?.let { "$it tracks" }); KV("Tracks since last", j.tracksSinceJingle?.toString() ?: "—")
            if (j.mixerRatioMatches == false) Warning("The mixer's ratio on disk doesn't match the setting.", Brand.warn)
        }
    }

    Panel("Library and Navidrome", Icons.Filled.LibraryMusic) {
        d?.library?.let { lib ->
            KV("Tracks", lib.total?.let(::grouped)); KV("Artists", lib.distinctArtists?.let(::grouped)); KV("Text embeddings", lib.withEmbedding?.let(::grouped))
            KV("Audio embeddings", lib.withAudioEmbedding?.let { if (it == 0) "None (heavy analyzer off)" else grouped(it) }); KV("Tags updated", model.clock.dayAndTime(lib.updatedAt?.epochMs))
        }
        d?.subsonic?.coverage?.let { KV("Songs touched", "${it.distinctSongs ?: 0} of ${grouped(it.libraryTotal ?: 0)}") }
        d?.subsonic?.endpoints?.forEach { e ->
            Row {
                Text(e.endpoint ?: "", color = Brand.inkSoft, fontSize = 12.sp, fontFamily = FontFamily.Monospace, modifier = Modifier.weight(1f))
                Text("${e.calls ?: 0} calls · ${(e.avgMs ?: 0.0).toInt()} ms${if ((e.errors ?: 0) > 0) " · ${e.errors} errors" else ""}", color = if ((e.errors ?: 0) > 0) Brand.warn else Brand.muted, fontSize = 12.sp)
            }
        }
    }

    Panel("Context and weather", Icons.Filled.WbSunny) {
        d?.context?.let { c ->
            KV("Station time", listOfNotNull(c.date?.dayLabel, c.clock?.display).joinToString(" ")); KV("Season", c.date?.season?.replaceFirstChar(Char::uppercase))
            c.weather?.let { w -> KV("Weather", "${w.condition?.replaceFirstChar(Char::uppercase) ?: "—"}, ${w.temp?.let { "${it.toInt()}°${w.tempUnit ?: ""}" } ?: ""}"); KV("Location", w.location) }
            KV("Mood", c.dominantMood?.replaceFirstChar(Char::uppercase)); KV("Festival", c.festival?.str ?: "None")
        }
    }

    Panel("Session and handover", Icons.Filled.Groups) {
        d?.session?.let { s ->
            KV("Show", s.show?.name); KV("Host", s.persona?.name); KV("Started", model.clock.dayAndTime(s.startedAt?.epochMs))
            KV("Programme plan", s.programme?.status); KV("Handoff aired", s.handoffAired?.let { if (it) "Yes" else "Not yet" })
        }
    }

    Panel("Containers", Icons.Filled.Inventory2, startOpen = model.bridgeContainers != null) {
        model.system?.host?.let { h ->
            KV("Host", "${h.cpus ?: 0} CPUs · load ${h.loadavg?.firstOrNull()?.let { String.format(Locale.getDefault(), "%.2f", it) } ?: "—"} · ${bytes(context, h.memUsed)} of ${bytes(context, h.memTotal)}")
            KV("Host up", h.uptime?.let { Durations.short(it) })
        }
        model.bridgeContainers?.station?.let { KV("Station, as the bridge sees it", it) }
        val stats = model.system?.containers ?: emptyList()
        val rows = (model.bridgeContainers?.containers ?: emptyList()).map { b -> Triple(b.name, b, stats.firstOrNull { it.name == b.name }) } +
            stats.filter { s -> model.bridgeContainers?.containers?.none { it.name == s.name } != false }.map { Triple(it.name ?: "?", null as BridgeContainer?, it) }
        rows.forEach { (name, b, st) ->
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(name, color = Brand.ink, fontSize = 13.sp, fontFamily = FontFamily.Monospace, modifier = Modifier.weight(1f))
                    if (b?.state != null) {
                        val label = if (b.state == "missing") "Not found" else if (b.health != null && b.running == true) b.health.replaceFirstChar(Char::uppercase) else (b.state).replaceFirstChar(Char::uppercase)
                        val tint = if (b.running != true) Brand.bad else when (b.health) { "unhealthy" -> Brand.bad; "starting" -> Brand.warn; else -> Brand.good }
                        Badge(label, if (b.running != true) Icons.Filled.Report else if (b.health == "unhealthy") Icons.Filled.Warning else Icons.Filled.CheckCircle, tint)
                    }
                }
                val parts = buildList {
                    b?.uptimeSeconds?.let { add("up ${Durations.short(it)}") }
                    st?.let { add("${String.format(Locale.getDefault(), "%.1f", it.cpuPct ?: 0.0)}% CPU · ${bytes(context, it.memUsed)}") }
                    b?.restartCount?.takeIf { it > 0 }?.let { add("$it restarts") }
                    b?.error?.let { add(it) }
                }
                Text(parts.ifEmpty { listOf("—") }.joinToString(" · "), color = Brand.inkSoft, fontSize = 12.sp)
            }
        }
        if (model.system?.dockerAvailable == false) Warning("Sub Wave's Docker stats are unavailable.", Brand.warn)
        Text(if (model.bridgeContainers == null) "CPU and memory from Sub Wave, running containers only. Set up the ops bridge to see stopped containers, health and uptime."
            else "State, health and uptime from the ops bridge; CPU and memory from Sub Wave.", color = Brand.muted, fontSize = 12.sp)
    }

    model.runpod?.let { rp ->
        Panel("RunPod voice endpoint", Icons.Filled.Bolt, startOpen = rp.ok != true || (rp.workers?.unhealthy ?: 0) > 0) {
            if (rp.ok != true) Warning(rp.error ?: "RunPod health check failed.", Brand.bad)
            rp.workers?.let { w ->
                KV("Workers", "${w.running ?: 0} running · ${w.idle ?: 0} idle · ${w.ready ?: 0} ready")
                if ((w.initializing ?: 0) > 0) KV("Starting", "${w.initializing}")
                if ((w.throttled ?: 0) > 0) Warning("${w.throttled} worker(s) throttled: no GPU capacity right now.", Brand.warn)
                if ((w.unhealthy ?: 0) > 0) Warning("${w.unhealthy} worker(s) unhealthy.", Brand.bad)
                if ((w.running ?: 0) + (w.idle ?: 0) + (w.ready ?: 0) == 0) Text("No warm workers: the next line will wait for a cold start.", color = Brand.inkSoft, fontSize = 12.sp)
            }
            rp.jobs?.let { j ->
                KV("Jobs", "${j.inQueue ?: 0} queued · ${j.inProgress ?: 0} running")
                KV("Completed / failed", "${j.completed ?: 0} / ${j.failed ?: 0}${if ((j.retried ?: 0) > 0) " · ${j.retried} retried" else ""}")
            }
            KV("Endpoint", rp.endpointId); KV("Checked", model.clock.time(rp.checkedAt?.epochMs))
        }
    }

    model.lastReport?.let { report ->
        Panel("Last Doctor report", Icons.AutoMirrored.Filled.ListAlt) {
            Text("Run ${model.clock.dayAndTime(report.t?.epochMs)}", color = Brand.muted, fontSize = 12.sp)
            report.sections?.forEach { DoctorSectionView(it) }
        }
    }

    BrandCard("Liquidsoap log", Icons.Filled.Notes) {
        val lines = (d?.liquidsoapLog ?: "").split('\n').filter { it.isNotEmpty() }
        if (lines.isEmpty()) QuietText(if (d == null) "Loading…" else "Empty.")
        else {
            Text(lines.takeLast(4).joinToString("\n"), color = Brand.inkSoft, fontSize = 11.sp, fontFamily = FontFamily.Monospace, maxLines = 8)
            TextButton(onClick = openLog) { Icon(Icons.Filled.Search, null, tint = Brand.pink); Spacer(Modifier.width(6.dp)); Text("All ${lines.size} lines", color = Brand.pink, fontWeight = FontWeight.SemiBold) }
        }
    }

    BrandCard("Action log (this phone)", Icons.Filled.History) {
        if (model.log.entries.isEmpty()) QuietText("No actions taken from this phone yet.")
        model.log.entries.take(10).forEach { e ->
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(if (e.ok) Icons.Filled.CheckCircle else Icons.Filled.Report, null, tint = if (e.ok) Brand.good else Brand.bad, modifier = Modifier.size(16.dp)); Spacer(Modifier.width(6.dp))
                    Text(e.action, color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, modifier = Modifier.weight(1f))
                    Text(model.clock.dayAndTime(e.at), color = Brand.muted, fontSize = 12.sp)
                }
                Text(e.detail, color = Brand.inkSoft, fontSize = 12.sp)
            }
        }
    }

    if (model.bridgeAudit.isNotEmpty()) Panel("Bridge audit log", Icons.AutoMirrored.Filled.ListAlt) {
        model.bridgeAudit.forEach { e ->
            Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(when (e.ok) { null -> Icons.Filled.ArrowCircleRight; true -> Icons.Filled.CheckCircle; false -> Icons.Filled.Report }, null,
                        tint = when (e.ok) { null -> Brand.muted; true -> Brand.good; false -> Brand.bad }, modifier = Modifier.size(14.dp)); Spacer(Modifier.width(6.dp))
                    Text("${e.action ?: ""} ${e.target ?: ""}", color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 12.sp, maxLines = 1, modifier = Modifier.weight(1f))
                    Text(model.clock.dayAndTime(e.t?.epochMs), color = Brand.muted, fontSize = 11.sp)
                }
                e.detail?.let { Text(it, color = Brand.inkSoft, fontSize = 11.sp) }
            }
        }
        Text("Every bridge action from any client, kept on the station host.", color = Brand.muted, fontSize = 12.sp)
    }
}

/** A collapsible card. */
@Composable
private fun Panel(title: String, icon: ImageVector, startOpen: Boolean = false, content: @Composable ColumnScope.() -> Unit) {
    var open by remember { mutableStateOf<Boolean?>(null) }
    val isOpen = open ?: startOpen
    BrandCard {
        Row(Modifier.fillMaxWidth().clickable { open = !isOpen }, verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, tint = Brand.inkSoft, modifier = Modifier.size(20.dp)); Spacer(Modifier.width(8.dp))
            Text(title, color = Brand.inkSoft, fontWeight = FontWeight.SemiBold, fontSize = 17.sp, modifier = Modifier.weight(1f))
            Icon(if (isOpen) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore, if (isOpen) "Collapse" else "Expand", tint = Brand.inkSoft)
        }
        if (isOpen) Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp), content = content)
    }
}

@Composable
private fun KV(key: String, value: String?, tint: Color = Brand.ink) {
    Row(verticalAlignment = Alignment.Top) {
        Text(key, color = Brand.muted, fontSize = 13.sp)
        Spacer(Modifier.width(12.dp)); Spacer(Modifier.weight(1f))
        Text(value?.takeIf { it.isNotEmpty() } ?: "—", color = tint, fontSize = 13.sp, textAlign = TextAlign.End)
    }
}

@Composable
private fun Subhead(text: String) = Text(text, color = Brand.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 4.dp))

@Composable
private fun CallRow(icon: ImageVector, tint: Color, label: String, value: String) = Row(verticalAlignment = Alignment.CenterVertically) {
    Icon(icon, null, tint = tint, modifier = Modifier.size(14.dp)); Spacer(Modifier.width(6.dp))
    Text(label, color = Brand.inkSoft, fontSize = 12.sp, maxLines = 1, modifier = Modifier.weight(1f)); Text(value, color = Brand.muted, fontSize = 12.sp)
}

@Composable
private fun Warning(text: String, tint: Color) = Row(verticalAlignment = Alignment.Top) {
    Icon(if (tint == Brand.bad) Icons.Filled.Report else Icons.Filled.Warning, null, tint = tint, modifier = Modifier.size(16.dp)); Spacer(Modifier.width(6.dp))
    Text(text, color = tint, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
}

/** The full Liquidsoap log: monospace, filterable, selectable, copyable. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun LogDialog(lines: List<String>, close: () -> Unit) {
    val context = LocalContext.current
    var query by remember { mutableStateOf("") }
    var copied by remember { mutableStateOf(false) }
    val shown = if (query.isEmpty()) lines else lines.filter { it.contains(query, ignoreCase = true) }
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Scaffold(
            containerColor = Brand.indigoDeep,
            topBar = {
                TopAppBar(
                    title = { Text("Liquidsoap log", color = Brand.ink) },
                    navigationIcon = { IconButton(onClick = close) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Close", tint = Brand.ink) } },
                    actions = {
                        TextButton(onClick = {
                            (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Liquidsoap log", shown.joinToString("\n")))
                            copied = true
                        }) { Text(if (copied) "Copied" else "Copy", color = Brand.pink) }
                    },
                    colors = TopAppBarDefaults.topAppBarColors(containerColor = Brand.indigo),
                )
            },
        ) { pad ->
            Column(Modifier.padding(pad)) {
                OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth().padding(12.dp), placeholder = { Text("Filter lines") }, singleLine = true, leadingIcon = { Icon(Icons.Filled.Search, null) })
                SelectionContainer {
                    LazyColumn(Modifier.fillMaxSize().padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        items(shown) { line ->
                            Text(line, fontSize = 11.sp, fontFamily = FontFamily.Monospace,
                                color = if ("[error]" in line || ":1]" in line) Brand.bad else if (":2]" in line) Brand.warn else Brand.inkSoft)
                        }
                    }
                }
            }
        }
    }
}

private fun onOff(v: Boolean?) = v?.let { if (it) "On" else "Off" }
private fun engineName(e: String) = when (e) { "remote" -> "RunPod"; "cloud" -> "ElevenLabs"; "piper" -> "Piper"; else -> e }
private fun ms(v: Double?) = v?.let { if (it < 10_000) "${it.toInt()} ms" else Durations.short(it / 1000) } ?: "—"
private fun bytes(context: Context, v: Double?) = v?.let { Formatter.formatShortFileSize(context, it.toLong()) } ?: "—"
private fun grouped(n: Int) = java.text.NumberFormat.getIntegerInstance().format(n)
private fun compact(n: Int?): String = when {
    n == null -> "—"
    n >= 1_000_000 -> String.format(Locale.getDefault(), "%.1fM", n / 1_000_000.0)
    n >= 1_000 -> "${n / 1000}K"
    else -> "$n"
}
