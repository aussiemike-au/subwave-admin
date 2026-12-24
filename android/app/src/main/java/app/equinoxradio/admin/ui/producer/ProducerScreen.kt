package app.equinoxradio.admin.ui.producer

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.QueueMusic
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
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.equinoxradio.admin.data.*
import app.equinoxradio.admin.net.TokenScope
import app.equinoxradio.admin.services
import app.equinoxradio.admin.ui.CoverArt
import app.equinoxradio.admin.ui.PersonaAvatar
import app.equinoxradio.admin.ui.TakeoverTiming
import app.equinoxradio.admin.ui.live.AdminBanner
import app.equinoxradio.admin.ui.live.ScreenTitle
import app.equinoxradio.admin.ui.theme.*
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private enum class Sheet { Skip, PickNext, Takeover }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ProducerScreen(pollingActive: Boolean, openSettings: () -> Unit) {
    val s = LocalContext.current.services
    val model = s.producer
    val jingles = s.jingles
    val scope = rememberCoroutineScope()
    var sheet by remember { mutableStateOf<Sheet?>(null) }
    var refreshing by remember { mutableStateOf(false) }
    val enabled = s.access.canPoll

    LaunchedEffect(pollingActive, s.settings.apiBase) { if (pollingActive) model.run() }
    LaunchedEffect(pollingActive, s.settings.apiBase, s.access.canPoll(TokenScope.Read)) {
        if (pollingActive && s.access.canPoll(TokenScope.Read)) jingles.run()
    }

    PullToRefreshBox(refreshing, onRefresh = {
        scope.launch {
            refreshing = true
            val a = async { model.refresh() }; val b = async { jingles.reloadPads() }
            a.await(); b.await(); refreshing = false
        }
    }, modifier = Modifier.brandScreen()) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            ScreenTitle("Producer")
            AdminBanner(openSettings)
            val override = model.schedule?.override
            val ends = override?.expiresAt?.epochMs
            if (override != null && ends != null && ends > System.currentTimeMillis()) TakeoverBanner(model, override, ends)
            model.loadError?.let { Text(it, color = Brand.amber, fontSize = 13.sp) }
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                ProducerTile("Skip", model.state?.current?.title?.let { "Now: $it" } ?: "Skip the current track", Icons.Filled.SkipNext, Brand.pink, enabled, Modifier.weight(1f)) { sheet = Sheet.Skip }
                ProducerTile("Pick next", "Choose from five", Icons.Filled.GridView, Brand.violet, enabled, Modifier.weight(1f)) { sheet = Sheet.PickNext }
            }
            ProducerTile("Takeover", "Put a show on air now", Icons.Filled.Bolt, Brand.amber, enabled, Modifier.fillMaxWidth(), wide = true) { sheet = Sheet.Takeover }
            JingleCard(jingles, s.access)
        }
    }

    sheet?.let { which ->
        ModalBottomSheet(onDismissRequest = { sheet = null }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = which != Sheet.Skip),
            containerColor = Brand.indigoDeep, contentColor = Brand.ink) {
            when (which) {
                Sheet.Skip -> SkipSheet(model) { sheet = null }
                Sheet.PickNext -> PickNextSheet(model) { sheet = null }
                Sheet.Takeover -> TakeoverSheet(model) { sheet = null }
            }
        }
    }
}

