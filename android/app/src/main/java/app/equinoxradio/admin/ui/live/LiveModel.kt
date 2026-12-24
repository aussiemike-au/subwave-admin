package app.equinoxradio.admin.ui.live

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.equinoxradio.admin.AppSettings
import app.equinoxradio.admin.data.*
import app.equinoxradio.admin.net.AdminAccess
import app.equinoxradio.admin.net.SubWaveClient
import app.equinoxradio.admin.net.SubWaveError
import app.equinoxradio.admin.net.TokenScope
import app.equinoxradio.admin.ui.theme.StationClock
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Polls the routes behind the Live tab while it's on screen (iOS LiveModel). */
class LiveModel(private val client: SubWaveClient, private val settings: AppSettings, private val access: AdminAccess) {
    sealed interface StationStatus {
        data object Unknown : StationStatus
        data object Ok : StationStatus
        data object Restarting : StationStatus
        data class Unreachable(val message: String) : StationStatus
    }

    enum class DJPause { None, StreamIdle, NoListeners, ProbablyNoListeners }

    var status by mutableStateOf<StationStatus>(StationStatus.Unknown); private set
    var nowPlaying by mutableStateOf<NowPlayingResponse?>(null); private set
    var state by mutableStateOf<StateResponse?>(null); private set
    var session by mutableStateOf<SessionResponse?>(null); private set
    var schedule by mutableStateOf<ScheduleResponse?>(null); private set
    var nextChange by mutableStateOf<NextChangeResponse?>(null); private set
    var debug by mutableStateOf<DebugResponse?>(null); private set
    var connections by mutableStateOf<ConnectionsResponse?>(null); private set
    var requests by mutableStateOf<RequestsResponse?>(null); private set
    var likes by mutableStateOf<LikesResponse?>(null); private set
    var audience by mutableStateOf<AudienceResponse?>(null); private set
    var seam by mutableStateOf<SeamRead?>(null); private set
    var connectionsError by mutableStateOf<String?>(null); private set
    var debugError by mutableStateOf<String?>(null); private set
    var seamError by mutableStateOf<String?>(null); private set
    var seamAskResult by mutableStateOf<Pair<Boolean, String>?>(null); private set
    var isAsking by mutableStateOf(false); private set

    val clock: StationClock get() = StationClock(nowPlaying?.timezone ?: state?.timezone ?: schedule?.timezone)
    val takeover: ScheduleOverride? get() = schedule?.override
    val slotEndsAtMs: Long? get() = takeover?.expiresAt?.epochMs ?: nextChange?.expiresAt?.epochMs

    /** Why the DJ isn't picking, if it's because nobody's listening. */
    val djPause: DJPause
        get() {
            if (state?.streamIdle == true) return DJPause.StreamIdle
            if (nowPlaying?.listeners?.current != 0) return DJPause.None
            return when (settings.pauseWhenEmpty) {
                true -> DJPause.NoListeners
                false -> DJPause.None
                null -> if (state?.current?.source == "auto") DJPause.ProbablyNoListeners else DJPause.None
            }
        }

    data class PickNotes(val current: List<DJLogEntry>, val upcoming: List<DJLogEntry>, val earlier: List<DJLogEntry>)

    /** Picker notes from djLog, sorted by the track they're about (messages are "Title — Artist"). */
    val pickNotes: PickNotes
        get() {
            val cur = mutableListOf<DJLogEntry>(); val up = mutableListOf<DJLogEntry>(); val early = mutableListOf<DJLogEntry>()
            val currentTitle = state?.current?.title
            val upcomingTitles = state?.upcoming?.mapNotNull { it.title } ?: emptyList()
            for (e in state?.djLog ?: emptyList()) {
                if (e.kind !in DJLogEntry.whyKinds) continue
                val m = e.message ?: ""
                when {
                    currentTitle != null && m.startsWith(currentTitle) -> cur += e
                    upcomingTitles.any { m.startsWith(it) } -> up += e
                    else -> early += e
                }
            }
            return PickNotes(cur, up, early)
        }

    /** The current track and when it ends, when /state and /now-playing agree on it. */
    val currentTrackEnd: Pair<String?, Long>?
        get() {
            val current = state?.current ?: return null
            val start = current.startedAt?.epochMs ?: return null
            val track = nowPlaying?.nowPlaying ?: return null
            if (track.subsonicId != current.subsonicId) return null
            val d = track.duration?.takeIf { it > 0 } ?: return null
            return (track.title ?: current.title) to start + (d * 1000).toLong()
        }

    // ---------------------------------------------------------------- polling

    suspend fun run() = coroutineScope {
        launch { every({ settings.livePollSeconds }) { refreshLive() } }
        launch { every({ settings.sessionPollSeconds }) { refreshSession() } }
        launch { every({ 60.0 }) { refreshSchedule() } }
        launch { every({ settings.connectionsPollSeconds }) { refreshConnections() } }
        launch { every({ settings.interactionsPollSeconds }) { refreshInteractions() } }
        launch { every({ seamPollSeconds }) { refreshSeam() } }
    }

    /** The why-panel's /debug loop, only while that panel is open. */
    suspend fun runDebug() = every({ maxOf(AppSettings.MIN_DEBUG_POLL, settings.debugPollSeconds) }) { refreshDebug() }

