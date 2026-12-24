package app.equinoxradio.admin.ui.producer

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.equinoxradio.admin.data.SoundEffect
import app.equinoxradio.admin.net.AdminAccess
import app.equinoxradio.admin.net.SubWaveClient
import app.equinoxradio.admin.net.TokenScope
import app.equinoxradio.admin.ui.theme.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.UUID
import kotlin.coroutines.coroutineContext

/**
 * Jingle pads: the station's own sound effects. Each airs over the music
 * (`POST /sfx/<name>/play`, `air` scope). Timed cues are held by the app and
 * fired at the moment, so they only run while the Producer tab is open; a cue
 * that comes due more than 20 s late is dropped rather than aired late.
 */
class JingleCueModel(private val client: SubWaveClient) {
    data class Pad(val id: String, val title: String, val icon: ImageVector)

    sealed interface Timing {
        data object Now : Timing
        data class After(val seconds: Int) : Timing
        /** In the last 30 s of the track on air. */
        data object TrackEnd : Timing
        /** 10 s into the next track. */
        data object NextTrack : Timing

        val label: String
            get() = when (this) {
                Now -> "Now"
                is After -> if (seconds < 60) "In $seconds seconds" else "In ${seconds / 60} minute${if (seconds == 60) "" else "s"}"
                TrackEnd -> "End of this track"
                NextTrack -> "Start of next track"
            }
    }

    data class Cue(
        val pad: Pad,
        val timing: Timing,
        val id: String = UUID.randomUUID().toString(),
        val created: Long = System.currentTimeMillis(),
        val anchorTrackId: String? = null,
        val fireAt: Long? = null,
        val waitingForDJ: Boolean = false,
    )

    var pads by mutableStateOf<List<Pad>>(emptyList()); private set
    var padsLoaded by mutableStateOf(false); private set
    var cues by mutableStateOf<List<Cue>>(emptyList()); private set
    var result by mutableStateOf<Pair<Boolean, String>?>(null); private set

    private var padsLoadedAt = 0L
    private var lastCurrentId: String? = null
    private var ticking = false

    fun cue(pad: Pad, timing: Timing) {
        val now = System.currentTimeMillis()
        val fireAt = when (timing) { Timing.Now -> now; is Timing.After -> now + timing.seconds * 1000L; else -> null }
        cues = cues + Cue(pad, timing, anchorTrackId = lastCurrentId, fireAt = fireAt)
        result = null
    }

    fun cancel(id: String) { cues = cues.filterNot { it.id == id } }

    suspend fun reloadPads() { padsLoadedAt = 0; loadPadsIfStale() }

    private suspend fun loadPadsIfStale() {
        if (System.currentTimeMillis() - padsLoadedAt < 300_000) return
        val effects = runCatching { client.soundEffects() }.getOrNull() ?: return
        pads = padsFrom(effects); padsLoaded = true; padsLoadedAt = System.currentTimeMillis()
    }

    /** Runs while the Producer tab is on screen: 1 s steps while a cue waits, the seam read every 10 s otherwise. */
    suspend fun run() {
        var idle = 0
        while (coroutineContext.isActive) {
            loadPadsIfStale()
            if (cues.isNotEmpty() || idle >= 10) { tick(); idle = 0 } else idle++
            delay(1000)
        }
    }

    private suspend fun tick() {
        if (ticking) return
        ticking = true
        try {
            val seam = runCatching { client.seam() }.getOrNull()
            if (seam == null) {
                // No seam read: untimed cues can still go.
                cues.filter { (it.fireAt ?: Long.MAX_VALUE) <= System.currentTimeMillis() }.forEach { c -> cues = cues - c; fire(c) }
                return
            }
            val asOf = seam.asOf ?: System.currentTimeMillis().toDouble()
            // Station-clock ms → phone ms, robust to clock skew.
            fun local(stationMs: Double) = System.currentTimeMillis() + (stationMs - asOf).toLong()
            lastCurrentId = seam.current?.id

            cues = cues.map { c0 ->
                var c = c0
                if (c.anchorTrackId == null) c = c.copy(anchorTrackId = seam.current?.id)
                when (c.timing) {
                    Timing.TrackEnd -> c = if (seam.current?.id != c.anchorTrackId) c.copy(fireAt = c.fireAt ?: System.currentTimeMillis())
                    else {
                        val start = seam.current?.startedAt; val dur = seam.current?.durationSec
                        if (start != null && dur != null) c.copy(fireAt = local(start + (dur - 30) * 1000)) else c
                    }
                    Timing.NextTrack -> {
                        val id = seam.current?.id
                        if (id != null && id != c.anchorTrackId && c.fireAt == null) {
                            val start = seam.current?.startedAt?.let(::local) ?: System.currentTimeMillis()
                            c = c.copy(fireAt = start + 10_000)
                        }
                    }
                    else -> Unit
                }
                c
            }

            val voiceLeft = seam.voiceSecondsLeft
            for (c in cues.toList()) {
                if (cues.none { it.id == c.id }) continue
                val fireAt = c.fireAt ?: continue
                if (fireAt > System.currentTimeMillis()) continue
                // Cued inside the window already (e.g. end of track with 10 s left): due now, not late.
                val due = maxOf(fireAt, c.created)
                val late = System.currentTimeMillis() - due
                if (late > LATE_LIMIT_MS + if (c.waitingForDJ) DJ_WAIT_LIMIT_MS else 0) {
                    cues = cues.filterNot { it.id == c.id }
                    result = false to "“${c.pad.title}” wasn't aired: the app wasn't open when it was due."
                    continue
                }
                // Wait for the DJ to finish talking, as the Home Assistant buttons do (up to 30 s).
                if (voiceLeft > 0 && late < DJ_WAIT_LIMIT_MS) {
                    cues = cues.map { if (it.id == c.id) it.copy(waitingForDJ = true) else it }
                    continue
                }
                cues = cues.filterNot { it.id == c.id }
                fire(c)
            }
        } finally {
            ticking = false
        }
    }

