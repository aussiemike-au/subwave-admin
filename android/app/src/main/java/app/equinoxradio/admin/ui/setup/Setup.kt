package app.equinoxradio.admin.ui.setup

import android.os.Build
import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.equinoxradio.admin.AppSettings
import app.equinoxradio.admin.BuildConfig
import app.equinoxradio.admin.data.StationProbe
import app.equinoxradio.admin.net.AdminAccess
import app.equinoxradio.admin.net.SubWaveClient
import app.equinoxradio.admin.net.SubWaveError
import app.equinoxradio.admin.ui.theme.*
import kotlinx.coroutines.launch

/**
 * Whether the setup wizard is showing, and where it starts. Shown on first
 * launch, from Settings ("Run setup again"), and from the "Pair this phone"
 * banner (straight to pairing).
 */
class SetupFlow(settings: AppSettings) {
    enum class Step { Welcome, Station, Pair, Done }

    var isPresented by mutableStateOf(!settings.onboarded || !settings.isStationConfigured)
    var step by mutableStateOf(if (settings.isStationConfigured && !settings.onboarded) Step.Pair else Step.Welcome)

    fun open(at: Step) {
        step = at
        isPresented = true
    }
}

/** First-launch setup: welcome → station address → pair this phone → done. */
@Composable
fun SetupScreen(flow: SetupFlow, settings: AppSettings, access: AdminAccess, client: SubWaveClient) {
    Column(Modifier.brandScreen().systemBarsPadding().imePadding()) {
        Header(flow, settings)
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 20.dp).widthIn(max = 560.dp).align(Alignment.CenterHorizontally),
        ) {
            AnimatedContent(flow.step, label = "setup") { step ->
                when (step) {
                    SetupFlow.Step.Welcome -> WelcomeStep(flow)
                    SetupFlow.Step.Station -> StationStep(flow, settings, client)
                    SetupFlow.Step.Pair -> PairStep(flow, access, client)
                    SetupFlow.Step.Done -> DoneStep(flow, settings, access)
                }
            }
        }
    }
}

@Composable
private fun Header(flow: SetupFlow, settings: AppSettings) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp).heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
        val canBack = flow.step != SetupFlow.Step.Welcome && flow.step != SetupFlow.Step.Done
        Box(Modifier.width(96.dp)) {
            if (canBack) TextButton(onClick = { flow.step = SetupFlow.Step.entries[flow.step.ordinal - 1] }) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, null, tint = Brand.inkSoft, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(4.dp)); Text("Back", color = Brand.inkSoft)
            }
        }
        Spacer(Modifier.weight(1f))
        ProgressDots(flow.step)
        Spacer(Modifier.weight(1f))
        Box(Modifier.width(96.dp), contentAlignment = Alignment.CenterEnd) {
            if (settings.isStationConfigured && flow.step != SetupFlow.Step.Done) TextButton(onClick = {
                settings.updateOnboarded(true); flow.isPresented = false
            }) { Text("Later", color = Brand.inkSoft) }
        }
    }
}

@Composable
private fun ProgressDots(step: SetupFlow.Step) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        SetupFlow.Step.entries.forEach { s ->
            Box(Modifier.height(8.dp).width(if (s == step) 22.dp else 8.dp).clip(RoundedCornerShape(50)).background(if (s.ordinal <= step.ordinal) Brand.pink else Brand.indigoRaised))
        }
    }
}

@Composable
private fun StepTitle(title: String, subtitle: String) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, color = Brand.ink, fontSize = 32.sp, fontWeight = FontWeight.ExtraBold, lineHeight = 36.sp)
        Text(subtitle, color = Brand.inkSoft, fontSize = 17.sp)
    }
}

@Composable
private fun PrimaryButton(title: String, icon: ImageVector? = null, busy: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    Button(
        onClick = onClick, enabled = enabled && !busy,
        modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp),
        shape = RoundedCornerShape(16.dp),
        colors = ButtonDefaults.buttonColors(containerColor = Brand.pink, contentColor = Color.White, disabledContainerColor = Brand.indigoRaised, disabledContentColor = Brand.muted),
    ) {
        if (busy) { CircularProgressIndicator(Modifier.size(18.dp), color = Color.White, strokeWidth = 2.dp); Spacer(Modifier.width(8.dp)) }
        Text(title, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
        if (icon != null && !busy) { Spacer(Modifier.width(8.dp)); Icon(icon, null, modifier = Modifier.size(18.dp)) }
    }
}

