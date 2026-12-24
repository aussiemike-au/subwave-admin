package app.equinoxradio.admin.ui.stats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.equinoxradio.admin.data.*
import app.equinoxradio.admin.net.AdminAccess
import app.equinoxradio.admin.net.SubWaveClient
import app.equinoxradio.admin.net.SubWaveError
import app.equinoxradio.admin.net.TokenScope
import app.equinoxradio.admin.ui.producer.ProducerModel
import app.equinoxradio.admin.ui.theme.StationClock
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlin.coroutines.coroutineContext

/** Loads the Stats tab. One range scopes everything on the tab. */
class StatsModel(private val client: SubWaveClient, private val access: AdminAccess) {
    enum class Range(val minutes: Int, val label: String) {
        Hour(60, "1 h"), Day(1440, "24 h"), Week(10_080, "7 d"), Month(43_200, "30 d"), SixtyDays(86_400, "60 d");

        /** `/listeners` keeps 7 days. */
        val listenerMinutes get() = minOf(minutes, Week.minutes)
        val listenersTruncated get() = minutes > Week.minutes
        /** Chart buckets, so the line has a few hundred points at most. */
        val bucketSeconds: Long get() = when (this) { Hour -> 60; Day -> 300; else -> 3600 }
        /** Seven days of listener samples is about 10,000 rows, so long ranges refresh less. */
        val refreshMs: Long get() = if (minutes <= Day.minutes) 60_000 else 300_000
        val spansDays get() = minutes > Day.minutes
    }

    data class ListenerPoint(val t: Long, val count: Int)

    var range by mutableStateOf(Range.Day)
    var listeners by mutableStateOf<ListenerHistory?>(null); private set
    var audience by mutableStateOf<AudienceResponse?>(null); private set
    var stats by mutableStateOf<StatsResponse?>(null); private set
    var connections by mutableStateOf<ConnectionsResponse?>(null); private set
    var likes by mutableStateOf<LikesResponse?>(null); private set
    var isLoading by mutableStateOf(false); private set
    var errors by mutableStateOf<List<String>>(emptyList()); private set
    var loadedRange by mutableStateOf<Range?>(null); private set
    var timezone by mutableStateOf<String?>(null); private set

    val clock get() = StationClock(timezone)

    suspend fun run() {
        while (coroutineContext.isActive) {
            load()
            delay(range.refreshMs)
        }
    }

    /** Fetches everything for the current range. Earlier data stays on screen meanwhile. */
    suspend fun load() = coroutineScope {
        isLoading = true
        val r = range
        try {
            val l = async { result { client.listenerHistory(r.listenerMinutes) } }
            val a = async { result { client.audience(r.minutes) } }
            val s = async { result { client.stats() } }
            // Listener IPs: admin only. A read-only token skips it rather than collect a 403.
            val mayReadConnections = access.allows(TokenScope.Admin)
            val c = async { result { if (mayReadConnections) client.connections() else null } }
            val k = async { result { client.likes(10) } }
            val np = async { runCatching { client.nowPlaying() }.getOrNull() }

            val problems = mutableListOf<String>()
            fun <T> take(res: Result<T>, what: String, set: (T) -> Unit) {
                res.fold(set) { e -> if (!(e is SubWaveError && e.isGate)) problems += "$what: ${ProducerModel.describe(e)}" }
            }
            take(l.await(), "Listeners") { listeners = it }
            take(a.await(), "Audience") { audience = it }
            take(s.await(), "Stats") { stats = it }
            take(c.await(), "Connections") { connections = it }
            take(k.await(), "Likes") { likes = it }
            np.await()?.timezone?.let { timezone = it }
            errors = problems
            loadedRange = r
        } finally {
            isLoading = false
        }
    }

    private suspend fun <T> result(work: suspend () -> T): Result<T> = try { Result.success(work()) } catch (e: CancellationException) { throw e } catch (e: Exception) { Result.failure(e) }

    /** Listener samples bucketed to the range's bucket size, keeping each bucket's peak. */
    val listenerSeries: List<ListenerPoint> get() = bucketPeaks(listeners?.samples ?: emptyList(), (loadedRange ?: range).bucketSeconds)

    val listenerPeak: ListenerPoint?
        get() = listenerSeries.maxWithOrNull(compareBy<ListenerPoint> { it.count }.thenByDescending { it.t })

    companion object {
        fun bucketPeaks(samples: List<ListenerHistory.Sample>, bucketSeconds: Long): List<ListenerPoint> {
            val bucketMs = bucketSeconds * 1000
            val peaks = HashMap<Long, Int>()
            for (s in samples) {
                val t = s.t?.epochMs ?: continue
                val c = s.count ?: continue
                val key = Math.floorDiv(t, bucketMs) * bucketMs
                peaks[key] = maxOf(peaks[key] ?: 0, c)
            }
            return peaks.map { ListenerPoint(it.key, it.value) }.sortedBy { it.t }
        }
    }
}
