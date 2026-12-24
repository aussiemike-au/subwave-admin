package app.equinoxradio.admin.net

import androidx.compose.runtime.mutableStateMapOf
import app.equinoxradio.admin.AppSettings
import app.equinoxradio.admin.data.ErrorBody
import app.equinoxradio.admin.data.SubWaveJson
import app.equinoxradio.admin.data.Timestamp
import app.equinoxradio.admin.ui.theme.Durations
import app.equinoxradio.admin.ui.theme.ListenerDisplay
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.add
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.util.concurrent.TimeUnit

// The optional Docker ops bridge (ops-bridge/ in this repo). LAN-only,
// bearer-token auth. Ten bad tokens lock this phone's IP out for 15 minutes,
// so a 401 is never retried.

@Serializable data class BridgeContainer(val name: String, val state: String? = null, val running: Boolean? = null, val health: String? = null, val startedAt: Timestamp? = null, val uptimeSeconds: Double? = null, val restartCount: Int? = null, val image: String? = null, val error: String? = null)
@Serializable data class BridgeContainersResponse(val containers: List<BridgeContainer>? = null, val station: String? = null)
@Serializable data class BridgeRestartResult(val name: String? = null, val ok: Boolean? = null, val waitedMs: Double? = null, val container: BridgeContainer? = null, val station: String? = null, val error: String? = null)
@Serializable data class BridgeStackResult(val ok: Boolean? = null, val steps: List<BridgeRestartResult>? = null)

@Serializable
data class RunPodHealth(val ok: Boolean? = null, val endpointId: String? = null, val jobs: Jobs? = null, val workers: Workers? = null, val error: String? = null, val checkedAt: Timestamp? = null) {
    @Serializable data class Jobs(val completed: Int? = null, val failed: Int? = null, val inProgress: Int? = null, val inQueue: Int? = null, val retried: Int? = null)
    @Serializable data class Workers(val idle: Int? = null, val initializing: Int? = null, val ready: Int? = null, val running: Int? = null, val throttled: Int? = null, val unhealthy: Int? = null)
}

@Serializable data class GeoIPResponse(val countries: Map<String, String?>? = null, val source: String? = null)
@Serializable data class BridgeAuditEntry(val t: Timestamp? = null, val ip: String? = null, val action: String? = null, val target: String? = null, val ok: Boolean? = null, val detail: String? = null)
@Serializable data class BridgeAuditResponse(val entries: List<BridgeAuditEntry>? = null)

sealed class BridgeError(override val message: String) : Exception(message) {
    data object NotConfigured : BridgeError("Set the ops bridge URL and token in Settings.")
    data object TokenRejected : BridgeError("The bridge rejected the token. Check it in Settings.")
    data class LockedOut(val retryAfter: Int) : BridgeError("The bridge has locked this phone out after failed tokens. Try again in ${Durations.short(retryAfter.toDouble())}.")
    data class Busy(val why: String) : BridgeError(why)
    data class Http(val code: Int, val why: String?) : BridgeError(why ?: "The bridge returned HTTP $code.")
    data class Transport(val detail: String) : BridgeError("Couldn't reach the bridge (it's LAN-only): $detail")
    data class Decoding(val detail: String) : BridgeError("Unexpected bridge response: $detail")
}

/** Container restarts the ladder's Tiers 4–5 need. Tests use a fake. */
interface BridgeControl {
    suspend fun restart(container: String): BridgeRestartResult
    suspend fun restartStack(): BridgeStackResult
}

