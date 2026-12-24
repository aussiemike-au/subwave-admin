package app.equinoxradio.admin

import app.equinoxradio.admin.data.*
import app.equinoxradio.admin.net.*
import app.equinoxradio.admin.net.SubWaveClient.QueueRemoveOutcome
import app.equinoxradio.admin.ui.TakeoverTiming
import app.equinoxradio.admin.ui.debug.*
import app.equinoxradio.admin.ui.producer.JingleCueModel
import app.equinoxradio.admin.ui.producer.PickNextFlow
import app.equinoxradio.admin.ui.producer.QueueControl
import app.equinoxradio.admin.ui.stats.StatsModel
import app.equinoxradio.admin.ui.theme.ListenerDisplay
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.*
import org.junit.Test
import java.io.File

/** Ports of the iOS SetupTests, PickNextFlowTests, TakeoverTimingTests, RestartLadderTests and FixtureDecodingTests. */

// ---------------------------------------------------------------- fixtures

private fun fixture(name: String): String {
    // Gradle runs unit tests from the module directory (android/app); fixtures live at the repo root.
    val dir = generateSequence(File(System.getProperty("user.dir")).absoluteFile) { it.parentFile }.first { File(it, "Fixtures").isDirectory }
    return File(dir, "Fixtures/$name").readText()
}

private inline fun <reified T> decode(name: String): T = SubWaveJson.decodeFromString(fixture(name))

class SetupTests {
    @Test fun stationAddressBecomesAPIBase() {
        val f = AppSettings::apiURLFromStationAddress
        assertEquals("https://myradio.app/api", f("myradio.app"))
        assertEquals("https://myradio.app/api", f("  https://myradio.app/ "))
        assertEquals("https://myradio.app/api", f("https://myradio.app/admin/dash"))
        assertEquals("https://myradio.app/api", f("https://myradio.app/api"))
        assertEquals("http://192.168.1.20:7700/api", f("http://192.168.1.20:7700"))
        assertEquals("https://example.com/radio/api", f("https://example.com/radio/listen?x=1"))
        assertNull(f(""))
        assertNull(f("ftp://x.y"))
    }

    @Test fun jinglePadsPreferTheStationsOwn() {
        val effects = listOf(SoundEffect("airhorn", builtin = true), SoundEffect("equinox-sting", builtin = false, source = "upload"), SoundEffect("dj-equinox-drop", builtin = false, source = "upload"))
        val pads = JingleCueModel.padsFrom(effects)
        assertEquals(listOf("dj-equinox-drop", "equinox-sting"), pads.map { it.id })
        assertEquals("DJ Equinox Drop", pads.first().title)
        // No uploads: fall back to the built-ins.
        assertEquals(listOf("airhorn"), JingleCueModel.padsFrom(listOf(SoundEffect("airhorn", builtin = true))).map { it.id })
    }
}

// ---------------------------------------------------------------- pick next

private class FakeQueue(
    val removeOutcomes: Map<String, Result<QueueRemoveOutcome>> = emptyMap(),
    val queueFailure: SubWaveError? = null,
) : QueueControl {
    val calls = mutableListOf<String>()
    val queued = mutableListOf<String>()
    override suspend fun removeFromQueue(subsonicId: String): QueueRemoveOutcome { calls += "remove $subsonicId"; return (removeOutcomes[subsonicId] ?: Result.success(QueueRemoveOutcome.Removed)).getOrThrow() }
    override suspend fun queueTrack(track: LibraryTrack): QueueTrackResponse {
        calls += "queue ${track.id}"
        if (queueFailure != null && track.id == "pick") throw queueFailure
        queued += track.id
        return QueueTrackResponse(true, queued.size)
    }
    override suspend fun skip(): SkipResponse { calls += "skip"; return SkipResponse(ok = true, pending = false, committed = true) }
    override suspend fun state() = StateResponse(upcoming = queued.map { QueueItem(subsonicId = it, title = it) })
}

