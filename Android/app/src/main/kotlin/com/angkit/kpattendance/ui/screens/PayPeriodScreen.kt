package com.angkit.kpattendance.ui.screens

import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.EventBusy
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import com.angkit.kpattendance.core.model.AttendanceStatus
import com.angkit.kpattendance.core.payperiod.HolidayCatalog
import com.angkit.kpattendance.core.payperiod.HolidayKind
import com.angkit.kpattendance.core.payperiod.PayPeriodCyclePresets
import com.angkit.kpattendance.core.payperiod.PayPeriodDayClassification
import com.angkit.kpattendance.core.payperiod.PayPeriodDaySummary
import com.angkit.kpattendance.core.payperiod.PayPeriodEvaluation
import com.angkit.kpattendance.core.payperiod.PayPeriodIdentifier
import com.angkit.kpattendance.core.payperiod.PlannedDayOverride
import com.angkit.kpattendance.core.util.IstTime
import com.angkit.kpattendance.core.util.TimeFormatting
import com.angkit.kpattendance.ui.AttendanceUiState
import com.angkit.kpattendance.ui.components.CircularProgressRing
import com.angkit.kpattendance.ui.components.ErrorRetryBanner
import com.angkit.kpattendance.ui.components.FallbackStatusBanner
import com.angkit.kpattendance.ui.theme.KPAttendanceTheme
import com.angkit.kpattendance.ui.theme.KpBlue
import com.angkit.kpattendance.ui.theme.KpGreen
import com.angkit.kpattendance.ui.theme.KpIndigo
import com.angkit.kpattendance.ui.theme.KpOrange
import com.angkit.kpattendance.ui.theme.KpRed
import java.time.DayOfWeek
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.round

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PayPeriodScreen(
    state: AttendanceUiState,
    hasCachedBothPeriodMonths: Boolean,
    onStepPeriod: (Int) -> Unit,
    onJumpToCurrentPeriod: () -> Unit = {},
    onSetCycleStartDay: (Int) -> Unit = {},
    onSyncPeriod: () -> Unit,
    onSetPlannedOverride: (String, PlannedDayOverride) -> Unit,
    onClearPlannedLeaves: () -> Unit,
    onToggleThirdSaturdayWorking: (String) -> Unit,
    onToggleSaturdayFullDay: (String) -> Unit,
    onToggleHalfDayCredit: (String) -> Unit,
    onToggleHoliday: (String) -> Unit,
    onAddCustomHoliday: (Long, String) -> Unit,
    onRemoveCustomHoliday: (String) -> Unit,
    onOpenESProSignIn: () -> Unit
) {
    var simFullLeaves by remember { mutableIntStateOf(0) }
    var simHalfLeaves by remember { mutableIntStateOf(0) }
    var showHolidaysSheet by remember { mutableStateOf(false) }
    var showCycleMenu by remember { mutableStateOf(false) }

    LaunchedEffect(state.selectedPeriod) {
        if (!hasCachedBothPeriodMonths) {
            onSyncPeriod()
        }
    }

    val eval = state.payPeriodEvaluation
    val extraSim = simFullLeaves.toDouble() + simHalfLeaves * eval.halfDayLeaveUnitWeight
    val projectedEarned = maxOf(0.0, eval.projectedEarnedWeight - extraSim)
    val projectedPct = if (eval.totalScheduledWeight > 0.0) {
        (projectedEarned / eval.totalScheduledWeight) * 100.0
    } else null
    val remainingAfterSim = eval.remainingLeaveBudgetWeight - eval.plannedFutureLeaveWeight - extraSim
    val isSafe = (projectedPct ?: 100.0) + 1e-6 >= state.payPeriodTargetPct
    val tint = if (isSafe) KpGreen else KpRed

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("85% Pay Period") },
                navigationIcon = {
                    IconButton(onClick = { showHolidaysSheet = true }) {
                        Icon(Icons.Default.CalendarMonth, contentDescription = "Holidays")
                    }
                },
                actions = {
                    IconButton(onClick = onSyncPeriod, enabled = !state.isPeriodSyncing) {
                        if (state.isPeriodSyncing) {
                            CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                        } else {
                            Icon(Icons.Default.Refresh, contentDescription = "Sync Pay Period")
                        }
                    }
                }
            )
        }
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            if (state.periodIsUsingFallbackData) {
                item {
                    FallbackStatusBanner(
                        title = "ESPro Secondary Backup Active",
                        detail = state.periodFallbackStatusMessage ?: "Pay period synced from ESPro backup.",
                        retryCountdownSeconds = state.periodRetryCountdownSeconds,
                        onRetryKP = onSyncPeriod
                    )
                }
            }

            if (!state.periodErrorMessage.isNullOrEmpty()) {
                item {
                    val esproFailed = state.periodErrorMessage.contains("espro", ignoreCase = true)
                    ErrorRetryBanner(
                        error = state.periodErrorMessage,
                        retryCountdownSeconds = state.periodRetryCountdownSeconds,
                        showESProAction = !state.hasESProBackupSession || state.periodEsproNeedsReauth || esproFailed,
                        esproNeedsReauth = state.periodEsproNeedsReauth || (state.hasESProBackupSession && esproFailed),
                        onRetry = onSyncPeriod,
                        onConnectESPro = onOpenESProSignIn
                    )
                }
            }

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
                        FilledTonalIconButton(onClick = { onStepPeriod(-1) }) {
                            Icon(Icons.Default.ChevronLeft, contentDescription = "Previous Period")
                        }
                        Column(
                            modifier = Modifier.weight(1f),
                            horizontalAlignment = Alignment.CenterHorizontally
                        ) {
                            Text(
                                text = state.selectedPeriod.displayTitle,
                                style = MaterialTheme.typography.titleSmall.copy(
                                    fontWeight = FontWeight.SemiBold,
                                    fontFamily = FontFamily.Monospace
                                )
                            )
                            Box {
                                Text(
                                    text = "${state.selectedPeriod.cycleRangeDisplay} • Min ${fmt(state.payPeriodTargetPct)}% ▾",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = KpBlue,
                                    modifier = Modifier.clickable { showCycleMenu = true }
                                )
                                DropdownMenu(
                                    expanded = showCycleMenu,
                                    onDismissRequest = { showCycleMenu = false }
                                ) {
                                    for (preset in PayPeriodCyclePresets.all) {
                                        DropdownMenuItem(
                                            text = { Text("${preset.title} (${preset.subtitle})") },
                                            trailingIcon = {
                                                if (state.payPeriodCycleStartDay == preset.startDay) {
                                                    Icon(Icons.Default.Check, contentDescription = null, tint = KpBlue)
                                                }
                                            },
                                            onClick = {
                                                showCycleMenu = false
                                                onSetCycleStartDay(preset.startDay)
                                            }
                                        )
                                    }
                                    if (state.selectedPeriod != PayPeriodIdentifier.current(state.nowMillis, state.payPeriodCycleStartDay)) {
                                        DropdownMenuItem(
                                            text = { Text("Jump to Current Cycle") },
                                            onClick = {
                                                showCycleMenu = false
                                                onJumpToCurrentPeriod()
                                            }
                                        )
                                    }
                                }
                            }
                        }
                        FilledTonalIconButton(onClick = { onStepPeriod(1) }) {
                            Icon(Icons.Default.ChevronRight, contentDescription = "Next Period")
                        }
                    }
                }
            }

            item {
                ComplianceHeroCard(eval = eval, projectedPct = projectedPct, tint = tint)
            }

            item {
                AbsenceCalculatorCard(
                    remainingAfterSim = remainingAfterSim,
                    simFullLeaves = simFullLeaves,
                    simHalfLeaves = simHalfLeaves,
                    threeHalfDaysEqualOneFull = state.threeHalfDaysEqualOneFull,
                    hasPlannedOverrides = state.plannedOverrides.isNotEmpty(),
                    onChangeFull = { simFullLeaves = (simFullLeaves + it).coerceIn(0, 25) },
                    onChangeHalf = { simHalfLeaves = (simHalfLeaves + it).coerceIn(0, 25) },
                    onReset = {
                        simFullLeaves = 0
                        simHalfLeaves = 0
                        onClearPlannedLeaves()
                    }
                )
            }

            item {
                Text(
                    text = "Period Days (${state.selectedPeriod.cycleRangeDisplay})",
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold),
                    modifier = Modifier.padding(top = 4.dp)
                )
            }

            items(eval.days, key = { it.dateString }) { day ->
                PayPeriodDayRow(
                    day = day,
                    state = state,
                    onSetPlannedOverride = onSetPlannedOverride,
                    onToggleThirdSaturdayWorking = onToggleThirdSaturdayWorking,
                    onToggleSaturdayFullDay = onToggleSaturdayFullDay,
                    onToggleHalfDayCredit = onToggleHalfDayCredit,
                    onToggleHoliday = onToggleHoliday,
                    onAddCampusHoliday = onAddCustomHoliday
                )
            }

            item { Spacer(Modifier.height(16.dp)) }
        }
    }

    if (showHolidaysSheet) {
        HolidaysBottomSheet(
            state = state,
            onToggleHoliday = onToggleHoliday,
            onAddCustomHoliday = onAddCustomHoliday,
            onRemoveCustomHoliday = onRemoveCustomHoliday,
            onDismiss = { showHolidaysSheet = false }
        )
    }
}