/** A large, high-contrast, thumb-friendly action tile. */
@Composable
private fun ProducerTile(title: String, detail: String, icon: ImageVector, tint: Color, enabled: Boolean, modifier: Modifier, wide: Boolean = false, onClick: () -> Unit) {
    Column(
        modifier.heightIn(min = if (wide) 120.dp else 170.dp)
            .background(Brand.indigo, RoundedCornerShape(24.dp))
            .border(2.dp, tint.copy(alpha = if (enabled) 0.7f else 0.3f), RoundedCornerShape(24.dp))
            .clickable(enabled = enabled, onClick = onClick)
            .padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        val a = if (enabled) 1f else 0.45f
        Icon(icon, null, tint = tint.copy(alpha = a), modifier = Modifier.size(38.dp))
        Spacer(Modifier.weight(1f))
        Text(title, color = Brand.ink.copy(alpha = a), fontSize = 22.sp, fontWeight = FontWeight.Black)
        Text(detail, color = Brand.inkSoft.copy(alpha = a), fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun TakeoverBanner(model: ProducerModel, override: ScheduleOverride, ends: Long) {
    val scope = rememberCoroutineScope()
    val now = rememberNow()
    var confirm by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    BrandCard {
        Row(verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Filled.Bolt, null, tint = Brand.amber, modifier = Modifier.size(16.dp)); Text(" Takeover live", color = Brand.amber, fontWeight = FontWeight.Bold, fontSize = 12.sp) }
        Text(model.showName(override.showId), color = Brand.ink, fontWeight = FontWeight.Bold, fontSize = 20.sp)
        Text("${Durations.countdown(ends, now)} left · ends ${model.clock.time(ends)}", color = Brand.inkSoft, fontSize = 15.sp)
        model.currentTrackEnd?.let { (title, trackEnd) ->
            TakeoverTiming.overrunMs(trackEnd, ends)?.let { over ->
                Text("“${title ?: "The current track"}” runs until ${model.clock.time(trackEnd)}, so this show carries on about ${Durations.short(over / 1000.0)} past its end. Takeovers only change at track boundaries.", color = Brand.amber, fontSize = 13.sp)
            }
        }
        OutlinedButton(onClick = { confirm = true }, modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp), colors = ButtonDefaults.outlinedButtonColors(contentColor = Brand.bad)) { Text("End takeover") }
        error?.let { Text(it, color = Brand.amber, fontSize = 13.sp) }
    }
    if (confirm) AlertDialog(
        onDismissRequest = { confirm = false }, containerColor = Brand.indigo,
        title = { Text("End the takeover?", color = Brand.ink) },
        text = { Text("The scheduled show returns at the next track boundary.", color = Brand.inkSoft) },
        confirmButton = { TextButton(onClick = { confirm = false; scope.launch { error = model.endTakeover() } }) { Text("End takeover", color = Brand.bad) } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text("Cancel", color = Brand.inkSoft) } },
    )
}

// ---------------------------------------------------------------- skip