// ---------------------------------------------------------------- 1. Welcome

@Composable
private fun WelcomeStep(flow: SetupFlow) {
    Column(verticalArrangement = Arrangement.spacedBy(28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.padding(top = 24.dp).size(150.dp).border(16.dp, Brand.ring, CircleShape), contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.Podcasts, null, tint = Brand.ink, modifier = Modifier.size(56.dp))
        }
        StepTitle("Run your station from your phone", "Watch what's on air, shape the mixes, fire jingles and keep an eye on listeners, for any SUB/WAVE station you run.")
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Bullet("1", "Tell the app where your station is")
            Bullet("2", "Pair this phone with a 6-digit code from your web admin")
            Bullet("3", "That's it: no password is stored on the phone")
        }
        PrimaryButton("Get started", Icons.AutoMirrored.Filled.ArrowForward) { flow.step = SetupFlow.Step.Station }
    }
}

@Composable
private fun Bullet(n: String, text: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(22.dp).background(Brand.pink, CircleShape), contentAlignment = Alignment.Center) { Text(n, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.Bold) }
        Spacer(Modifier.width(12.dp))
        Text(text, color = Brand.ink, fontSize = 17.sp)
    }
}

// ---------------------------------------------------------------- 2. Station

@Composable
private fun StationStep(flow: SetupFlow, settings: AppSettings, client: SubWaveClient) {
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    var address by remember {
        mutableStateOf(if (settings.isStationConfigured && settings.endpoint == AppSettings.Endpoint.Public) settings.publicURL.removeSuffix("/api") else "")
    }
    var checking by remember { mutableStateOf(false) }
    var probe by remember { mutableStateOf<StationProbe?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }

    fun check() {
        focus.clearFocus()
        val api = AppSettings.apiURLFromStationAddress(address)
        if (api == null) { problem = "That doesn't look like a web address. Try something like myradio.app."; return }
        scope.launch {
            checking = true; problem = null
            val previous = settings.publicURL to settings.endpoint
            settings.updatePublicURL(api); settings.updateEndpoint(AppSettings.Endpoint.Public)
            try {
                probe = client.probeStation()
            } catch (e: Exception) {
                settings.updatePublicURL(previous.first); settings.updateEndpoint(previous.second)
                problem = if (e is SubWaveError.Starting) "The station is restarting. Try again in a moment."
                else "Couldn't reach a SUB/WAVE station there (${e.message}). Check the address, and that this phone can reach it."
            } finally { checking = false }
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(22.dp)) {
        StepTitle("Your station", "The address you open your SUB/WAVE player or web admin on.")
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(
                value = address, onValueChange = { address = it; probe = null; problem = null },
                placeholder = { Text("myradio.app", color = Brand.muted) }, singleLine = true,
                modifier = Modifier.fillMaxWidth(), textStyle = LocalTextStyle.current.copy(fontSize = 20.sp, color = Brand.ink),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go, autoCorrectEnabled = false),
                keyboardActions = KeyboardActions(onGo = { check() }),
                shape = RoundedCornerShape(14.dp),
                colors = OutlinedTextFieldDefaults.colors(focusedContainerColor = Brand.indigo, unfocusedContainerColor = Brand.indigo, focusedBorderColor = Brand.pink, unfocusedBorderColor = Brand.indigoRaised, cursorColor = Brand.pink),
            )
            Text("Only on your home Wi-Fi? Use its local address instead, e.g. http://192.168.1.20:7700. You can add both later in Settings.", color = Brand.muted, fontSize = 13.sp)
        }
        probe?.let { p ->
            Column(Modifier.fillMaxWidth().background(Brand.indigo, RoundedCornerShape(14.dp)).padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                ResultLine(true, "Found ${p.name ?: "your station"}${if (p.status == "on-air") " · on air" else ""}")
                when (p.pairing) {
                    true -> ResultLine(true, "Supports pairing this app")
                    false -> ResultLine(false, "This station runs an older SUB/WAVE without app pairing. Update it to 1.38 or later, or sign in with the admin password in Settings → Advanced.")
                    null -> ResultLine(false, "Couldn't tell whether this station supports pairing. You can still try.")
                }
            }
        }
        problem?.let { ResultLine(false, it) }
        when {
            probe == null -> PrimaryButton("Check station", Icons.Filled.Sensors, busy = checking, enabled = address.isNotBlank()) { check() }
            probe?.pairing == false -> PrimaryButton("Finish", Icons.Filled.Check) { settings.updateOnboarded(true); flow.isPresented = false }
            else -> PrimaryButton("Continue", Icons.AutoMirrored.Filled.ArrowForward) { flow.step = SetupFlow.Step.Pair }
        }
    }
}