@Composable
private fun ComplianceHeroCard(
    eval: PayPeriodEvaluation,
    projectedPct: Double?,
    tint: androidx.compose.ui.graphics.Color
) {
    val pctForRing = eval.currentPercentage ?: (projectedPct ?: 100.0)
    Card(
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            CircularProgressRing(
                progress = (pctForRing / 100.0).toFloat(),
                tint = tint,
                centerLabel = eval.currentPercentage?.let { String.format(Locale.US, "%.1f%%", it) } ?: "—",
                centerSubLabel = "to date"
            )

            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (projectedPct != null) {
                    Text(
                        text = String.format(Locale.US, "Projected: %.1f%%", projectedPct),
                        style = MaterialTheme.typography.titleMedium.copy(
                            fontWeight = FontWeight.Bold,
                            fontFamily = FontFamily.Monospace
                        ),
                        color = tint
                    )
                }
                Text(
                    text = "Earned: ${fmt(eval.earnedSoFarWeight)} / ${fmt(eval.elapsedScheduledWeight)} days",
                    style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Text(
                    text = "Period total: ${fmt(eval.totalScheduledWeight)} days (Sat = 0.5)",
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Text(
                    text = "Excluded: ${eval.excludedSundays} Sun • ${eval.excludedHolidays} Hol • ${eval.excludedThirdSaturdays} 3rd Sat",
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

@Composable
private fun AbsenceCalculatorCard(
    remainingAfterSim: Double,
    simFullLeaves: Int,
    simHalfLeaves: Int,
    threeHalfDaysEqualOneFull: Boolean = false,
    hasPlannedOverrides: Boolean,
    onChangeFull: (Int) -> Unit,
    onChangeHalf: (Int) -> Unit,
    onReset: () -> Unit
) {
    val budget = maxOf(0.0, remainingAfterSim)
    val fullLeft = floor(budget + 1e-9).toInt()
    val halfLeft = floor((budget / 0.5) + 1e-9).toInt()

    Card(
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Default.EventBusy, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(
                    text = "Absence Calculator",
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold),
                    modifier = Modifier.weight(1f)
                )
                if (simFullLeaves > 0 || simHalfLeaves > 0 || hasPlannedOverrides) {
                    TextButton(onClick = onReset) {
                        Text("Reset")
                    }
                }
            }

            if (remainingAfterSim >= 0.0) {
                Text(
                    text = "Leave buffer left: ${fmt(budget)} days ($fullLeft full weekday(s) or $halfLeft half/Sat)",
                    style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
                    color = KpGreen
                )
            } else {
                Text(
                    text = "Shortfall of ${fmt(-remainingAfterSim)} days below 85%",
                    style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
                    color = KpRed
                )
            }

            StepperRow(
                label = "Simulate Full Leaves (1.0): $simFullLeaves",
                canDecrement = simFullLeaves > 0,
                canIncrement = simFullLeaves < 25,
                onDecrement = { onChangeFull(-1) },
                onIncrement = { onChangeFull(1) }
            )
            StepperRow(
                label = "Simulate Half / Sat (${if (threeHalfDaysEqualOneFull) "0.33" else "0.5"}): $simHalfLeaves",
                canDecrement = simHalfLeaves > 0,
                canIncrement = simHalfLeaves < 25,
                onDecrement = { onChangeHalf(-1) },
                onIncrement = { onChangeHalf(1) }
            )
        }
    }
}

@Composable
private fun StepperRow(
    label: String,
    canDecrement: Boolean,
    canIncrement: Boolean,
    onDecrement: () -> Unit,
    onIncrement: () -> Unit
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            text = label,
            style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
            modifier = Modifier.weight(1f)
        )
        FilledTonalIconButton(onClick = onDecrement, enabled = canDecrement, modifier = Modifier.size(32.dp)) {
            Icon(Icons.Default.Remove, contentDescription = "Decrease", modifier = Modifier.size(16.dp))
        }
        Spacer(Modifier.width(6.dp))
        FilledTonalIconButton(onClick = onIncrement, enabled = canIncrement, modifier = Modifier.size(32.dp)) {
            Icon(Icons.Default.Add, contentDescription = "Increase", modifier = Modifier.size(16.dp))
        }
    }
}

