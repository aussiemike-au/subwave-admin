package app.equinoxradio.admin.ui.debug

import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.equinoxradio.admin.data.SubWaveJson
import app.equinoxradio.admin.net.BridgeControl
import app.equinoxradio.admin.net.BridgeError
import app.equinoxradio.admin.net.SubWaveClient
import app.equinoxradio.admin.net.SubWaveError
import app.equinoxradio.admin.ui.producer.ProducerModel
import kotlinx.coroutines.delay
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import java.util.UUID

/** The station actions the ladder can take. `SubWaveClient` provides them; tests use a fake. */
interface StationControl {
    suspend fun refreshPlaylist()
    suspend fun resetSubsonicTracker()
    suspend fun setAutoPick(on: Boolean): Boolean?
    suspend fun setAutoLink(on: Boolean): Boolean?
    suspend fun restartMixer()
    suspend fun stopStream()
    suspend fun startStream()
    suspend fun healthStatus(): String?
    suspend fun streamState(): Pair<Boolean?, String?>
}

class ClientStation(private val c: SubWaveClient) : StationControl {
    override suspend fun refreshPlaylist() = c.refreshPlaylist()
    override suspend fun resetSubsonicTracker() = c.resetSubsonicTracker()
    override suspend fun setAutoPick(on: Boolean) = c.setAutoPick(on)
    override suspend fun setAutoLink(on: Boolean) = c.setAutoLink(on)
    override suspend fun restartMixer() = c.restartMixer()
    override suspend fun stopStream() = c.stopStream()
    override suspend fun startStream() = c.startStream()
    override suspend fun healthStatus() = c.health().status
    override suspend fun streamState() = c.nowPlaying().let { it.streamOnline to it.nowPlaying?.title }
}

/** The restart ladder, least to most disruptive. Tiers 1–3 are Sub Wave's own routes; Tiers 4–5 go through the ops bridge. */
sealed class LadderStep(val tier: Int) {
    data object RefreshPlaylist : LadderStep(1)
    data object ResetSubsonic : LadderStep(1)
    data class AutoPick(val on: Boolean) : LadderStep(1)
    data class AutoLink(val on: Boolean) : LadderStep(1)
    data object RestartMixer : LadderStep(2)
    data object StopStream : LadderStep(3)
    data object StartStream : LadderStep(3)
    data object RestartTTSAdapter : LadderStep(4)
    data object RestartController : LadderStep(4)
    data object RestartBroadcastContainer : LadderStep(5)
    data object RestartStack : LadderStep(5)

    val needsBridge get() = tier >= 4
    /** Tier 3+ needs the device lock and press-and-hold. */
    val needsStrongConfirmation get() = tier >= 3

    val container: String?
        get() = when (this) { RestartTTSAdapter -> "subwave-tts-adapter"; RestartController -> "sub-wave-controller"; RestartBroadcastContainer -> "sub-wave-broadcast"; else -> null }

    val title: String
        get() = when (this) {
            RefreshPlaylist -> "Rebuild fallback playlist"
            ResetSubsonic -> "Reset Subsonic tracker"
            is AutoPick -> if (on) "Turn AI picking on" else "Turn AI picking off"
            is AutoLink -> if (on) "Turn DJ links on" else "Turn DJ links off"
            RestartMixer -> "Restart mixer"
            StopStream -> "Stop broadcast"
            StartStream -> "Start broadcast"
            RestartTTSAdapter -> "Restart TTS adapter"
            RestartController -> "Restart controller"
            RestartBroadcastContainer -> "Restart broadcast container"
            RestartStack -> "Restart the whole stack"
        }

    val route: String
        get() = when (this) {
            RefreshPlaylist -> "POST /dj/refresh-playlist"
            ResetSubsonic -> "POST /debug/subsonic/reset"
            is AutoPick -> "POST /auto-pick {on: $on}"
            is AutoLink -> "POST /dj/auto-link {on: $on}"
            RestartMixer -> "POST /restart-mixer"
            StopStream -> "POST /stream-stop"
            StartStream -> "POST /stream-start"
            RestartTTSAdapter, RestartController, RestartBroadcastContainer -> "bridge: POST /containers/$container/restart"
            RestartStack -> "bridge: POST /stack/restart"
        }

    /** Exactly what listeners will hear. */
    val listenerImpact: String
        get() = when (this) {
            RefreshPlaylist -> "Nothing. The fallback auto-playlist is rebuilt in the background."
            ResetSubsonic -> "Nothing. It only zeroes the Navidrome call statistics on this page."
            is AutoPick -> if (on) "The DJ starts choosing tracks again from the next pick." else "No change to what's playing now. After the queue runs out, music comes from the auto playlist instead of the DJ's picks."
            is AutoLink -> if (on) "The DJ talks between tracks again." else "No change to what's playing now. The DJ stops talking between tracks."
            RestartMixer -> "A few seconds of dead air, covered by listeners' buffers and the emergency track. Nobody is disconnected."
            StopStream -> "Off air. Listeners hear nothing until you start the broadcast again. The mixer keeps running."
            StartStream -> "The broadcast comes back on air from whatever the mixer is playing now."
            RestartTTSAdapter -> "Music keeps playing. The DJ's voice is unavailable for a few seconds; anything due to be spoken then is skipped or falls back."
            RestartController -> "Music keeps playing, but the DJ brain and the API are down for about 10–30 seconds: no picks, links or requests."
            RestartBroadcastContainer -> "Every listener is disconnected. The stream is gone until the container is back, and players must reconnect."
            RestartStack -> "A full outage: controller, broadcast, Caddy and web restart in turn. Every listener is disconnected until it's all back."
        }

