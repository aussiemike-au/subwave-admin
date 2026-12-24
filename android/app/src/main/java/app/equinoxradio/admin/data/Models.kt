@file:Suppress("unused")

package app.equinoxradio.admin.data

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

// Ported from the iOS app's Models/*.swift. Shapes verified against SUB/WAVE
// v1.16–1.38 (docs/API_MAP.md). Every field is optional on purpose.

// ---------------------------------------------------------------- /now-playing

@Serializable
data class NowPlayingResponse(
    val nowPlaying: NowPlayingTrack? = null,
    val context: StationContext? = null,
    val dj: DJInfo? = null,
    val activeShow: ActiveShowSummary? = null,
    val session: SessionInfo? = null,
    val listeners: ListenerCount? = null,
    val streamOnline: Boolean? = null,
    val streamBitrate: Int? = null,
    val stream: StreamInfo? = null,
    val llmTokens: Int? = null,
    val timezone: String? = null,
    val locale: String? = null,
)

@Serializable
data class NowPlayingTrack(
    @SerialName("subsonic_id") val subsonicId: String? = null,
    val title: String? = null,
    val artist: String? = null,
    val album: String? = null,
    val year: Int? = null,
    val genre: String? = null,
    val genres: List<String>? = null,
    val bpm: Double? = null,
    val musicalKey: String? = null,
    val energy: String? = null,
    val moods: List<String>? = null,
    /** Playable span in seconds. No start time here: use `/state.current.startedAt`. */
    val duration: Double? = null,
)

@Serializable
data class StationContext(
    val at: Timestamp? = null,
    val weather: Weather? = null,
    val clock: Clock? = null,
    val dominantMood: String? = null,
    val activeShow: ShowDefinition? = null,
) {
    @Serializable data class Weather(val condition: String? = null, val temp: Double? = null, val tempUnit: String? = null, val location: String? = null)
    @Serializable data class Clock(val hhmm: String? = null, val display: String? = null)
}

@Serializable
data class ShowDefinition(
    val id: String? = null,
    val name: String? = null,
    val topic: String? = null,
    val playlistIds: List<String>? = null,
    val pauseTalk: Boolean? = null,
)

@Serializable data class ActiveShowSummary(val name: String? = null, val persona: PersonaRef? = null, val guests: List<PersonaRef>? = null)
@Serializable data class PersonaRef(val id: String? = null, val name: String? = null, val avatar: String? = null)
@Serializable data class DJInfo(val name: String? = null, val tagline: String? = null, val avatar: String? = null, val station: String? = null)
@Serializable data class ListenerCount(val current: Int? = null, val peak: Int? = null)
@Serializable data class StreamInfo(val mount: String? = null, val format: String? = null, val bitrate: Int? = null, val bufferSeconds: Double? = null)

// ---------------------------------------------------------------- /state

@Serializable
data class StateResponse(
    val current: QueueItem? = null,
    val upcoming: List<QueueItem>? = null,
    val history: List<QueueItem>? = null,
    val nextTransition: String? = null,
    val djLog: List<DJLogEntry>? = null,
    val autoPick: Boolean? = null,
    val autoLink: Boolean? = null,
    val pickerBusy: Boolean? = null,
    val streamIdle: Boolean? = null,
    val musicStarved: Boolean? = null,
    val musicStarvedSince: Timestamp? = null,
    val privacy: Privacy? = null,
    val timezone: String? = null,
) {
    @Serializable data class Privacy(val privatePlayer: Boolean? = null, val listenerAuth: Boolean? = null)
}

@Serializable
data class QueueItem(
    @SerialName("subsonic_id") val subsonicId: String? = null,
    val title: String? = null,
    val artist: String? = null,
    val album: String? = null,
    val requestedBy: String? = null,
    /** ai, auto, request, studio, block, or something newer. */
    val source: String? = null,
    val startedAt: Timestamp? = null,
    val endedAt: Timestamp? = null,
    val queuedAt: Timestamp? = null,
    val sent: Boolean? = null,
    val block: Block? = null,
    val stemSeam: Boolean? = null,
) {
    @Serializable data class Block(val id: String? = null, val label: String? = null, val index: Int? = null, val size: Int? = null)
}

