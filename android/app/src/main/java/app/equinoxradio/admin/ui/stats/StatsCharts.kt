package app.equinoxradio.admin.ui.stats

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.equinoxradio.admin.data.AudienceResponse
import app.equinoxradio.admin.ui.theme.Brand
import app.equinoxradio.admin.ui.theme.StationClock
import java.text.NumberFormat
import kotlin.math.abs

// Chart pieces for the Stats tab. One data hue (Brand.pink), hairline grids one
// step off the surface, text in ink tokens, status colours only where they mean
// good/warning/bad.

private val fmt: NumberFormat = NumberFormat.getIntegerInstance()
fun Int.grouped(): String = fmt.format(this)

@Composable
fun StatTile(label: String, value: String, modifier: Modifier = Modifier, note: String? = null) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(label, color = Brand.muted, fontSize = 12.sp)
        Text(value, color = Brand.ink, fontSize = 22.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
        note?.let { Text(it, color = Brand.inkSoft, fontSize = 11.sp, maxLines = 2) }
    }
}

data class BarRow(val label: String, val value: Int)

/** Ranked horizontal bars with the value at each bar's tip. Past `limit` rows the tail folds into "Other". */
@Composable
fun RankedBars(rows: List<BarRow>, limit: Int = 8) {
    val sorted = rows.sortedByDescending { it.value }
    val shown = if (sorted.size > limit) sorted.take(limit - 1) + BarRow("Other", sorted.drop(limit - 1).sumOf { it.value }) else sorted
    if (shown.isEmpty()) return
    val top = maxOf(shown.maxOf { it.value }, 1)
    val allEqual = shown.map { it.value }.toSet().size <= 1 && shown.size > 1
    Column(verticalArrangement = Arrangement.spacedBy(if (allEqual) 6.dp else 10.dp)) {
        shown.forEach { row ->
            if (allEqual) {
                // Equal values: bars would all be the same length and say nothing.
                Row { Text(row.label, color = Brand.inkSoft, fontSize = 13.sp, maxLines = 1, modifier = Modifier.weight(1f)); Text(row.value.grouped(), color = Brand.ink, fontSize = 12.sp) }
            } else Column(Modifier.semantics { contentDescription = "${row.label}: ${row.value}" }, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(row.label, color = Brand.inkSoft, fontSize = 13.sp, maxLines = 1)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(maxOf(row.value.toFloat() / top, 0.005f)).height(14.dp).background(Brand.pink, RoundedCornerShape(topEnd = 4.dp, bottomEnd = 4.dp)))
                    if (row.value < top) Spacer(Modifier.weight(1f - row.value.toFloat() / top))
                    Spacer(Modifier.width(6.dp))
                    Text(row.value.grouped(), color = Brand.ink, fontSize = 12.sp, modifier = Modifier.widthIn(min = 38.dp))
                }
            }
        }
    }
}

enum class MeterLevel { Ok, Warning, Danger }

/** A ratio against a limit: the fill carries severity, the track is a quieter step. */
@Composable
fun Meter(label: String, valueText: String, fraction: Double, level: MeterLevel) {
    val tint = when (level) { MeterLevel.Ok -> Brand.pink; MeterLevel.Warning -> Brand.amber; MeterLevel.Danger -> Brand.bad }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(label, color = Brand.inkSoft, fontSize = 13.sp, modifier = Modifier.weight(1f))
            if (level != MeterLevel.Ok) Icon(if (level == MeterLevel.Danger) Icons.Filled.Error else Icons.Filled.Warning, null, tint = tint, modifier = Modifier.size(16.dp))
            Text(" $valueText", color = Brand.ink, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
        Box(Modifier.fillMaxWidth().height(6.dp).background(tint.copy(alpha = 0.18f), RoundedCornerShape(50))) {
            Box(Modifier.fillMaxWidth(fraction.coerceIn(0.0, 1.0).toFloat()).fillMaxHeight().background(tint, RoundedCornerShape(50)))
        }
    }
}

