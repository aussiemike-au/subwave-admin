package app.equinoxradio.admin.net

import android.content.SharedPreferences
import android.util.Base64
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.equinoxradio.admin.data.SubWaveJson
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

/** What an operator token may do (SUB/WAVE 1.38). `admin` meets every scope. */
enum class TokenScope(val wire: String) { Read("read"), Air("air"), Shows("shows"), Stream("stream"), Mic("mic"), Admin("admin") }

@Serializable
data class PairedDevice(val id: String? = null, val name: String? = null, val scopes: List<String> = emptyList()) {
    val scopeList: String get() = if (scopes.isEmpty()) "none" else scopes.joinToString(", ")
}

@Serializable
data class AdminCredentials(val username: String, val password: String) {
    val authorizationHeader: String
        get() = "Basic " + Base64.encodeToString("$username:$password".toByteArray(), Base64.NO_WRAP)
}

/**
 * Decides whether an admin request may be sent at all, and with which credential.
 *
 * A paired device token (`Authorization: Bearer swt_…`) wins whenever one is
 * stored; the admin password is the fallback. Sub Wave counts every failed admin
 * request toward a 10-strike, 15-minute lockout, so: nothing is sent without a
 * credential; after a 401 nothing is sent until it's replaced; after a 429
 * nothing is sent until Retry-After has passed. All of it survives restarts.
 */
class AdminAccess(private val prefs: SharedPreferences, private val secure: SecureStore, private val scope: CoroutineScope) {
    enum class CredentialState { None, Unverified, Verified, Rejected }

    private var credentials: AdminCredentials? =
        secure.read(SecureStore.Item.SubWaveAdmin)?.let { runCatching { SubWaveJson.decodeFromString<AdminCredentials>(it) }.getOrNull() }
    private var token: String? = secure.read(SecureStore.Item.SubWaveToken)

    var credentialState by mutableStateOf(
        if (credentials == null && token == null) CredentialState.None
        else prefs.getString("adminCredentialState", null)?.let { s -> CredentialState.entries.firstOrNull { it.name == s } } ?: CredentialState.Unverified
    ); private set
    var lockoutUntil by mutableStateOf<Long?>(prefs.getLong("adminLockoutUntil", 0L).takeIf { it > 0 }); private set
    var username by mutableStateOf(credentials?.username ?: ""); private set
    var hasPassword by mutableStateOf(credentials != null); private set
    var paired by mutableStateOf(
        if (token == null) null else prefs.getString("pairedDevice", null)?.let { runCatching { SubWaveJson.decodeFromString<PairedDevice>(it) }.getOrNull() } ?: PairedDevice()
    ); private set
    var usesToken by mutableStateOf(token != null); private set

    private var expiryJob: Job? = null

    init { scheduleLockoutExpiry() }

    val isLockedOut: Boolean get() = (lockoutUntil ?: 0) > System.currentTimeMillis()
    val canPoll: Boolean get() = credentialState == CredentialState.Verified && !isLockedOut

    /** The password is the full admin login; a token has only what it was paired with. */
    fun allows(s: TokenScope): Boolean {
        if (!usesToken) return true
        val scopes = paired?.scopes ?: emptyList()
        return TokenScope.Admin.wire in scopes || s.wire in scopes
    }

    fun canPoll(needing: TokenScope) = canPoll && allows(needing)

    // ---------------------------------------------------------------- password

    fun store(new: AdminCredentials) {
        secure.write(SecureStore.Item.SubWaveAdmin, SubWaveJson.encodeToString(AdminCredentials.serializer(), new))
        credentials = new
        username = new.username
        hasPassword = true
        if (!usesToken) setState(CredentialState.Unverified)
    }

    fun clear() {
        secure.write(SecureStore.Item.SubWaveAdmin, null)
        credentials = null
        username = ""
        hasPassword = false
        if (!usesToken) setState(CredentialState.None)
    }

    // ---------------------------------------------------------------- device token

    /** A token straight from `POST /pair`: the station only issues one for a correct code. */
    fun storeToken(newToken: String, device: PairedDevice) {
        secure.write(SecureStore.Item.SubWaveToken, newToken)
        token = newToken
        usesToken = true
        storePaired(device)
        setLockout(null)
        setState(CredentialState.Verified)
    }

    fun updatePairing(device: PairedDevice) {
        if (usesToken) storePaired(device)
    }

    fun clearToken() {
        secure.write(SecureStore.Item.SubWaveToken, null)
        token = null
        usesToken = false
        storePaired(null)
        setState(if (credentials == null) CredentialState.None else CredentialState.Unverified)
    }

    // ---------------------------------------------------------------- used by SubWaveClient

    /** The Authorization header if a request may go out now; throws why not otherwise. */
    fun permit(validation: Boolean): String {
        lockoutUntil?.let {
            if (it > System.currentTimeMillis()) throw SubWaveError.LockedOut(it)
            setLockout(null)
        }
        val header = token?.let { "Bearer $it" } ?: credentials?.authorizationHeader ?: throw SubWaveError.NoCredentials
        return when (credentialState) {
            CredentialState.Verified -> header
            CredentialState.Unverified -> if (validation) header else throw SubWaveError.NotVerified
            CredentialState.Rejected -> throw SubWaveError.CredentialsRejected
            CredentialState.None -> throw SubWaveError.NoCredentials
        }
    }

    fun recordSuccess() {
        if (credentialState == CredentialState.Unverified) setState(CredentialState.Verified)
        if (lockoutUntil != null) setLockout(null)
    }

    fun recordRejected() {
        if (credentials != null || token != null) setState(CredentialState.Rejected)
    }

    fun recordLockout(retryAfterSeconds: Long) = setLockout(System.currentTimeMillis() + retryAfterSeconds * 1000)

    private fun setState(s: CredentialState) {
        credentialState = s
        prefs.edit().putString("adminCredentialState", s.name).apply()
    }

    private fun storePaired(d: PairedDevice?) {
        paired = d
        prefs.edit().apply {
            if (d == null) remove("pairedDevice") else putString("pairedDevice", SubWaveJson.encodeToString(PairedDevice.serializer(), d))
        }.apply()
    }

    private fun setLockout(until: Long?) {
        lockoutUntil = until
        prefs.edit().putLong("adminLockoutUntil", until ?: 0L).apply()
        scheduleLockoutExpiry()
    }

    /** Clears the lockout when it runs out, so observers (and polling) resume. */
    private fun scheduleLockoutExpiry() {
        expiryJob?.cancel()
        val until = lockoutUntil ?: return
        expiryJob = scope.launch {
            delay(maxOf(0, until - System.currentTimeMillis()) + 1000)
            if ((lockoutUntil ?: Long.MAX_VALUE) <= System.currentTimeMillis()) {
                lockoutUntil = null
                prefs.edit().putLong("adminLockoutUntil", 0L).apply()
            }
        }
    }
}