// ---------------------------------------------------------------- 3. Pair

@Composable
private fun PairStep(flow: SetupFlow, access: AdminAccess, client: SubWaveClient) {
    val scope = rememberCoroutineScope()
    var code by remember { mutableStateOf("") }
    var deviceName by remember { mutableStateOf(defaultDeviceName()) }
    var pairing by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }

    Column(verticalArrangement = Arrangement.spacedBy(22.dp)) {
        StepTitle("Pair this phone", "Make a one-time code in your station's web admin, then type it here. The phone gets its own key, so no password is stored on it.")
        val paired = access.paired
        if (access.usesToken && access.credentialState == AdminAccess.CredentialState.Verified && paired != null) {
            ResultLine(true, "Already paired as ${paired.name ?: "this phone"} (${paired.scopeList}).")
            PrimaryButton("Continue", Icons.AutoMirrored.Filled.ArrowForward) { flow.step = SetupFlow.Step.Done }
            return@Column
        }
        fun submit() {
            if (pairing || code.length != 6 || deviceName.isBlank()) return
            scope.launch {
                pairing = true; problem = null
                try {
                    client.pair(code, deviceName.trim()); code = ""; flow.step = SetupFlow.Step.Done
                } catch (e: Exception) {
                    problem = e.message
                } finally { pairing = false }
            }
        }
        PairingDiagram()
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            CapsLabel("PAIRING CODE")
            CodeField(code, onChange = { code = it }, onDone = { submit() })
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("This phone's name", color = Brand.inkSoft, fontSize = 15.sp)
                Spacer(Modifier.width(12.dp))
                BasicTextField(deviceName, { deviceName = it }, singleLine = true, textStyle = LocalTextStyle.current.copy(color = Brand.ink, fontSize = 15.sp, textAlign = TextAlign.End),
                    cursorBrush = androidx.compose.ui.graphics.SolidColor(Brand.pink), modifier = Modifier.weight(1f))
            }
            Text("Shown in the web admin's Paired devices list.", color = Brand.muted, fontSize = 13.sp)
        }
        problem?.let { ResultLine(false, it) }
        PrimaryButton("Pair", Icons.Filled.PhonelinkRing, busy = pairing, enabled = code.length == 6 && deviceName.isNotBlank()) { submit() }
        var why by remember { mutableStateOf(false) }
        Column {
            TextButton(onClick = { why = !why }, contentPadding = PaddingValues(0.dp)) {
                Text("Why these four permissions?", color = Brand.inkSoft, fontSize = 15.sp)
                Icon(if (why) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore, null, tint = Brand.inkSoft)
            }
            if (why) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Scope("read", "See what's on air, the queue, seams, listener countries and stats.")
                Scope("air", "Shape mixes, skip, pick next and play jingles.")
                Scope("shows", "Start and end takeovers.")
                Scope("stream", "Restart the mixer and start or stop the stream.")
                Text("Leave admin unticked: it would let the phone change every station setting and see listener addresses.", color = Brand.muted, fontSize = 13.sp)
            }
        }
        TextButton(onClick = { flow.step = SetupFlow.Step.Done }, modifier = Modifier.fillMaxWidth()) { Text("Skip pairing for now", color = Brand.muted) }
    }
}