@Composable
private fun SkipSheet(model: ProducerModel, close: () -> Unit) {
    val s = LocalContext.current.services
    val scope = rememberCoroutineScope()
    var working by remember { mutableStateOf(false) }
    var outcome by remember { mutableStateOf<Result<SkipResponse>?>(null) }
    Column(Modifier.padding(20.dp).navigationBarsPadding(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        SheetHeader("Skip", if (outcome == null) "Cancel" else "Done", close)
        val o = outcome
        if (o == null) {
            model.state?.current?.let { c ->
                Text("Now playing", color = Brand.muted, fontSize = 12.sp)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    CoverArt(s.settings.coverURL(c.subsonicId), 64.dp); Spacer(Modifier.width(12.dp))
                    Column { Text(c.title ?: "—", color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 17.sp); Text(c.artist ?: "", color = Brand.inkSoft, fontSize = 15.sp) }
                }
            }
            Text(model.afterSkipLine, color = Brand.inkSoft, fontSize = 15.sp)
            Button(onClick = { working = true; scope.launch { outcome = model.skip(); working = false } }, enabled = !working,
                colors = ButtonDefaults.buttonColors(containerColor = Brand.pink), modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) {
                Icon(Icons.Filled.SkipNext, null); Spacer(Modifier.width(8.dp)); Text(if (working) "Skipping…" else "Skip now", fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
            }
        } else o.fold(
            onSuccess = { r ->
                ResultLine(true, "Skipped")
                model.state?.current?.let { Text("Now playing: ${it.title ?: "—"}${it.artist?.let { a -> " · $a" } ?: ""}", color = Brand.ink) }
                if (r.autoPlaylistMayFill) Text("The DJ's pick wasn't ready, so the auto playlist may fill this slot.", color = Brand.amber, fontSize = 15.sp)
            },
            onFailure = { e -> ResultLine(false, "Skip failed"); Text(ProducerModel.describe(e), color = Brand.inkSoft) },
        )
        Spacer(Modifier.height(12.dp))
    }
}

@Composable
private fun SheetHeader(title: String, closeLabel: String, close: () -> Unit, enabled: Boolean = true) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        TextButton(onClick = close, enabled = enabled) { Text(closeLabel, color = Brand.pink) }
        Text(title, color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 17.sp, modifier = Modifier.weight(1f).padding(end = 64.dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
    }
}

// ---------------------------------------------------------------- pick next

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PickNextSheet(model: ProducerModel, close: () -> Unit) {
    val s = LocalContext.current.services
    val scope = rememberCoroutineScope()
    var selected by remember { mutableStateOf<LibraryTrack?>(null) }
    var pendingPlayNow by remember { mutableStateOf<Boolean?>(null) }
    var working by remember { mutableStateOf(false) }
    var result by remember { mutableStateOf<PickNextResult?>(null) }

    LaunchedEffect(Unit) { model.checkSoundsLike(); if (model.candidates.isEmpty()) model.loadCandidates() }

    Column(Modifier.fillMaxHeight(0.95f).navigationBarsPadding()) {
        SheetHeader(if (result == null) "Pick next" else "Done", if (result == null) "Cancel" else "Close", close, enabled = !working)
        val r = result
        if (r != null) { PickNextResultView(r, model); return@Column }

        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            val sources = model.availableSources
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                sources.forEachIndexed { i, src ->
                    SegmentedButton(model.source == src, { model.source = src; selected = null; scope.launch { model.loadCandidates() } }, SegmentedButtonDefaults.itemShape(i, sources.size),
                        colors = SegmentedButtonDefaults.colors(activeContainerColor = Brand.indigoRaised, activeContentColor = Brand.ink, inactiveContainerColor = Brand.indigo, inactiveContentColor = Brand.inkSoft),
                        icon = {}) { Text(src.label, fontSize = 12.sp, maxLines = 1) }
                }
            }
            model.soundsLikeUnavailable?.let { Text("Sounds like this is unavailable: $it", color = Brand.muted, fontSize = 12.sp) }

            when (model.source) {
                ProducerModel.Source.ShowPlaylist -> PlaylistMenu(model) { selected = null }
                ProducerModel.Source.Search -> {
                    OutlinedTextField(model.searchText, { model.searchText = it }, Modifier.fillMaxWidth(), placeholder = { Text("Artist, title or album") }, singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search, autoCorrectEnabled = false),
                        keyboardActions = KeyboardActions(onSearch = { scope.launch { model.loadCandidates() } }))
                    LaunchedEffect(model.searchText) { delay(450); if (model.searchText.length >= 2) model.loadCandidates() }
                }
                else -> Unit
            }

            if (model.isLoadingCandidates) CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally), color = Brand.inkSoft)
            else if (model.candidates.isEmpty()) model.candidateMessage?.let { QuietText(it) }

            model.candidates.forEach { t -> CandidateCard(t, s.settings.coverURL(t.id), selected == t) { selected = if (selected == t) null else t } }

            if (model.candidates.isNotEmpty()) OutlinedButton(onClick = { selected = null; scope.launch { model.shuffle() } }, enabled = !model.isLoadingCandidates, modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp)) {
                Icon(Icons.Filled.Shuffle, null, tint = Brand.violet); Spacer(Modifier.width(8.dp))
                Text(if (model.source == ProducerModel.Source.Search) "Next five" else "Shuffle again", color = Brand.violet)
            }
        }

        Row(Modifier.fillMaxWidth().background(Brand.indigo).padding(16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            val canGo = selected != null && !working
            Button(onClick = { pendingPlayNow = false }, enabled = canGo, colors = ButtonDefaults.buttonColors(containerColor = Brand.violet), modifier = Modifier.weight(1f).heightIn(min = 52.dp)) {
                Icon(Icons.AutoMirrored.Filled.QueueMusic, null); Spacer(Modifier.width(6.dp)); Text("Play next", fontWeight = FontWeight.SemiBold)
            }
            Button(onClick = { pendingPlayNow = true }, enabled = canGo, colors = ButtonDefaults.buttonColors(containerColor = Brand.pink), modifier = Modifier.weight(1f).heightIn(min = 52.dp)) {
                if (working) CircularProgressIndicator(Modifier.size(18.dp), color = Brand.ink, strokeWidth = 2.dp) else Icon(Icons.Filled.PlayArrow, null)
                Spacer(Modifier.width(6.dp)); Text("Play now", fontWeight = FontWeight.SemiBold)
            }
        }
    }

    pendingPlayNow?.let { playNow ->
        val upcoming = model.state?.upcoming ?: emptyList()
        val message = buildList {
            if (upcoming.isEmpty()) add("Nothing else is queued.")
            else {
                add("This clears the queue (${upcoming.mapNotNull { it.title }.joinToString(", ")}) so your pick is next.")
                if (upcoming.any { it.sent == true }) add("Anything already loaded into the mixer may still play first.")
            }
            if (playNow) add("Then the current track is skipped.")
        }.joinToString(" ")
        AlertDialog(
            onDismissRequest = { pendingPlayNow = null }, containerColor = Brand.indigo,
            title = { Text("${if (playNow) "Play now" else "Play next"}: ${selected?.title ?: ""}", color = Brand.ink) },
            text = { Text(message, color = Brand.inkSoft) },
            confirmButton = {
                TextButton(onClick = {
                    val pick = selected ?: return@TextButton
                    pendingPlayNow = null; working = true
                    scope.launch { result = model.pickNext(pick, playNow); working = false }
                }) { Text(if (playNow) "Play now" else "Play next", color = Brand.pink, fontWeight = FontWeight.SemiBold) }
            },
            dismissButton = { TextButton(onClick = { pendingPlayNow = null }) { Text("Cancel", color = Brand.inkSoft) } },
        )
    }
}