private fun item(id: String, sent: Boolean = false) = QueueItem(subsonicId = id, title = "Title $id", artist = "Artist", sent = sent)
private val pick = LibraryTrack(buildJsonObject { put("id", "pick"); put("title", "The Pick"); put("durationSec", 300) })

class PickNextFlowTests {
    @Test fun playNextClearsEveryUpcomingItemIncludingSent() = runBlocking {
        val q = FakeQueue()
        val r = PickNextFlow(q).run(pick, false, listOf(item("a", sent = true), item("b")))
        assertTrue(r.succeeded)
        assertEquals(listOf("remove a", "remove b", "queue pick"), q.calls)
        assertEquals(listOf("a", "b"), r.cleared.map { it.subsonicId })
        assertEquals(0, r.pickPosition)
    }

    @Test fun lockedInItemIsReportedAndNotTreatedAsFailure() = runBlocking {
        val q = FakeQueue(mapOf("a" to Result.success(QueueRemoveOutcome.AlreadyPlaying), "b" to Result.success(QueueRemoveOutcome.NotQueued)))
        val r = PickNextFlow(q).run(pick, false, listOf(item("a", sent = true), item("b")))
        assertTrue(r.succeeded)
        assertEquals(listOf("a"), r.lockedIn.map { it.subsonicId })
        assertTrue(r.cleared.isEmpty())
    }

    @Test fun playNowSkipsAfterQueueing() = runBlocking {
        val q = FakeQueue()
        val r = PickNextFlow(q).run(pick, true, emptyList())
        assertEquals(listOf("queue pick", "skip"), q.calls)
        assertEquals(false, r.skip?.autoPlaylistMayFill)
    }

    @Test fun failedQueueRestoresRemovedItems() = runBlocking {
        val q = FakeQueue(queueFailure = SubWaveError.Refused(409, null, "track is on the never-play blocklist"))
        val r = PickNextFlow(q).run(pick, true, listOf(item("a"), item("b")))
        assertFalse(r.succeeded)
        assertTrue(r.failure!!.contains("blocklist"))
        assertEquals(listOf("a", "b"), r.restored.map { it.subsonicId })
        assertEquals(listOf("remove a", "remove b", "queue pick", "queue a", "queue b"), q.calls)
    }

    @Test fun removalErrorStopsAndRestores() = runBlocking {
        val q = FakeQueue(mapOf("b" to Result.failure(SubWaveError.Http(502))))
        val r = PickNextFlow(q).run(pick, false, listOf(item("a"), item("b"), item("c")))
        assertFalse(r.succeeded)
        assertEquals(listOf("a"), r.restored.map { it.subsonicId })
        assertEquals(listOf("remove a", "remove b", "queue a"), q.calls)
    }

    @Test fun playlistRowsMapDurationSec() {
        val first = decode<PlaylistResponse>("playlist.json").entries!!.first()
        assertNull(first.raw["duration"])
        assertEquals(first.raw["durationSec"], first.queueBody["duration"])
        assertNotNull(first.duration)
    }

    @Test fun searchRowsPassThroughUnchanged() {
        val first = decode<LibraryResults>("dj-search.json").results!!.first()
        assertEquals(first.raw, first.queueBody)
        assertFalse(first.isBlocked)
    }

    @Test fun similarTracksFixtureIsUnavailable() = assertEquals("no-audio-index", decode<SimilarTracksResponse>("similar-tracks.json").reason)
}

class TakeoverTimingTests {
    private val now = 1_800_000_000_000L

    @Test fun longTrackOverrunsTakeover() = assertEquals(3_946_000L, TakeoverTiming.overrunMs(now + 5_746_000, now + 1_800_000))
    @Test fun endingWithinToleranceIsNotAnOverrun() = assertNull(TakeoverTiming.overrunMs(now + 1_850_000, now + 1_800_000))
    @Test fun shortRemainderStartsOnTime() = assertEquals(TakeoverTiming.Start.OnTime, TakeoverTiming.start(now, now + 45_000, now + 3_600_000))
    @Test fun longTrackDelaysAndShortensTakeover() =
        assertEquals(TakeoverTiming.Start.Delayed(now + 2_400_000, 1_200_000), TakeoverTiming.start(now, now + 2_400_000, now + 3_600_000))
    @Test fun trackOutlastingWindowMeansNeverAirs() =
        assertEquals(TakeoverTiming.Start.NeverAirs(now + 5_746_000), TakeoverTiming.start(now, now + 5_746_000, now + 1_800_000))
}

