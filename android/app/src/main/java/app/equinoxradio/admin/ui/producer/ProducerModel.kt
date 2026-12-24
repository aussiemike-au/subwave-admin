package app.equinoxradio.admin.ui.producer

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.equinoxradio.admin.data.*
import app.equinoxradio.admin.net.BridgeError
import app.equinoxradio.admin.net.SubWaveClient
import app.equinoxradio.admin.net.SubWaveClient.QueueRemoveOutcome
import app.equinoxradio.admin.net.SubWaveError
import app.equinoxradio.admin.ui.theme.StationClock
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlin.coroutines.coroutineContext

/** State and actions for the Producer tab (iOS ProducerModel). */
class ProducerModel(private val client: SubWaveClient) {
    enum class Source(val label: String) { ShowPlaylist("Show playlist"), SoundsLike("Sounds like this"), Recent("New"), Search("Search") }

    var state by mutableStateOf<StateResponse?>(null); private set
    var nowPlaying by mutableStateOf<NowPlayingResponse?>(null); private set
    var schedule by mutableStateOf<ScheduleResponse?>(null); private set
    var nextChange by mutableStateOf<NextChangeResponse?>(null); private set
    var loadError by mutableStateOf<String?>(null); private set

    var source by mutableStateOf(Source.ShowPlaylist)
    var searchText by mutableStateOf("")
    var chosenPlaylistId by mutableStateOf<String?>(null)
    var playlists by mutableStateOf<List<PlaylistSummary>>(emptyList()); private set
    var candidates by mutableStateOf<List<LibraryTrack>>(emptyList()); private set
    var isLoadingCandidates by mutableStateOf(false); private set
    var candidateMessage by mutableStateOf<String?>(null); private set
    var soundsLikeUnavailable by mutableStateOf<String?>(null); private set
    var soundsLikeChecked by mutableStateOf(false); private set

    private var pool: List<LibraryTrack> = emptyList()
    private var searchOffset = 0

    val clock get() = StationClock(nowPlaying?.timezone ?: state?.timezone ?: schedule?.timezone)
    val pinnedPlaylistId: String? get() = nowPlaying?.context?.activeShow?.playlistIds?.firstOrNull()
    val activePlaylistId: String? get() = chosenPlaylistId ?: pinnedPlaylistId
    val availableSources: List<Source> get() = Source.entries.filter { it != Source.SoundsLike || (soundsLikeChecked && soundsLikeUnavailable == null) }

    suspend fun run() {
        while (coroutineContext.isActive) {
            refresh()
            delay(10_000)
        }
    }

