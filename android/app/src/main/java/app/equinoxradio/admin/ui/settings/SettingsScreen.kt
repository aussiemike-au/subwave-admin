package app.equinoxradio.admin.ui.settings

import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.provider.Settings
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.equinoxradio.admin.AppSettings
import app.equinoxradio.admin.BuildConfig
import app.equinoxradio.admin.net.AdminAccess
import app.equinoxradio.admin.net.AdminCredentials
import app.equinoxradio.admin.net.OpsBridgeClient
import app.equinoxradio.admin.services
import app.equinoxradio.admin.ui.live.ScreenTitle
import app.equinoxradio.admin.ui.producer.ProducerModel
import app.equinoxradio.admin.ui.setup.SetupFlow
import app.equinoxradio.admin.ui.theme.*
import kotlinx.coroutines.launch

private data class Line(val ok: Boolean, val text: String)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen() {
    val context = LocalContext.current
    val s = context.services
    val settings = s.settings
    val access = s.access
    val client = s.client
    val bridge = s.bridge
    val scope = rememberCoroutineScope()

    var working by remember { mutableStateOf(false) }
    var testResults by remember { mutableStateOf<List<Line>>(emptyList()) }
    var adminResult by remember { mutableStateOf<Line?>(null) }
    var pairResult by remember { mutableStateOf<Line?>(null) }
    var bridgeResults by remember { mutableStateOf<List<Line>>(emptyList()) }
    var pairCode by remember { mutableStateOf("") }
    var deviceName by remember { mutableStateOf(defaultDeviceName(context)) }
    var username by remember { mutableStateOf(access.username) }
    var password by remember { mutableStateOf("") }
    var bridgeToken by remember { mutableStateOf("") }
    var tokenSummary by remember { mutableStateOf(bridge.savedTokenSummary()) }
    val showsAdvanced = settings.showAdvanced || (access.hasPassword && !access.usesToken) || settings.bridgeURL.isNotBlank()

    suspend fun verifyStored() {
        working = true
        adminResult = try { client.validateCredentials(); Line(true, "Signed in.") } catch (e: Exception) { Line(false, ProducerModel.describe(e)) }
        working = false
    }

    fun saveBridgeToken(raw: String) {
        val token = OpsBridgeClient.normalizeToken(raw)
        if (token == null) {
            bridgeResults = listOf(Line(false, if (raw.isEmpty()) "The clipboard is empty." else "That isn't a token: it contains spaces or line breaks in the middle."))
            return
        }
        bridge.saveToken(token); bridgeToken = ""; tokenSummary = bridge.savedTokenSummary()
        bridgeResults = listOf(Line(true, "Token saved. Tap Test bridge to check it."))
    }

    Column(Modifier.brandScreen().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        ScreenTitle("Settings")

        Section("Station", "Public is the station's internet address; LAN is an optional home-network address (e.g. http://192.168.1.20:7700/api) that only works on that Wi-Fi.") {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                AppSettings.Endpoint.entries.forEachIndexed { i, e ->
                    SegmentedButton(settings.endpoint == e, { settings.updateEndpoint(e) }, SegmentedButtonDefaults.itemShape(i, 2), icon = {},
                        colors = segColors()) { Text(e.label) }
                }
            }
            UrlField("Public URL", settings.publicURL, settings::updatePublicURL)
            UrlField("LAN URL", settings.lanURL, settings::updateLanURL)
            ActionButton("Test connection", Icons.Filled.NetworkCheck, enabled = !working) {
                scope.launch {
                    working = true
                    val results = mutableListOf<Line>()
                    val started = System.currentTimeMillis()
                    try {
                        val h = client.health()
                        results += Line(true, "${settings.endpoint.label}: ${h.status ?: "ok"} in ${System.currentTimeMillis() - started} ms")
                    } catch (e: Exception) { results += Line(false, "${settings.endpoint.label}: ${ProducerModel.describe(e)}") }
                    // One admin check, and only when the gate would allow it anyway.
                    if ((access.credentialState == AdminAccess.CredentialState.Verified || access.credentialState == AdminAccess.CredentialState.Unverified) && !access.isLockedOut) {
                        results += try { client.validateCredentials(); Line(true, if (access.usesToken) "Pairing accepted." else "Admin login accepted.") } catch (e: Exception) { Line(false, ProducerModel.describe(e)) }
                    }
                    testResults = results; working = false
                }
            }
            testResults.forEach { ResultLine(it.ok, it.text) }
        }

