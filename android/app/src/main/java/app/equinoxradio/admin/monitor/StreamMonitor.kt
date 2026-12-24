package app.equinoxradio.admin.monitor

import android.content.ComponentName
import android.content.Context
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import app.equinoxradio.admin.AppSettings
import app.equinoxradio.admin.BuildConfig
import app.equinoxradio.admin.data.StateResponse
import app.equinoxradio.admin.net.SubWaveClient
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.UUID

/**
 * The Monitor: plays the live stream, keeps playing in the background, and
 * drives the media notification and lock screen (via [MonitorService]).
 *
 * "You're hearing" is not the live edge: every listener sits about
 * `stream.bufferSeconds` (22 s by default) behind `/now-playing`, so the audible
 * track is the one `/state` says was on air that long ago.
 */
class StreamMonitor(private val context: Context, private val client: SubWaveClient, private val settings: AppSettings, private val scope: CoroutineScope) {
    sealed interface Phase {
        data object Stopped : Phase
        data object Connecting : Phase
        data object Playing : Phase
        data class Failed(val message: String) : Phase
    }

    data class Heard(val title: String?, val artist: String?, val album: String?, val subsonicId: String?)

    var phase by mutableStateOf<Phase>(Phase.Stopped); private set
    var heard by mutableStateOf<Heard?>(null); private set
    var lagSeconds by mutableStateOf<Double?>(null); private set
    val isActive: Boolean get() = phase == Phase.Playing || phase == Phase.Connecting

    private var state: StateResponse? = null
    private var mount = "/stream.mp3"
    private var feedJob: Job? = null
    private var controller: MediaController? = null

    /** Created on first use; [MonitorService] wraps it in a media session. */
    val player: ExoPlayer by lazy {
        val http = DefaultHttpDataSource.Factory().setUserAgent(userAgent(context)).setAllowCrossProtocolRedirects(true)
        ExoPlayer.Builder(context)
            .setMediaSourceFactory(DefaultMediaSourceFactory(context).setDataSourceFactory(http))
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), true)
            .setHandleAudioBecomingNoisy(true) // headphones out: stop rather than blast the speaker
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build().apply {
                addListener(object : Player.Listener {
                    override fun onPlaybackStateChanged(s: Int) = sync()
                    override fun onIsPlayingChanged(playing: Boolean) = sync()
                    override fun onPlayerError(error: PlaybackException) {
                        fail(error.localizedMessage ?: "The stream couldn't be played.")
                    }
                })
            }
    }

    /** The stream is served from the site root (`/stream.mp3`), not under `/api`. */
    val streamURL: String
        get() = settings.apiBase.removeSuffix("/api") + "/" + mount.trimStart('/')

    fun toggle() = if (isActive) stop() else play()

    fun play() {
        if (isActive) return
        ensureService()
        // A fresh item every time, so Play always rejoins the live edge.
        player.setMediaItem(mediaItem())
        player.prepare()
        player.play()
        phase = Phase.Connecting
        startFeed()
    }

    fun stop() {
        feedJob?.cancel()
        player.stop()
        player.clearMediaItems()
        phase = Phase.Stopped
    }

    private fun fail(message: String) {
        feedJob?.cancel()
        player.stop()
        phase = Phase.Failed(message)
    }

    private fun sync() {
        if (phase is Phase.Failed || phase == Phase.Stopped && !player.playWhenReady) return
        phase = when {
            player.isPlaying -> Phase.Playing
            player.playWhenReady && player.playbackState != Player.STATE_IDLE -> Phase.Connecting
            player.playbackState == Player.STATE_IDLE || !player.playWhenReady -> { feedJob?.cancel(); Phase.Stopped }
            else -> phase
        }
    }

    /** Binding a controller starts [MonitorService], which then manages the foreground notification. */
    private fun ensureService() {
        if (controller != null) return
        val token = SessionToken(context, ComponentName(context, MonitorService::class.java))
        val future = MediaController.Builder(context, token).buildAsync()
        future.addListener({ controller = runCatching { future.get() }.getOrNull() }, context.mainExecutor)
    }

    private fun mediaItem(): MediaItem {
        val h = heard
        return MediaItem.Builder()
            .setUri(Uri.parse(streamURL))
            .setMediaId("live")
            .setMediaMetadata(
                MediaMetadata.Builder()
                    .setTitle(h?.title ?: "Live stream")
                    .setArtist(h?.artist ?: "Live")
                    .setAlbumTitle(h?.album)
                    .setArtworkUri(settings.coverURL(h?.subsonicId)?.let(Uri::parse))
                    .setIsPlayable(true)
                    .build()
            )
            .build()
    }

    // ------------------------------------------------------------ what's audible

    /** Public routes only, every 10 s; the audible track is re-derived every 2 s. */
    private fun startFeed() {
        feedJob?.cancel()
        feedJob = scope.launch {
            var tick = 0
            while (isActive) {
                if (tick % 5 == 0) refreshFeed() else resolveHeard()
                tick++
                delay(2000)
            }
        }
    }

    private suspend fun refreshFeed() {
        val np = scope.async { runCatching { client.nowPlaying() }.getOrNull() }
        val st = scope.async { runCatching { client.state() }.getOrNull() }
        np.await()?.let { n ->
            lagSeconds = n.stream?.bufferSeconds ?: 22.0
            n.stream?.mount?.let { mount = it }
        }
        st.await()?.let { state = it }
        resolveHeard()
    }

    /** The track that was on air `lagSeconds` ago. */
    private fun resolveHeard() {
        val heardAt = System.currentTimeMillis() - ((lagSeconds ?: 22.0) * 1000).toLong()
        val known = listOfNotNull(state?.current) + (state?.history ?: emptyList())
        val match = known.firstOrNull { item ->
            val start = item.startedAt?.epochMs ?: return@firstOrNull false
            start <= heardAt && (item.endedAt?.let { heardAt < it.epochMs } ?: true)
        }
        val new = match?.let { Heard(it.title, it.artist, it.album, it.subsonicId) }
        if (new == heard) return
        heard = new
        // Metadata-only update: same URI, so playback carries on uninterrupted.
        if (player.mediaItemCount > 0) player.replaceMediaItem(0, mediaItem())
    }

    companion object {
        /** "EquinoxControl/1.0 (monitor; <install id>)", so the listeners list can spot this phone. */
        fun userAgent(context: Context): String {
            val prefs = context.getSharedPreferences("monitor", Context.MODE_PRIVATE)
            val id = prefs.getString("installId", null) ?: UUID.randomUUID().toString().take(8).also { prefs.edit().putString("installId", it).apply() }
            return "EquinoxControl/${BuildConfig.VERSION_NAME} (monitor; $id)"
        }

        /** True for this install's own Monitor connection in the listeners list. */
        fun isOwnConnection(context: Context, userAgent: String?): Boolean =
            userAgent != null && userAgent == userAgent(context)
    }
}
