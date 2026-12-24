package app.equinoxradio.admin.monitor

import android.app.PendingIntent
import android.content.Intent
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import app.equinoxradio.admin.MainActivity
import app.equinoxradio.admin.services

/**
 * Wraps the Monitor's player in a media session, which gives the stream its
 * notification, lock-screen controls and background playback. A live stream
 * can't resume where it paused, so pause in the notification stops it.
 */
class MonitorService : MediaSessionService() {
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        session = MediaSession.Builder(this, services.monitor.player).setSessionActivity(open).build()
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Swiped away while stopped: don't linger.
        if (session?.player?.playWhenReady != true) stopSelf()
    }

    override fun onDestroy() {
        session?.run { release() }
        session = null
        super.onDestroy()
    }
}
