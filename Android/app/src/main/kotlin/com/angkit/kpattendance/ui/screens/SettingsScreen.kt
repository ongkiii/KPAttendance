package com.angkit.kpattendance.ui.screens

import android.app.TimePickerDialog
import android.content.Intent
import android.net.Uri
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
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
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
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
import com.angkit.kpattendance.core.model.SchedulePolicy
import com.angkit.kpattendance.core.payperiod.PayPeriodCyclePresets
import com.angkit.kpattendance.core.payperiod.PayPeriodIdentifier
import com.angkit.kpattendance.core.update.AppVersionUtils
import com.angkit.kpattendance.core.util.TimeFormatting
import com.angkit.kpattendance.ui.AttendanceUiState
import com.angkit.kpattendance.ui.theme.KPAttendanceTheme
import com.angkit.kpattendance.ui.theme.KpBlue
import com.angkit.kpattendance.ui.theme.KpGreen
import com.angkit.kpattendance.ui.theme.KpOrange
import com.angkit.kpattendance.ui.theme.KpRed
import kotlin.math.roundToInt

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    state: AttendanceUiState,
    onUpdatePolicy: ((SchedulePolicy) -> SchedulePolicy) -> Unit,
    onSetPayPeriodCycleStartDay: (Int) -> Unit = {},
    onSetThreeHalfDaysEqualOneFull: (Boolean) -> Unit = {},
    onSetReleaseSessionAfterSync: (Boolean) -> Unit,
    onSetNotificationsEnabled: (Boolean) -> Unit,
    onSetLiveShiftNotificationEnabled: (Boolean) -> Unit,
    onSetAutoRefreshMinutes: (Int) -> Unit,
    onEndPortalSession: () -> Unit,
    onSignOut: () -> Unit,
    onSetEsproFallbackEnabled: (Boolean) -> Unit,
    onOpenESProSignIn: () -> Unit,
    onClearESProSession: () -> Unit,
    onSyncWidgetNow: () -> Unit,
    onCheckForUpdates: (Boolean) -> Unit
) {
    val context = LocalContext.current
    var showChangelog by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        onCheckForUpdates(false)
    }

    val weekdayMinutes = (state.policy.weekdayTargetSeconds / 60.0).roundToInt()
    val satMinutes = (state.policy.saturdayTargetSeconds / 60.0).roundToInt()
    val halfMinutes = (state.policy.halfDayTargetSeconds / 60.0).roundToInt()

    Scaffold(
        topBar = { TopAppBar(title = { Text("Settings") }) }
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            SectionCard(title = "Seasonal & Duration Rules") {
                SwitchSettingRow(
                    title = "Winter Timings (+1 hr • Christ NCR only)",
                    subtitle = "Morning: ${state.policy.morningStartDisplay} – ${state.policy.morningCutoffDisplay} • Out: ${state.policy.fullDayOutWindowDisplay} • Afternoon: ${state.policy.afternoonStartDisplay}",
                    checked = state.policy.winterTimingsEnabled,
                    onCheckedChange = { enabled ->
                        onUpdatePolicy { it.copy(winterTimingsEnabled = enabled) }
                    }
                )
                HorizontalDivider()
                SwitchSettingRow(
                    title = "Enforce morning start floor (${state.policy.morningStartDisplay})",
                    checked = state.policy.enforceMorningStartFloor,
                    onCheckedChange = { enabled ->
                        onUpdatePolicy { it.copy(enforceMorningStartFloor = enabled) }
                    }
                )
                HorizontalDivider()
                MinuteStepperRow(
                    label = "Weekday Min: ${TimeFormatting.hoursMinutes(weekdayMinutes * 60.0)}",
                    canDecrement = weekdayMinutes > 60,
                    canIncrement = weekdayMinutes < 720,
                    onDecrement = {
                        onUpdatePolicy { it.copy(weekdayTargetSeconds = (weekdayMinutes - 15).coerceIn(60, 720) * 60.0) }
                    },
                    onIncrement = {
                        onUpdatePolicy { it.copy(weekdayTargetSeconds = (weekdayMinutes + 15).coerceIn(60, 720) * 60.0) }
                    }
                )
                MinuteStepperRow(
                    label = "Saturday Min: ${TimeFormatting.hoursMinutes(satMinutes * 60.0)}",
                    canDecrement = satMinutes > 60,
                    canIncrement = satMinutes < 720,
                    onDecrement = {
                        onUpdatePolicy { it.copy(saturdayTargetSeconds = (satMinutes - 15).coerceIn(60, 720) * 60.0) }
                    },
                    onIncrement = {
                        onUpdatePolicy { it.copy(saturdayTargetSeconds = (satMinutes + 15).coerceIn(60, 720) * 60.0) }
                    }
                )
                MinuteStepperRow(
                    label = "Half-Day Min: ${TimeFormatting.hoursMinutes(halfMinutes * 60.0)}",
                    canDecrement = halfMinutes > 60,
                    canIncrement = halfMinutes < 480,
                    onDecrement = {
                        onUpdatePolicy { it.copy(halfDayTargetSeconds = (halfMinutes - 15).coerceIn(60, 480) * 60.0) }
                    },
                    onIncrement = {
                        onUpdatePolicy { it.copy(halfDayTargetSeconds = (halfMinutes + 15).coerceIn(60, 480) * 60.0) }
                    }
                )
            }

            SectionCard(title = "Campus Punch-In Timings (Base)") {
                TimeSettingRow(
                    title = "Morning Punch-In Floor",
                    minutesFromMidnight = state.policy.morningStartMinutesFromMidnight,
                    minMinutes = 300,
                    maxMinutes = 720,
                    onUpdateMinutes = { raw ->
                        val nextStart = raw.coerceIn(300, 720)
                        onUpdatePolicy {
                            it.copy(
                                morningStartMinutesFromMidnight = nextStart,
                                morningCutoffMinutesFromMidnight = maxOf(it.morningCutoffMinutesFromMidnight, nextStart)
                            )
                        }
                    }
                )
                TimeSettingRow(
                    title = "Morning Flexi Cutoff",
                    minutesFromMidnight = state.policy.morningCutoffMinutesFromMidnight,
                    minMinutes = state.policy.morningStartMinutesFromMidnight,
                    maxMinutes = 840,
                    onUpdateMinutes = { raw ->
                        onUpdatePolicy {
                            it.copy(
                                morningCutoffMinutesFromMidnight = raw.coerceIn(
                                    it.morningStartMinutesFromMidnight,
                                    840
                                )
                            )
                        }
                    }
                )
                TimeSettingRow(
                    title = "Afternoon Half-Day Start",
                    minutesFromMidnight = state.policy.afternoonStartMinutesFromMidnight,
                    minMinutes = 600,
                    maxMinutes = 1080,
                    onUpdateMinutes = { raw ->
                        onUpdatePolicy {
                            it.copy(afternoonStartMinutesFromMidnight = raw.coerceIn(600, 1080))
                        }
                    }
                )
                Text(
                    text = "Tap any time pill to choose an exact minute or step by 15m. NCR Winter Timings adds +1 hr on top of these campus times.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                OutlinedButton(
                    onClick = { onUpdatePolicy { SchedulePolicy.DEFAULT } },
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text("Reset Rules & Campus Timings to Defaults")
                }
            }

            SectionCard(title = "Pay Period Cycle Range (85% Target)") {
                for (preset in PayPeriodCyclePresets.all) {
                    val selected = state.payPeriodCycleStartDay == preset.startDay
                    Surface(
                        shape = RoundedCornerShape(10.dp),
                        color = if (selected) KpBlue.copy(alpha = 0.12f) else MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.45f),
                        border = if (selected) BorderStroke(1.dp, KpBlue) else null,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onSetPayPeriodCycleStartDay(preset.startDay) }
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = preset.title,
                                    style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold)
                                )
                                Text(
                                    text = preset.subtitle,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            if (selected) {
                                Icon(
                                    imageVector = Icons.Default.Check,
                                    contentDescription = "Selected",
                                    tint = KpBlue,
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                        }
                    }
                }
                HorizontalDivider()
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("Custom Cycle Start Day", style = MaterialTheme.typography.bodyMedium)
                        Text(
                            text = PayPeriodIdentifier.cycleRangeDisplay(state.payPeriodCycleStartDay),
                            style = MaterialTheme.typography.bodySmall,
                            color = KpBlue
                        )
                    }
                    FilledTonalIconButton(
                        onClick = { onSetPayPeriodCycleStartDay((state.payPeriodCycleStartDay - 1).coerceAtLeast(1)) },
                        enabled = state.payPeriodCycleStartDay > 1,
                        modifier = Modifier.size(32.dp)
                    ) {
                        Icon(Icons.Default.Remove, contentDescription = "Decrease start day", modifier = Modifier.size(16.dp))
                    }
                    Spacer(Modifier.width(8.dp))
                    Surface(
                        shape = RoundedCornerShape(8.dp),
                        color = MaterialTheme.colorScheme.surfaceVariant
                    ) {
                        Text(
                            text = PayPeriodIdentifier.ordinalDay(state.payPeriodCycleStartDay),
                            style = MaterialTheme.typography.labelLarge.copy(
                                fontFamily = FontFamily.Monospace,
                                fontWeight = FontWeight.SemiBold
                            ),
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp)
                        )
                    }
                    Spacer(Modifier.width(8.dp))
                    FilledTonalIconButton(
                        onClick = { onSetPayPeriodCycleStartDay((state.payPeriodCycleStartDay + 1).coerceAtMost(28)) },
                        enabled = state.payPeriodCycleStartDay < 28,
                        modifier = Modifier.size(32.dp)
                    ) {
                        Icon(Icons.Default.Add, contentDescription = "Increase start day", modifier = Modifier.size(16.dp))
                    }
                }
                Text(
                    text = "Active cycle: ${state.selectedPeriod.cycleRangeDisplay} (${state.selectedPeriod.displayTitle}). Use 28th → 27th for Christ NCR or 21st → 20th for Bangalore (BGR).",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                HorizontalDivider()
                SwitchSettingRow(
                    title = "Count 3 half-days as 1 full day",
                    subtitle = "Each half-day or working Saturday leave counts as 1/3 (0.33) of a full day instead of 0.5 (2 half-days ≈ 0.67).",
                    checked = state.threeHalfDaysEqualOneFull,
                    onCheckedChange = onSetThreeHalfDaysEqualOneFull
                )
            }

            SectionCard(title = "Portal Sync & Notifications") {
                SwitchSettingRow(
                    title = "Release portal session after each sync",
                    checked = state.releaseSessionAfterSync,
                    onCheckedChange = onSetReleaseSessionAfterSync
                )
                HorizontalDivider()
                SwitchSettingRow(
                    title = "Notify when minimum daily hours complete",
                    checked = state.notificationsEnabled,
                    onCheckedChange = onSetNotificationsEnabled
                )
                HorizontalDivider()
                SwitchSettingRow(
                    title = "Show live shift progress notification",
                    checked = state.liveShiftNotificationEnabled,
                    onCheckedChange = onSetLiveShiftNotificationEnabled
                )
                HorizontalDivider()
                MinuteStepperRow(
                    label = if (state.autoRefreshMinutes <= 0) "Auto-Refresh: Off" else "Auto-Refresh: Every ${state.autoRefreshMinutes}m",
                    canDecrement = state.autoRefreshMinutes > 0,
                    canIncrement = state.autoRefreshMinutes < 60,
                    onDecrement = { onSetAutoRefreshMinutes((state.autoRefreshMinutes - 5).coerceAtLeast(0)) },
                    onIncrement = { onSetAutoRefreshMinutes((state.autoRefreshMinutes + 5).coerceAtMost(60)) }
                )
            }

            SectionCard(title = "Account") {
                if (state.hasSavedCredentials) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Username", style = MaterialTheme.typography.bodyMedium)
                        Text(
                            text = state.savedUsername,
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    OutlinedButton(onClick = onEndPortalSession, modifier = Modifier.fillMaxWidth()) {
                        Text("Release Portal Session Now")
                    }
                    Button(
                        onClick = onSignOut,
                        modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.buttonColors(containerColor = KpRed)
                    ) {
                        Text("Sign Out & Clear Keystore")
                    }
                }
            }

            SectionCard(title = "ESPro Backup (Secondary Fallback)") {
                SwitchSettingRow(
                    title = "Use ESPro when KnowledgePro fails",
                    subtitle = "KnowledgePro stays primary. ESPro is queried only if KP fails due to login locks or timeouts.",
                    checked = state.esproFallbackEnabled,
                    onCheckedChange = onSetEsproFallbackEnabled
                )
                HorizontalDivider()
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("Backup Status", style = MaterialTheme.typography.bodyMedium)
                    val (statusLabel, statusColor) = when {
                        state.hasESProBackupSession && state.esproNeedsReauthentication ->
                            "Expired — Reconnect" to KpOrange
                        state.hasESProBackupSession ->
                            (if (state.esproUsername.isEmpty()) "Connected" else "Connected (${state.esproUsername})") to KpGreen
                        else -> "Not Connected" to MaterialTheme.colorScheme.onSurfaceVariant
                    }
                    Text(
                        text = statusLabel,
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold),
                        color = statusColor
                    )
                }
                Button(onClick = onOpenESProSignIn, modifier = Modifier.fillMaxWidth()) {
                    Text(if (state.hasESProBackupSession) "Reconnect ESPro Session" else "Connect ESPro Backup")
                }
                if (state.hasESProBackupSession) {
                    OutlinedButton(
                        onClick = onClearESProSession,
                        modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.outlinedButtonColors(contentColor = KpRed)
                    ) {
                        Text("Disconnect ESPro Backup")
                    }
                }
            }

            SectionCard(title = "Widget & Live Sync") {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("Last Widget Push", style = MaterialTheme.typography.bodyMedium)
                    Text(
                        text = state.lastWidgetPushMillis?.let { TimeFormatting.timeOfDay12h(it) } ?: "Not synced yet",
                        style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                OutlinedButton(
                    onClick = onSyncWidgetNow,
                    enabled = !state.isLoading && state.hasSavedCredentials,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text("Sync Attendance & Update Widget")
                }
            }

            SectionCard(title = "About & Updates") {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("Installed Version", style = MaterialTheme.typography.bodyMedium)
                    Text(
                        text = AppVersionUtils.versionDisplayString,
                        style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }

                val latest = state.latestRelease
                if (latest != null) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Latest Release", style = MaterialTheme.typography.bodyMedium)
                        Text(
                            text = "${latest.tagName} • ${if (state.hasUpdateAvailable) "Update Available" else "Up to date"}",
                            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold),
                            color = if (state.hasUpdateAvailable) KpOrange else KpGreen
                        )
                    }
                    if (latest.body.isNotBlank()) {
                        TextButton(onClick = { showChangelog = !showChangelog }) {
                            Text("Changelog (${latest.tagName})")
                            Spacer(Modifier.width(4.dp))
                            Icon(
                                imageVector = if (showChangelog) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
                                contentDescription = null,
                                modifier = Modifier.size(18.dp)
                            )
                        }
                        AnimatedVisibility(visible = showChangelog) {
                            Text(
                                text = latest.body,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                } else if (!state.updateErrorMessage.isNullOrEmpty()) {
                    Text(
                        text = state.updateErrorMessage,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }

                OutlinedButton(
                    onClick = { onCheckForUpdates(true) },
                    enabled = !state.isCheckingUpdates,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    if (state.isCheckingUpdates) {
                        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(8.dp))
                    }
                    Text("Check for Updates")
                }

                val apkUrl = latest?.apkDownloadUrl
                if (apkUrl != null && state.hasUpdateAvailable) {
                    Button(
                        onClick = { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(apkUrl))) },
                        modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.buttonColors(containerColor = KpBlue)
                    ) {
                        Icon(Icons.Default.Download, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(8.dp))
                        Text("Download Latest APK")
                    }
                }

                OutlinedButton(
                    onClick = {
                        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(AppVersionUtils.RELEASES_URL)))
                    },
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(Icons.AutoMirrored.Filled.OpenInNew, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("Open GitHub Releases")
                }
            }

            Spacer(Modifier.height(12.dp))
        }
    }
}

