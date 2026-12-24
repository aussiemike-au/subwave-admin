package app.equinoxradio.admin.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import kotlinx.coroutines.delay
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToLong

/** Formats times in the station's timezone (from the payload), never the phone's. */
class StationClock(identifier: String?) {
    val zone: ZoneId = identifier?.let { runCatching { ZoneId.of(it) }.getOrNull() } ?: ZoneId.of("Australia/Melbourne")

    fun time(ms: Long?): String = ms?.let { DateTimeFormatter.ofPattern("h:mm a", Locale.getDefault()).withZone(zone).format(Instant.ofEpochMilli(it)).lowercase() } ?: "—"

    /** "Sat 10:35 pm" for anything not from today (station time). */
    fun dayAndTime(ms: Long?): String {
        ms ?: return "—"
        val then = Instant.ofEpochMilli(ms).atZone(zone)
        if (then.toLocalDate() == LocalDate.now(zone)) return time(ms)
        return DateTimeFormatter.ofPattern("EEE h:mm a", Locale.getDefault()).withZone(zone).format(then).replace("AM", "am").replace("PM", "pm")
    }
}

object Durations {
    /** "4:07", or "1:02:33" past an hour. */
    fun clock(seconds: Double?): String {
        if (seconds == null || !seconds.isFinite() || seconds < 0) return "—:—"
        val s = seconds.toLong()
        val h = s / 3600; val m = (s % 3600) / 60; val sec = s % 60
        return if (h > 0) "%d:%02d:%02d".format(h, m, sec) else "%d:%02d".format(m, sec)
    }

    /** "1 h 24 min", "12 min", "45 s". */
    fun short(seconds: Double): String {
        val s = maxOf(0, seconds.roundToLong())
        if (s < 60) return "$s s"
        val m = s / 60
        if (m < 60) return "$m min"
        return if (m % 60 == 0L) "${m / 60} h" else "${m / 60} h ${m % 60} min"
    }

    /** "2:05" counting down to [untilMs]. */
    fun countdown(untilMs: Long, nowMs: Long): String = clock(maxOf(0L, untilMs - nowMs) / 1000.0)
}

/** A ticking "now" for countdowns, every [periodMs]. */
@Composable
fun rememberNow(periodMs: Long = 1000): Long {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(periodMs) {
        while (true) {
            now = System.currentTimeMillis()
            delay(periodMs)
        }
    }
    return now
}

object ListenerDisplay {
    /** A short device/app label parsed from a stream client's user agent. */
    fun device(userAgent: String?): String {
        if (userAgent.isNullOrEmpty()) return "Unknown client"
        val l = userAgent.lowercase()
        val platform = when {
            "iphone" in l -> "iPhone"; "ipad" in l -> "iPad"; "android" in l -> "Android"
            "macintosh" in l || "mac os x" in l -> "Mac"; "windows" in l -> "Windows"; "cros" in l -> "ChromeOS"; "linux" in l -> "Linux"
            else -> null
        }
        val client = when {
            "equinoxcontrol" in l -> "SubWave Admin app"; "subwave" in l || "sub-wave" in l -> "Sub Wave app"
            "applecoremedia" in l -> "Apple audio"; "vlc" in l -> "VLC"; "lavf" in l || "ffmpeg" in l -> "FFmpeg"
            "curl" in l -> "curl"; "edg/" in l -> "Edge"; "firefox" in l -> "Firefox"; "chrome" in l -> "Chrome"; "safari" in l -> "Safari"
            else -> null
        }
        return when {
            client != null && platform != null -> "$client on $platform"
            client != null -> client
            platform != null -> platform
            else -> userAgent.take(40)
        }
    }

    fun address(ip: String?): String = if (ip.isNullOrEmpty()) "—" else if (isProxyHop(ip)) "via proxy" else ip

    fun isProxyHop(ip: String): Boolean {
        val v6 = ip.lowercase()
        if (v6 == "::1" || v6.startsWith("fc") || v6.startsWith("fd") || v6.startsWith("fe80")) return true
        val o = ip.split(".").mapNotNull { it.toIntOrNull() }
        if (o.size != 4) return false
        return o[0] == 10 || o[0] == 127 || (o[0] == 192 && o[1] == 168) || (o[0] == 172 && o[1] in 16..31)
    }
}

/** "🇦🇺" from "AU". */
fun countryFlag(code: String): String =
    code.uppercase().filter { it in 'A'..'Z' }.map { String(Character.toChars(0x1F1E6 + (it - 'A'))) }.joinToString("")