@Composable
private fun PlaylistMenu(model: ProducerModel, onChange: () -> Unit) {
    val scope = rememberCoroutineScope()
    var open by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { model.loadPlaylistsIfNeeded() }
    val label = model.chosenPlaylistId?.takeIf { it != model.pinnedPlaylistId }?.let { id -> model.playlists.firstOrNull { it.id == id }?.name ?: "Chosen playlist" }
        ?: if (model.pinnedPlaylistId == null) "Choose a playlist" else "Show's pinned playlist"
    fun choose(id: String?) { model.chosenPlaylistId = id; open = false; onChange(); scope.launch { model.loadCandidates() } }
    Box {
        TextButton(onClick = { open = true }) {
            Icon(Icons.AutoMirrored.Filled.QueueMusic, null, tint = Brand.pink); Spacer(Modifier.width(6.dp))
            Text(label, color = Brand.pink, fontWeight = FontWeight.SemiBold); Icon(Icons.Filled.ArrowDropDown, null, tint = Brand.pink)
        }
        DropdownMenu(open, { open = false }, containerColor = Brand.indigoRaised, modifier = Modifier.heightIn(max = 420.dp)) {
            model.pinnedPlaylistId?.let { pinned -> DropdownMenuItem(text = { Text("The show's pinned playlist", color = Brand.ink) }, onClick = { choose(pinned) }) }
            model.playlists.forEach { p -> DropdownMenuItem(text = { Text("${p.name ?: "Untitled"} (${p.songCount ?: 0})", color = Brand.ink) }, onClick = { choose(p.id) }) }
        }
    }
}