@Serializable
data class DJLogEntry(
    val id: Double? = null,
    val kind: String? = null,
    val message: String? = null,
    val meta: JsonElement? = null,
    val t: Timestamp? = null,
) {
    companion object {
        /** Kinds that explain why a track is on air. */
        val whyKinds = setOf("picker", "ai-pick", "intent")
    }
}

// ---------------------------------------------------------------- /session

@Serializable data class SessionResponse(val session: SessionInfo? = null, val messages: List<SessionMessage>? = null)
@Serializable data class SessionInfo(val id: String? = null, val kind: String? = null, val key: String? = null, val startedAt: Timestamp? = null, val show: String? = null)

@Serializable
data class SessionMessage(
    val t: Timestamp? = null,
    /** event | dj | track | segment. */
    val role: String? = null,
    val kind: String? = null,
    val text: String? = null,
    val meta: JsonElement? = null,
) {
    /** Words that went out on air: a spoken segment, or a pick that carried a line to say. */
    val isOnAir: Boolean
        get() = when (role) {
            "segment" -> true
            "dj" -> !meta["say"].str.isNullOrEmpty()
            else -> false
        }
    val speaker: String? get() = meta["personaName"].str
}

// ---------------------------------------------------------------- /schedule

@Serializable
data class ScheduleResponse(
    val shows: List<ShowSummary>? = null,
    val personas: List<Persona>? = null,
    val override: ScheduleOverride? = null,
    val timezone: String? = null,
)

@Serializable data class ShowSummary(val id: String? = null, val name: String? = null, val topic: String? = null, val personaId: String? = null, val guestPersonaIds: List<String>? = null)
@Serializable data class Persona(val id: String? = null, val name: String? = null, val tagline: String? = null, val avatar: String? = null)
@Serializable data class ScheduleOverride(val showId: String? = null, val startedAt: Timestamp? = null, val expiresAt: Timestamp? = null)
@Serializable data class HealthResponse(val status: String? = null)

// ---------------------------------------------------------------- admin reads

@Serializable data class NextChangeResponse(val minutes: Int? = null, val expiresAt: Timestamp? = null, val nextChangeAt: Timestamp? = null, val source: String? = null)
@Serializable data class RequestsResponse(val requests: List<ListenerRequest>? = null)

@Serializable
data class ListenerRequest(
    val t: Timestamp? = null,
    val id: String? = null,
    val requester: String? = null,
    val text: String? = null,
    val status: String? = null,
    val path: String? = null,
    val track: Track? = null,
    val ack: String? = null,
    val message: String? = null,
) {
    @Serializable data class Track(val id: String? = null, val title: String? = null, val artist: String? = null)
}

@Serializable
data class LikesResponse(val totals: Totals? = null, val top: List<TopLike>? = null, val recent: List<RecentLike>? = null) {
    @Serializable data class Totals(val total: Int? = null, val songs: Int? = null)
    @Serializable data class TopLike(val track: Track? = null, val count: Int? = null, val lastLikedAt: Timestamp? = null)
    @Serializable data class Track(val id: String? = null, val title: String? = null, val artist: String? = null, val album: String? = null)
    @Serializable data class RecentLike(val songId: String? = null, val title: String? = null, val artist: String? = null, val album: String? = null, val likedAt: Timestamp? = null, val listener: String? = null)
}

@Serializable
data class ConnectionsResponse(val count: Int? = null, val connections: List<ListenerConnection>? = null, val trustedProxies: TrustedProxies? = null) {
    @Serializable data class TrustedProxies(val known: Boolean? = null, val count: Int? = null, val source: String? = null, val proxies: List<String>? = null)
}

@Serializable data class ListenerConnection(val ip: String? = null, val mount: String? = null, val userAgent: String? = null, val connectedSeconds: Double? = null, val connections: Int? = null)

@Serializable
data class SettingsProbe(val values: Values? = null) {
    @Serializable data class Values(val llm: LLM? = null, val stream: Stream? = null)
    @Serializable data class LLM(val pauseWhenEmpty: Boolean? = null)
    @Serializable data class Stream(val idleWhenEmpty: Boolean? = null, val idleAfterMinutes: Double? = null)
}