@Composable
private fun PayPeriodDayRow(
    day: PayPeriodDaySummary,
    state: AttendanceUiState,
    onSetPlannedOverride: (String, PlannedDayOverride) -> Unit,
    onToggleThirdSaturdayWorking: (String) -> Unit,
    onToggleSaturdayFullDay: (String) -> Unit,
    onToggleHalfDayCredit: (String) -> Unit,
    onToggleHoliday: (String) -> Unit,
    onAddCampusHoliday: (Long, String) -> Unit
) {
    var menuExpanded by remember { mutableStateOf(false) }

    Card(
        shape = RoundedCornerShape(12.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = TimeFormatting.shortDate(day.dateMillis),
                    style = MaterialTheme.typography.bodyMedium.copy(
                        fontWeight = if (day.isToday) FontWeight.Bold else FontWeight.Medium
                    )
                )
                val satWeightLabel = if (day.isFullDaySaturday) "1.0" else "0.5"
                val sub = when {
                    day.isThirdSaturday -> "3rd Sat ($satWeightLabel)"
                    day.isSaturday -> "Saturday ($satWeightLabel)"
                    day.isToday -> "Today"
                    else -> "Weekday"
                }
                Text(
                    text = sub,
                    style = MaterialTheme.typography.labelSmall,
                    color = if (day.isFullDaySaturday) KpBlue else MaterialTheme.colorScheme.onSurfaceVariant
                )
            }

            when (val c = day.classification) {
                PayPeriodDayClassification.Sunday ->
                    Text("Sunday", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                is PayPeriodDayClassification.Holiday ->
                    Text(
                        text = if (c.isGuaranteed) "${c.name} 🔒" else c.name,
                        style = MaterialTheme.typography.labelMedium,
                        color = KpIndigo
                    )
                PayPeriodDayClassification.ThirdSaturdayOff ->
                    Text("3rd Sat Off", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                is PayPeriodDayClassification.Present ->
                    Text(
                        text = "+${fmt(c.earnedWeight)}/${fmt(c.fullWeight)}",
                        style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Bold),
                        color = KpGreen
                    )
                is PayPeriodDayClassification.Absent ->
                    Text(
                        text = "Absent (-${fmt(c.missedWeight)})",
                        style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Bold),
                        color = KpRed
                    )
                is PayPeriodDayClassification.UpcomingWorkday ->
                    Text(
                        text = if (c.plannedLeave > 0.0) "Planned -${fmt(c.plannedLeave)}" else "Work (${fmt(c.weight)})",
                        style = MaterialTheme.typography.labelMedium,
                        color = if (c.plannedLeave > 0.0) KpOrange else MaterialTheme.colorScheme.onSurfaceVariant
                    )
            }

            Box {
                IconButton(onClick = { menuExpanded = true }, modifier = Modifier.size(32.dp)) {
                    Icon(
                        Icons.Default.MoreVert,
                        contentDescription = "Day options",
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(18.dp)
                    )
                }
                DropdownMenu(expanded = menuExpanded, onDismissRequest = { menuExpanded = false }) {
                    val isFullWeightDay = !day.isSaturday || day.isFullDaySaturday
                    if (day.isFuture || day.isToday) {
                        DropdownMenuItem(
                            text = { Text("Clear Planned Leave") },
                            onClick = {
                                menuExpanded = false
                                onSetPlannedOverride(day.dateString, PlannedDayOverride.NONE)
                            }
                        )
                        DropdownMenuItem(
                            text = { Text("Plan Full Leave (-${if (isFullWeightDay) "1.0" else "0.5"})") },
                            onClick = {
                                menuExpanded = false
                                onSetPlannedOverride(day.dateString, PlannedDayOverride.PLANNED_FULL_LEAVE)
                            }
                        )
                        if (isFullWeightDay) {
                            DropdownMenuItem(
                                text = { Text("Plan Half-Day Leave (-0.5)") },
                                onClick = {
                                    menuExpanded = false
                                    onSetPlannedOverride(day.dateString, PlannedDayOverride.PLANNED_HALF_LEAVE)
                                }
                            )
                        }
                    }
                    if (isFullWeightDay && !day.isFuture && day.portalRecord?.status == AttendanceStatus.Present) {
                        val isHalf = day.dateString in state.halfDayDates
                        DropdownMenuItem(
                            text = { Text(if (isHalf) "Credit as Full Day (1.0)" else "Credit as Half-Day (0.5)") },
                            onClick = {
                                menuExpanded = false
                                onToggleHalfDayCredit(day.dateString)
                            }
                        )
                    }
                    if (day.isSaturday) {
                        DropdownMenuItem(
                            text = {
                                Text(
                                    if (day.isFullDaySaturday) "Revert Saturday to Half-Day (0.5)"
                                    else "Convert Saturday to Full Day (1.0)"
                                )
                            },
                            onClick = {
                                menuExpanded = false
                                onToggleSaturdayFullDay(day.dateString)
                            }
                        )
                    }
                    if (day.isThirdSaturday) {
                        val isWorking = state.thirdSatOverrides[day.dateString]
                            ?: (day.dateString in HolidayCatalog.officialWorkingThirdSaturdays)
                        DropdownMenuItem(
                            text = { Text(if (isWorking) "Set 3rd Sat Off" else "Mark 3rd Sat Working (0.5)") },
                            onClick = {
                                menuExpanded = false
                                onToggleThirdSaturdayWorking(day.dateString)
                            }
                        )
                    }
                    val dow = IstTime.localDate(day.dateMillis).dayOfWeek
                    if (dow != DayOfWeek.SUNDAY) {
                        val existing = state.holidays.firstOrNull { it.dateString == day.dateString }
                        if (existing != null) {
                            if (!existing.kind.isGuaranteed) {
                                DropdownMenuItem(
                                    text = { Text(if (existing.isEnabled) "Remove Holiday" else "Mark as Holiday") },
                                    onClick = {
                                        menuExpanded = false
                                        onToggleHoliday(day.dateString)
                                    }
                                )
                            }
                        } else {
                            DropdownMenuItem(
                                text = { Text("Mark as Holiday") },
                                onClick = {
                                    menuExpanded = false
                                    onAddCampusHoliday(day.dateMillis, "Campus / Local Holiday")
                                }
                            )
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HolidaysBottomSheet(
    state: AttendanceUiState,
    onToggleHoliday: (String) -> Unit,
    onAddCustomHoliday: (Long, String) -> Unit,
    onRemoveCustomHoliday: (String) -> Unit,
    onDismiss: () -> Unit
) {
    var selectedDateMillis by remember { mutableStateOf(IstTime.startOfDayMillis(IstTime.nowMillis())) }
    var newName by remember { mutableStateOf("") }
    var showDatePicker by remember { mutableStateOf(false) }

    ModalBottomSheet(onDismissRequest = onDismiss) {
        LazyColumn(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            item {
                Text("Holidays", style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold))
            }
            item {
                Card(
                    shape = RoundedCornerShape(14.dp),
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.4f))
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Text("Add Custom Holiday", style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold))
                        OutlinedButton(onClick = { showDatePicker = true }, modifier = Modifier.fillMaxWidth()) {
                            Icon(Icons.Default.CalendarMonth, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(8.dp))
                            Text("Date: ${IstTime.formatDdMmYyyy(selectedDateMillis)}")
                        }
                        OutlinedTextField(
                            value = newName,
                            onValueChange = { newName = it },
                            label = { Text("Holiday Name (e.g. DM Holiday)") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        Button(
                            onClick = {
                                onAddCustomHoliday(selectedDateMillis, newName)
                                newName = ""
                            },
                            enabled = newName.trim().isNotEmpty(),
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text("Add Holiday")
                        }
                    }
                }
            }

            item {
                Text(
                    text = "Holidays in Pay Period",
                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold),
                    modifier = Modifier.padding(top = 6.dp)
                )
            }

            items(state.holidaysInSelectedPeriod, key = { it.dateString }) { entry ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(entry.name, style = MaterialTheme.typography.bodyMedium)
                        Text(
                            text = "${entry.dateString} • ${entry.kind.label}",
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    when {
                        entry.kind.isGuaranteed ->
                            Icon(Icons.Default.Lock, contentDescription = "Gazetted", tint = KpGreen, modifier = Modifier.size(18.dp))
                        entry.kind == HolidayKind.CUSTOM -> {
                            IconButton(onClick = { onRemoveCustomHoliday(entry.dateString) }) {
                                Icon(Icons.Default.Delete, contentDescription = "Remove Holiday", tint = KpRed)
                            }
                        }
                        else ->
                            Switch(checked = entry.isEnabled, onCheckedChange = { onToggleHoliday(entry.dateString) })
                    }
                }
            }

            item { Spacer(Modifier.height(28.dp)) }
        }
    }

    if (showDatePicker) {
        val pickerState = rememberDatePickerState(initialSelectedDateMillis = selectedDateMillis)
        DatePickerDialog(
            onDismissRequest = { showDatePicker = false },
            confirmButton = {
                TextButton(
                    onClick = {
                        pickerState.selectedDateMillis?.let {
                            selectedDateMillis = IstTime.startOfDayMillis(it)
                        }
                        showDatePicker = false
                    }
                ) { Text("OK") }
            },
            dismissButton = {
                TextButton(onClick = { showDatePicker = false }) { Text("Cancel") }
            }
        ) {
            DatePicker(state = pickerState)
        }
    }
}

private fun fmt(v: Double): String {
    if (abs(v - round(v)) < 0.01) return String.format(Locale.US, "%.0f", v)
    if (abs(v * 2.0 - round(v * 2.0)) < 0.01) return String.format(Locale.US, "%.1f", v)
    return String.format(Locale.US, "%.2f", v)
}

@Preview(showBackground = true)
@Composable
private fun PayPeriodPreview() {
    KPAttendanceTheme {
        PayPeriodScreen(
            state = AttendanceUiState(),
            hasCachedBothPeriodMonths = true,
            onStepPeriod = {},
            onSyncPeriod = {},
            onSetPlannedOverride = { _, _ -> },
            onClearPlannedLeaves = {},
            onToggleThirdSaturdayWorking = {},
            onToggleSaturdayFullDay = {},
            onToggleHalfDayCredit = {},
            onToggleHoliday = {},
            onAddCustomHoliday = { _, _ -> },
            onRemoveCustomHoliday = {},
            onOpenESProSignIn = {}
        )
    }
}
