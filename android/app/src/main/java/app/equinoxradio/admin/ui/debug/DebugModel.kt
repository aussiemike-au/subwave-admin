package app.equinoxradio.admin.ui.debug

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.equinoxradio.admin.AppSettings
import app.equinoxradio.admin.data.*
import app.equinoxradio.admin.net.*
import app.equinoxradio.admin.ui.producer.ProducerModel
import app.equinoxradio.admin.ui.theme.StationClock
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.coroutines.coroutineContext

/** The Debug tab: read-only panels plus the restart ladder. */
class DebugModel(
    private val client: SubWaveClient,
    private val bridgeClient: OpsBridgeClient,
    private val settings: AppSettings,
    private val access: AdminAccess,
    val log: ActionLog,
) {
    var debug by mutableStateOf<DebugResponse?>(null); private set
    var system by mutableStateOf<SystemResponse?>(null); private set
    var state by mutableStateOf<StateResponse?>(null); private set
    var summary by mutableStateOf<DoctorSummary?>(null); private set
    var lastReport by mutableStateOf<DoctorReport?>(null); private set
    var navidrome by mutableStateOf<NavidromePing?>(null); private set
    var debugError by mutableStateOf<String?>(null); private set

    var bridgeContainers by mutableStateOf<BridgeContainersResponse?>(null); private set
    var runpod by mutableStateOf<RunPodHealth?>(null); private set
    var bridgeAudit by mutableStateOf<List<BridgeAuditEntry>>(emptyList()); private set
    var bridgeError by mutableStateOf<String?>(null); private set

    data class Outcome(val step: LadderStep, val ok: Boolean, val detail: String)
    var running by mutableStateOf<LadderStep?>(null); private set
    var outcome by mutableStateOf<Outcome?>(null); private set
    var recovery by mutableStateOf<RecoverySnapshot?>(null); private set
    var isWatching by mutableStateOf(false); private set

    var doctorRunning by mutableStateOf(false); private set
    var doctorSections by mutableStateOf<List<DoctorSection>>(emptyList()); private set
    var doctorError by mutableStateOf<String?>(null); private set

    private val station: StationControl = ClientStation(client)

    val bridgeConfigured get() = bridgeClient.isConfigured
    val clock get() = StationClock(debug?.timezone ?: state?.timezone)
    val autoPick: Boolean? get() = state?.autoPick ?: debug?.queue?.autoPick
    val autoLink: Boolean? get() = state?.autoLink

    // ---------------------------------------------------------------- polling (only while the tab is visible)

    suspend fun run(debugAllowed: Boolean) = coroutineScope {
        if (lastReport == null) runCatching { client.doctorLast() }.getOrNull()?.let { lastReport = it.report }
        if (debugAllowed) launch { every(maxOf(AppSettings.MIN_DEBUG_POLL, settings.debugPollSeconds)) { refreshDebug() } }
        launch { every(10.0) { runCatching { client.state() }.getOrNull()?.let { state = it } } }
        launch { every(15.0) { runCatching { client.system() }.getOrNull()?.let { system = it } } }
        launch {
            every(30.0) {
                runCatching { client.doctorSummary() }.getOrNull()?.let { summary = it }
                runCatching { client.navidromePing() }.getOrNull()?.let { navidrome = it }
            }
        }
        if (bridgeConfigured) {
            launch { every(15.0) { refreshBridge() } }
            launch { every(30.0) { refreshRunPod() } }
        }
    }

    private suspend fun every(seconds: Double, work: suspend () -> Unit) {
        while (coroutineContext.isActive) { work(); delay((seconds * 1000).toLong()) }
    }

    private suspend fun refreshDebug() {
        try { debug = client.debug(); debugError = null }
        catch (e: CancellationException) { throw e }
        catch (e: SubWaveError) { if (!e.isGate) debugError = e.message }
        catch (_: Exception) {}
    }

    // Every rejected token counts toward the bridge's 10-strike lockout, so after
    // a 401 nothing more is sent until a DIFFERENT token is saved, and after a
    // 429 nothing until Retry-After has passed.
    private var rejectedToken: String? = null
    private var lockedUntil = 0L
    private val bridgeHalted get() = lockedUntil > System.currentTimeMillis() || (rejectedToken != null && rejectedToken == bridgeClient.savedTokenSummary())

    private suspend fun refreshBridge() {
        if (bridgeHalted) return
        try {
            bridgeContainers = bridgeClient.containers()
            bridgeAudit = bridgeClient.audit(10).entries ?: emptyList()
            bridgeError = null
        } catch (e: CancellationException) { throw e } catch (e: Exception) { noteBridgeFailure(e) }
    }

    private suspend fun refreshRunPod() {
        if (bridgeHalted) return
        try { runpod = bridgeClient.runpodHealth() } catch (e: CancellationException) { throw e } catch (e: Exception) { noteBridgeFailure(e) }
    }

    private fun noteBridgeFailure(e: Exception) {
        val b = e as? BridgeError ?: return
        bridgeError = b.message
        when (b) {
            BridgeError.TokenRejected -> rejectedToken = bridgeClient.savedTokenSummary()
            is BridgeError.LockedOut -> lockedUntil = System.currentTimeMillis() + b.retryAfter * 1000L
            else -> Unit
        }
    }

    // ---------------------------------------------------------------- ladder

    /** Runs one confirmed step, logs it, then watches the station recover. */
    suspend fun perform(step: LadderStep) {
        if (running != null) return
        running = step; outcome = null; recovery = null
        try {
            val detail = try {
                step.perform(station, bridgeClient)
            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                val d = ProducerModel.describe(e)
                outcome = Outcome(step, false, d); log.record(step, false, d); return
            }
            outcome = Outcome(step, true, detail); log.record(step, true, detail)
            isWatching = true
            val final = try { RecoveryWatcher(station).watch(step.expectsRecovery) { recovery = it } } finally { isWatching = false }
            if (step.expectsRecovery && final != null && !final.isHealthy) log.record(step, false, "Not healthy after 60 s: ${describe(final)}")
            runCatching { client.state() }.getOrNull()?.let { state = it }
            if (step.needsBridge) refreshBridge()
        } finally {
            running = null
        }
    }

    fun describe(s: RecoverySnapshot): String {
        val c = when (val x = s.controller) {
            RecoverySnapshot.Controller.OnAir -> "controller on air"
            RecoverySnapshot.Controller.Starting -> "controller coming back"
            is RecoverySnapshot.Controller.Unreachable -> "controller unreachable (${x.why})"
        }
        val stream = s.streamOnline?.let { if (it) "stream online" else "stream offline" } ?: "stream unknown"
        return "$c, $stream"
    }

    // ---------------------------------------------------------------- doctor

    /** Runs every check (a paid web search). Only from the confirmed Run Doctor button. */
    suspend fun runDoctor() {
        if (doctorRunning) return
        doctorRunning = true; doctorSections = emptyList(); doctorError = null
        try {
            lastReport = client.runDoctor { section -> doctorSections = doctorSections + section }
            runCatching { client.doctorSummary() }.getOrNull()?.let { summary = it }
        } catch (e: CancellationException) { throw e } catch (e: Exception) {
            doctorError = ProducerModel.describe(e)
        } finally {
            doctorRunning = false
        }
    }
}
