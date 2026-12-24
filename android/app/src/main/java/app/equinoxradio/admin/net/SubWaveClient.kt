package app.equinoxradio.admin.net

import app.equinoxradio.admin.AppSettings
import app.equinoxradio.admin.BuildConfig
import app.equinoxradio.admin.data.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit

/** Errors the client raises. `isGate` ones were raised without sending anything. */
sealed class SubWaveError(override val message: String) : Exception(message) {
    data object NoCredentials : SubWaveError("This device isn't paired and no admin login is saved.")
    data object NotVerified : SubWaveError("Admin credentials haven't been verified yet.")
    data object CredentialsRejected : SubWaveError("The station rejected this device's sign-in. Pair again (or re-enter the password) in Settings.")
    data class LockedOut(val untilMs: Long) : SubWaveError("Admin access is locked out after too many failed attempts.")
    data object Starting : SubWaveError("The controller is restarting.")
    data class Http(val status: Int) : SubWaveError("The server returned HTTP $status.")
    /** 400, 404 or 409 with the server's `{error, reason}`. */
    data class Refused(val status: Int, val reason: String?, val serverMessage: String?) :
        SubWaveError(serverMessage ?: "The server refused the request (HTTP $status).")
    /** 403 `code: "scope"`: the token is valid but wasn't paired with this scope. */
    data class Scope(val needs: String) : SubWaveError("This device's token doesn't have the $needs scope. Pair again with $needs ticked to use this.")
    data class Pairing(val text: String) : SubWaveError(text)
    data class Transport(val detail: String) : SubWaveError(detail)
    data class Decoding(val detail: String) : SubWaveError("Unexpected response: $detail")

    val isGate: Boolean get() = this is NoCredentials || this is NotVerified || this is CredentialsRejected || this is LockedOut
}

/** The one client for Sub Wave's public and admin routes (docs/API_MAP.md). */
class SubWaveClient(private val settings: AppSettings, private val access: AdminAccess) {
    private val http = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .cache(null)
        .build()

    // ---------------------------------------------------------------- public

    suspend fun health(): HealthResponse = get("health")
    suspend fun nowPlaying(): NowPlayingResponse = get("now-playing")
    suspend fun state(): StateResponse = get("state")
    suspend fun session(): SessionResponse = get("session")
    suspend fun schedule(): ScheduleResponse = get("schedule")

    // ---------------------------------------------------------------- admin reads

    /** A device token is checked with `GET /tokens/me` (refreshing its scopes); the password with `GET /settings`. */
    suspend fun validateCredentials() {
        if (access.usesToken) {
            val me = decode<TokenMe>("tokens/me", send("tokens/me", admin = true, validation = true))
            if (me.kind == "token") access.updatePairing(PairedDevice(me.id, me.name, me.scopes ?: emptyList()))
            return
        }
        val data = send("settings", admin = true, validation = true)
        runCatching { SubWaveJson.decodeFromString<SettingsProbe>(data) }.getOrNull()?.let { settings.recordPolicy(it) }
    }

    suspend fun nextChange(): NextChangeResponse = get("schedule/next-change", admin = true)
    suspend fun debug(): DebugResponse = get("debug", admin = true, timeoutSec = 30)
    suspend fun requests(): RequestsResponse = get("requests", admin = true)
    suspend fun likes(limit: Int = 30): LikesResponse = get("likes", mapOf("limit" to "$limit"), admin = true)
    suspend fun connections(): ConnectionsResponse = get("listeners/connections", admin = true, timeoutSec = 20)
    suspend fun listenerHistory(sinceMinutes: Int): ListenerHistory = get("listeners", mapOf("sinceMinutes" to "$sinceMinutes"), admin = true)
    suspend fun audience(sinceMinutes: Int): AudienceResponse = get("audience", mapOf("sinceMinutes" to "$sinceMinutes"), admin = true)
    suspend fun stats(): StatsResponse = get("stats", admin = true)
    suspend fun system(): SystemResponse = get("system", admin = true)
    suspend fun doctorSummary(): DoctorSummary = get("doctor/summary", admin = true)
    suspend fun doctorLast(): DoctorLast = get("doctor/last", admin = true)
    suspend fun navidromePing(): NavidromePing = get("doctor/navidrome", admin = true)