    private suspend fun fire(c: Cue) {
        result = try {
            client.playSfx(c.pad.id); true to "“${c.pad.title}” is on air."
        } catch (e: Exception) {
            false to "“${c.pad.title}”: ${e.message}"
        }
    }

    companion object {
        const val LATE_LIMIT_MS = 20_000L
        const val DJ_WAIT_LIMIT_MS = 30_000L

        /** The station's own uploads, or the SUB/WAVE built-ins when it has none. */
        fun padsFrom(effects: List<SoundEffect>): List<Pad> {
            val own = effects.filter { it.builtin != true }
            return own.ifEmpty { effects }.sortedBy { it.name }.map { Pad(it.name, title(it.name), icon(it.name)) }
        }

        /** "dj-equinox-drop" → "DJ Equinox Drop". */
        fun title(name: String): String = name.split('-', '_').filter { it.isNotEmpty() }.joinToString(" ") { w ->
            if (w.lowercase() in setOf("dj", "id", "fm", "am", "uk", "usa")) w.uppercase() else w.replaceFirstChar(Char::uppercase)
        }

        fun icon(name: String): ImageVector {
            val n = name.lowercase()
            return when {
                "drop" in n || "dj" in n -> Icons.Filled.Mic
                "sting" in n || "ident" in n || "radio" in n -> Icons.Filled.Podcasts
                "live" in n || "city" in n || "melbourne" in n -> Icons.Filled.LocationCity
                "scratch" in n || "vinyl" in n -> Icons.Filled.Album
                "horn" in n -> Icons.Filled.Campaign
                "applause" in n -> Icons.Filled.Celebration
                "whoosh" in n -> Icons.Filled.Air
                else -> Icons.Filled.GraphicEq
            }
        }
    }
}

/** Tap: air now. Long press: choose when. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun JingleCard(model: JingleCueModel, access: AdminAccess) {
    val haptics = LocalHapticFeedback.current
    val now = rememberNow()
    var menuFor by remember { mutableStateOf<JingleCueModel.Pad?>(null) }
    val later = listOf(JingleCueModel.Timing.After(30), JingleCueModel.Timing.After(60), JingleCueModel.Timing.After(120), JingleCueModel.Timing.TrackEnd, JingleCueModel.Timing.NextTrack)
    val enabled = access.canPoll(TokenScope.Air)

    BrandCard("Jingles", Icons.Filled.Campaign) {
        if (model.padsLoaded && model.pads.isEmpty()) QuietText("This station has no sound effects yet. Upload jingles in the web admin under Imaging, then pull to refresh.")
        else if (!model.padsLoaded) CircularProgressIndicator(Modifier.size(20.dp), color = Brand.inkSoft)
        model.pads.chunked(3).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                row.forEach { pad ->
                    Box(Modifier.weight(1f)) {
                        Column(
                            Modifier.fillMaxWidth().heightIn(min = 92.dp)
                                .background(Brand.indigo, RoundedCornerShape(18.dp))
                                .border(2.dp, Brand.pink.copy(alpha = if (enabled) 0.7f else 0.25f), RoundedCornerShape(18.dp))
                                .combinedClickable(enabled = enabled, role = Role.Button,
                                    onClick = { model.cue(pad, JingleCueModel.Timing.Now) },
                                    onLongClick = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); menuFor = pad })
                                .padding(8.dp),
                            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
                        ) {
                            Icon(pad.icon, null, tint = Brand.ink.copy(alpha = if (enabled) 1f else 0.4f), modifier = Modifier.size(28.dp))
                            Spacer(Modifier.height(8.dp))
                            Text(pad.title, color = Brand.ink.copy(alpha = if (enabled) 1f else 0.4f), fontSize = 13.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 2)
                        }
                        DropdownMenu(menuFor == pad, { menuFor = null }, containerColor = Brand.indigoRaised) {
                            later.forEach { t ->
                                DropdownMenuItem(
                                    text = { Text(t.label, color = Brand.ink) },
                                    leadingIcon = { Icon(when (t) { is JingleCueModel.Timing.After -> Icons.Filled.Timer; JingleCueModel.Timing.TrackEnd -> Icons.Filled.SkipNext; else -> Icons.Filled.SkipPrevious }, null, tint = Brand.pink) },
                                    onClick = { model.cue(pad, t); menuFor = null },
                                )
                            }
                        }
                    }
                }
                repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
        if (!access.allows(TokenScope.Air)) QuietText("Jingles need the air scope. Pair again with air ticked.")
        model.cues.forEach { c ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Timer, null, tint = Brand.amber)
                Spacer(Modifier.width(8.dp))
                Column(Modifier.weight(1f)) {
                    Text(c.pad.title, color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                    val line = when {
                        c.waitingForDJ -> "Waiting for the DJ to finish"
                        c.fireAt != null && c.fireAt > now -> "${c.timing.label} · ${Durations.countdown(c.fireAt, now)}"
                        c.timing == JingleCueModel.Timing.NextTrack -> "Waiting for the next track"
                        else -> c.timing.label
                    }
                    Text(line, color = Brand.inkSoft, fontSize = 12.sp)
                }
                TextButton(onClick = { model.cancel(c.id) }) { Text("Cancel", color = Brand.bad) }
            }
        }
        model.result?.let { (ok, text) -> ResultLine(ok, text) }
        Text("Tap to play now over the music; touch and hold for later. Timed cues need this screen open.", color = Brand.muted, fontSize = 12.sp)
    }
}
