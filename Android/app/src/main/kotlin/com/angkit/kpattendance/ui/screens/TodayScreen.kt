package com.angkit.kpattendance.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AcUnit
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material.icons.filled.NotificationsOff
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.WbSunny
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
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
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import com.angkit.kpattendance.core.model.AttendanceDay
import com.angkit.kpattendance.core.model.AttendanceStatus
import com.angkit.kpattendance.core.model.DayScheduleMode
import com.angkit.kpattendance.core.util.TimeFormatting
import com.angkit.kpattendance.ui.AttendanceUiState
import com.angkit.kpattendance.ui.components.BarChartPoint
import com.angkit.kpattendance.ui.components.CircularProgressRing
import com.angkit.kpattendance.ui.components.ErrorRetryBanner
import com.angkit.kpattendance.ui.components.FallbackStatusBanner
import com.angkit.kpattendance.ui.components.KpiCard
import com.angkit.kpattendance.ui.components.RulesBottomSheet
import com.angkit.kpattendance.ui.components.WorkHoursBarChart
import com.angkit.kpattendance.ui.theme.KPAttendanceTheme
import com.angkit.kpattendance.ui.theme.KpBlue
import com.angkit.kpattendance.ui.theme.KpCyan
import com.angkit.kpattendance.ui.theme.KpGreen
import com.angkit.kpattendance.ui.theme.KpOrange
import com.angkit.kpattendance.ui.theme.KpRed
import kotlin.math.roundToInt

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TodayScreen(
    state: AttendanceUiState,
    onRefresh: () -> Unit,
    onToggleWinterTimings: (Boolean) -> Unit,
    onSetDayMode: (AttendanceDay, DayScheduleMode) -> Unit,
    onToggleLiveShiftNotification: (Boolean) -> Unit,
    onOpenESProSignIn: () -> Unit
) {
    var showRulesSheet by remember { mutableStateOf(false) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Today") },
                navigationIcon = {
                    IconButton(onClick = { showRulesSheet = true }) {
                        Icon(Icons.Default.Info, contentDescription = "Attendance Rules")
                    }
                },
                actions = {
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
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                if (state.isUsingFallbackData) {
                    FallbackStatusBanner(
                        title = "ESPro Secondary Backup Active",
                        detail = state.fallbackStatusMessage
                            ?: "Showing ESPro backup while KnowledgePro is unavailable.",
                        retryCountdownSeconds = state.retryCountdownSeconds,
                        onRetryKP = onRefresh
                    )
                }

                if (!state.errorMessage.isNullOrEmpty()) {
                    val esproFailed = state.errorMessage.contains("espro", ignoreCase = true)
                    ErrorRetryBanner(
                        error = state.errorMessage,
                        retryCountdownSeconds = state.retryCountdownSeconds,
                        showESProAction = !state.hasESProBackupSession || state.esproNeedsReauthentication || esproFailed,
                        esproNeedsReauth = state.esproNeedsReauthentication || (state.hasESProBackupSession && esproFailed),
                        onRetry = onRefresh,
                        onConnectESPro = onOpenESProSignIn
                    )
                }

                TodayHeroCard(
                    state = state,
                    onToggleWinter = { onToggleWinterTimings(!state.policy.winterTimingsEnabled) },
                    onSetDayMode = onSetDayMode,
                    onToggleLiveShift = {
                        onToggleLiveShiftNotification(!state.liveShiftNotificationEnabled)
                    }
                )

                TodayKpiGrid(state = state)

                RecentWorkdaysCard(state = state)
            }
        }
    }

    if (showRulesSheet) {
        RulesBottomSheet(
            policy = state.policy,
            onToggleWinterTimings = onToggleWinterTimings,
            onDismiss = { showRulesSheet = false }
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TodayHeroCard(
    state: AttendanceUiState,
    onToggleWinter: () -> Unit,
    onSetDayMode: (AttendanceDay, DayScheduleMode) -> Unit,
    onToggleLiveShift: () -> Unit
) {
    val today = state.todayRecord
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(20.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
    ) {
        if (today == null) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Icon(
                    imageVector = Icons.Default.Schedule,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(32.dp)
                )
                Text(
                    text = if (state.isLoading) "Syncing today's attendance…" else "No punch posted for today yet.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            return@Card
        }

        val todayMode = state.modeFor(today)
        val target = state.policy.targetSeconds(today.dateMillis, todayMode)
        val worked = today.workedDurationSeconds(state.nowMillis, state.policy, todayMode)
        val progress = if (target > 0.0) (worked / target).toFloat().coerceIn(0f, 1f) else 1f
        val met = today.meetsTarget(state.policy, todayMode, state.nowMillis)
        val tint = when {
            met -> KpGreen
            today.status == AttendanceStatus.Absent -> KpRed
            else -> KpOrange
        }
        val isSat = state.policy.isSaturday(today.dateMillis)
        val isSun = state.policy.isSunday(today.dateMillis)

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = TimeFormatting.fullDate(today.dateMillis),
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    Text(
                        text = if (isSat) {
                            if (todayMode == DayScheduleMode.FULL_DAY) {
                                "Saturday Full Day • Min ${TimeFormatting.hoursMinutes(target)}"
                            } else {
                                "Saturday • Min ${TimeFormatting.hoursMinutes(target)}"
                            }
                        } else {
                            "${todayMode.shortLabel} • Min ${TimeFormatting.hoursMinutes(target)}"
                        },
                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold)
                    )
                }

                FilterChip(
                    selected = state.policy.winterTimingsEnabled,
                    onClick = onToggleWinter,
                    label = {
                        Text(
                            text = if (state.policy.winterTimingsEnabled) "Winter +1h" else "Regular",
                            style = MaterialTheme.typography.labelMedium
                        )
                    },
                    leadingIcon = {
                        Icon(
                            imageVector = if (state.policy.winterTimingsEnabled) Icons.Default.AcUnit else Icons.Default.WbSunny,
                            contentDescription = null,
                            tint = if (state.policy.winterTimingsEnabled) KpCyan else MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.size(16.dp)
                        )
                    }
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(18.dp)
            ) {
                CircularProgressRing(
                    progress = progress,
                    tint = tint,
                    centerLabel = "${(progress * 100f).roundToInt()}%"
                )

                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (today.inMillis != null) {
                        Text(
                            text = TimeFormatting.hms(worked),
                            style = MaterialTheme.typography.headlineLarge.copy(
                                fontWeight = FontWeight.Bold,
                                fontFamily = FontFamily.Monospace
                            )
                        )

                        val inText = if (today.isClampedToCountingFloor(state.policy, todayMode)) {
                            val eff = today.effectiveCountingStartMillis(state.policy, todayMode)
                            if (eff != null) {
                                "In: ${TimeFormatting.timeOfDay12h(today.inMillis)} (counts ${TimeFormatting.timeOfDay12h(eff)})"
                            } else {
                                "In: ${TimeFormatting.timeOfDay12h(today.inMillis)}"
                            }
                        } else {
                            "In: ${TimeFormatting.timeOfDay12h(today.inMillis)}"
                        }
                        Text(
                            text = inText,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )

                        val outMs = today.outMillis
                        val targetOut = today.targetPunchOutMillis(state.policy, todayMode)
                        if (outMs != null) {
                            Text(
                                text = "Out: ${TimeFormatting.timeOfDay12h(outMs)}",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        } else if (targetOut != null) {
                            val delta = worked - target
                            Text(
                                text = if (delta >= 0.0) {
                                    "Target met (+${TimeFormatting.hoursMinutes(delta)})"
                                } else {
                                    "Target Out: ${TimeFormatting.timeOfDay12h(targetOut)} (${TimeFormatting.hoursMinutes(-delta)} left)"
                                },
                                style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold),
                                color = tint
                            )
                        }
                    } else {
                        Text(
                            text = today.status.label,
                            style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold)
                        )
                    }
                }
            }

            val selectableModes = state.policy.availableModes(today.dateMillis)
            if (selectableModes.isNotEmpty() && today.inMillis != null) {
                SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                    selectableModes.forEachIndexed { index, mode ->
                        SegmentedButton(
                            shape = SegmentedButtonDefaults.itemShape(index = index, count = selectableModes.size),
                            selected = todayMode == mode,
                            onClick = { onSetDayMode(today, mode) },
                            label = {
                                Text(
                                    text = mode.labelFor(today.dateMillis, state.policy),
                                    style = MaterialTheme.typography.labelSmall,
                                    maxLines = 1
                                )
                            }
                        )
                    }
                }
            }

            if (today.status == AttendanceStatus.InProgress && today.inMillis != null) {
                Button(
                    onClick = onToggleLiveShift,
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(12.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (state.liveShiftNotificationEnabled) MaterialTheme.colorScheme.surfaceVariant else KpBlue,
                        contentColor = if (state.liveShiftNotificationEnabled) MaterialTheme.colorScheme.onSurface else androidx.compose.ui.graphics.Color.White
                    )
                ) {
                    Icon(
                        imageVector = if (state.liveShiftNotificationEnabled) {
                            Icons.Default.NotificationsOff
                        } else {
                            Icons.Default.NotificationsActive
                        },
                        contentDescription = null,
                        modifier = Modifier.size(18.dp)
                    )
                    Spacer(Modifier.width(8.dp))
                    Text(
                        text = if (state.liveShiftNotificationEnabled) {
                            "Stop Live Shift Notification"
                        } else {
                            "Start Live Shift Notification"
                        },
                        style = MaterialTheme.typography.labelLarge
                    )
                }
            }
        }
    }
}