// ---------------------------------------------------------------- producer

/**
 * A library row from `/dj/search`, `/dj/recent` or `/playlists/:id`. Kept as
 * received and sent back unchanged to `POST /dj/queue-track`.
 */
@Serializable(with = LibraryTrackSerializer::class)
data class LibraryTrack(val raw: JsonObject) {
    val id: String get() = raw["id"].str ?: ""
    val title: String? get() = raw["title"].str
    val artist: String? get() = raw["artist"].str
    val album: String? get() = raw["album"].str
    val year: Int? get() = raw["year"].num?.toInt()
    val genre: String? get() = raw["genre"].str
    val energy: String? get() = raw["energy"].str
    val bpm: Double? get() = raw["bpm"].num
    /** Search and recent rows use `duration`; playlist rows use `durationSec`. */
    val duration: Double? get() = raw["duration"].num ?: raw["durationSec"].num
    val isBlocked: Boolean get() = !raw["blockedBy"].isNullish

    /** The `queue-track` body. */
    val queueBody: JsonObject
        get() = if (raw["duration"] == null && raw["durationSec"] != null)
            JsonObject(raw + ("duration" to raw["durationSec"]!!)) else raw

    companion object {
        /** A minimal row to put a removed queue item back. */
        fun restoring(item: QueueItem): LibraryTrack? {
            val id = item.subsonicId ?: return null
            val title = item.title ?: return null
            val m = mutableMapOf<String, JsonElement>("id" to JsonPrimitive(id), "title" to JsonPrimitive(title))
            item.artist?.let { m["artist"] = JsonPrimitive(it) }
            item.album?.let { m["album"] = JsonPrimitive(it) }
            return LibraryTrack(JsonObject(m))
        }
    }
}

object LibraryTrackSerializer : kotlinx.serialization.KSerializer<LibraryTrack> {
    override val descriptor = JsonObject.serializer().descriptor
    override fun deserialize(decoder: kotlinx.serialization.encoding.Decoder) =
        LibraryTrack(decoder.decodeSerializableValue(JsonObject.serializer()))
    override fun serialize(encoder: kotlinx.serialization.encoding.Encoder, value: LibraryTrack) =
        encoder.encodeSerializableValue(JsonObject.serializer(), value.raw)
}

@Serializable data class LibraryResults(val results: List<LibraryTrack>? = null, val hasMore: Boolean? = null)
@Serializable data class PlaylistResponse(val entries: List<LibraryTrack>? = null)
@Serializable data class PlaylistsResponse(val results: List<PlaylistSummary>? = null)
@Serializable data class PlaylistSummary(val id: String? = null, val name: String? = null, val songCount: Int? = null)
@Serializable data class SimilarTracksResponse(val results: List<LibraryTrack>? = null, val reason: String? = null, val message: String? = null)

@Serializable
data class SkipResponse(val ok: Boolean? = null, val pending: Boolean? = null, val committed: Boolean? = null) {
    /** The DJ's pick wasn't ready, so the auto playlist may fill the slot. */
    val autoPlaylistMayFill: Boolean get() = pending == true && committed != true
}

@Serializable data class QueueTrackResponse(val ok: Boolean? = null, val queuePosition: Int? = null)
@Serializable data class OverrideResponse(val override: ScheduleOverride? = null)
@Serializable data class ErrorBody(val error: String? = null, val reason: String? = null, val code: String? = null, val triesLeft: Int? = null, val needs: String? = null)

// ---------------------------------------------------------------- stats

@Serializable
data class ListenerHistory(val current: Int? = null, val sinceMinutes: Int? = null, val samples: List<Sample>? = null) {
    @Serializable data class Sample(val t: Timestamp? = null, val count: Int? = null)
}

@Serializable
data class AudienceResponse(
    val sinceMinutes: Int? = null,
    val sessions: Int? = null,
    val referrers: List<Referrer>? = null,
    val countries: List<Country>? = null,
    val paths: List<PathCount>? = null,
    val days: List<Day>? = null,
) {
    @Serializable data class Referrer(val source: String? = null, val count: Int? = null)
    @Serializable data class Country(val country: String? = null, val count: Int? = null)
    @Serializable data class PathCount(val path: String? = null, val count: Int? = null)
    @Serializable data class Day(val date: String? = null, val sessions: Int? = null)
}

