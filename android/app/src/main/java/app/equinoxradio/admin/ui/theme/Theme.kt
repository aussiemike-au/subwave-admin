package app.equinoxradio.admin.ui.theme

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Station brand, taken from the CSS tokens on equinoxradio.app (same as iOS Theme.swift). */
object Brand {
    val indigoDeep = Color(0xFF120C2E)
    val indigo = Color(0xFF1A1240)
    val indigoRaised = Color(0xFF2A1F5C)
    val violet = Color(0xFF6B3FD4)
    val pink = Color(0xFFEC4AA6)
    val pinkLifted = Color(0xFFF27DBF)
    val amber = Color(0xFFFF8A3D)
    val ink = Color(0xFFFFF3E8)
    val inkSoft = Color(0xFFC9BFE6)
    val muted = Color(0xFF8F85B3)
    val good = Color(0xFF4ADE80)
    val warn = amber
    val bad = Color(0xFFF87171)

    val background = Brush.verticalGradient(listOf(indigoDeep, indigo))
    val ring = Brush.sweepGradient(listOf(violet, pink, amber, pink, violet))
    val accentLine = Brush.horizontalGradient(listOf(pink, amber))
}

private val scheme = darkColorScheme(
    primary = Brand.pink,
    onPrimary = Color.White,
    secondary = Brand.violet,
    tertiary = Brand.amber,
    background = Brand.indigoDeep,
    onBackground = Brand.ink,
    surface = Brand.indigo,
    onSurface = Brand.ink,
    surfaceVariant = Brand.indigoRaised,
    onSurfaceVariant = Brand.inkSoft,
    surfaceContainer = Brand.indigo,
    surfaceContainerHigh = Brand.indigoRaised,
    outline = Brand.indigoRaised,
    error = Brand.bad,
)

@Composable
fun EquinoxTheme(content: @Composable () -> Unit) = MaterialTheme(colorScheme = scheme, content = content)

/** Brand background behind a whole screen. */
fun Modifier.brandScreen() = this.fillMaxSize().background(Brand.background)

/** A rounded panel on the indigo background (iOS `Card`). */
@Composable
fun BrandCard(
    title: String? = null,
    icon: ImageVector? = null,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(
        modifier
            .fillMaxWidth()
            .background(Brand.indigo, RoundedCornerShape(20.dp))
            .border(1.dp, Brand.indigoRaised, RoundedCornerShape(20.dp))
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (title != null) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.semantics { heading() }) {
                if (icon != null) {
                    Icon(icon, null, tint = Brand.inkSoft, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(8.dp))
                }
                Text(title, color = Brand.inkSoft, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
            }
        }
        content()
    }
}

/** A small capsule label, e.g. a track's source. */
@Composable
fun Badge(text: String, icon: ImageVector? = null, tint: Color = Brand.violet) {
    Row(
        Modifier
            .background(tint.copy(alpha = 0.35f), RoundedCornerShape(50))
            .border(1.dp, tint.copy(alpha = 0.8f), RoundedCornerShape(50))
            .padding(horizontal = 8.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, null, tint = Brand.ink, modifier = Modifier.size(12.dp))
            Spacer(Modifier.width(4.dp))
        }
        Text(text, color = Brand.ink, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    }
}

/** A brand-styled empty or placeholder line. */
@Composable
fun QuietText(text: String) = Text(text, color = Brand.muted, fontSize = 15.sp)

/** A coloured result line (✓ or ⚠). */
@Composable
fun ResultLine(ok: Boolean, text: String) {
    Row(verticalAlignment = Alignment.Top) {
        Icon(
            if (ok) Icons.Filled.CheckCircle else Icons.Filled.Warning,
            null, tint = if (ok) Brand.good else Brand.amber, modifier = Modifier.size(18.dp).padding(top = 1.dp),
        )
        Spacer(Modifier.width(6.dp))
        Text(text, color = if (ok) Brand.good else Brand.amber, fontSize = 14.sp)
    }
}

/** Small spaced caps label ("NEXT MIX"). */
@Composable
fun CapsLabel(text: String) = Text(text, color = Brand.muted, fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp)