// ---------------------------------------------------------------- restart ladder

private class DryStation(var health: MutableList<Result<String>> = mutableListOf()) : StationControl {
    val calls = mutableListOf<String>()
    var failNext: Exception? = null
    var online = true
    private fun act(n: String) { calls += n; failNext?.let { failNext = null; throw it } }
    override suspend fun refreshPlaylist() = act("refreshPlaylist")
    override suspend fun resetSubsonicTracker() = act("resetSubsonic")
    override suspend fun setAutoPick(on: Boolean): Boolean? { act("autoPick $on"); return on }
    override suspend fun setAutoLink(on: Boolean): Boolean? { act("autoLink $on"); return on }
    override suspend fun restartMixer() = act("restartMixer")
    override suspend fun stopStream() { act("stopStream"); online = false }
    override suspend fun startStream() { act("startStream"); online = true }
    override suspend fun healthStatus(): String? = if (health.isEmpty()) "on-air" else health.removeAt(0).getOrThrow()
    override suspend fun streamState() = online to "Track"
}

private class DryBridge(val failing: Set<String> = emptySet()) : BridgeControl {
    val calls = mutableListOf<String>()
    override suspend fun restart(container: String): BridgeRestartResult {
        calls += "restart $container"
        val ok = container !in failing
        return BridgeRestartResult(container, ok, 4000.0, BridgeContainer(container, "running", true), "on-air", if (ok) null else "not healthy before timeout")
    }
    override suspend fun restartStack(): BridgeStackResult {
        calls += "stack"
        val steps = mutableListOf<BridgeRestartResult>()
        for (n in listOf("sub-wave-controller", "sub-wave-broadcast", "sub-wave-caddy", "sub-wave-web")) {
            val ok = n !in failing
            steps += BridgeRestartResult(n, ok, 5000.0, error = if (ok) null else "not healthy before timeout")
            if (!ok) return BridgeStackResult(false, steps)
        }
        return BridgeStackResult(true, steps)
    }
}

class RestartLadderTests {
    @Test fun tiersMatchTheSpec() {
        assertEquals(1, LadderStep.RefreshPlaylist.tier); assertEquals(1, LadderStep.AutoPick(false).tier)
        assertEquals(2, LadderStep.RestartMixer.tier); assertEquals(3, LadderStep.StopStream.tier)
        assertEquals(4, LadderStep.RestartController.tier); assertEquals(5, LadderStep.RestartStack.tier)
        assertTrue(LadderStep.StopStream.needsStrongConfirmation); assertFalse(LadderStep.RestartMixer.needsStrongConfirmation)
    }

    @Test fun togglesCallTheRightRoute() = runBlocking {
        val st = DryStation()
        assertEquals("AI picking is off.", LadderStep.AutoPick(false).perform(st, null))
        assertEquals("DJ links are on.", LadderStep.AutoLink(true).perform(st, null))
        assertEquals(listOf("autoPick false", "autoLink true"), st.calls)
    }

    @Test fun restartTreatsStartingAsComingBackThenRecovers() = runBlocking {
        val st = DryStation(mutableListOf(Result.failure(SubWaveError.Starting), Result.success("starting"), Result.success("on-air")))
        val seen = mutableListOf<RecoverySnapshot.Controller>()
        val final = RecoveryWatcher(st, intervalMs = 1).watch(true) { seen += it.controller }
        assertEquals(listOf(RecoverySnapshot.Controller.Starting, RecoverySnapshot.Controller.Starting, RecoverySnapshot.Controller.OnAir), seen)
        assertTrue(final!!.isHealthy)
    }