    // ---------------------------------------------------------------- debug actions

    suspend fun refreshPlaylist() { post<OKResponse>("dj/refresh-playlist") }
    suspend fun resetSubsonicTracker() { post<OKResponse>("debug/subsonic/reset") }
    suspend fun setAutoPick(on: Boolean): Boolean? = post<ToggleResponse>("auto-pick", buildJsonObject { put("on", on) }).autoPick
    suspend fun setAutoLink(on: Boolean): Boolean? = post<ToggleResponse>("dj/auto-link", buildJsonObject { put("on", on) }).autoLink
    suspend fun restartMixer() { post<OKResponse>("restart-mixer") }
    suspend fun stopStream() { post<OKResponse>("stream-stop") }
    suspend fun startStream() { post<OKResponse>("stream-start") }

    /**
     * `GET /doctor/stream`: runs every check (and a paid web search) and streams
     * sections as server-sent events, then the report.
     */
    suspend fun runDoctor(onSection: suspend (DoctorSection) -> Unit): DoctorReport = withContext(Dispatchers.IO) {
        val request = makeRequest("doctor/stream", "GET", emptyMap(), admin = true, validation = false, body = null)
        val client = http.newBuilder().readTimeout(180, TimeUnit.SECONDS).build()
        val response = try { client.newCall(request).execute() } catch (e: IOException) { throw SubWaveError.Transport(e.message ?: "Network error") }
        response.use { r ->
            if (r.code != 200) check(r, r.body.string(), admin = true)
            access.recordSuccess()
            val source = r.body.source()
            var event = ""
            while (true) {
                val line = source.readUtf8Line() ?: break
                when {
                    line.startsWith("event:") -> event = line.drop(6).trim()
                    line.startsWith("data:") -> {
                        val json = line.drop(5).trim()
                        when (event) {
                            "section" -> runCatching { SubWaveJson.decodeFromString<DoctorSection>(json) }.getOrNull()?.let { withContext(Dispatchers.Main) { onSection(it) } }
                            "done" -> return@withContext SubWaveJson.decodeFromString<DoctorReport>(json)
                            "error" -> throw SubWaveError.Transport(runCatching { SubWaveJson.decodeFromString<ErrorBody>(json).error }.getOrNull() ?: "The doctor run failed.")
                        }
                    }
                }
            }
            throw SubWaveError.Transport("The doctor run ended without a report.")
        }
    }

    // ---------------------------------------------------------------- producer

    suspend fun skip(): SkipResponse = post("dj/skip")
    suspend fun queueTrack(track: LibraryTrack): QueueTrackResponse = post("dj/queue-track", track.queueBody)

    enum class QueueRemoveOutcome { Removed, AlreadyPlaying, NotQueued }

    suspend fun removeFromQueue(subsonicId: String): QueueRemoveOutcome = try {
        send("dj/queue/$subsonicId", "DELETE", admin = true)
        QueueRemoveOutcome.Removed
    } catch (e: SubWaveError.Refused) {
        when {
            e.status == 409 && e.reason == "already-playing" -> QueueRemoveOutcome.AlreadyPlaying
            e.status == 409 && e.reason == "not-queued" -> QueueRemoveOutcome.NotQueued
            else -> throw e
        }
    }

    suspend fun search(query: String, limit: Int = 5, offset: Int = 0): LibraryResults =
        get("dj/search", mapOf("q" to query, "limit" to "$limit", "offset" to "$offset"), admin = true)
    suspend fun recent(limit: Int = 30): LibraryResults = get("dj/recent", mapOf("limit" to "$limit"), admin = true)
    suspend fun playlists(): PlaylistsResponse = get("dj/playlists", admin = true)
    suspend fun playlist(id: String): PlaylistResponse = get("playlists/$id", admin = true)
    /** Station-gated, not admin: open while the station is public. */
    suspend fun similarTracks(subsonicId: String, limit: Int = 5): SimilarTracksResponse =
        get("similar-tracks", mapOf("id" to subsonicId, "limit" to "$limit"))