@Composable
private fun CandidateCard(track: LibraryTrack, cover: String?, isSelected: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().background(Brand.indigo, RoundedCornerShape(20.dp))
            .border(if (isSelected) 2.dp else 1.dp, if (isSelected) Brand.pink else Brand.indigoRaised, RoundedCornerShape(20.dp))
            .clickable(enabled = !track.isBlocked, onClick = onClick).padding(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        CoverArt(cover, 76.dp); Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(track.title ?: "Untitled", color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 17.sp, maxLines = 2)
            Text(track.artist ?: "Unknown artist", color = Brand.inkSoft, fontSize = 15.sp, maxLines = 1)
            Text(listOfNotNull(track.album, track.year?.toString(), track.duration?.let { Durations.clock(it) }, track.energy).joinToString(" · "), color = Brand.muted, fontSize = 12.sp, maxLines = 1)
            if (track.isBlocked) Text("Blocked", color = Brand.bad, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        }
        Icon(if (isSelected) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked, null, tint = if (isSelected) Brand.pink else Brand.muted, modifier = Modifier.size(28.dp))
    }
}

/** The honest report after the flow. */
@Composable
private fun PickNextResultView(r: PickNextResult, model: ProducerModel) {
    fun names(items: List<QueueItem>) = items.mapNotNull { it.title }.joinToString(", ")
    Column(Modifier.verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        if (r.failure != null) {
            ResultLine(false, "Not queued"); Text(r.failure!!, color = Brand.ink)
            if (r.restored.isNotEmpty()) Text("Put back: ${names(r.restored)}.", color = Brand.inkSoft)
        } else {
            val headline = when {
                r.pickIsPlaying -> "On air now"
                r.pickPosition != null -> if (r.pickPosition == 0) "Up next" else "Queued at position ${r.pickPosition!! + 1}"
                r.playNow -> "Queued and skipped"
                else -> "Queued"
            }
            ResultLine(true, headline)
            r.lockedIn.firstOrNull()?.let { Text("${it.title ?: "A track"} is already loaded and will play first; your pick follows it.", color = Brand.amber) }
            if (r.cleared.isNotEmpty()) Text("Cleared from the queue: ${names(r.cleared)}.", color = Brand.inkSoft)
            if (r.skip?.autoPlaylistMayFill == true) Text("The skip found the DJ's pick wasn't ready, so the auto playlist may fill a slot.", color = Brand.amber)
            r.skipFailure?.let { Text("The track was queued, but the skip failed: $it", color = Brand.amber) }
            r.finalState?.let { st ->
                BrandCard("Queue now", Icons.AutoMirrored.Filled.QueueMusic) {
                    st.current?.let { QueueLine("On air", it, r.pick.id) }
                    st.upcoming?.forEachIndexed { i, item -> QueueLine(if (i == 0) "Next" else "${i + 1}", item, r.pick.id) }
                }
            }
        }
        if (r.restoreFailed.isNotEmpty()) Text("These were removed and couldn't be put back: ${names(r.restoreFailed)}. Re-queue them by hand if you want them.", color = Brand.bad)
    }
}

@Composable
private fun QueueLine(label: String, item: QueueItem, pickId: String) {
    val isPick = item.subsonicId == pickId
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = Brand.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.width(48.dp))
        Column(Modifier.weight(1f)) {
            Text(item.title ?: "—", color = if (isPick) Brand.pink else Brand.ink, fontWeight = if (isPick) FontWeight.Bold else FontWeight.Normal, fontSize = 15.sp)
            Text(item.artist ?: "", color = Brand.inkSoft, fontSize = 12.sp)
        }
        if (item.sent == true) Icon(Icons.Filled.Lock, "Loaded", tint = Brand.amber)
    }
}