@Serializable
data class StatsResponse(val t: Timestamp? = null, val llm: LLM? = null, val tts: TTS? = null, val requests: Requests? = null) {
    @Serializable data class Latency(val avg: Double? = null, val p50: Double? = null, val p95: Double? = null, val max: Double? = null)

    @Serializable
    data class LLM(
        val window: Int? = null, val count: Int? = null, val ok: Int? = null, val failed: Int? = null,
        val successRate: Double? = null, val latency: Latency? = null, val tokens: Tokens? = null,
        val byKind: List<Kind>? = null, val activeModel: String? = null, val agentTimeoutMs: Double? = null,
        val budget: Budget? = null,
    ) {
        @Serializable data class Tokens(val input: Int? = null, val output: Int? = null, val total: Int? = null)
        @Serializable data class Kind(val kind: String? = null, val count: Int? = null, val ok: Int? = null, val avgMs: Double? = null, val tokens: Int? = null)
        @Serializable data class Budget(val enabled: Boolean? = null, val cap: Int? = null, val softPct: Double? = null, val usedToday: Int? = null, val remaining: Int? = null, val mode: String? = null)
    }

    @Serializable
    data class TTS(
        val window: Int? = null, val count: Int? = null, val ok: Int? = null, val failed: Int? = null,
        val fellBack: Int? = null, val fallbackRate: Double? = null, val latency: Latency? = null, val byEngine: List<Engine>? = null,
    ) {
        @Serializable data class Engine(val engine: String? = null, val count: Int? = null, val ok: Int? = null, val avgMs: Double? = null)
    }

    @Serializable
    data class Requests(
        val window: Int? = null, val count: Int? = null, val resolved: Int? = null, val failed: Int? = null,
        val successRate: Double? = null, val latency: Latency? = null, val byPath: List<Path>? = null,
    ) {
        @Serializable data class Path(val path: String? = null, val count: Int? = null, val ok: Int? = null)
    }
}

// ---------------------------------------------------------------- debug