    suspend fun refresh() {
        try {
            nowPlaying = client.nowPlaying()
            state = client.state()
            loadError = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            loadError = describe(e)
        }
        runCatching { client.schedule() }.getOrNull()?.let { schedule = it }
        // Gated: throws without sending when the sign-in isn't verified.
        runCatching { client.nextChange() }.getOrNull()?.let { nextChange = it }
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

    // ---------------------------------------------------------------- pick next

    private val excludedIds: Set<String>
        get() = buildSet {
            state?.history?.mapNotNull { it.subsonicId }?.let(::addAll)
            state?.upcoming?.mapNotNull { it.subsonicId }?.let(::addAll)
            state?.current?.subsonicId?.let(::add)
        }

    suspend fun checkSoundsLike() {
        if (soundsLikeChecked) return
        val id = state?.current?.subsonicId ?: nowPlaying?.nowPlaying?.subsonicId ?: return
        soundsLikeUnavailable = try {
            val r = client.similarTracks(id, CANDIDATE_COUNT)
            if (r.reason == "ok") null else r.message ?: "Unavailable (${r.reason ?: "unknown"})."
        } catch (e: Exception) { describe(e) }
        soundsLikeChecked = true
    }

    suspend fun loadPlaylistsIfNeeded() {
        if (playlists.isNotEmpty()) return
        runCatching { client.playlists() }.getOrNull()?.let { playlists = (it.results ?: emptyList()).sortedBy { p -> p.name ?: "" } }
    }

    /** Fetches a fresh candidate pool for the current source. */
    suspend fun loadCandidates() {
        isLoadingCandidates = true; candidateMessage = null; pool = emptyList(); candidates = emptyList(); searchOffset = 0
        try {
            when (source) {
                Source.ShowPlaylist -> {
                    val id = activePlaylistId ?: run { candidateMessage = "This show has no pinned playlist. Choose one above."; return }
                    pool = client.playlist(id).entries ?: emptyList()
                }
                Source.SoundsLike -> {
                    val id = state?.current?.subsonicId ?: return
                    val r = client.similarTracks(id, CANDIDATE_COUNT)
                    if (r.reason != "ok") { candidateMessage = r.message; return }
                    pool = r.results ?: emptyList()
                }
                Source.Recent -> pool = client.recent(30).results ?: emptyList()
                Source.Search -> {
                    val q = searchText.trim()
                    if (q.isEmpty()) { candidateMessage = "Type to search the library."; return }
                    val r = client.search(q, CANDIDATE_COUNT)
                    pool = r.results ?: emptyList()
                    searchOffset = if (r.hasMore == true) CANDIDATE_COUNT else -1
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            candidateMessage = describe(e); return
        } finally {
            isLoadingCandidates = false
        }
        drawCandidates()
    }

    /** "Shuffle again": a new random five from the pool, or the next page of a search. */
    suspend fun shuffle() {
        if (source == Source.Search) {
            if (searchOffset <= 0) { candidateMessage = "No more results."; return }
            isLoadingCandidates = true
            try {
                runCatching { client.search(searchText, CANDIDATE_COUNT, searchOffset) }.getOrNull()?.let {
                    pool = it.results ?: emptyList()
                    searchOffset = if (it.hasMore == true) searchOffset + CANDIDATE_COUNT else -1
                }
            } finally { isLoadingCandidates = false }
        }
        drawCandidates()
    }

    private fun drawCandidates() {
        val fresh = pool.filter { it.id.isNotEmpty() && it.id !in excludedIds }
        candidates = (if (source == Source.Search) fresh else fresh.shuffled()).take(CANDIDATE_COUNT)
        if (candidates.isEmpty() && candidateMessage == null)
            candidateMessage = if (pool.isEmpty()) "Nothing found." else "Everything here has played recently or is already queued."
    }

    /** What plays after a skip, for confirmations. */
    val afterSkipLine: String
        get() = state?.upcoming?.firstOrNull()?.let { "Next up: ${it.title ?: "—"}${it.artist?.let { a -> " · $a" } ?: ""}." }
            ?: "Nothing is queued, so the DJ or the auto playlist fills the slot."

    suspend fun pickNext(track: LibraryTrack, playNow: Boolean): PickNextResult {
        // Fresh queue, so nothing added since the last poll is missed.
        runCatching { client.state() }.getOrNull()?.let { state = it }
        val result = PickNextFlow(ClientQueue(client)).run(track, playNow, state?.upcoming ?: emptyList())
        result.finalState?.let { state = it }
        return result
    }

    // ---------------------------------------------------------------- skip and takeover

    suspend fun skip(): Result<SkipResponse> {
        val skipped = state?.current?.subsonicId
        return try {
            val r = client.skip()
            // /state can lag the skip by a moment; wait for the current track to change.
            repeat(3) {
                refresh()
                if (state?.current?.subsonicId != skipped) return Result.success(r)
                delay(1500)
            }
            Result.success(r)
        } catch (e: CancellationException) { throw e } catch (e: Exception) { Result.failure(e) }
    }

    suspend fun startTakeover(showId: String?, minutes: Int?): Result<ScheduleOverride?> = try {
        val r = client.startTakeover(showId, minutes); refresh(); Result.success(r.override)
    } catch (e: CancellationException) { throw e } catch (e: Exception) { Result.failure(e) }

    suspend fun endTakeover(): String? = try {
        client.endTakeover(); refresh(); null
    } catch (e: CancellationException) { throw e } catch (e: Exception) { describe(e) }

    fun persona(id: String?): Persona? = id?.let { schedule?.personas?.firstOrNull { p -> p.id == it } }
    fun showName(id: String?): String = id?.let { schedule?.shows?.firstOrNull { s -> s.id == it }?.name ?: "Unknown show" } ?: "Default programming"

    companion object {
        const val CANDIDATE_COUNT = 5
        fun describe(e: Throwable): String = (e as? SubWaveError)?.message ?: (e as? BridgeError)?.message ?: e.message ?: "Something went wrong."
    }
}

/** What actually happened, for an honest report. */
data class PickNextResult(
    val pick: LibraryTrack,
    val playNow: Boolean,
    var failure: String? = null,
    val lockedIn: MutableList<QueueItem> = mutableListOf(),
    val cleared: MutableList<QueueItem> = mutableListOf(),
    val restored: MutableList<QueueItem> = mutableListOf(),
    val restoreFailed: MutableList<QueueItem> = mutableListOf(),
    var skip: SkipResponse? = null,
    var skipFailure: String? = null,
    var finalState: StateResponse? = null,
) {
    val succeeded: Boolean get() = failure == null
    val pickPosition: Int? get() = finalState?.upcoming?.indexOfFirst { it.subsonicId == pick.id }?.takeIf { it >= 0 }
    val pickIsPlaying: Boolean get() = finalState?.current?.subsonicId == pick.id
}

/**
 * "Pick next from 5": clears the upcoming queue (the server tries to recall
 * items already handed over), queues the pick, and skips for Play now. If
 * anything fails after removals start, the removed items are queued again.
 */
/** The queue operations "Pick next from 5" needs. `SubWaveClient` provides them; tests use a fake. */
interface QueueControl {
    suspend fun removeFromQueue(subsonicId: String): QueueRemoveOutcome
    suspend fun queueTrack(track: LibraryTrack): QueueTrackResponse
    suspend fun skip(): SkipResponse
    suspend fun state(): StateResponse
}

class ClientQueue(private val c: SubWaveClient) : QueueControl {
    override suspend fun removeFromQueue(subsonicId: String) = c.removeFromQueue(subsonicId)
    override suspend fun queueTrack(track: LibraryTrack) = c.queueTrack(track)
    override suspend fun skip() = c.skip()
    override suspend fun state() = c.state()
}

class PickNextFlow(private val queue: QueueControl) {
    suspend fun run(pick: LibraryTrack, playNow: Boolean, upcoming: List<QueueItem>): PickNextResult {
        val result = PickNextResult(pick, playNow)
        for (item in upcoming) {
            val id = item.subsonicId ?: run { result.lockedIn += item; null } ?: continue
            try {
                when (queue.removeFromQueue(id)) {
                    QueueRemoveOutcome.Removed -> result.cleared += item
                    QueueRemoveOutcome.AlreadyPlaying -> result.lockedIn += item
                    QueueRemoveOutcome.NotQueued -> Unit
                }
            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                restore(result); result.failure = "Couldn't clear the queue: ${ProducerModel.describe(e)}"; return result
            }
        }
        try {
            queue.queueTrack(pick)
        } catch (e: CancellationException) { throw e } catch (e: Exception) {
            restore(result); result.failure = "Couldn't queue ${pick.title ?: "the track"}: ${ProducerModel.describe(e)}"; return result
        }
        if (playNow) try { result.skip = queue.skip() } catch (e: CancellationException) { throw e } catch (e: Exception) { result.skipFailure = ProducerModel.describe(e) }
        result.finalState = runCatching { queue.state() }.getOrNull()
        return result
    }

    private suspend fun restore(result: PickNextResult) {
        for (item in result.cleared) {
            val row = LibraryTrack.restoring(item)
            if (row != null && runCatching { queue.queueTrack(row) }.isSuccess) result.restored += item else result.restoreFailed += item
        }
        result.cleared.clear()
    }
}