// ---------------------------------------------------------------- takeover

@Composable
private fun TakeoverSheet(model: ProducerModel, close: () -> Unit) {
    val s = LocalContext.current.services
    var chosen by remember { mutableStateOf<Pair<String?, Boolean>?>(null) } // showId, picked
    Column(Modifier.fillMaxHeight(0.95f).navigationBarsPadding()) {
        if (chosen == null) {
            SheetHeader("Takeover", "Close", close)
            data class Tile(val id: String?, val name: String, val topic: String?, val persona: Persona?)
            val tiles = listOf(Tile(null, "Default programming", "Whatever the grid would play without a show", null)) +
                (model.schedule?.shows ?: emptyList()).map { Tile(it.id, it.name ?: "Untitled", it.topic, model.persona(it.personaId)) }
            LazyVerticalGrid(GridCells.Adaptive(150.dp), contentPadding = PaddingValues(16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                items(tiles) { t ->
                    Column(
                        Modifier.heightIn(min = 150.dp).background(Brand.indigo, RoundedCornerShape(20.dp)).border(1.dp, Brand.indigoRaised, RoundedCornerShape(20.dp))
                            .clickable { chosen = t.id to true }.padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (t.persona != null) PersonaAvatar(t.persona.avatar?.let(s.settings::apiURL), t.persona.name, 36.dp)
                        else Icon(Icons.Filled.CalendarMonth, null, tint = Brand.amber, modifier = Modifier.size(36.dp))
                        Text(t.name, color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                        t.persona?.name?.let { Text("with $it", color = Brand.pink, fontSize = 12.sp) }
                        t.topic?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Brand.muted, fontSize = 12.sp, maxLines = 3, overflow = TextOverflow.Ellipsis) }
                    }
                }
            }
        } else {
            SheetHeader("How long?", "Back", { chosen = null })
            TakeoverDuration(model, chosen!!.first, close)
        }
    }
}

private sealed interface Length {
    data class Minutes(val m: Int) : Length
    data object UntilScheduleChange : Length
    data object Custom : Length
}