@Serializable
data class DebugResponse(
    val t: Timestamp? = null,
    val timezone: String? = null,
    val nowPlaying: LiquidsoapNowPlaying? = null,
    val queue: DebugQueue? = null,
    val icecast: Icecast? = null,
    val mounts: Mounts? = null,
    val liquidsoapLog: String? = null,
    val llm: LLM? = null,
    val tts: TTS? = null,
    val library: Library? = null,
    val subsonic: Subsonic? = null,
    val context: Context? = null,
    val session: Session? = null,
) {
    @Serializable data class LiquidsoapNowPlaying(val title: String? = null, val artist: String? = null, val album: String? = null, @SerialName("subsonic_id") val subsonicId: String? = null, val timestamp: Double? = null)
    @Serializable data class Icecast(val title: String? = null, val bitrate: Int? = null, val listeners: Int? = null, @SerialName("listener_peak") val listenerPeak: Int? = null, val mount: String? = null)

    @Serializable
    data class Mounts(val list: List<Mount>? = null) {
        @Serializable data class Mount(val path: String? = null, val codec: String? = null, val configured: Boolean? = null, val live: Boolean? = null, val bitrate: Int? = null, val listeners: Int? = null, val sampleRate: Int? = null, val channels: Int? = null)
    }

    @Serializable
    data class LLM(
        val provider: String? = null, val activeModel: String? = null, val budget: StatsResponse.LLM.Budget? = null,
        val voice: Toggle? = null, val clock: Toggle? = null, val talkAir: TalkAir? = null,
        val jingleRotate: JingleRotate? = null, val handover: Handover? = null, val recentCalls: List<Call>? = null,
    ) {
        @Serializable data class Toggle(val enabled: Boolean? = null)
        @Serializable data class TalkAir(val onlyBetweenTracks: Boolean? = null)
        @Serializable data class Handover(val offsetMinutes: Int? = null)
        @Serializable data class JingleRotate(val owner: String? = null, val ratio: Int? = null, val mixerRatioMatches: Boolean? = null, val tracksSinceJingle: Int? = null)
        @Serializable data class Call(val kind: String? = null, val ok: Boolean? = null, val ms: Double? = null, val model: String? = null, val t: Timestamp? = null)
    }

    @Serializable
    data class TTS(val effectivePersona: PersonaRef? = null, val spoken: Spoken? = null, val fallback: Fallback? = null, val jingle: Jingle? = null, val recentCalls: List<Call>? = null) {
        @Serializable data class Spoken(val requested: String? = null, val engine: String? = null, val voice: String? = null, val provider: String? = null, val fellBack: Boolean? = null, val warning: String? = null)
        @Serializable data class Fallback(val enabled: Boolean? = null, val engine: String? = null, val usable: Boolean? = null)
        @Serializable data class Jingle(val engine: String? = null)
        @Serializable data class Call(val kind: String? = null, val requested: String? = null, val engine: String? = null, val persona: String? = null, val chars: Int? = null, val fellBack: Boolean? = null, val ok: Boolean? = null, val ms: Double? = null, val t: Timestamp? = null)
    }

    @Serializable data class Library(val total: Int? = null, val mirrorTotal: Int? = null, val distinctArtists: Int? = null, val withEmbedding: Int? = null, val withAudioEmbedding: Int? = null, val updatedAt: Timestamp? = null)

    @Serializable
    data class Subsonic(val endpoints: List<Endpoint>? = null, val coverage: Coverage? = null) {
        @Serializable data class Endpoint(val endpoint: String? = null, val calls: Int? = null, val errors: Int? = null, val avgMs: Double? = null)
        @Serializable data class Coverage(val distinctSongs: Int? = null, val totalSongResults: Int? = null, val libraryTotal: Int? = null)
    }

    @Serializable
    data class Context(val weather: StationContext.Weather? = null, val clock: StationContext.Clock? = null, val dominantMood: String? = null, val festival: JsonElement? = null, val date: DateInfo? = null) {
        @Serializable data class DateInfo(val dayLabel: String? = null, val season: String? = null)
    }

    @Serializable
    data class Session(val id: String? = null, val kind: String? = null, val startedAt: Timestamp? = null, val show: Named? = null, val persona: Named? = null, val programme: Programme? = null, val handoffAired: Boolean? = null, val hostRevision: Int? = null) {
        @Serializable data class Named(val id: String? = null, val name: String? = null)
        @Serializable data class Programme(val status: String? = null)
    }
}

@Serializable
data class DebugQueue(val current: Current? = null, val upcoming: List<Upcoming>? = null, val autoPick: Boolean? = null, val pickerBusy: Boolean? = null) {
    @Serializable data class Current(val title: String? = null, val artist: String? = null, val album: String? = null, val requestedBy: String? = null, val source: String? = null, val intent: String? = null, val introScript: String? = null)
    @Serializable data class Upcoming(val title: String? = null, val artist: String? = null, val requestedBy: String? = null, val aiPicked: Boolean? = null)
}

@Serializable
data class SystemResponse(val t: Timestamp? = null, val host: Host? = null, val containers: List<Container>? = null, val dockerAvailable: Boolean? = null) {
    @Serializable data class Host(val cpus: Int? = null, val loadavg: List<Double>? = null, val memTotal: Double? = null, val memUsed: Double? = null, val uptime: Double? = null)
    @Serializable data class Container(val name: String? = null, val service: String? = null, val cpuPct: Double? = null, val memUsed: Double? = null, val memLimit: Double? = null, val memPct: Double? = null)
}

@Serializable data class DoctorSummary(val t: Timestamp? = null, val counts: DoctorCounts? = null, val overall: String? = null)
@Serializable data class DoctorCounts(val ok: Int? = null, val warn: Int? = null, val fail: Int? = null, val skip: Int? = null)
@Serializable data class DoctorLast(val report: DoctorReport? = null)
@Serializable data class DoctorReport(val t: Timestamp? = null, val sections: List<DoctorSection>? = null, val counts: DoctorCounts? = null)

@Serializable
data class DoctorSection(val name: String? = null, val findings: List<Finding>? = null) {
    @Serializable data class Finding(val label: String? = null, val status: String? = null, val detail: String? = null)
}

