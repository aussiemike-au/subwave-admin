package app.equinoxradio.admin.ui

import android.content.Context
import android.net.ConnectivityManager
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.equinoxradio.admin.ui.theme.Brand
import coil3.compose.SubcomposeAsyncImage

/** Album art from `/cover/<id>`, with a note placeholder. */
@Composable
fun CoverArt(url: String?, size: Dp) {
    val shape = RoundedCornerShape(if (size > 60.dp) 14.dp else 8.dp)
    Box(Modifier.size(size).clip(shape).background(Brand.indigoRaised), contentAlignment = Alignment.Center) {
        if (url != null) SubcomposeAsyncImage(
            model = url, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.size(size),
            error = { NotePlaceholder(size) }, loading = { NotePlaceholder(size) },
        ) else NotePlaceholder(size)
    }
}

@Composable
private fun NotePlaceholder(size: Dp) =
    Box(Modifier.size(size), contentAlignment = Alignment.Center) { Icon(Icons.Filled.MusicNote, null, tint = Brand.muted, modifier = Modifier.size(size / 2.5f)) }

/** A persona's avatar, or their initial. */
@Composable
fun PersonaAvatar(url: String?, name: String?, size: Dp) {
    Box(Modifier.size(size).clip(CircleShape).background(Brand.violet), contentAlignment = Alignment.Center) {
        val initial: @Composable () -> Unit = { Text(name?.take(1)?.uppercase() ?: "?", color = Brand.ink, fontWeight = FontWeight.Bold, fontSize = (size.value * 0.4f).sp) }
        if (url != null) SubcomposeAsyncImage(model = url, contentDescription = name, contentScale = ContentScale.Crop, modifier = Modifier.size(size), error = { initial() }, loading = { initial() })
        else initial()
    }
}

/** Mobile data or a metered hotspot: `/debug` (~1.2 MB a call) stays off unless allowed. */
fun isMetered(context: Context): Boolean =
    (context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager).isActiveNetworkMetered

/**
 * How the current track's length interacts with a takeover's window. A takeover
 * only goes on air (and only gives way) at a track boundary.
 */
object TakeoverTiming {
    /** The server's own tolerance (BOUNDARY_TOLERANCE_SEC). */
    const val TOLERANCE_MS = 60_000L

    /** For a live takeover: how long the show runs past its end, if more than the tolerance. */
    fun overrunMs(trackEndsAt: Long, takeoverEndsAt: Long): Long? = (trackEndsAt - takeoverEndsAt).takeIf { it > TOLERANCE_MS }

    sealed interface Start {
        data object OnTime : Start
        data class Delayed(val startsAt: Long, val airtimeMs: Long) : Start
        data class NeverAirs(val trackEndsAt: Long) : Start
    }

    fun start(now: Long = System.currentTimeMillis(), trackEndsAt: Long, expiresAt: Long): Start {
        if (trackEndsAt - now <= TOLERANCE_MS) return Start.OnTime
        val airtime = expiresAt - trackEndsAt
        return if (airtime > TOLERANCE_MS) Start.Delayed(trackEndsAt, airtime) else Start.NeverAirs(trackEndsAt)
    }
}