@Composable
private fun Scope(name: String, what: String) {
    Row {
        Text(name, color = Brand.pink, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, modifier = Modifier.width(64.dp))
        Text(what, color = Brand.ink, fontSize = 15.sp)
    }
}

private fun defaultDeviceName(): String =
    listOf(Build.MANUFACTURER.replaceFirstChar { it.uppercase() }, Build.MODEL).distinct().joinToString(" ").take(40)

/** Six boxes over one text field, so a code can also be pasted or autofilled. */
@Composable
private fun CodeField(code: String, onChange: (String) -> Unit, onDone: () -> Unit) {
    val focus = remember { FocusRequester() }
    var focused by remember { mutableStateOf(false) }
    BasicTextField(
        value = code,
        onValueChange = { onChange(it.filter(Char::isDigit).take(6)) },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Done),
        keyboardActions = androidx.compose.foundation.text.KeyboardActions(onDone = { onDone() }),
        modifier = Modifier.focusRequester(focus).onFocusChanged { focused = it.isFocused }.fillMaxWidth(),
        decorationBox = {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                for (i in 0 until 6) {
                    val active = focused && i == minOf(code.length, 5)
                    Box(
                        Modifier.weight(1f).height(60.dp).background(Brand.indigo, RoundedCornerShape(12.dp))
                            .border(if (active) 2.dp else 1.dp, if (active) Brand.pink else Brand.indigoRaised, RoundedCornerShape(12.dp)),
                        contentAlignment = Alignment.Center,
                    ) { Text(code.getOrNull(i)?.toString() ?: "", color = Brand.ink, fontSize = 28.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace) }
                    if (i == 2) Text("·", color = Brand.muted)
                }
            }
        },
    )
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}

// ---------------------------------------------------------------- the mini diagram

/** Where to make a pairing code, drawn so it stays sharp and is easy to update. */
@Composable
private fun PairingDiagram() {
    Column(
        Modifier.fillMaxWidth().background(Brand.indigo.copy(alpha = 0.7f), RoundedCornerShape(18.dp)).border(1.dp, Brand.indigoRaised, RoundedCornerShape(18.dp)).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        CapsLabel("IN YOUR WEB ADMIN")
        DiagramStep(1, rich("Open ", "System → Connect", " in the sidebar.")) { MiniSidebar() }
        DiagramStep(2, rich("Under ", "Access → Pair a device", ", tick read, air, shows and stream, then ", "Make a pairing code", ". It asks for your admin password once.")) { MiniPairBox() }
        DiagramStep(3, rich("Type the 6 digits below. The code lasts ", "5 minutes", ".")) { MiniCode() }
    }
}

/** Alternating plain and bold parts. */
private fun rich(vararg parts: String) = buildAnnotatedString {
    parts.forEachIndexed { i, p -> if (i % 2 == 1) withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(p) } else append(p) }
}

@Composable
private fun DiagramStep(n: Int, text: androidx.compose.ui.text.AnnotatedString, art: @Composable () -> Unit) {
    Row {
        Box(Modifier.size(26.dp).background(Brand.pink, CircleShape), contentAlignment = Alignment.Center) { Text("$n", color = Color.White, fontWeight = FontWeight.ExtraBold, fontSize = 14.sp) }
        Spacer(Modifier.width(12.dp))
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(text, color = Brand.ink, fontSize = 15.sp)
            art()
        }
    }
}

private val adminRed = Color(0xFFE0484E)

@Composable
private fun MiniPanel(content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.widthIn(max = 230.dp).fillMaxWidth().background(Color(0xFF1F1D1C), RoundedCornerShape(8.dp)).border(1.dp, Color.White.copy(alpha = 0.12f), RoundedCornerShape(8.dp)).padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp), content = content,
    )
}

@Composable
private fun MiniSidebar() = MiniPanel {
    MiniCaption("MONITOR"); MiniRow(Icons.Filled.Podcasts, "DASH"); MiniRow(Icons.Filled.BarChart, "STATS")
    Spacer(Modifier.height(4.dp)); MiniCaption("SYSTEM")
    MiniRow(Icons.Filled.Power, "CONNECT", highlighted = true); MiniRow(Icons.Filled.MusicNote, "MUSIC SOURCE"); MiniRow(Icons.Filled.Tune, "SETTINGS")
}