@Serializable data class NavidromePing(val ok: Boolean? = null, val reason: String? = null)
@Serializable data class ToggleResponse(val autoPick: Boolean? = null, val autoLink: Boolean? = null)
@Serializable data class OKResponse(val ok: Boolean? = null)

// ---------------------------------------------------------------- pairing, setup, sfx (1.38)

@Serializable data class PairResponse(val token: String, val id: String? = null, val name: String? = null, val scopes: List<String>? = null)
@Serializable data class TokenMe(val kind: String? = null, val id: String? = null, val name: String? = null, val scopes: List<String>? = null)
@Serializable data class SoundEffectsResponse(val sfx: List<SoundEffect>? = null)

@Serializable
data class SoundEffect(
    val name: String,
    val description: String? = null,
    val durationSec: Double? = null,
    /** Shipped with SUB/WAVE (record scratch, airhorn…) rather than uploaded by the station. */
    val builtin: Boolean? = null,
    val source: String? = null,
)

data class StationProbe(val status: String?, val name: String?, val pairing: Boolean?)

// ---------------------------------------------------------------- seams (/dj/seam)

enum class SeamSide(val wire: String, val effects: List<String>) {
    Entry("entry", listOf("sweep", "blend", "dissolve", "chop")),
    Exit("exit", listOf("washout", "loop")),
}

@Serializable
data class SeamRead(
    val asOf: Double? = null,
    val asksAhead: Boolean? = null,
    val crossfadeSec: Double? = null,
    val switchedOff: List<String>? = null,
    val current: SeamItem? = null,
    val upcoming: List<SeamItem>? = null,
    val fadeOut: FadeOut? = null,
    val markers: Markers? = null,
) {
    @Serializable data class FadeOut(val durationSec: Double? = null)
    @Serializable data class Markers(val voice: Clip? = null, val voices: List<Clip>? = null)
    @Serializable data class Clip(val startedAt: Double? = null, val durationSec: Double? = null)

    /** Seconds of DJ speech still to air, on the station's clock (0 when the mic is clear). */
    val voiceSecondsLeft: Double
        get() {
            val now = asOf ?: return 0.0
            val clips = (markers?.voices ?: emptyList()) + listOfNotNull(markers?.voice)
            val end = clips.mapNotNull { c -> c.startedAt?.let { it + (c.durationSec ?: 20.0) * 1000 } }.maxOrNull() ?: 0.0
            return maxOf(0.0, (end - now) / 1000)
        }
}

@Serializable
data class SeamItem(
    val id: String? = null,
    val title: String? = null,
    val artist: String? = null,
    val bpm: Double? = null,
    val musicalKey: String? = null,
    val durationSec: Double? = null,
    val sent: Boolean? = null,
    val armed: Map<String, Boolean>? = null,
    val crossSec: Double? = null,
    val showFade: Boolean? = null,
    val stemSeam: Boolean? = null,
    val stemBlend: Boolean? = null,
    val stemBeats: Boolean? = null,
    val transitionAsk: String? = null,
    val askedBy: Sides? = null,
    val operatorAsk: Sides? = null,
    val operatorAskLapsed: Lapse? = null,
    val takesAsk: Boolean? = null,
    val takesAskSide: String? = null,
    val seamIn: SeamIn? = null,
    val startedAt: Double? = null,
    val airsAt: Double? = null,
) {
    @Serializable
    data class Sides(val entry: String? = null, val exit: String? = null) {
        fun value(side: SeamSide) = if (side == SeamSide.Entry) entry else exit
    }

    @Serializable data class Lapse(val effect: String? = null, val reason: String? = null)
    @Serializable data class SeamIn(val label: String? = null, val source: String? = null)

    val displayTitle: String get() = listOfNotNull(title, artist).joinToString(" — ").ifEmpty { "Unknown track" }
    val bpmText: String? get() = bpm?.let { "${Math.round(it)} BPM" }
    val airsAtMs: Long? get() = airsAt?.toLong()
}

@Serializable data class SeamAskResponse(val ok: Boolean? = null, val trackId: String? = null, val side: String? = null, val effect: String? = null)