    suspend fun refreshAll() = coroutineScope {
        launch { refreshLive() }; launch { refreshSession() }; launch { refreshSchedule() }
        launch { refreshConnections() }; launch { refreshInteractions() }; launch { refreshSeam() }
    }

    private suspend fun every(interval: () -> Double, work: suspend () -> Unit) = coroutineScope {
        while (isActive) {
            work()
            delay((maxOf(1.0, interval()) * 1000).toLong())
        }
    }

    private suspend fun refreshLive() {
        try {
            coroutineScope {
                val np = launch { nowPlaying = client.nowPlaying() }
                val st = launch { state = client.state() }
                np.join(); st.join()
            }
            status = StationStatus.Ok
        } catch (e: CancellationException) {
            throw e
        } catch (e: SubWaveError) {
            status = if (e is SubWaveError.Starting) StationStatus.Restarting else StationStatus.Unreachable(e.message)
        } catch (e: Exception) {
            status = StationStatus.Unreachable(e.message ?: "Unreachable")
        }
    }

    private suspend fun refreshSession() { runCatching { client.session() }.getOrNull()?.let { session = it } }

    private suspend fun refreshSchedule() {
        runCatching { client.schedule() }.getOrNull()?.let { schedule = it }
        if (!access.canPoll) return
        runCatching { client.nextChange() }.getOrNull()?.let { nextChange = it }
    }

    private suspend fun refreshConnections() {
        // Country counts need only `read`: aggregates, no addresses.
        if (access.canPoll(TokenScope.Read)) runCatching { client.audience(60) }.getOrNull()?.let { audience = it }
        // The per-connection list carries listener IPs, so it needs `admin`.
        if (!access.canPoll(TokenScope.Admin)) return
        try {
            connections = client.connections(); connectionsError = null
        } catch (e: SubWaveError.Http) {
            connectionsError = if (e.status == 502) "Couldn't reach Icecast admin (502). This isn't the same as nobody listening." else e.message
        } catch (e: SubWaveError) {
            if (!e.isGate) connectionsError = e.message
        } catch (_: Exception) {}
    }

    private suspend fun refreshInteractions() {
        if (!access.canPoll) return
        if (access.allows(TokenScope.Admin)) runCatching { client.requests() }.getOrNull()?.let { requests = it }
        runCatching { client.likes(10) }.getOrNull()?.let { likes = it }
    }

    private suspend fun refreshDebug() {
        if (!access.canPoll(TokenScope.Admin)) return
        try {
            debug = client.debug(); debugError = null
        } catch (e: SubWaveError) {
            if (!e.isGate) debugError = e.message
        } catch (_: Exception) {}
    }

    // ---------------------------------------------------------------- seams

    /** The first upcoming track whose seams an ask can still change. */
    val seamTarget: SeamItem?
        get() {
            val upcoming = seam?.upcoming ?: return null
            if (seam?.asksAhead == true) return upcoming.firstOrNull { it.takesAsk == true }
            return upcoming.firstOrNull()?.takeIf { it.sent != true }
        }

    /** The track playing into [seamTarget]. */
    val seamFrom: SeamItem?
        get() {
            val upcoming = seam?.upcoming ?: return null
            val target = seamTarget ?: return null
            val i = upcoming.indexOfFirst { it.id == target.id }
            if (i < 0) return null
            return if (i == 0) seam?.current else upcoming[i - 1]
        }

    /** 1 s within a minute of the next seam, 5 s otherwise. */
    private val seamPollSeconds: Double
        get() {
            val next = seam?.upcoming?.firstOrNull()?.airsAtMs ?: return 5.0
            return if (next - System.currentTimeMillis() < 60_000) 1.0 else 5.0
        }

    private suspend fun refreshSeam() {
        if (!access.canPoll(TokenScope.Read)) return
        try {
            seam = client.seam(); seamError = null
        } catch (e: SubWaveError) {
            if (!e.isGate) seamError = e.message
        } catch (_: Exception) {}
    }

    suspend fun askSeam(track: SeamItem, effect: String?, side: SeamSide) {
        val id = track.id ?: return
        if (isAsking) return
        isAsking = true
        try {
            client.askSeam(id, effect, side)
            val what = effect?.let { if (it == "normal") "a plain crossfade" else it.replaceFirstChar(Char::uppercase) } ?: "no ask"
            seamAskResult = true to (if (effect == null) "Cleared the ${side.wire} ask." else "Asked for $what on the ${side.wire}.")
        } catch (e: SubWaveError.Refused) {
            seamAskResult = false to (seamRefusal(e.reason).takeIf { e.status == 409 } ?: e.message)
        } catch (e: Exception) {
            seamAskResult = false to (e.message ?: "The station refused that ask.")
        } finally {
            isAsking = false
        }
        refreshSeam()
    }

    private fun seamRefusal(reason: String?): String? = when (reason) {
        "track-changed" -> "The queue moved on before the ask landed. Try again on the new seam."
        "handed-over" -> "That seam is already with the mixer, so it can't change now."
        "switched-off" -> "That gesture is switched off in the station's transition settings."
        else -> null
    }
}