@Composable
private fun TakeoverDuration(model: ProducerModel, showId: String?, done: () -> Unit) {
    val scope = rememberCoroutineScope()
    var length by remember { mutableStateOf<Length?>(null) }
    var customMinutes by remember { mutableIntStateOf(90) }
    var working by remember { mutableStateOf(false) }
    var outcome by remember { mutableStateOf<Result<ScheduleOverride?>?>(null) }
    var confirmSkip by remember { mutableStateOf(false) }
    var skipping by remember { mutableStateOf(false) }
    var skipOutcome by remember { mutableStateOf<Result<SkipResponse>?>(null) }
    val minutes = when (val l = length) { is Length.Minutes -> l.m; Length.Custom -> customMinutes; else -> null }
    val previewExpiry: Long? = minutes?.let { System.currentTimeMillis() + it * 60_000L }
        ?: if (length == Length.UntilScheduleChange) model.nextChange?.expiresAt?.epochMs else null

    Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        BrandCard(model.showName(showId)) {
            @Composable fun option(title: String, value: Length) = Row(
                Modifier.fillMaxWidth().clickable(enabled = outcome == null) { length = value }.padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
            ) { Text(title, color = Brand.ink, fontSize = 17.sp, modifier = Modifier.weight(1f)); if (length == value) Icon(Icons.Filled.Check, null, tint = Brand.pink) }
            listOf(60, 120, 180, 240).forEach { option("${it / 60} h", Length.Minutes(it)) }
            option("Until the schedule changes", Length.UntilScheduleChange)
            option("Custom", Length.Custom)
            if (length == Length.Custom) Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Length: ${Durations.short(customMinutes * 60.0)}", color = Brand.ink, modifier = Modifier.weight(1f))
                IconButton(onClick = { customMinutes = (customMinutes - 15).coerceAtLeast(15) }) { Icon(Icons.Filled.Remove, "Shorter", tint = Brand.pink) }
                IconButton(onClick = { customMinutes = (customMinutes + 15).coerceAtMost(720) }) { Icon(Icons.Filled.Add, "Longer", tint = Brand.pink) }
            }
            Text("It starts at the next track boundary and replaces any takeover already running.", color = Brand.muted, fontSize = 12.sp)
        }

        val track = model.currentTrackEnd
        if (outcome == null && previewExpiry != null && track != null) {
            val title = track.first?.let { "“$it”" } ?: "The current track"
            when (val t = TakeoverTiming.start(trackEndsAt = track.second, expiresAt = previewExpiry)) {
                TakeoverTiming.Start.OnTime -> Unit
                is TakeoverTiming.Start.Delayed -> Warn("$title plays until ${model.clock.time(t.startsAt)}, so the takeover starts then and gets about ${Durations.short(t.airtimeMs / 1000.0)} on air, not the full window. The clock starts now.")
                is TakeoverTiming.Start.NeverAirs -> {
                    Warn("$title plays until ${model.clock.time(t.trackEndsAt)}, after this takeover would end at ${model.clock.time(previewExpiry)}. It would never go on air. Choose a longer takeover, or skip the track first.")
                    OutlinedButton(onClick = { confirmSkip = true }, enabled = !skipping, modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp)) {
                        Icon(Icons.Filled.SkipNext, null, tint = Brand.pink); Spacer(Modifier.width(6.dp)); Text(if (skipping) "Skipping…" else "Skip this track first", color = Brand.pink)
                    }
                }
            }
        }
        skipOutcome?.fold(
            onSuccess = { r -> ResultLine(true, "Skipped. Now playing: ${model.state?.current?.title ?: "—"}."); if (r.autoPlaylistMayFill) Warn("The DJ's pick wasn't ready, so the auto playlist may fill this slot.") },
            onFailure = { e -> ResultLine(false, "Skip failed: ${ProducerModel.describe(e)}") },
        )

        Button(onClick = { working = true; scope.launch { outcome = model.startTakeover(showId, minutes); working = false } },
            enabled = length != null && !working && outcome == null, colors = ButtonDefaults.buttonColors(containerColor = Brand.amber, contentColor = Brand.indigoDeep),
            modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
            Icon(Icons.Filled.Bolt, null); Spacer(Modifier.width(6.dp)); Text(if (working) "Starting…" else "Start takeover", fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
        }
        outcome?.fold(
            onSuccess = { o -> ResultLine(true, "On its way. Ends ${model.clock.time(o?.expiresAt?.epochMs)}."); TextButton(onClick = done) { Text("Done", color = Brand.pink) } },
            onFailure = { e -> ResultLine(false, ProducerModel.describe(e)) },
        )
    }

    if (confirmSkip) AlertDialog(
        onDismissRequest = { confirmSkip = false }, containerColor = Brand.indigo,
        title = { Text("Skip ${model.currentTrackEnd?.first?.let { "“$it”" } ?: "the current track"}?", color = Brand.ink) },
        text = { Text("${model.afterSkipLine} The timing is checked again before you start the takeover.", color = Brand.inkSoft) },
        confirmButton = { TextButton(onClick = { confirmSkip = false; skipping = true; scope.launch { skipOutcome = model.skip(); skipping = false } }) { Text("Skip now", color = Brand.bad) } },
        dismissButton = { TextButton(onClick = { confirmSkip = false }) { Text("Cancel", color = Brand.inkSoft) } },
    )
}

@Composable
private fun Warn(text: String) = Row(verticalAlignment = Alignment.Top) {
    Icon(Icons.Filled.Schedule, null, tint = Brand.amber, modifier = Modifier.size(18.dp)); Spacer(Modifier.width(6.dp))
    Text(text, color = Brand.amber, fontSize = 13.sp)
}