/** The table twin for a chart, behind a disclosure. */
@Composable
fun DataTable(rows: List<Pair<String, String>>) {
    var open by remember { mutableStateOf(false) }
    TextButton(onClick = { open = !open }, contentPadding = PaddingValues(0.dp)) {
        Text("Show as table", color = Brand.inkSoft, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        Icon(if (open) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore, null, tint = Brand.inkSoft, modifier = Modifier.size(16.dp))
    }
    if (open) Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        rows.forEach { (a, b) -> Row { Text(a, color = Brand.inkSoft, fontSize = 12.sp, modifier = Modifier.weight(1f)); Text(b, color = Brand.ink, fontSize = 12.sp) } }
    }
}

/** Listener count over time: a 2 dp step line with a 10% wash, a drag readout, and the peak labelled. */
@Composable
fun ListenerChart(points: List<StatsModel.ListenerPoint>, peak: StatsModel.ListenerPoint?, clock: StationClock, spansDays: Boolean) {
    val measurer = rememberTextMeasurer()
    var selectedX by remember(points) { mutableStateOf<Float?>(null) }
    val yTop = maxOf((peak?.count ?: 0) + 1, 2)
    fun label(t: Long) = if (spansDays) clock.dayAndTime(t) else clock.time(t)

    Canvas(
        Modifier.fillMaxWidth().height(210.dp)
            .semantics { contentDescription = "Listeners over time" }
            .pointerInput(points) {
                detectDragGestures(onDragEnd = { selectedX = null }, onDragCancel = { selectedX = null }, onDragStart = { selectedX = it.x }) { change, _ -> selectedX = change.position.x }
            }
            .pointerInput(points) { detectTapGestures(onPress = { selectedX = it.x; tryAwaitRelease(); selectedX = null }) },
    ) {
        if (points.isEmpty()) return@Canvas
        val left = 34.dp.toPx(); val top = 26.dp.toPx(); val bottom = size.height - 22.dp.toPx(); val right = size.width - 4.dp.toPx()
        val t0 = points.first().t; val t1 = maxOf(points.last().t, t0 + 1)
        fun x(t: Long) = left + (right - left) * ((t - t0).toFloat() / (t1 - t0))
        fun y(c: Int) = bottom - (bottom - top) * (c.toFloat() / yTop)
        val small = TextStyle(color = Brand.muted, fontSize = 10.sp)

        // Grid + y labels.
        val step = maxOf(1, yTop / 4)
        var v = 0
        while (v <= yTop) {
            drawLine(Brand.indigoRaised, Offset(left, y(v)), Offset(right, y(v)), 1f)
            drawText(measurer, "$v", Offset(0f, y(v) - 7.dp.toPx()), small)
            v += step
        }
        // X labels: about four, skipping any too close to the right edge.
        for (i in 0 until 4) {
            val t = t0 + (t1 - t0) * i / 4
            drawText(measurer, label(t), Offset(x(t), bottom + 4.dp.toPx()), small)
        }

        // Step line and wash.
        val line = Path(); val wash = Path()
        points.forEachIndexed { i, p ->
            if (i == 0) { line.moveTo(x(p.t), y(p.count)); wash.moveTo(x(p.t), bottom); wash.lineTo(x(p.t), y(p.count)) }
            else { val prev = points[i - 1]; line.lineTo(x(p.t), y(prev.count)); line.lineTo(x(p.t), y(p.count)); wash.lineTo(x(p.t), y(prev.count)); wash.lineTo(x(p.t), y(p.count)) }
        }
        wash.lineTo(x(points.last().t), bottom); wash.close()
        drawPath(wash, Brand.pink.copy(alpha = 0.10f))
        drawPath(line, Brand.pink, style = Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))

        val sel = selectedX?.let { sx -> points.minByOrNull { abs(x(it.t) - sx) } }
        if (sel != null) {
            drawLine(Brand.muted, Offset(x(sel.t), top), Offset(x(sel.t), bottom), 1f)
            drawCircle(Brand.pink, 5.dp.toPx(), Offset(x(sel.t), y(sel.count)))
            bubble(measurer, "${sel.count} · ${label(sel.t)}", x(sel.t), 0f, size.width)
        } else if (peak != null && peak.count > 0) {
            drawCircle(Brand.pink, 5.dp.toPx(), Offset(x(peak.t), y(peak.count)))
            bubble(measurer, "Peak ${peak.count} · ${label(peak.t)}", x(peak.t), 0f, size.width)
        }
    }
}

