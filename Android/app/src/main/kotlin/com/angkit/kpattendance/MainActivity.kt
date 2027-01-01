package com.angkit.kpattendance

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ListAlt
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.Percent
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import com.angkit.kpattendance.ui.AttendanceViewModel
import com.angkit.kpattendance.ui.screens.AnalyticsScreen
import com.angkit.kpattendance.ui.screens.ESProSignInDialog
import com.angkit.kpattendance.ui.screens.LogScreen
import com.angkit.kpattendance.ui.screens.PayPeriodScreen
import com.angkit.kpattendance.ui.screens.SettingsScreen
import com.angkit.kpattendance.ui.screens.SignInScreen
import com.angkit.kpattendance.ui.screens.TodayScreen
import com.angkit.kpattendance.ui.theme.KPAttendanceTheme
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val viewModel: AttendanceViewModel by viewModels()

    private val notificationPermissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            if (granted) {
                viewModel.syncWidgetsAndNotifications()
            }
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()

        lifecycle.addObserver(LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                viewModel.onForegroundOrDeepLink(force = false)
            }
        })

        handleDeepLink(intent)

        setContent {
            val state by viewModel.uiState.collectAsState()
            val scope = rememberCoroutineScope()
            var showESProDialog by remember { mutableStateOf(false) }

            LaunchedEffect(state.hasSavedCredentials, state.notificationsEnabled) {
                if (state.hasSavedCredentials && state.notificationsEnabled) {
                    requestNotificationPermissionIfNeeded()
                }
            }

            KPAttendanceTheme {
                if (!state.hasSavedCredentials) {
                    SignInScreen(
                        initialUsername = state.savedUsername,
                        isLoading = state.isLoading,
                        errorMessage = state.errorMessage,
                        isSingleSessionConflict = state.isSingleSessionConflict,
                        onSignIn = { user, pass ->
                            scope.launch {
                                val ok = viewModel.signIn(user, pass)
                                if (ok && state.notificationsEnabled) {
                                    requestNotificationPermissionIfNeeded()
                                }
                            }
                        }
                    )
                } else {
                    MainTabScaffold(
                        state = state,
                        hasCachedBothPeriodMonths = viewModel.hasCachedBothPeriodMonths(),
                        onRefreshAll = { viewModel.refreshAll() },
                        onToggleWinterTimings = { enabled ->
                            viewModel.updatePolicy { it.copy(winterTimingsEnabled = enabled) }
                        },
                        onSetDayMode = { day, mode -> viewModel.setDayMode(day, mode) },
                        onToggleLiveShiftNotification = { enabled ->
                            if (enabled) requestNotificationPermissionIfNeeded()
                            viewModel.setLiveShiftNotificationEnabled(enabled)
                        },
                        onStepPayPeriod = { viewModel.stepPayPeriod(it) },
                        onJumpToCurrentPayPeriod = { viewModel.jumpToCurrentPayPeriod() },
                        onSetPayPeriodCycleStartDay = { viewModel.setPayPeriodCycleStartDay(it) },
                        onSetThreeHalfDaysEqualOneFull = { viewModel.setThreeHalfDaysEqualOneFull(it) },
                        onSyncPayPeriod = { viewModel.syncPayPeriod() },
                        onSetPlannedOverride = { d, o -> viewModel.setPlannedOverride(d, o) },
                        onClearPlannedLeaves = { viewModel.clearPlannedLeaves() },
                        onToggleThirdSat = { viewModel.toggleThirdSaturdayWorking(it) },
                        onToggleSaturdayFullDay = { viewModel.toggleSaturdayFullDay(it) },
                        onToggleHalfDayCredit = { viewModel.toggleHalfDayCredit(it) },
                        onToggleHoliday = { viewModel.toggleHoliday(it) },
                        onAddCustomHoliday = { ms, name -> viewModel.addCustomHoliday(ms, name) },
                        onRemoveCustomHoliday = { viewModel.removeCustomHoliday(it) },
                        onStepMonth = { viewModel.stepMonth(it) },
                        onExportCsv = { viewModel.exportSelectedMonthCsv() },
                        onUpdatePolicy = { viewModel.updatePolicy(it) },
                        onSetReleaseAfterSync = { viewModel.setReleaseSessionAfterSync(it) },
                        onSetNotificationsEnabled = { enabled ->
                            if (enabled) requestNotificationPermissionIfNeeded()
                            viewModel.setNotificationsEnabled(enabled)
                        },
                        onSetAutoRefreshMinutes = { viewModel.setAutoRefreshMinutes(it) },
                        onEndPortalSession = { viewModel.endPortalSession() },
                        onSignOut = { viewModel.signOut() },
                        onSetEsproFallbackEnabled = { viewModel.setEsproFallbackEnabled(it) },
                        onOpenESProSignIn = { showESProDialog = true },
                        onClearESProSession = { viewModel.clearESProSession() },
                        onSyncWidgetNow = { viewModel.refreshAll() },
                        onCheckForUpdates = { viewModel.checkForUpdates(it) }
                    )
                }

                if (showESProDialog) {
                    ESProSignInDialog(
                        onSessionCaptured = { session ->
                            showESProDialog = false
                            viewModel.saveESProSession(session)
                        },
                        onDismiss = { showESProDialog = false }
                    )
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleDeepLink(intent)
    }

    private fun handleDeepLink(intent: Intent?) {
        val data = intent?.data ?: return
        if (data.scheme.equals("kpattendance", ignoreCase = true)) {
            viewModel.onForegroundOrDeepLink(force = true)
        }
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val status = ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
        if (status != PackageManager.PERMISSION_GRANTED) {
            notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
}

@Composable
private fun MainTabScaffold(
    state: com.angkit.kpattendance.ui.AttendanceUiState,
    hasCachedBothPeriodMonths: Boolean,
    onRefreshAll: () -> Unit,
    onToggleWinterTimings: (Boolean) -> Unit,
    onSetDayMode: (com.angkit.kpattendance.core.model.AttendanceDay, com.angkit.kpattendance.core.model.DayScheduleMode) -> Unit,
    onToggleLiveShiftNotification: (Boolean) -> Unit,
    onStepPayPeriod: (Int) -> Unit,
    onJumpToCurrentPayPeriod: () -> Unit,
    onSetPayPeriodCycleStartDay: (Int) -> Unit,
    onSetThreeHalfDaysEqualOneFull: (Boolean) -> Unit,
    onSyncPayPeriod: () -> Unit,
    onSetPlannedOverride: (String, com.angkit.kpattendance.core.payperiod.PlannedDayOverride) -> Unit,
    onClearPlannedLeaves: () -> Unit,
    onToggleThirdSat: (String) -> Unit,
    onToggleSaturdayFullDay: (String) -> Unit,
    onToggleHalfDayCredit: (String) -> Unit,
    onToggleHoliday: (String) -> Unit,
    onAddCustomHoliday: (Long, String) -> Unit,
    onRemoveCustomHoliday: (String) -> Unit,
    onStepMonth: (Int) -> Unit,
    onExportCsv: () -> String,
    onUpdatePolicy: ((com.angkit.kpattendance.core.model.SchedulePolicy) -> com.angkit.kpattendance.core.model.SchedulePolicy) -> Unit,
    onSetReleaseAfterSync: (Boolean) -> Unit,
    onSetNotificationsEnabled: (Boolean) -> Unit,
    onSetAutoRefreshMinutes: (Int) -> Unit,
    onEndPortalSession: () -> Unit,
    onSignOut: () -> Unit,
    onSetEsproFallbackEnabled: (Boolean) -> Unit,
    onOpenESProSignIn: () -> Unit,
    onClearESProSession: () -> Unit,
    onSyncWidgetNow: () -> Unit,
    onCheckForUpdates: (Boolean) -> Unit
) {
    var selectedTab by rememberSaveable { mutableIntStateOf(0) }

    Scaffold(
        bottomBar = {
            NavigationBar {
                NavigationBarItem(
                    selected = selectedTab == 0,
                    onClick = { selectedTab = 0 },
                    icon = { Icon(Icons.Default.Schedule, contentDescription = null) },
                    label = { Text("Today") }
                )
                NavigationBarItem(
                    selected = selectedTab == 1,
                    onClick = { selectedTab = 1 },
                    icon = { Icon(Icons.Default.Percent, contentDescription = null) },
                    label = { Text("85% Cycle") }
                )
                NavigationBarItem(
                    selected = selectedTab == 2,
                    onClick = { selectedTab = 2 },
                    icon = { Icon(Icons.AutoMirrored.Filled.ListAlt, contentDescription = null) },
                    label = { Text("Log") }
                )
                NavigationBarItem(
                    selected = selectedTab == 3,
                    onClick = { selectedTab = 3 },
                    icon = { Icon(Icons.Default.BarChart, contentDescription = null) },
                    label = { Text("Analytics") }
                )
                NavigationBarItem(
                    selected = selectedTab == 4,
                    onClick = { selectedTab = 4 },
                    icon = { Icon(Icons.Default.Settings, contentDescription = null) },
                    label = { Text("Settings") }
                )
            }
        }
    ) { innerPadding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(bottom = innerPadding.calculateBottomPadding())
        ) {
            when (selectedTab) {
                0 -> TodayScreen(
                    state = state,
                    onRefresh = onRefreshAll,
                    onToggleWinterTimings = onToggleWinterTimings,
                    onSetDayMode = onSetDayMode,
                    onToggleLiveShiftNotification = onToggleLiveShiftNotification,
                    onOpenESProSignIn = onOpenESProSignIn
                )
                1 -> PayPeriodScreen(
                    state = state,
                    hasCachedBothPeriodMonths = hasCachedBothPeriodMonths,
                    onStepPeriod = onStepPayPeriod,
                    onJumpToCurrentPeriod = onJumpToCurrentPayPeriod,
                    onSetCycleStartDay = onSetPayPeriodCycleStartDay,
                    onSyncPeriod = onSyncPayPeriod,
                    onSetPlannedOverride = onSetPlannedOverride,
                    onClearPlannedLeaves = onClearPlannedLeaves,
                    onToggleThirdSaturdayWorking = onToggleThirdSat,
                    onToggleSaturdayFullDay = onToggleSaturdayFullDay,
                    onToggleHalfDayCredit = onToggleHalfDayCredit,
                    onToggleHoliday = onToggleHoliday,
                    onAddCustomHoliday = onAddCustomHoliday,
                    onRemoveCustomHoliday = onRemoveCustomHoliday,
                    onOpenESProSignIn = onOpenESProSignIn
                )
                2 -> LogScreen(
                    state = state,
                    onStepMonth = onStepMonth,
                    onRefresh = onRefreshAll,
                    onSetDayMode = onSetDayMode,
                    onExportCsv = onExportCsv
                )
                3 -> AnalyticsScreen(state = state)
                4 -> SettingsScreen(
                    state = state,
                    onUpdatePolicy = onUpdatePolicy,
                    onSetPayPeriodCycleStartDay = onSetPayPeriodCycleStartDay,
                    onSetThreeHalfDaysEqualOneFull = onSetThreeHalfDaysEqualOneFull,
                    onSetReleaseSessionAfterSync = onSetReleaseAfterSync,
                    onSetNotificationsEnabled = onSetNotificationsEnabled,
                    onSetLiveShiftNotificationEnabled = onToggleLiveShiftNotification,
                    onSetAutoRefreshMinutes = onSetAutoRefreshMinutes,
                    onEndPortalSession = onEndPortalSession,
                    onSignOut = onSignOut,
                    onSetEsproFallbackEnabled = onSetEsproFallbackEnabled,
                    onOpenESProSignIn = onOpenESProSignIn,
                    onClearESProSession = onClearESProSession,
                    onSyncWidgetNow = onSyncWidgetNow,
                    onCheckForUpdates = onCheckForUpdates
                )
            }
        }
    }
}
