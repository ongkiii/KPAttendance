package com.angkit.kpattendance.widget

import android.content.Context
import android.content.res.Configuration
import android.graphics.Color as AndroidColor
import android.os.SystemClock
import android.widget.RemoteViews
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.ActionParameters
import androidx.glance.action.actionStartActivity
import androidx.glance.action.clickable
import androidx.glance.appwidget.AndroidRemoteViews
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.appwidget.updateAll
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Column
import androidx.glance.layout.ColumnScope
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextAlign
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.angkit.kpattendance.MainActivity
import com.angkit.kpattendance.R
import com.angkit.kpattendance.core.model.AttendanceDataSource
import com.angkit.kpattendance.core.model.SharedPunchSnapshot
import com.angkit.kpattendance.core.storage.WidgetSnapshotStore
import com.angkit.kpattendance.core.sync.AttendanceSyncWorker
import com.angkit.kpattendance.core.util.IstTime
import com.angkit.kpattendance.core.util.TimeFormatting
import kotlinx.coroutines.runBlocking
import java.util.Locale

class KPAttendanceWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = KPAttendanceGlanceWidget()
}

class RefreshWidgetAction : ActionCallback {
    override suspend fun onAction(
        context: Context,
        glanceId: GlanceId,
        parameters: ActionParameters
    ) {
        AttendanceSyncWorker.enqueueImmediateSync(context)
        KPAttendanceGlanceWidget().update(context, glanceId)
    }
}

class KPAttendanceGlanceWidget : GlanceAppWidget() {

