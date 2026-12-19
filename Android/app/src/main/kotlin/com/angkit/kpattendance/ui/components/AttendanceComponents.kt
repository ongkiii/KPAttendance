package com.angkit.kpattendance.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccountTree
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.angkit.kpattendance.core.model.SchedulePolicy
import com.angkit.kpattendance.core.util.TimeFormatting
import com.angkit.kpattendance.ui.theme.KpBlue
import com.angkit.kpattendance.ui.theme.KpGreen
import com.angkit.kpattendance.ui.theme.KpOrange
import com.angkit.kpattendance.ui.theme.KpRed
import kotlin.math.abs

@Composable
fun CircularProgressRing(
    progress: Float,
    tint: Color,
    centerLabel: String,
    centerSubLabel: String? = null,
    size: Dp = 88.dp,
    strokeWidth: Dp = 10.dp
) {
    val trackColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f)
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier.size(size)
    ) {
        Canvas(modifier = Modifier.size(size)) {
            val strokePx = strokeWidth.toPx()
            drawArc(
                color = trackColor,
                startAngle = -90f,
                sweepAngle = 360f,
                useCenter = false,
                style = Stroke(width = strokePx, cap = StrokeCap.Round)
            )
            drawArc(
                color = tint,
                startAngle = -90f,
                sweepAngle = 360f * progress.coerceIn(0f, 1f),
                useCenter = false,
                style = Stroke(width = strokePx, cap = StrokeCap.Round)
            )
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                text = centerLabel,
                style = MaterialTheme.typography.titleMedium.copy(
                    fontWeight = FontWeight.Bold,
                    fontFamily = FontFamily.Monospace
                )
            )
            if (centerSubLabel != null) {
                Text(
                    text = centerSubLabel,
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

@Composable
fun KpiCard(
    title: String,
    value: String,
    subtitle: String,
    modifier: Modifier = Modifier,
    valueColor: Color = MaterialTheme.colorScheme.onSurface
) {
    Card(
        modifier = modifier,
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            Text(
                text = title,
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Text(
                text = value,
                style = MaterialTheme.typography.titleLarge.copy(
                    fontWeight = FontWeight.Bold,
                    fontFamily = FontFamily.Monospace
                ),
                color = valueColor,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                text = subtitle,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

@Composable
fun FallbackStatusBanner(
    title: String,
    detail: String,
    retryCountdownSeconds: Int?,
    onRetryKP: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(KpBlue.copy(alpha = 0.12f), RoundedCornerShape(12.dp))
            .padding(12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(
            imageVector = Icons.Default.AccountTree,
            contentDescription = null,
            tint = KpBlue,
            modifier = Modifier.size(20.dp)
        )
        Spacer(Modifier.width(10.dp))
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold))
            Text(
                text = detail,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            if (retryCountdownSeconds != null) {
                Text(
                    text = if (retryCountdownSeconds > 0) "Retrying KP in ${retryCountdownSeconds}s…" else "Retrying KP now…",
                    style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace),
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
        Spacer(Modifier.width(8.dp))
        OutlinedButton(
            onClick = onRetryKP,
            contentPadding = ButtonDefaults.ContentPadding
        ) {
            Text("Retry KP", style = MaterialTheme.typography.labelMedium)
        }
    }
}

@Composable
fun ErrorRetryBanner(
    error: String,
    retryCountdownSeconds: Int?,
    showESProAction: Boolean,
    esproNeedsReauth: Boolean,
    onRetry: () -> Unit,
    onConnectESPro: () -> Unit
) {
    val accent = if (retryCountdownSeconds != null) KpOrange else KpRed
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(accent.copy(alpha = 0.12f), RoundedCornerShape(12.dp))
            .padding(12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(
            imageVector = if (retryCountdownSeconds != null) Icons.Default.Refresh else Icons.Default.Warning,
            contentDescription = null,
            tint = accent,
            modifier = Modifier.size(20.dp)
        )
        Spacer(Modifier.width(10.dp))
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(error, style = MaterialTheme.typography.bodySmall)
            if (retryCountdownSeconds != null) {
                Text(
                    text = if (retryCountdownSeconds > 0) "Retrying automatically in ${retryCountdownSeconds}s…" else "Retrying now…",
                    style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace),
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            if (showESProAction) {
                TextButton(
                    onClick = onConnectESPro,
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(0.dp)
                ) {
                    Text(
                        text = if (esproNeedsReauth) "Reconnect ESPro Backup" else "Connect ESPro Backup",
                        style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold)
                    )
                }
            }
        }
        Spacer(Modifier.width(8.dp))
        OutlinedButton(onClick = onRetry) {
            Text(if (retryCountdownSeconds != null) "Now" else "Retry")
        }
    }
}

data class BarChartPoint(
    val label: String,
    val value: Float,
    val positive: Boolean
)

@Composable
fun WorkHoursBarChart(
    points: List<BarChartPoint>,
    modifier: Modifier = Modifier
) {
    if (points.isEmpty()) return
    val maxVal = (points.maxOfOrNull { it.value } ?: 1f).coerceAtLeast(1f)
    Column(modifier = modifier.fillMaxWidth()) {
        Canvas(
            modifier = Modifier
                .fillMaxWidth()
                .height(145.dp)
        ) {
            val n = points.size
            val gap = 10.dp.toPx()
            val barWidth = ((size.width - gap * (n - 1)) / n.coerceAtLeast(1)).coerceAtLeast(8f)
            points.forEachIndexed { idx, pt ->
                val x = idx * (barWidth + gap)
                val barH = ((pt.value / maxVal).coerceIn(0f, 1f)) * (size.height - 8.dp.toPx())
                drawRoundRect(
                    color = if (pt.positive) KpGreen else KpOrange,
                    topLeft = Offset(x, size.height - barH),
                    size = Size(barWidth, barH),
                    cornerRadius = CornerRadius(6.dp.toPx(), 6.dp.toPx())
                )
            }
        }
        Spacer(Modifier.height(6.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            points.forEach { pt ->
                Text(
                    text = pt.label.substringAfter(", ").take(6),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1
                )
            }
        }
    }
}

@Composable
fun BalanceDeviationBarChart(
    points: List<BarChartPoint>,
    modifier: Modifier = Modifier
) {
    if (points.isEmpty()) return
    val maxAbs = (points.maxOfOrNull { abs(it.value) } ?: 1f).coerceAtLeast(0.5f)
    val zeroLineColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.25f)
    Canvas(
        modifier = modifier
            .fillMaxWidth()
            .height(190.dp)
    ) {
        val midY = size.height / 2f
        drawLine(
            color = zeroLineColor,
            start = Offset(0f, midY),
            end = Offset(size.width, midY),
            strokeWidth = 1.5.dp.toPx()
        )
        val n = points.size
        val gap = 4.dp.toPx()
        val barWidth = ((size.width - gap * (n - 1)) / n.coerceAtLeast(1)).coerceAtLeast(4f)
        val maxHalfH = (size.height / 2f) - 8.dp.toPx()
        points.forEachIndexed { idx, pt ->
            val x = idx * (barWidth + gap)
            val h = ((abs(pt.value) / maxAbs).coerceIn(0f, 1f)) * maxHalfH
            val top = if (pt.value >= 0f) midY - h else midY
            drawRoundRect(
                color = if (pt.value >= 0f) KpGreen else KpRed,
                topLeft = Offset(x, top),
                size = Size(barWidth, maxOf(2f, h)),
                cornerRadius = CornerRadius(3.dp.toPx(), 3.dp.toPx())
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RulesBottomSheet(
    policy: SchedulePolicy,
    onToggleWinterTimings: (Boolean) -> Unit,
    onDismiss: () -> Unit
) {
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text("Attendance Rules", style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold))
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Text("Winter Timings (+1 hr • Christ NCR only)", style = MaterialTheme.typography.bodyLarge)
                Switch(checked = policy.winterTimingsEnabled, onCheckedChange = onToggleWinterTimings)
            }
            Text("Weekday (Mon–Fri)", style = MaterialTheme.typography.labelLarge, color = KpBlue)
            Text(
                "• Full Day: ${TimeFormatting.hms(policy.weekdayTargetSeconds)} hours. Sign-In: ${policy.morningStartDisplay} – ${policy.morningCutoffDisplay}, Out: ${policy.fullDayOutWindowDisplay}.",
                style = MaterialTheme.typography.bodyMedium
            )
            Text(
                "• Forenoon Half-Day: ${TimeFormatting.hms(policy.halfDayTargetSeconds)} hours from ${policy.morningStartDisplay}.",
                style = MaterialTheme.typography.bodyMedium
            )
            Text(
                "• Afternoon Half-Day: ${TimeFormatting.hms(policy.halfDayTargetSeconds)} hours starting ${policy.afternoonStartDisplay}.",
                style = MaterialTheme.typography.bodyMedium
            )
            Text("Saturday", style = MaterialTheme.typography.labelLarge, color = KpBlue)
            Text(
                "• Half-day forenoon: ${TimeFormatting.hms(policy.saturdayTargetSeconds)} hours, sign-in ${policy.morningStartDisplay} – ${policy.morningCutoffDisplay} (or switch to Full Day in Logs).",
                style = MaterialTheme.typography.bodyMedium
            )
        }
    }
}