    /** Lands at the next track boundary. showId null = Default programming; minutes null = until the schedule changes. */
    suspend fun startTakeover(showId: String?, minutes: Int?): OverrideResponse = post("schedule/override", buildJsonObject {
        put("showId", showId?.let { JsonPrimitive(it) } ?: JsonNull)
        if (minutes != null) { put("until", "fixed"); put("minutes", minutes) } else put("until", "schedule-change")
    })

    suspend fun endTakeover() { send("schedule/override", "DELETE", admin = true) }

    // ---------------------------------------------------------------- pairing (1.38)

    /** `POST /pair`: trades the 6-digit code for an operator token and stores it. */
    suspend fun pair(code: String, name: String): PairedDevice = withContext(Dispatchers.IO) {
        val body = buildJsonObject { put("code", code); put("name", name) }
        val request = makeRequest("pair", "POST", emptyMap(), admin = false, validation = false, body = body)
        val response = try { http.newCall(request).execute() } catch (e: IOException) { throw SubWaveError.Transport(e.message ?: "Network error") }
        response.use { r ->
            val text = r.body.string()
            if (r.code != 200) {
                val refusal = runCatching { SubWaveJson.decodeFromString<ErrorBody>(text) }.getOrNull()
                throw SubWaveError.Pairing(
                    when {
                        r.code == 401 -> "That isn't the code the station shows." + (refusal?.triesLeft?.let { " $it ${if (it == 1) "try" else "tries"} left." } ?: "")
                        r.code == 404 && refusal?.code == "no-code" -> "No pairing code is open. Make one in the web admin (they last 5 minutes)."
                        r.code == 410 -> "Too many wrong codes, so that one is burned. Make a new one in the web admin."
                        r.code == 429 -> "Too many pairing tries. Wait a minute."
                        r.code == 404 || r.code == 405 -> "This station doesn't support pairing. It needs SUB/WAVE 1.38 or later."
                        else -> refusal?.error ?: "Pairing failed (HTTP ${r.code})."
                    }
                )
            }
            val issued = try { SubWaveJson.decodeFromString<PairResponse>(text) } catch (e: Exception) { throw SubWaveError.Decoding("pair: ${e.message}") }
            val device = PairedDevice(issued.id, issued.name, issued.scopes ?: emptyList())
            withContext(Dispatchers.Main) { access.storeToken(issued.token, device) }
            device
        }
    }

    /** `DELETE /tokens/me`: revokes this device's token. The caller forgets it locally whatever happens. */
    suspend fun unpair() { send("tokens/me", "DELETE", admin = true) }

    /**
     * Checks a station for the setup wizard without credentials: `/health`,
     * `/now-playing` for its name, and `POST /pair {}` (1.38+ answers 400 before
     * counting any try; older stations 404).
     */
    suspend fun probeStation(): StationProbe {
        val health: HealthResponse = get("health")
        val name = runCatching { nowPlaying().dj?.station }.getOrNull()
        val pairing = withContext(Dispatchers.IO) {
            runCatching {
                val req = makeRequest("pair", "POST", emptyMap(), admin = false, validation = false, body = JsonObject(emptyMap()))
                http.newCall(req).execute().use { r -> when (r.code) { 400 -> true; 404, 405 -> false; else -> null } }
            }.getOrNull()
        }
        return StationProbe(health.status, name, pairing)
    }

    // ---------------------------------------------------------------- seams and sound effects

    /** In-memory read, safe at about 1 s near a seam. */
    suspend fun seam(): SeamRead = get("dj/seam", admin = true)

    /** effect null clears this side's ask; "normal" asks for a plain crossfade. */
    suspend fun askSeam(expectId: String, effect: String?, side: SeamSide): SeamAskResponse = post("dj/seam/ask", buildJsonObject {
        put("expectId", expectId)
        put("effect", effect?.let { JsonPrimitive(it) } ?: JsonNull)
        put("side", side.wire)
    })

    suspend fun soundEffects(): List<SoundEffect> = get<SoundEffectsResponse>("sfx", admin = true).sfx ?: emptyList()

    /** `POST /sfx/<name>/play`: airs at once over the music, which dips under it. */
    suspend fun playSfx(name: String) { send("sfx/$name/play", "POST", admin = true) }

    // ---------------------------------------------------------------- plumbing

