package app.equinoxradio.admin

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.equinoxradio.admin.data.SettingsProbe
import java.net.URI

/** Non-secret preferences. Secrets live in [app.equinoxradio.admin.net.SecureStore]. */
class AppSettings(private val prefs: SharedPreferences) {
    constructor(context: Context) : this(context.getSharedPreferences("settings", Context.MODE_PRIVATE))

    enum class Endpoint(val wire: String, val label: String) { Public("public", "Public"), Lan("lan", "LAN") }

    private fun pref(key: String, default: String) = prefs.getString(key, default) ?: default
    private fun save(key: String, v: Any?) = prefs.edit().apply {
        when (v) {
            null -> remove(key)
            is String -> putString(key, v)
            is Boolean -> putBoolean(key, v)
            is Double -> putFloat(key, v.toFloat())
            is Int -> putInt(key, v)
        }
    }.apply()

    var endpoint by mutableStateOf(Endpoint.entries.firstOrNull { it.wire == prefs.getString("endpoint", null) } ?: Endpoint.Public)
        private set
    var publicURL by mutableStateOf(pref("publicURL", ""))
        private set
    var lanURL by mutableStateOf(pref("lanURL", ""))
        private set
    var bridgeURL by mutableStateOf(pref("bridgeURL", ""))
        private set
    var onboarded by mutableStateOf(prefs.getBoolean("onboarded", false))
        private set
    var showAdvanced by mutableStateOf(prefs.getBoolean("showAdvanced", false))
        private set

    var livePollSeconds by mutableStateOf(prefs.getFloat("livePollSeconds", 5f).toDouble()); private set
    var sessionPollSeconds by mutableStateOf(prefs.getFloat("sessionPollSeconds", 10f).toDouble()); private set
    var connectionsPollSeconds by mutableStateOf(prefs.getFloat("connectionsPollSeconds", 15f).toDouble()); private set
    var interactionsPollSeconds by mutableStateOf(prefs.getFloat("interactionsPollSeconds", 30f).toDouble()); private set
    var debugPollSeconds by mutableStateOf(maxOf(MIN_DEBUG_POLL, prefs.getFloat("debugPollSeconds", 10f).toDouble())); private set
    var debugOnMetered by mutableStateOf(prefs.getBoolean("debugOnMetered", false)); private set

    /** Station policy from the last password check; null until then. */
    var pauseWhenEmpty by mutableStateOf<Boolean?>(if (prefs.contains("pauseWhenEmpty")) prefs.getBoolean("pauseWhenEmpty", false) else null); private set
    var idleWhenEmpty by mutableStateOf<Boolean?>(if (prefs.contains("idleWhenEmpty")) prefs.getBoolean("idleWhenEmpty", false) else null); private set

    fun updateEndpoint(v: Endpoint) { endpoint = v; save("endpoint", v.wire) }
    fun updatePublicURL(v: String) { publicURL = v; save("publicURL", v) }
    fun updateLanURL(v: String) { lanURL = v; save("lanURL", v) }
    fun updateBridgeURL(v: String) { bridgeURL = v; save("bridgeURL", v) }
    fun updateOnboarded(v: Boolean) { onboarded = v; save("onboarded", v) }
    fun updateShowAdvanced(v: Boolean) { showAdvanced = v; save("showAdvanced", v) }
    fun updateLivePoll(v: Double) { livePollSeconds = v; save("livePollSeconds", v) }
    fun updateSessionPoll(v: Double) { sessionPollSeconds = v; save("sessionPollSeconds", v) }
    fun updateConnectionsPoll(v: Double) { connectionsPollSeconds = v; save("connectionsPollSeconds", v) }
    fun updateInteractionsPoll(v: Double) { interactionsPollSeconds = v; save("interactionsPollSeconds", v) }
    fun updateDebugPoll(v: Double) { debugPollSeconds = maxOf(MIN_DEBUG_POLL, v); save("debugPollSeconds", debugPollSeconds) }
    fun updateDebugOnMetered(v: Boolean) { debugOnMetered = v; save("debugOnMetered", v) }

    fun recordPolicy(probe: SettingsProbe) {
        pauseWhenEmpty = probe.values?.llm?.pauseWhenEmpty; save("pauseWhenEmpty", pauseWhenEmpty)
        idleWhenEmpty = probe.values?.stream?.idleWhenEmpty; save("idleWhenEmpty", idleWhenEmpty)
    }

    /** A station address has been set for the selected endpoint. */
    val isStationConfigured: Boolean
        get() = (if (endpoint == Endpoint.Lan) lanURL else publicURL).isNotBlank()

    /** The `/api` base for the selected endpoint, or an unreachable stand-in when unset. */
    val apiBase: String
        get() {
            val raw = (if (endpoint == Endpoint.Lan) lanURL else publicURL).trim().trimEnd('/')
            return if (raw.isEmpty() || runCatching { URI(raw).host }.getOrNull().isNullOrEmpty()) UNSET_URL else raw
        }

    /** `/cover/<id>` or a feed's `/persona-avatar/<id>` (which arrive without `/api`). */
    fun apiURL(path: String) = apiBase + "/" + path.trimStart('/')
    fun coverURL(subsonicId: String?) = subsonicId?.takeIf { it.isNotEmpty() }?.let { apiURL("cover/$it") }

    companion object {
        const val MIN_DEBUG_POLL = 10.0
        const val UNSET_URL = "https://station-not-set.invalid/api"

        /** "myradio.app" or "https://myradio.app/admin" → "https://myradio.app/api". */
        fun apiURLFromStationAddress(raw: String): String? {
            var s = raw.trim()
            if (s.isEmpty()) return null
            if (!s.contains("://")) s = "https://$s"
            val uri = runCatching { URI(s) }.getOrNull() ?: return null
            if (uri.scheme != "https" && uri.scheme != "http") return null
            val host = uri.host?.takeIf { it.isNotEmpty() } ?: return null
            var path = uri.path ?: ""
            for (suffix in listOf("/admin", "/listen", "/api")) {
                val i = path.indexOf(suffix)
                if (i >= 0) path = path.substring(0, i)
            }
            path = path.trimEnd('/')
            val port = if (uri.port != -1) ":${uri.port}" else ""
            return "${uri.scheme}://$host$port$path/api"
        }
    }
}