private fun androidx.compose.ui.graphics.drawscope.DrawScope.bubble(m: TextMeasurer, text: String, cx: Float, y: Float, width: Float) {
    val layout = m.measure(text, TextStyle(color = Brand.ink, fontSize = 11.sp, fontWeight = FontWeight.SemiBold))
    val pad = 4.dp.toPx()
    val w = layout.size.width + pad * 2
    val left = (cx - w / 2).coerceIn(0f, width - w)
    drawRoundRect(Brand.indigoRaised, Offset(left, y), Size(w, layout.size.height + pad * 2), CornerRadius(8.dp.toPx()))
    drawText(layout, topLeft = Offset(left + pad, y + pad))
}

/** Sessions per UTC day: columns with rounded tops, the busiest (or tapped) day labelled. */
@Composable
fun SessionsByDayChart(days: List<AudienceResponse.Day>) {
    val rows = days.mapNotNull { d -> d.date?.let { it to (d.sessions ?: 0) } }
    if (rows.isEmpty()) return
    val measurer = rememberTextMeasurer()
    var selected by remember(days) { mutableStateOf<Int?>(null) }
    val busiest = rows.indices.maxByOrNull { rows[it].second }
    fun short(iso: String) = iso.split('-').let { p -> if (p.size == 3) "${p[2].toInt()}/${p[1].toInt()}" else iso }
    Canvas(
        Modifier.fillMaxWidth().height(170.dp).pointerInput(days) {
            detectTapGestures { o ->
                val left = 30.dp.toPx(); val slot = (size.width - left) / rows.size
                selected = ((o.x - left) / slot).toInt().takeIf { it in rows.indices }
            }
        },
    ) {
        val left = 30.dp.toPx(); val top = 18.dp.toPx(); val bottom = size.height - 18.dp.toPx()
        val maxV = maxOf(rows.maxOf { it.second }, 1)
        val small = TextStyle(color = Brand.muted, fontSize = 10.sp)
        for (i in 0..3) {
            val v = maxV * i / 3; val yy = bottom - (bottom - top) * v / maxV
            drawLine(Brand.indigoRaised, Offset(left, yy), Offset(size.width, yy), 1f)
            drawText(measurer, "$v", Offset(0f, yy - 7.dp.toPx()), small)
        }
        val slot = (size.width - left) / rows.size
        val barW = minOf(slot * 0.6f, 24.dp.toPx())
        val labelStep = maxOf(1, rows.size / 4)
        rows.forEachIndexed { i, (_, n) ->
            val cx = left + slot * (i + 0.5f)
            val h = (bottom - top) * n / maxV
            drawRoundRect(if (i == selected) Brand.pinkLifted else Brand.pink, Offset(cx - barW / 2, bottom - h), Size(barW, h + 4.dp.toPx()), CornerRadius(4.dp.toPx()))
            if (i == selected || (selected == null && i == busiest)) {
                val l = measurer.measure("$n", TextStyle(color = Brand.ink, fontSize = 10.sp, fontWeight = FontWeight.SemiBold))
                drawText(l, topLeft = Offset(cx - l.size.width / 2, bottom - h - l.size.height - 2))
            }
        }
        // Cover the bar bottoms' rounding below the baseline.
        drawRect(Brand.indigo, Offset(left, bottom), Size(size.width - left, 4.dp.toPx()))
        rows.indices.filter { (it + labelStep / 2) % labelStep == 0 }.forEach { i ->
            val cx = left + slot * (i + 0.5f)
            val l = measurer.measure(short(rows[i].first), small)
            drawText(l, topLeft = Offset(cx - l.size.width / 2, bottom + 4.dp.toPx()))
        }
    }
}