        Section("Device pairing", if (access.usesToken) "This device signs in with its own token, so no password is stored or sent. Unpairing revokes the token on the station."
            else "In the SUB/WAVE web admin (System → Connect → Access → Pair a device), make a pairing code with the scopes read, air, shows and stream, then enter the 6 digits here within 5 minutes. Five wrong codes burn it.") {
            val paired = access.paired
            if (paired != null) {
                if (access.credentialState == AdminAccess.CredentialState.Rejected) ResultLine(false, "The station refused this device's token. Unpair, then pair again.")
                else ResultLine(true, "Paired as ${paired.name ?: "this device"}")
                KV("Scopes", paired.scopeList)
                ActionButton("Check pairing", Icons.Filled.VerifiedUser, enabled = !working && !access.isLockedOut) { scope.launch { verifyStored() } }
                adminResult?.let { ResultLine(it.ok, it.text) }
                TextButton(onClick = {
                    scope.launch {
                        working = true
                        // Revoke on the station, then forget here whatever the answer.
                        val note = try { client.unpair(); "Unpaired. The station has revoked this device's token." }
                        catch (e: Exception) { "Forgotten on this phone. The station didn't confirm, so check Tokens in the web admin and revoke it there if it's still listed." }
                        access.clearToken(); adminResult = null; pairResult = Line(true, note); working = false
                    }
                }, enabled = !working) { Text("Unpair this device", color = Brand.bad) }
            } else {
                OutlinedTextField(pairCode, { pairCode = it.filter(Char::isDigit).take(6) }, Modifier.fillMaxWidth(), label = { Text("6-digit code") }, singleLine = true,
                    textStyle = TextStyle(fontSize = 22.sp, fontFamily = FontFamily.Monospace, color = Brand.ink), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword))
                OutlinedTextField(deviceName, { deviceName = it }, Modifier.fillMaxWidth(), label = { Text("Device name") }, singleLine = true)
                ActionButton("Pair", Icons.Filled.PhonelinkRing, enabled = !working && pairCode.length == 6 && deviceName.isNotBlank()) {
                    scope.launch {
                        working = true
                        pairResult = try { val d = client.pair(pairCode, deviceName.trim()); pairCode = ""; Line(true, "Paired with scopes: ${d.scopeList}.") }
                        catch (e: Exception) { Line(false, ProducerModel.describe(e)) }
                        working = false
                    }
                }
            }
            pairResult?.let { ResultLine(it.ok, it.text) }
        }

        Section(null, "Admin password sign-in (for stations older than SUB/WAVE 1.38) and the Docker ops bridge.") {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Show advanced options", color = Brand.ink, fontSize = 16.sp, modifier = Modifier.weight(1f))
                Switch(settings.showAdvanced, settings::updateShowAdvanced, colors = switchColors())
            }
        }

        if (showsAdvanced) {
            Section(if (access.usesToken) "Admin password (not used while paired)" else "Admin password (fallback)",
                "Only needed if you don't pair. Checked once with GET /settings. Ten wrong attempts lock admin access out for 15 minutes, so the app never retries a rejected password on its own.") {
                val now = rememberNow()
                when {
                    access.usesToken -> Text("Not used: this device is paired.", color = Brand.muted)
                    access.isLockedOut -> Text("Locked out. Nothing is sent for ${Durations.countdown(access.lockoutUntil ?: 0, now)}.", color = Brand.bad)
                    else -> when (access.credentialState) {
                        AdminAccess.CredentialState.None -> Text("Not set", color = Brand.muted)
                        AdminAccess.CredentialState.Unverified -> Text("Saved, not verified", color = Brand.amber)
                        AdminAccess.CredentialState.Verified -> ResultLine(true, "Verified as ${access.username}")
                        AdminAccess.CredentialState.Rejected -> ResultLine(false, "Rejected by the server. Re-enter the password.")
                    }
                }
                OutlinedTextField(username, { username = it }, Modifier.fillMaxWidth(), label = { Text("Username") }, singleLine = true)
                OutlinedTextField(password, { password = it }, Modifier.fillMaxWidth(), label = { Text(if (access.credentialState == AdminAccess.CredentialState.None) "Password" else "New password") },
                    singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                ActionButton("Save and verify", Icons.Filled.VerifiedUser, enabled = !working && username.isNotEmpty() && password.isNotEmpty() && !access.isLockedOut) {
                    access.store(AdminCredentials(username, password)); password = ""
                    scope.launch { verifyStored() }
                }
                if (access.credentialState == AdminAccess.CredentialState.Unverified && !access.usesToken)
                    ActionButton("Verify saved credentials", Icons.Filled.VerifiedUser, enabled = !working && !access.isLockedOut) { scope.launch { verifyStored() } }
                if (!access.usesToken) adminResult?.let { ResultLine(it.ok, it.text) }
                if (access.hasPassword) TextButton(onClick = { access.clear(); username = ""; adminResult = null }) { Text("Remove credentials", color = Brand.bad) }
            }

            Section("Ops bridge", "LAN only (home Wi-Fi or VPN). Container restarts (Tiers 4–5), container state, RunPod health and listener countries. Ten wrong tokens lock this phone out of the bridge for 15 minutes.") {
                UrlField("Bridge URL", settings.bridgeURL, settings::updateBridgeURL, "http://192.168.1.20:7720")
                tokenSummary?.let { KV("Saved token", it) }
                OutlinedTextField(bridgeToken, { bridgeToken = it }, Modifier.fillMaxWidth(), label = { Text(if (tokenSummary != null) "Token saved (enter to replace)" else "Bearer token") },
                    singleLine = true, visualTransformation = PasswordVisualTransformation())
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TextButton(onClick = { saveBridgeToken(bridgeToken) }, enabled = bridgeToken.isNotEmpty()) { Text("Save token", color = Brand.pink) }
                    TextButton(onClick = {
                        val clip = (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).primaryClip
                        saveBridgeToken(clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(context)?.toString() ?: "")
                    }) { Icon(Icons.Filled.ContentPaste, null, tint = Brand.pink); Spacer(Modifier.width(4.dp)); Text("Paste token", color = Brand.pink) }
                }
                if (tokenSummary != null) TextButton(onClick = { bridge.saveToken(null); tokenSummary = null }) { Text("Remove token", color = Brand.bad) }
                ActionButton("Test bridge", Icons.Filled.NetworkCheck, enabled = !working && settings.bridgeURL.isNotEmpty()) {
                    scope.launch {
                        working = true
                        val results = mutableListOf<Line>()
                        try {
                            bridge.ping(); results += Line(true, "Bridge reachable.")
                            if (tokenSummary != null) {
                                val r = bridge.containers()
                                results += Line(true, "Token accepted. ${(r.containers ?: emptyList()).count { it.running == true }} of ${r.containers?.size ?: 0} containers running; station ${r.station ?: "unknown"}.")
                            } else results += Line(false, "Save a token to use it.")
                        } catch (e: Exception) { results += Line(false, ProducerModel.describe(e)) }
                        bridgeResults = results; working = false
                    }
                }
                bridgeResults.forEach { ResultLine(it.ok, it.text) }
            }
        }

        Section("Polling", "Polling runs only while a tab is open and the app is in the foreground. /debug is about 1.2 MB per call.") {
            Interval("Now playing and queue", settings.livePollSeconds, 3.0..60.0, settings::updateLivePoll)
            Interval("Booth feed", settings.sessionPollSeconds, 5.0..120.0, settings::updateSessionPoll)
            Interval("Connections", settings.connectionsPollSeconds, 10.0..300.0, settings::updateConnectionsPoll)
            Interval("Requests and likes", settings.interactionsPollSeconds, 15.0..600.0, settings::updateInteractionsPoll)
            Interval("Why-panel (/debug)", settings.debugPollSeconds, AppSettings.MIN_DEBUG_POLL..120.0, settings::updateDebugPoll)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Allow /debug on mobile data", color = Brand.ink, fontSize = 16.sp, modifier = Modifier.weight(1f))
                Switch(settings.debugOnMetered, settings::updateDebugOnMetered, colors = switchColors())
            }
        }

        Section(null, "Walks through adding a station and pairing this phone.") {
            ActionButton("Run setup again", Icons.Filled.AutoFixHigh) { s.setup.open(SetupFlow.Step.Welcome) }
        }

        Section("About", null) {
            KV("Version", "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
            KV("Built against", "SUB/WAVE v1.38.0")
        }
    }
}