    val note: String?
        get() = when (this) {
            is AutoPick, is AutoLink -> "Held in memory only: it reverts to on when the controller restarts."
            RestartMixer -> "Use this when the mixer is stuck or silent. Liquidsoap restarts by itself."
            StopStream -> "Nothing restarts it automatically. Start it again from this ladder."
            RestartController, RestartStack -> "LLM and voice stats are wiped, and AI picking and DJ links revert to on."
            RestartBroadcastContainer -> "Try Restart mixer (Tier 2) first: it fixes most stuck-audio problems without disconnecting anyone."
            RestartTTSAdapter -> "Use this when RunPod calls hang. If the fallback is off, a stuck adapter means a silent DJ."
            else -> null
        }

    /** Whether the station should come back by itself, so the watcher waits for it. */
    val expectsRecovery get() = this == RestartMixer || this == StartStream || this == RestartController || this == RestartBroadcastContainer || this == RestartStack

    suspend fun perform(station: StationControl, bridge: BridgeControl?): String {
        if (needsBridge) return performOnBridge(bridge ?: throw BridgeError.NotConfigured)
        return when (this) {
            RefreshPlaylist -> { station.refreshPlaylist(); "Fallback playlist rebuilt." }
            ResetSubsonic -> { station.resetSubsonicTracker(); "Subsonic tracker reset." }
            is AutoPick -> "AI picking is ${if (station.setAutoPick(on) ?: on) "on" else "off"}."
            is AutoLink -> "DJ links are ${if (station.setAutoLink(on) ?: on) "on" else "off"}."
            RestartMixer -> { station.restartMixer(); "Mixer restart requested." }
            StopStream -> { station.stopStream(); "Broadcast stopped. Off air." }
            StartStream -> { station.startStream(); "Broadcast start requested." }
            else -> throw BridgeError.NotConfigured
        }
    }

    private suspend fun performOnBridge(bridge: BridgeControl): String {
        if (this == RestartStack) {
            val r = bridge.restartStack()
            val steps = r.steps ?: emptyList()
            if (r.ok != true) {
                val failed = steps.firstOrNull { it.ok != true }
                throw BridgeError.Http(500, "Stack restart stopped at ${failed?.name ?: "a step"}: ${failed?.error ?: "not healthy before the timeout"}.")
            }
            return "All ${steps.size} containers restarted and healthy (${(steps.sumOf { it.waitedMs ?: 0.0 } / 1000).toInt()} s)."
        }
        val c = container ?: throw BridgeError.NotConfigured
        val r = bridge.restart(c)
        if (r.ok != true) throw BridgeError.Http(500, r.error ?: "$c wasn't healthy before the timeout (state: ${r.container?.state ?: "unknown"}).")
        return "$c restarted and healthy after ${((r.waitedMs ?: 0.0) / 1000).toInt()} s."
    }
}

/** A local, timestamped record of every ladder action, on this device only; the last 100 entries. */
class ActionLog(private val prefs: SharedPreferences) {
    @Serializable data class Entry(val id: String = UUID.randomUUID().toString(), val at: Long, val action: String, val route: String, val ok: Boolean, val detail: String)

    private val serializer = ListSerializer(Entry.serializer())
    var entries by mutableStateOf(prefs.getString(KEY, null)?.let { runCatching { SubWaveJson.decodeFromString(serializer, it) }.getOrNull() } ?: emptyList()); private set

    fun record(step: LadderStep, ok: Boolean, detail: String) {
        entries = (listOf(Entry(at = System.currentTimeMillis(), action = step.title, route = step.route, ok = ok, detail = detail)) + entries).take(100)
        prefs.edit().putString(KEY, SubWaveJson.encodeToString(serializer, entries)).apply()
    }

    private companion object { const val KEY = "actionLog" }
}

/** What the station looks like after an action. A 503 `starting` reads as "coming back", not a failure. */
data class RecoverySnapshot(val at: Long, val controller: Controller, val streamOnline: Boolean?, val title: String?) {
    sealed interface Controller {
        data object OnAir : Controller
        data object Starting : Controller
        data class Unreachable(val why: String) : Controller
    }
    val isHealthy get() = controller == Controller.OnAir && streamOnline == true
}

/** Polls after an action until the station is healthy again, or for a short settle period. */
class RecoveryWatcher(private val station: StationControl, private val intervalMs: Long = 2000, private val maxPolls: Int = 30) {
    suspend fun watch(expectsRecovery: Boolean, update: (RecoverySnapshot) -> Unit): RecoverySnapshot? {
        var last: RecoverySnapshot? = null
        for (poll in 0 until maxPolls) {
            val s = snapshot(); update(s); last = s
            if (if (expectsRecovery) s.isHealthy else poll >= 2) break
            delay(intervalMs)
        }
        return last
    }

    suspend fun snapshot(): RecoverySnapshot {
        val controller = try {
            if (station.healthStatus() == "starting") RecoverySnapshot.Controller.Starting else RecoverySnapshot.Controller.OnAir
        } catch (e: SubWaveError.Starting) {
            RecoverySnapshot.Controller.Starting
        } catch (e: Exception) {
            RecoverySnapshot.Controller.Unreachable(ProducerModel.describe(e))
        }
        val np = runCatching { station.streamState() }.getOrNull()
        return RecoverySnapshot(System.currentTimeMillis(), controller, np?.first, np?.second)
    }
}
