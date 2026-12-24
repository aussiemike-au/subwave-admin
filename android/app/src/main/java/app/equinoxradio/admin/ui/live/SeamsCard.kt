package app.equinoxradio.admin.ui.live

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.CallMerge
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.equinoxradio.admin.data.SeamItem
import app.equinoxradio.admin.data.SeamSide
import app.equinoxradio.admin.net.AdminAccess
import app.equinoxradio.admin.net.TokenScope
import app.equinoxradio.admin.ui.theme.*
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt

/** The next open seam (`GET /dj/seam`) with Shape buttons (`POST /dj/seam/ask`). */
@Composable
fun SeamsCard(model: LiveModel, access: AdminAccess) {
    if (!access.canPoll(TokenScope.Read)) return
    BrandCard("Seams", Icons.AutoMirrored.Filled.CallMerge) {
        model.seamError?.let { Text(it, color = Brand.amber, fontSize = 13.sp) }
        val target = model.seamTarget
        when {
            target != null -> {
                // Read-only: what's coming up.
                Pair(model.seamFrom, target)
                Planned(target)
                if (access.allows(TokenScope.Air)) Controls(model, target)
                else QuietText("Shaping seams needs the air scope. Pair again with air ticked.")
            }
            model.seam != null -> QuietText("The next seam is already with the mixer. Shapes open up once the next track is picked.")
            model.seamError == null -> CircularProgressIndicator(Modifier.size(20.dp), color = Brand.inkSoft)
        }
    }
}

@Composable
private fun Pair(from: SeamItem?, target: SeamItem) {
    val now = rememberNow()
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        CapsLabel("NEXT MIX")
        from?.let { TrackLine(it, Icons.Filled.PlayCircle) }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.ArrowDownward, null, tint = Brand.muted, modifier = Modifier.size(16.dp))
            target.airsAtMs?.takeIf { it > now }?.let { Text("in ${Durations.countdown(it, now)}", color = Brand.muted, fontSize = 12.sp) }
            bpmGap(from, target)?.let { (text, big) -> Badge(text, Icons.Filled.Speed, if (big) Brand.amber else Brand.good) }
        }
        TrackLine(target, Icons.Filled.SkipNext)
    }
}

@Composable
private fun TrackLine(item: SeamItem, icon: ImageVector) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = Brand.violet, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(8.dp))
        Column {
            Text(item.displayTitle, color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(listOfNotNull(item.bpmText, item.musicalKey).joinToString(" · "), color = Brand.inkSoft, fontSize = 12.sp)
        }
    }
}

/** What the seam will do now: the operator's ask, else the DJ's, else a crossfade. */
@Composable
private fun Planned(target: SeamItem) {
    val entry = target.operatorAsk?.entry ?: target.transitionAsk?.takeIf { it in SeamSide.Entry.effects || it == "normal" }
    val who = when (target.askedBy?.entry) { "operator" -> "you"; "dj" -> "the DJ"; else -> null }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text("Planned: ${entry?.let(::shapeName) ?: "Crossfade"}${who?.let { " (asked by $it)" } ?: ""}", color = Brand.inkSoft, fontSize = 13.sp)
        if (target.stemSeam == true || target.stemBlend == true || target.stemBeats == true) Text("Stem transition prepared", color = Brand.good, fontSize = 12.sp)
        target.operatorAskLapsed?.effect?.let { Text("Your ${shapeName(it)} ask lapsed: the track now follows a different one.", color = Brand.amber, fontSize = 12.sp) }
    }
}

/** The interactive part, set apart from the read-only info above it. */
@Composable
private fun Controls(model: LiveModel, target: SeamItem) {
    Column(
        Modifier.padding(top = 4.dp).fillMaxWidth()
            .background(Brand.pink.copy(alpha = 0.08f), RoundedCornerShape(16.dp))
            .border(1.5.dp, Brand.pink.copy(alpha = 0.55f), RoundedCornerShape(16.dp))
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(Icons.Filled.TouchApp, null, tint = Brand.pink)
            Spacer(Modifier.width(8.dp))
            Column {
                Text("Shape the next mix", color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                Text("Tap a style to tell the mixer how to blend these two tracks. Touch and hold one to see what it does.", color = Brand.inkSoft, fontSize = 12.sp)
            }
        }
        ShapeRow(model, target, SeamSide.Entry, "HOW IT COMES IN")
        if (target.takesAskSide != "entry") ShapeRow(model, target, SeamSide.Exit, "HOW IT GOES OUT (at its end)")
        if (model.isAsking) CircularProgressIndicator(Modifier.size(20.dp), color = Brand.inkSoft)
        else model.seamAskResult?.let { (ok, text) -> ResultLine(ok, text) }
    }
}