@Composable
private fun TodayKpiGrid(state: AttendanceUiState) {
    val stats = state.stats
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        KpiCard(
            title = "Month Worked",
            value = TimeFormatting.hoursMinutes(stats.totalWorkedSeconds),
            subtitle = "${stats.presentDays} Present • ${stats.absentDays} Absent",
            modifier = Modifier.weight(1f)
        )
        KpiCard(
            title = "Target Balance",
            value = TimeFormatting.signedHoursMinutes(stats.netBalanceSeconds),
            subtitle = "${stats.targetMetDays}/${stats.trackedWorkdays} target met",
            valueColor = if (stats.netBalanceSeconds >= 0) KpGreen else KpOrange,
            modifier = Modifier.weight(1f)
        )
    }
}

@Composable
private fun RecentWorkdaysCard(state: AttendanceUiState) {
    val recent = state.activeDays
        .filter { it.inMillis != null }
        .take(7)
        .reversed()
    val points = recent.map { day ->
        val m = state.modeFor(day)
        val hrs = (day.workedDurationSeconds(state.nowMillis, state.policy, m) / 3600.0).toFloat()
        val met = day.meetsTarget(state.policy, m, state.nowMillis)
        BarChartPoint(
            label = TimeFormatting.shortDate(day.dateMillis),
            value = hrs,
            positive = met
        )
    }

    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Text("Recent Workdays", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold))
            if (points.isEmpty()) {
                Text(
                    text = "Pull down to refresh attendance data.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            } else {
                WorkHoursBarChart(points = points)
            }
        }
    }
}

@Preview(showBackground = true)
@Composable
private fun TodayScreenPreview() {
    KPAttendanceTheme {
        TodayScreen(
            state = AttendanceUiState(isLoading = false),
            onRefresh = {},
            onToggleWinterTimings = {},
            onSetDayMode = { _, _ -> },
            onToggleLiveShiftNotification = {},
            onOpenESProSignIn = {}
        )
    }
}
