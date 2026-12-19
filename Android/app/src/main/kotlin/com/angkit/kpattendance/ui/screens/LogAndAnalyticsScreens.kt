package com.angkit.kpattendance.ui.screens

import android.content.Intent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.angkit.kpattendance.core.model.AttendanceDay
import com.angkit.kpattendance.core.model.DayScheduleMode
import com.angkit.kpattendance.core.util.TimeFormatting
import com.angkit.kpattendance.ui.AttendanceUiState
import com.angkit.kpattendance.ui.components.BalanceDeviationBarChart
import com.angkit.kpattendance.ui.components.BarChartPoint
import com.angkit.kpattendance.ui.theme.KPAttendanceTheme
import com.angkit.kpattendance.ui.theme.KpBlue
import com.angkit.kpattendance.ui.theme.KpGreen
import com.angkit.kpattendance.ui.theme.KpOrange
import com.angkit.kpattendance.ui.theme.KpRed
import java.io.File
import java.util.Locale

private val SHORT_MONTHS = listOf(
    "Jan", "Feb", "Mar", "Apr", "May", "Jun",
    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LogScreen(
    state: AttendanceUiState,
    onStepMonth: (Int) -> Unit,
    onRefresh: () -> Unit,
    onSetDayMode: (AttendanceDay, DayScheduleMode) -> Unit,
    onExportCsv: () -> String
) {
    val context = LocalContext.current
    var searchText by remember { mutableStateOf("") }

    val filtered = remember(state.activeDays, searchText) {
        val q = searchText.trim().lowercase(Locale.US)
        if (q.isEmpty()) state.activeDays
        else state.activeDays.filter {
            it.dateString.lowercase(Locale.US).contains(q) ||
                TimeFormatting.fullDate(it.dateMillis).lowercase(Locale.US).contains(q) ||
                it.status.label.lowercase(Locale.US).contains(q)
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Attendance Log") },
                actions = {
                    if (state.activeDays.isNotEmpty()) {
                        IconButton(
                            onClick = {
                                val csv = onExportCsv()
                                runCatching {
                                    val dir = File(context.cacheDir, "exports").apply { mkdirs() }
                                    val mon = SHORT_MONTHS[(state.selectedMonthIndex - 1).coerceIn(0, 11)]
                                    val file = File(dir, "KPAttendance-$mon-${state.selectedYear}.csv")
                                    file.writeText(csv, Charsets.UTF_8)
                                    val uri = FileProvider.getUriForFile(
                                        context,
                                        "${context.packageName}.fileprovider",
                                        file
                                    )
                                    val intent = Intent(Intent.ACTION_SEND).apply {
                                        type = "text/csv"
                                        putExtra(Intent.EXTRA_STREAM, uri)
                                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    }
                                    context.startActivity(Intent.createChooser(intent, "Export Attendance CSV"))
                                }
                            }
                        ) {
                            Icon(Icons.Default.Download, contentDescription = "Export CSV")
                        }
                    }
                    IconButton(onClick = onRefresh, enabled = !state.isLoading) {
                        if (state.isLoading) {
                            CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                        } else {
                            Icon(Icons.Default.Refresh, contentDescription = "Refresh")
                        }
                    }
                }
            )
        }
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = state.isLoading,
            onRefresh = onRefresh,
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
        ) {
            LazyColumn(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                item {
                    Card(
                        shape = RoundedCornerShape(14.dp),
                        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(10.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            FilledTonalIconButton(onClick = { onStepMonth(-1) }) {
                                Icon(Icons.Default.ChevronLeft, contentDescription = "Previous Month")
                            }
                            Text(
                                text = "${SHORT_MONTHS[(state.selectedMonthIndex - 1).coerceIn(0, 11)]} ${state.selectedYear}",
                                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold),
                                modifier = Modifier.weight(1f),
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center
                            )
                            FilledTonalIconButton(onClick = { onStepMonth(1) }) {
                                Icon(Icons.Default.ChevronRight, contentDescription = "Next Month")
                            }
                        }
                    }
                }

                item {
                    OutlinedTextField(
                        value = searchText,
                        onValueChange = { searchText = it },
                        placeholder = { Text("Search date or status") },
                        singleLine = true,
                        leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
                        trailingIcon = {
                            if (searchText.isNotEmpty()) {
                                IconButton(onClick = { searchText = "" }) {
                                    Icon(Icons.Default.Close, contentDescription = "Clear search")
                                }
                            }
                        },
                        shape = RoundedCornerShape(14.dp),
                        modifier = Modifier.fillMaxWidth()
                    )
                }

                items(filtered, key = { it.dateString }) { day ->
                    val mode = state.modeFor(day)
                    val target = state.policy.targetSeconds(day.dateMillis, mode)
                    val worked = day.workedDurationSeconds(state.nowMillis, state.policy, mode)
                    val met = day.meetsTarget(state.policy, mode, state.nowMillis)
                    val isSat = state.policy.isSaturday(day.dateMillis)
                    val selectableModes = state.policy.availableModes(day.dateMillis)
                    var menuExpanded by remember { mutableStateOf(false) }

                    Card(
                        onClick = {
                            if (selectableModes.isNotEmpty()) {
                                menuExpanded = true
                            }
                        },
                        enabled = selectableModes.isNotEmpty(),
                        shape = RoundedCornerShape(12.dp),
                        colors = CardDefaults.cardColors(
                            containerColor = MaterialTheme.colorScheme.surface,
                            disabledContainerColor = MaterialTheme.colorScheme.surface
                        )
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(start = 14.dp, end = 6.dp, top = 12.dp, bottom = 12.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                                ) {
                                    Text(
                                        text = TimeFormatting.shortDate(day.dateMillis),
                                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold)
                                    )
                                    if (isSat) {
                                        val isFull = mode == DayScheduleMode.FULL_DAY
                                        Surface(
                                            shape = RoundedCornerShape(50),
                                            color = if (isFull) {
                                                KpBlue.copy(alpha = 0.14f)
                                            } else {
                                                MaterialTheme.colorScheme.surfaceVariant
                                            }
                                        ) {
                                            Text(
                                                text = if (isFull) {
                                                    "Full ${TimeFormatting.compactHoursMinutes(state.policy.weekdayTargetSeconds)}"
                                                } else {
                                                    "Sat ${TimeFormatting.compactHoursMinutes(state.policy.saturdayTargetSeconds)}"
                                                },
                                                style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.SemiBold),
                                                color = if (isFull) KpBlue else MaterialTheme.colorScheme.onSurfaceVariant,
                                                modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp)
                                            )
                                        }
                                    } else if (mode != DayScheduleMode.STANDARD) {
                                        Surface(
                                            shape = RoundedCornerShape(50),
                                            color = KpBlue.copy(alpha = 0.14f)
                                        ) {
                                            Text(
                                                text = mode.shortLabel,
                                                style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.SemiBold),
                                                color = KpBlue,
                                                modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp)
                                            )
                                        }
                                    }
                                }
                                val sub = if (day.inMillis != null) {
                                    val outStr = day.outMillis?.let { TimeFormatting.timeOfDay12h(it) } ?: "Active"
                                    "${TimeFormatting.timeOfDay12h(day.inMillis)} → $outStr"
                                } else {
                                    day.status.label
                                }
                                Text(
                                    text = sub,
                                    style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }

                            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                if (day.inMillis != null) {
                                    Text(
                                        text = TimeFormatting.hms(worked),
                                        style = MaterialTheme.typography.titleSmall.copy(
                                            fontWeight = FontWeight.Bold,
                                            fontFamily = FontFamily.Monospace
                                        ),
                                        color = if (met) KpGreen else KpOrange
                                    )
                                }
                                if (target > 0.0) {
                                    Text(
                                        text = "Min ${TimeFormatting.hoursMinutes(target)}",
                                        style = MaterialTheme.typography.labelSmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                }
                            }

                            if (selectableModes.isNotEmpty()) {
                                Box {
                                    IconButton(onClick = { menuExpanded = true }) {
                                        Icon(
                                            imageVector = Icons.Default.MoreVert,
                                            contentDescription = "Day schedule options",
                                            tint = MaterialTheme.colorScheme.onSurfaceVariant
                                        )
                                    }
                                    DropdownMenu(
                                        expanded = menuExpanded,
                                        onDismissRequest = { menuExpanded = false }
                                    ) {
                                        selectableModes.forEach { m ->
                                            val labelText = if (isSat) {
                                                if (m == DayScheduleMode.FULL_DAY) {
                                                    "Convert to Full Day (${TimeFormatting.compactHoursMinutes(state.policy.weekdayTargetSeconds)})"
                                                } else {
                                                    "Saturday Default (${TimeFormatting.compactHoursMinutes(state.policy.saturdayTargetSeconds)})"
                                                }
                                            } else {
                                                m.labelFor(day.dateMillis, state.policy)
                                            }
                                            DropdownMenuItem(
                                                text = { Text(labelText) },
                                                trailingIcon = if (m == mode) {
                                                    {
                                                        Icon(
                                                            imageVector = Icons.Default.Check,
                                                            contentDescription = null,
                                                            tint = KpBlue
                                                        )
                                                    }
                                                } else null,
                                                onClick = {
                                                    menuExpanded = false
                                                    onSetDayMode(day, m)
                                                }
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                item { Spacer(Modifier.height(16.dp)) }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AnalyticsScreen(state: AttendanceUiState) {
    val punchedDays = state.activeDays.filter { it.inMillis != null }.sortedBy { it.dateMillis }
    val stats = state.stats

    Scaffold(
        topBar = {
            TopAppBar(title = { Text("Analytics") })
        }
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Card(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(16.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Text("Monthly Summary", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold))
                    Text(
                        text = "Total Worked: ${TimeFormatting.hoursMinutes(stats.totalWorkedSeconds)}",
                        style = MaterialTheme.typography.bodyLarge
                    )
                    Text(
                        text = "Target Balance: ${TimeFormatting.signedHoursMinutes(stats.netBalanceSeconds)}",
                        style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.SemiBold),
                        color = if (stats.netBalanceSeconds >= 0) KpGreen else KpRed
                    )
                    Text(
                        text = "${stats.presentDays} Present • ${stats.absentDays} Absent • ${stats.holidaysAndSundays} Off",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    stats.averageDailyWorkedSeconds?.let { avg ->
                        Text(
                            text = "Daily Average Worked: ${TimeFormatting.hoursMinutes(avg)}",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
            }

            Card(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(16.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Text(
                        text = "Daily Balance (+/- Target)",
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold)
                    )
                    if (punchedDays.isEmpty()) {
                        Text(
                            text = "No punched days to chart for this month.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    } else {
                        val pts = punchedDays.map { day ->
                            val deltaH = ((day.deltaSeconds(state.policy, state.modeFor(day), state.nowMillis) ?: 0.0) / 3600.0).toFloat()
                            BarChartPoint(
                                label = TimeFormatting.shortDate(day.dateMillis),
                                value = deltaH,
                                positive = deltaH >= 0f
                            )
                        }
                        BalanceDeviationBarChart(points = pts)
                    }
                }
            }
        }
    }
}

@Preview(showBackground = true)
@Composable
private fun AnalyticsPreview() {
    KPAttendanceTheme {
        AnalyticsScreen(state = AttendanceUiState())
    }
}