@OptIn(ExperimentalLayoutApi::class, ExperimentalFoundationApi::class)
@Composable
private fun ShapeRow(model: LiveModel, target: SeamItem, side: SeamSide, title: String) {
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    val current = target.operatorAsk?.value(side)
    val off = model.seam?.switchedOff?.toSet() ?: emptySet()
    var info by remember { mutableStateOf<String?>(null) }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        CapsLabel(title)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            (listOf("normal") + side.effects).forEach { effect ->
                val selected = current == effect
                val disabled = model.isAsking || effect in off
                Row(
                    Modifier
                        .heightIn(min = 40.dp)
                        .background(if (selected) Brand.pink else Brand.indigo, RoundedCornerShape(50))
                        .border(1.5.dp, if (selected) Color.Transparent else Brand.pink.copy(alpha = 0.6f), RoundedCornerShape(50))
                        .combinedClickable(
                            enabled = true, role = Role.Button,
                            onClick = { if (!disabled) scope.launch { model.askSeam(target, effect, side) } },
                            onLongClick = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); info = effect },
                        )
                        .semantics { this.selected = selected }
                        .padding(horizontal = 14.dp)
                        .let { if (effect in off) it.then(Modifier) else it },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val c = if (selected) Color.White else Brand.ink.copy(alpha = if (effect in off) 0.35f else 1f)
                    Icon(if (selected) Icons.Filled.Check else shapeIcon(effect), null, tint = c, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(shapeName(effect), color = c, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                }
            }
            if (current != null) TextButton(onClick = { scope.launch { model.askSeam(target, null, side) } }, enabled = !model.isAsking) {
                Icon(Icons.Filled.Close, null, tint = Brand.inkSoft, modifier = Modifier.size(16.dp)); Spacer(Modifier.width(4.dp)); Text("Clear", color = Brand.inkSoft)
            }
        }
    }

    info?.let { effect ->
        AlertDialog(
            onDismissRequest = { info = null },
            containerColor = Brand.indigo,
            icon = { Icon(shapeIcon(effect), null, tint = Brand.pink) },
            title = { Text(shapeName(effect), color = Brand.pink, fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(if (side == SeamSide.Entry) "How the next track comes in" else "How this track goes out", color = Brand.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    Text(shapeAbout(effect), color = Brand.ink, fontSize = 16.sp)
                    if (effect in off) Text("Switched off in the station's transition settings.", color = Brand.amber, fontSize = 13.sp)
                }
            },
            confirmButton = {
                if (effect !in off) TextButton(onClick = { info = null; scope.launch { model.askSeam(target, effect, side) } }) { Text("Use ${shapeName(effect)}", color = Brand.pink, fontWeight = FontWeight.SemiBold) }
            },
            dismissButton = { TextButton(onClick = { info = null }) { Text("Close", color = Brand.inkSoft) } },
        )
    }
}

fun shapeName(effect: String) = if (effect == "normal") "Crossfade" else effect.replaceFirstChar(Char::uppercase)

fun shapeIcon(effect: String): ImageVector = when (effect) {
    "normal" -> Icons.Filled.SwapHoriz
    "sweep" -> Icons.Filled.Air
    "blend" -> Icons.Filled.Layers
    "dissolve" -> Icons.Filled.BlurOn
    "chop" -> Icons.Filled.ContentCut
    "washout" -> Icons.Filled.Waves
    "loop" -> Icons.Filled.Repeat
    else -> Icons.Filled.AutoAwesome
}

/** What each gesture sounds like, from the station's own descriptions. */
fun shapeAbout(effect: String) = when (effect) {
    "normal" -> "A plain crossfade: the old track fades out as the new one fades in. Safe for any pair."
    "sweep" -> "The old track sinks under a closing filter while the new one rises clean. A dramatic gear change, good when the two tracks clash."
    "blend" -> "A smooth handover between two tempo- and key-matched tracks, so the pair sounds like one continuous piece. Uses stems when both tracks are prepared."
    "dissolve" -> "The old track melts into a beatless reverb wash under the new one. The smooth way to hide a big jump in style or tempo."
    "chop" -> "The old track is cut up on its own beat, its stabs thinning out as the new one rises through the gaps. The percussive way to lift the energy."
    "washout" -> "As this track ends, it dissolves into an echo tail timed to its beat. Good for a dramatic ending."
    "loop" -> "As this track ends, its last bar repeats on the beat while the next track comes in, like a DJ looping out."
    else -> "A transition effect."
}

private fun bpmGap(from: SeamItem?, to: SeamItem): Pair<String, Boolean>? {
    val a = from?.bpm?.takeIf { it > 0 } ?: return null
    val b = to.bpm ?: return null
    val diff = b - a
    return "${if (diff >= 0) "+" else "−"}${abs(diff).roundToInt()} BPM" to (abs(diff) / a * 100 > 4)
}