@Composable private fun MiniCaption(s: String) = Text(s, color = Color.White.copy(alpha = 0.45f), fontSize = 8.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.2.sp)

@Composable
private fun MiniRow(icon: ImageVector, s: String, highlighted: Boolean = false) {
    Row(
        Modifier.fillMaxWidth().background(if (highlighted) adminRed else Color.Transparent, RoundedCornerShape(3.dp)).padding(horizontal = 6.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val c = if (highlighted) Color.White else Color.White.copy(alpha = 0.7f)
        Icon(icon, null, tint = c, modifier = Modifier.size(10.dp)); Spacer(Modifier.width(6.dp))
        Text(s, color = c, fontSize = 10.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.sp)
        Spacer(Modifier.weight(1f))
        if (highlighted) Icon(Icons.Filled.TouchApp, null, tint = Color.White, modifier = Modifier.size(12.dp))
    }
}

@Composable
private fun MiniPairBox() = MiniPanel {
    Text("PAIR A DEVICE", color = Color.White, fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.2.sp)
    listOf("read", "air", "shows", "stream").forEach { MiniTick(it, true) }
    MiniTick("admin", false)
    Text("MAKE A PAIRING CODE", color = Color.White, fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp,
        modifier = Modifier.padding(top = 4.dp).border(BorderStroke(1.5.dp, adminRed), RoundedCornerShape(3.dp)).padding(horizontal = 8.dp, vertical = 5.dp))
}

@Composable
private fun MiniTick(s: String, on: Boolean) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(if (on) Icons.Filled.CheckBox else Icons.Filled.CheckBoxOutlineBlank, null, tint = if (on) adminRed else Color.White.copy(alpha = 0.4f), modifier = Modifier.size(12.dp))
        Spacer(Modifier.width(6.dp))
        Text(s, color = Color.White.copy(alpha = if (on) 0.9f else 0.45f), fontSize = 10.sp, fontFamily = FontFamily.Monospace)
    }
}

@Composable
private fun MiniCode() = MiniPanel {
    Text("Type this code on the device", color = Color.White.copy(alpha = 0.6f), fontSize = 9.sp)
    Text("482 917", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
    Text("expires in 4:58", color = Color.White.copy(alpha = 0.45f), fontSize = 8.sp)
}

// ---------------------------------------------------------------- 4. Done

@Composable
private fun DoneStep(flow: SetupFlow, settings: AppSettings, access: AdminAccess) {
    Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
        Icon(
            if (access.usesToken) Icons.Filled.Verified else Icons.Filled.Info, null,
            tint = if (access.usesToken) Brand.good else Brand.amber,
            modifier = Modifier.padding(top = 20.dp).size(64.dp).align(Alignment.CenterHorizontally),
        )
        StepTitle(
            if (access.usesToken) "You're set" else "Almost there",
            if (access.usesToken) "This phone is paired${access.paired?.name?.let { " as $it" } ?: ""}. Here's where things live:"
            else "You can watch the station now. To control it, pair this phone any time: tap the banner on the Live tab, or Settings → Run setup again.",
        )
        Tip(Icons.Filled.Podcasts, "Live", "Now playing, the next mix and its Shape buttons, listeners by country.")
        Tip(Icons.Filled.Tune, "Producer", "Skip, pick the next track, takeovers, and jingle pads. Touch and hold a jingle to time it.")
        Tip(Icons.Filled.QueryStats, "Stats", "Listeners, where they come from, and what they liked.")
        PrimaryButton("Go to Live", Icons.AutoMirrored.Filled.ArrowForward) { settings.updateOnboarded(true); flow.isPresented = false }
    }
}

@Composable
private fun Tip(icon: ImageVector, title: String, text: String) {
    Row {
        Icon(icon, null, tint = Brand.pink, modifier = Modifier.size(28.dp))
        Spacer(Modifier.width(14.dp))
        Column {
            Text(title, color = Brand.ink, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
            Text(text, color = Brand.inkSoft, fontSize = 15.sp)
        }
    }
}

@Suppress("unused") private val debugBuild = BuildConfig.DEBUG