@Composable
private fun SectionCard(
    title: String,
    content: @Composable () -> Unit
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            text = title,
            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold),
            color = KpBlue
        )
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
                content()
            }
        }
    }
}

@Composable
private fun SwitchSettingRow(
    title: String,
    subtitle: String? = null,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.bodyMedium)
            if (subtitle != null) {
                Text(
                    text = subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}

@Composable
private fun MinuteStepperRow(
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
            style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
            modifier = Modifier.weight(1f)
        )
        FilledTonalIconButton(onClick = onDecrement, enabled = canDecrement, modifier = Modifier.size(34.dp)) {
            Icon(Icons.Default.Remove, contentDescription = "Decrease", modifier = Modifier.size(16.dp))
        }
        Spacer(Modifier.width(6.dp))
        FilledTonalIconButton(onClick = onIncrement, enabled = canIncrement, modifier = Modifier.size(34.dp)) {
            Icon(Icons.Default.Add, contentDescription = "Increase", modifier = Modifier.size(16.dp))
        }
    }
}

@Composable
private fun TimeSettingRow(
    title: String,
    minutesFromMidnight: Int,
    minMinutes: Int,
    maxMinutes: Int,
    onUpdateMinutes: (Int) -> Unit
) {
    val context = LocalContext.current
    val currentHour = (minutesFromMidnight / 60).coerceIn(0, 23)
    val currentMinute = (minutesFromMidnight % 60).coerceIn(0, 59)
    val formatted = SchedulePolicy.formatMinutes12h(minutesFromMidnight)

    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            text = title,
            style = MaterialTheme.typography.bodyMedium,
            modifier = Modifier.weight(1f)
        )
        FilledTonalIconButton(
            onClick = { onUpdateMinutes((minutesFromMidnight - 15).coerceIn(minMinutes, maxMinutes)) },
            enabled = minutesFromMidnight > minMinutes,
            modifier = Modifier.size(32.dp)
        ) {
            Icon(Icons.Default.Remove, contentDescription = "Earlier 15m", modifier = Modifier.size(16.dp))
        }
        Spacer(Modifier.width(6.dp))
        Surface(
            shape = RoundedCornerShape(8.dp),
            color = MaterialTheme.colorScheme.surfaceVariant,
            modifier = Modifier.clickable {
                TimePickerDialog(
                    context,
                    { _, hourOfDay, minute ->
                        onUpdateMinutes((hourOfDay * 60 + minute).coerceIn(minMinutes, maxMinutes))
                    },
                    currentHour,
                    currentMinute,
                    false
                ).show()
            }
        ) {
            Text(
                text = formatted,
                style = MaterialTheme.typography.labelLarge.copy(
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.SemiBold
                ),
                modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp)
            )
        }
        Spacer(Modifier.width(6.dp))
        FilledTonalIconButton(
            onClick = { onUpdateMinutes((minutesFromMidnight + 15).coerceIn(minMinutes, maxMinutes)) },
            enabled = minutesFromMidnight < maxMinutes,
            modifier = Modifier.size(32.dp)
        ) {
            Icon(Icons.Default.Add, contentDescription = "Later 15m", modifier = Modifier.size(16.dp))
        }
    }
}

@Preview(showBackground = true)
@Composable
private fun SettingsPreview() {
    KPAttendanceTheme {
        SettingsScreen(
            state = AttendanceUiState(hasSavedCredentials = true, savedUsername = "user@christuniversity.in"),
            onUpdatePolicy = {},
            onSetReleaseSessionAfterSync = {},
            onSetNotificationsEnabled = {},
            onSetLiveShiftNotificationEnabled = {},
            onSetAutoRefreshMinutes = {},
            onEndPortalSession = {},
            onSignOut = {},
            onSetEsproFallbackEnabled = {},
            onOpenESProSignIn = {},
            onClearESProSession = {},
            onSyncWidgetNow = {},
            onCheckForUpdates = {}
        )
    }
}