private fun defaultDeviceName(context: Context): String =
    Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME)?.takeIf { it.isNotBlank() } ?: "${Build.MANUFACTURER.replaceFirstChar(Char::uppercase)} ${Build.MODEL}"

@Composable
private fun Section(title: String?, footer: String?, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        title?.let { CapsLabel(it.uppercase()) }
        BrandCard(content = content)
        footer?.let { Text(it, color = Brand.muted, fontSize = 12.sp, modifier = Modifier.padding(horizontal = 4.dp)) }
    }
}

@Composable
private fun UrlField(label: String, value: String, onChange: (String) -> Unit, placeholder: String? = null) {
    OutlinedTextField(value, onChange, Modifier.fillMaxWidth(), label = { Text(label) }, singleLine = true, placeholder = placeholder?.let { { Text(it) } },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false))
}

@Composable
private fun ActionButton(label: String, icon: ImageVector, enabled: Boolean = true, onClick: () -> Unit) {
    TextButton(onClick = onClick, enabled = enabled, contentPadding = PaddingValues(horizontal = 0.dp)) {
        Icon(icon, null, tint = if (enabled) Brand.pink else Brand.muted); Spacer(Modifier.width(8.dp))
        Text(label, color = if (enabled) Brand.pink else Brand.muted, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
    }
}

@Composable
private fun KV(key: String, value: String) = Row {
    Text(key, color = Brand.inkSoft, fontSize = 15.sp, modifier = Modifier.weight(1f)); Text(value, color = Brand.ink, fontSize = 15.sp)
}

@Composable
private fun Interval(title: String, value: Double, range: ClosedFloatingPointRange<Double>, onChange: (Double) -> Unit) {
    val step = if (value < 30) 1.0 else 5.0
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = Brand.ink, fontSize = 15.sp, modifier = Modifier.weight(1f))
        IconButton(onClick = { onChange((value - step).coerceIn(range)) }, enabled = value > range.start) { Icon(Icons.Filled.Remove, "Less often: $title", tint = Brand.pink) }
        Text("${value.toInt()} s", color = Brand.ink, fontSize = 15.sp, modifier = Modifier.widthIn(min = 44.dp))
        IconButton(onClick = { onChange((value + step).coerceIn(range)) }, enabled = value < range.endInclusive) { Icon(Icons.Filled.Add, "More often: $title", tint = Brand.pink) }
    }
}

@Composable
private fun switchColors() = SwitchDefaults.colors(checkedTrackColor = Brand.pink, checkedThumbColor = Brand.ink)

@Composable
private fun segColors() = SegmentedButtonDefaults.colors(activeContainerColor = Brand.indigoRaised, activeContentColor = Brand.ink, inactiveContainerColor = Brand.indigo, inactiveContentColor = Brand.inkSoft)