class OpsBridgeClient(private val settings: AppSettings, private val secure: SecureStore) : BridgeControl {
    private val http = OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).build()

    /** True when a URL and token are stored. Nothing is sent otherwise. */
    val isConfigured: Boolean get() = settings.bridgeURL.isNotBlank() && secure.read(SecureStore.Item.BridgeToken) != null

    /** "1fd4… (64 characters)": enough to compare with the server's copy. */
    fun savedTokenSummary(): String? = secure.read(SecureStore.Item.BridgeToken)?.let { "${it.take(4)}… (${it.length} characters)" }

    fun saveToken(token: String?) = secure.write(SecureStore.Item.BridgeToken, token)

    suspend fun ping() { call<Map<String, String>>("health", authenticated = false) }
    suspend fun containers(): BridgeContainersResponse = call("containers")
    override suspend fun restart(container: String): BridgeRestartResult = call("containers/$container/restart", "POST", timeoutSec = 180)
    override suspend fun restartStack(): BridgeStackResult = call("stack/restart", "POST", timeoutSec = 600)
    suspend fun runpodHealth(): RunPodHealth = call("runpod/health")
    suspend fun geoip(ips: List<String>): GeoIPResponse = call("geoip", "POST", body = buildJsonObject { putJsonArray("ips") { ips.forEach { add(it) } } }.toString())
    suspend fun audit(limit: Int = 20): BridgeAuditResponse = call("audit?limit=$limit")

    private suspend inline fun <reified T> call(path: String, method: String = "GET", authenticated: Boolean = true, timeoutSec: Long = 15, body: String? = null): T {
        val base = settings.bridgeURL.trim().trimEnd('/')
        val token = secure.read(SecureStore.Item.BridgeToken)
        if (base.isEmpty()) throw BridgeError.NotConfigured
        val builder = runCatching { Request.Builder().url("$base/$path") }.getOrElse { throw BridgeError.NotConfigured }
        if (authenticated) builder.header("Authorization", "Bearer ${token ?: throw BridgeError.NotConfigured}")
        builder.method(method, body?.toRequestBody("application/json".toMediaType()) ?: if (method == "POST") ByteArray(0).toRequestBody() else null)
        val client = http.newBuilder().readTimeout(timeoutSec, TimeUnit.SECONDS).build()
        return withContext(Dispatchers.IO) {
            val response = try { client.newCall(builder.build()).execute() } catch (e: IOException) {
                if (e.message == "Canceled") throw CancellationException()
                throw BridgeError.Transport(e.message ?: "network error")
            }
            response.use { r ->
                val text = r.body.string()
                val serverMessage = runCatching { SubWaveJson.decodeFromString<ErrorBody>(text).error }.getOrNull()
                when (r.code) {
                    in 200..299 -> try { SubWaveJson.decodeFromString<T>(text) } catch (e: Exception) { throw BridgeError.Decoding("$path: ${e.message}") }
                    401 -> throw BridgeError.TokenRejected
                    429 -> throw BridgeError.LockedOut(r.header("Retry-After")?.toIntOrNull() ?: 900)
                    409 -> throw BridgeError.Busy(serverMessage ?: "The bridge is busy.")
                    else -> throw BridgeError.Http(r.code, serverMessage)
                }
            }
        }
    }

    companion object {
        /** A pasted token, cleaned up; null when empty or with whitespace inside. */
        fun normalizeToken(raw: String): String? = raw.trim().takeIf { it.isNotEmpty() && it.none(Char::isWhitespace) }
    }
}

/**
 * Country codes for listener IPs, from the bridge's offline DB-IP lookup. Only
 * real public addresses are asked about; results are cached for the session.
 */
class CountryLookup(private val bridge: OpsBridgeClient) {
    val countries = mutableStateMapOf<String, String>()
    private val asked = mutableSetOf<String>()

    fun country(ip: String?): String? = ip?.let { countries[it] }

    suspend fun resolve(ips: List<String?>) {
        if (!bridge.isConfigured) return
        val fresh = ips.filterNotNull().filterNot(ListenerDisplay::isProxyHop).toSet() - asked
        if (fresh.isEmpty()) return
        asked += fresh
        val response = runCatching { bridge.geoip(fresh.toList()) }.getOrNull()
        if (response == null) { asked -= fresh; return }
        response.countries?.forEach { (ip, code) -> if (code != null) countries[ip] = code }
    }

    companion object {
        /** DB-IP's licence (CC BY 4.0) asks for this wherever its data is shown. */
        const val ATTRIBUTION = "IP geolocation by DB-IP (db-ip.com)"
    }
}