    private suspend inline fun <reified T> get(path: String, query: Map<String, String> = emptyMap(), admin: Boolean = false, timeoutSec: Long? = null): T =
        decode(path, send(path, "GET", query, admin, timeoutSec = timeoutSec))

    private suspend inline fun <reified T> post(path: String, body: JsonElement? = null): T =
        decode(path, send(path, "POST", admin = true, body = body ?: JsonObject(emptyMap())))

    private inline fun <reified T> decode(path: String, text: String): T = try {
        SubWaveJson.decodeFromString<T>(text.ifBlank { "{}" })
    } catch (e: Exception) {
        throw SubWaveError.Decoding("$path: ${e.message}")
    }

    private suspend fun send(
        path: String,
        method: String = "GET",
        query: Map<String, String> = emptyMap(),
        admin: Boolean,
        validation: Boolean = false,
        timeoutSec: Long? = null,
        body: JsonElement? = null,
    ): String {
        // The gate runs on the main thread, where the access state lives.
        val request = makeRequest(path, method, query, admin, validation, body)
        return withContext(Dispatchers.IO) {
            val client = timeoutSec?.let { http.newBuilder().readTimeout(it, TimeUnit.SECONDS).build() } ?: http
            val response = try {
                client.newCall(request).execute()
            } catch (e: IOException) {
                if (e is java.io.InterruptedIOException && e.message == "Canceled") throw CancellationException()
                throw SubWaveError.Transport(e.message ?: "Network error")
            }
            response.use { r ->
                val text = r.body.string()
                withContext(Dispatchers.Main) { check(r, text, admin) }
                text
            }
        }
    }

    private fun makeRequest(path: String, method: String, query: Map<String, String>, admin: Boolean, validation: Boolean, body: JsonElement?): Request {
        val base = (settings.apiBase + "/" + path).toHttpUrlOrNull() ?: throw SubWaveError.Transport("The station address isn't valid.")
        val url = base.newBuilder().apply { query.forEach { (k, v) -> addQueryParameter(k, v) } }.build()
        val builder = Request.Builder().url(url)
            .header("Accept", "application/json")
            .header("User-Agent", USER_AGENT)
        val requestBody = body?.toString()?.toRequestBody(JSON_TYPE)
        builder.method(method, requestBody ?: if (method == "POST") ByteArray(0).toRequestBody(JSON_TYPE) else null)
        if (admin) builder.header("Authorization", access.permit(validation)) // throws without sending
        return builder.build()
    }

    /** Maps the status code, recording admin successes, rejections and lockouts. Main thread. */
    private fun check(r: Response, text: String, admin: Boolean) {
        when (val code = r.code) {
            in 200..299 -> if (admin) access.recordSuccess()
            401 -> if (admin) { access.recordRejected(); throw SubWaveError.CredentialsRejected } else throw SubWaveError.Http(401)
            403 -> {
                val b = runCatching { SubWaveJson.decodeFromString<ErrorBody>(text) }.getOrNull()
                // A token refused by scope is valid: never mark it rejected.
                if (admin && b?.code == "scope") throw SubWaveError.Scope(b.needs ?: "admin")
                throw SubWaveError.Http(403)
            }
            429 -> if (admin) {
                val seconds = r.header("Retry-After")?.toLongOrNull() ?: (15 * 60)
                access.recordLockout(seconds)
                throw SubWaveError.LockedOut(System.currentTimeMillis() + seconds * 1000)
            } else throw SubWaveError.Http(429)
            503 -> {
                val h = runCatching { SubWaveJson.decodeFromString<HealthResponse>(text) }.getOrNull()
                throw if (h?.status == "starting") SubWaveError.Starting else SubWaveError.Http(503)
            }
            400, 404, 409 -> {
                val b = runCatching { SubWaveJson.decodeFromString<ErrorBody>(text) }.getOrNull()
                throw SubWaveError.Refused(code, b?.reason, b?.error)
            }
            else -> throw SubWaveError.Http(code)
        }
    }

    companion object {
        private val JSON_TYPE = "application/json".toMediaType()
        /** Starts with `EquinoxControl` like the iOS app, so the station's stats log skips app polling. */
        val USER_AGENT = "EquinoxControl/${BuildConfig.VERSION_NAME} (Android)"
    }
}