    @Test fun stopIsNotExpectedToRecover() = runBlocking {
        val st = DryStation()
        LadderStep.StopStream.perform(st, null)
        val final = RecoveryWatcher(st, intervalMs = 1).watch(LadderStep.StopStream.expectsRecovery) {}
        assertEquals(false, final!!.streamOnline)
    }

    @Test fun bridgeTiersNeedTheBridge() = runBlocking {
        try { LadderStep.RestartController.perform(DryStation(), null); fail() } catch (e: BridgeError) { assertEquals(BridgeError.NotConfigured, e) }
    }

    @Test fun bridgeRestartGoesToTheBridgeNotTheStation() = runBlocking {
        val st = DryStation(); val br = DryBridge()
        assertTrue(LadderStep.RestartTTSAdapter.perform(st, br).contains("subwave-tts-adapter restarted"))
        assertEquals(listOf("restart subwave-tts-adapter"), br.calls); assertTrue(st.calls.isEmpty())
    }

    @Test fun stackRestartReportsWhereItStopped() = runBlocking {
        try { LadderStep.RestartStack.perform(DryStation(), DryBridge(setOf("sub-wave-caddy"))); fail() }
        catch (e: BridgeError) { assertTrue(e.message.contains("sub-wave-caddy")) }
    }

    @Test fun pastedTokensAreCleanedUp() {
        assertEquals("abc123", OpsBridgeClient.normalizeToken("  abc123\n"))
        assertNull(OpsBridgeClient.normalizeToken("abc 123"))
        assertNull(OpsBridgeClient.normalizeToken("   "))
    }
}

// ---------------------------------------------------------------- fixtures decode

class FixtureDecodingTests {
    @Test fun liveFeeds() {
        assertNotNull(decode<NowPlayingResponse>("now-playing.json").nowPlaying?.title)
        assertNotNull(decode<StateResponse>("state.json").current)
        assertFalse(decode<SessionResponse>("session.json").messages.isNullOrEmpty())
        assertFalse(decode<ScheduleResponse>("schedule.json").shows.isNullOrEmpty())
        decode<NextChangeResponse>("schedule-next-change.json")
        decode<RequestsResponse>("requests.json"); decode<LikesResponse>("likes.json"); decode<ConnectionsResponse>("listeners-connections.json")
    }

    @Test fun statsAndDebugFeeds() {
        assertNotNull(decode<StatsResponse>("stats.json").llm)
        assertNotNull(decode<AudienceResponse>("audience-1440.json").sessions)
        assertNotNull(decode<DebugResponse>("debug.json").icecast)
        decode<SystemResponse>("system.json"); decode<DoctorSummary>("doctor-summary.json"); decode<DoctorLast>("doctor-last.json")
        decode<BridgeContainersResponse>("bridge-containers.json"); decode<BridgeStackResult>("bridge-stack.json"); decode<BridgeAuditResponse>("bridge-audit.json")
    }

    @Test fun listenerBucketsKeepThePeak() {
        val h = decode<ListenerHistory>("listeners-1440.json")
        val pts = StatsModel.bucketPeaks(h.samples!!, 300)
        assertTrue(pts.isNotEmpty())
        assertEquals(h.samples!!.maxOf { it.count ?: 0 }, pts.maxOf { it.count })
        assertEquals(pts.sortedBy { it.t }, pts)
    }

    @Test fun proxyHopsAreHidden() {
        assertTrue(ListenerDisplay.isProxyHop("172.18.0.5"))
        assertEquals("via proxy", ListenerDisplay.address("172.18.0.5"))
    }

    @Test fun timestampsReadNumbersAndIsoStrings() {
        val a = SubWaveJson.decodeFromString<ListenerHistory.Sample>("""{"t":1800000000000,"count":3}""")
        val b = SubWaveJson.decodeFromString<ListenerHistory.Sample>("""{"t":"2027-01-15T08:00:00.000Z","count":3}""")
        assertEquals(1_800_000_000_000L, a.t!!.epochMs)
        assertEquals(1_800_000_000_000L, b.t!!.epochMs)
        assertEquals(JsonPrimitive(1), JsonPrimitive(1))
    }
}