    override val sizeMode: SizeMode = SizeMode.Responsive(
        setOf(
            DpSize(140.dp, 110.dp),
            DpSize(250.dp, 120.dp)
        )
    )

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val snapshot = WidgetSnapshotStore(context).load()
        provideContent {
            GlanceTheme {
                WidgetRoot(snapshot = snapshot)
            }
        }
    }

    @Composable
    private fun WidgetRoot(snapshot: SharedPunchSnapshot?) {
        val size = LocalSize.current
        val context = LocalContext.current
        val isDark = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES
        val bgColor = if (isDark) Color(0xFF161B22) else Color(0xFFF6F8FA)
        val primaryText = if (isDark) Color(0xFFF0F6FC) else Color(0xFF111827)
        val secondaryText = if (isDark) Color(0xFF8B949E) else Color(0xFF4B5563)

        val isWide = size.width >= 230.dp

        Column(
            modifier = GlanceModifier
                .fillMaxSize()
                .background(ColorProvider(bgColor))
                .cornerRadius(20.dp)
                .padding(14.dp)
                .clickable(actionStartActivity<MainActivity>())
        ) {
            if (snapshot == null) {
                EmptyWidgetBody(primaryText = primaryText, secondaryText = secondaryText)
            } else if (isWide) {
                WideWidgetBody(
                    snap = snapshot,
                    isDark = isDark,
                    primaryText = primaryText,
                    secondaryText = secondaryText
                )
            } else {
                CompactWidgetBody(
                    snap = snapshot,
                    isDark = isDark,
                    primaryText = primaryText,
                    secondaryText = secondaryText
                )
            }
        }
    }

    @Composable
    private fun HeaderRow(
        snap: SharedPunchSnapshot,
        secondaryText: Color
    ) {
        Row(
            modifier = GlanceModifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            val tagColor = if (snap.isActivePunch) Color(0xFFF59E0B) else Color(0xFF16A34A)
            Text(
                text = if (snap.isSaturday) "● SAT" else "● TODAY",
                style = TextStyle(
                    color = ColorProvider(tagColor),
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold
                )
            )
            if (snap.dataSource == AttendanceDataSource.ESPRO_FALLBACK) {
                Spacer(modifier = GlanceModifier.width(6.dp))
                Text(
                    text = "ESPro",
                    style = TextStyle(
                        color = ColorProvider(Color(0xFF3B82F6)),
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold
                    )
                )
            }
            Spacer(modifier = GlanceModifier.defaultWeight())
            Text(
                text = "↻ Sync",
                modifier = GlanceModifier
                    .clickable(actionRunCallback<RefreshWidgetAction>())
                    .padding(horizontal = 6.dp, vertical = 2.dp),
                style = TextStyle(
                    color = ColorProvider(secondaryText),
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Medium
                )
            )
        }
    }

    @Composable
    private fun ChronometerBlock(effectiveStartMillis: Long, isDark: Boolean) {
        val context = LocalContext.current
        val nowWall = IstTime.nowMillis()
        val elapsedMillis = maxOf(0L, nowWall - effectiveStartMillis)
        val base = SystemClock.elapsedRealtime() - elapsedMillis
        val rv = RemoteViews(context.packageName, R.layout.widget_chronometer).apply {
            setChronometer(R.id.widget_chronometer, base, null, true)
            setTextColor(
                R.id.widget_chronometer,
                if (isDark) AndroidColor.rgb(240, 246, 252) else AndroidColor.rgb(17, 24, 39)
            )
        }
        AndroidRemoteViews(remoteViews = rv)
    }

    @Composable
    private fun ColumnScope.CompactWidgetBody(
        snap: SharedPunchSnapshot,
        isDark: Boolean,
        primaryText: Color,
        secondaryText: Color
    ) {
        val now = IstTime.nowMillis()
        HeaderRow(snap = snap, secondaryText = secondaryText)
        Spacer(modifier = GlanceModifier.defaultWeight())

        Column(
            modifier = GlanceModifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (snap.isActivePunch) {
                val start = snap.effectiveStartMillis ?: snap.inMillis
                if (start != null) {
                    ChronometerBlock(effectiveStartMillis = start, isDark = isDark)
                }
                snap.targetOutMillis?.let { targetOut ->
                    val met = now >= targetOut
                    Text(
                        text = if (met) "Target Met ✓" else "Out ${TimeFormatting.timeOfDay12h(targetOut)}",
                        style = TextStyle(
                            color = ColorProvider(if (met) Color(0xFF16A34A) else Color(0xFFF59E0B)),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                            textAlign = TextAlign.Center
                        )
                    )
                }
            } else {
                val label = snap.completedDurationSeconds?.let { TimeFormatting.hoursMinutes(it) } ?: snap.statusLabel
                Text(
                    text = label,
                    style = TextStyle(
                        color = ColorProvider(primaryText),
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold,
                        textAlign = TextAlign.Center
                    )
                )
            }
        }

        Spacer(modifier = GlanceModifier.defaultWeight())

        snap.payPeriodCurrentPct?.let { pct ->
            val pctColor = if (pct >= 85.0) Color(0xFF16A34A) else Color(0xFFEF4444)
            Row(
                modifier = GlanceModifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = "85% Cycle: ",
                    style = TextStyle(color = ColorProvider(secondaryText), fontSize = 11.sp)
                )
                Text(
                    text = String.format(Locale.US, "%.0f%%", pct),
                    style = TextStyle(
                        color = ColorProvider(pctColor),
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold
                    )
                )
            }
        }
    }

    @Composable
    private fun ColumnScope.WideWidgetBody(
        snap: SharedPunchSnapshot,
        isDark: Boolean,
        primaryText: Color,
        secondaryText: Color
    ) {
        val now = IstTime.nowMillis()
        HeaderRow(snap = snap, secondaryText = secondaryText)
        Spacer(modifier = GlanceModifier.defaultWeight())

        Row(
            modifier = GlanceModifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(
                modifier = GlanceModifier.defaultWeight(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalAlignment = Alignment.CenterVertically
            ) {
                val targetLabel = if (snap.targetSeconds > 0.0) {
                    TimeFormatting.compactHoursMinutes(snap.targetSeconds)
                } else if (snap.isSaturday) {
                    "4h"
                } else {
                    "7h"
                }
                Text(
                    text = if (snap.isSaturday) "Saturday • Min $targetLabel" else "Weekday • Min $targetLabel",
                    style = TextStyle(
                        color = ColorProvider(secondaryText),
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Medium,
                        textAlign = TextAlign.Center
                    )
                )
                Spacer(modifier = GlanceModifier.height(2.dp))
                if (snap.isActivePunch) {
                    val start = snap.effectiveStartMillis ?: snap.inMillis
                    if (start != null) {
                        ChronometerBlock(effectiveStartMillis = start, isDark = isDark)
                    }
                    snap.inMillis?.let { inMs ->
                        Text(
                            text = "In ${TimeFormatting.timeOfDay12h(inMs)}",
                            style = TextStyle(
                                color = ColorProvider(secondaryText),
                                fontSize = 11.sp,
                                textAlign = TextAlign.Center
                            )
                        )
                    }
                    snap.targetOutMillis?.let { targetOut ->
                        val met = now >= targetOut
                        Text(
                            text = if (met) "Minimum Reached ✓" else "Target Out: ${TimeFormatting.timeOfDay12h(targetOut)}",
                            style = TextStyle(
                                color = ColorProvider(if (met) Color(0xFF16A34A) else Color(0xFFF59E0B)),
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                                textAlign = TextAlign.Center
                            )
                        )
                    }
                } else {
                    Text(
                        text = snap.completedDurationSeconds?.let { TimeFormatting.hms(it) } ?: snap.statusLabel,
                        style = TextStyle(
                            color = ColorProvider(primaryText),
                            fontSize = 20.sp,
                            fontWeight = FontWeight.Bold,
                            textAlign = TextAlign.Center
                        )
                    )
                    Text(
                        text = snap.statusLabel,
                        style = TextStyle(
                            color = ColorProvider(secondaryText),
                            fontSize = 11.sp,
                            textAlign = TextAlign.Center
                        )
                    )
                }
            }

            Spacer(modifier = GlanceModifier.width(12.dp))

            Column(
                modifier = GlanceModifier.defaultWeight(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = "85% PAY PERIOD",
                    style = TextStyle(
                        color = ColorProvider(secondaryText),
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                        textAlign = TextAlign.Center
                    )
                )
                Spacer(modifier = GlanceModifier.height(2.dp))
                val pct = snap.payPeriodCurrentPct
                if (pct != null) {
                    val pctColor = if (pct >= 85.0) Color(0xFF16A34A) else Color(0xFFEF4444)
                    Text(
                        text = String.format(Locale.US, "%.1f%%", pct),
                        style = TextStyle(
                            color = ColorProvider(pctColor),
                            fontSize = 20.sp,
                            fontWeight = FontWeight.Bold,
                            textAlign = TextAlign.Center
                        )
                    )
                } else {
                    Text(
                        text = "—",
                        style = TextStyle(
                            color = ColorProvider(primaryText),
                            fontSize = 20.sp,
                            fontWeight = FontWeight.Bold,
                            textAlign = TextAlign.Center
                        )
                    )
                }
                snap.payPeriodLeaveBudgetDays?.let { budget ->
                    Text(
                        text = String.format(Locale.US, "Leave left: %.1fd", budget),
                        style = TextStyle(
                            color = ColorProvider(secondaryText),
                            fontSize = 11.sp,
                            textAlign = TextAlign.Center
                        )
                    )
                }
                snap.payPeriodTitle?.let { title ->
                    Text(
                        text = title,
                        style = TextStyle(
                            color = ColorProvider(secondaryText),
                            fontSize = 10.sp,
                            textAlign = TextAlign.Center
                        ),
                        maxLines = 1
                    )
                }
            }
        }

        Spacer(modifier = GlanceModifier.defaultWeight())
    }

    @Composable
    private fun ColumnScope.EmptyWidgetBody(primaryText: Color, secondaryText: Color) {
        Column(modifier = GlanceModifier.fillMaxSize()) {
            Row(modifier = GlanceModifier.fillMaxWidth()) {
                Text(
                    text = "KP Attendance",
                    style = TextStyle(
                        color = ColorProvider(primaryText),
                        fontSize = 14.sp,
                        fontWeight = FontWeight.Bold
                    )
                )
                Spacer(modifier = GlanceModifier.defaultWeight())
                Text(
                    text = "↻ Sync",
                    modifier = GlanceModifier.clickable(actionRunCallback<RefreshWidgetAction>()),
                    style = TextStyle(color = ColorProvider(secondaryText), fontSize = 11.sp)
                )
            }
            Spacer(modifier = GlanceModifier.defaultWeight())
            Column(
                modifier = GlanceModifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = "Tap to open & sync live punch data.",
                    style = TextStyle(
                        color = ColorProvider(secondaryText),
                        fontSize = 12.sp,
                        textAlign = TextAlign.Center
                    )
                )
            }
            Spacer(modifier = GlanceModifier.defaultWeight())
        }
    }

    companion object {
        suspend fun refreshAll(context: Context) {
            runCatching {
                KPAttendanceGlanceWidget().updateAll(context.applicationContext)
            }
        }

        fun refreshAllBlocking(context: Context) {
            runBlocking { refreshAll(context) }
        }
    }
}
