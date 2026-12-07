import SwiftUI
import KPAttendanceCore

struct DesktopWidgetView: View {
    @Bindable var store: AttendanceStore
    @Bindable var payStore: PayPeriodStore
    @Bindable var controller: DesktopWidgetController
    let onOpenDashboard: () -> Void

    @State private var isHovering = false

    var body: some View {
        let size = controller.sizeMode.dimensions

        Group {
            if controller.sizeMode == .compact {
                compactBody
            } else {
                standardBody
            }
        }
        .padding(14)
        .frame(width: size.width, height: size.height)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            if isHovering {
                hoverToolbar
                    .padding(10)
                    .transition(.opacity)
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .onTapGesture(count: 2) {
            onOpenDashboard()
        }
        .contextMenu {
            Button("Open Dashboard") {
                onOpenDashboard()
            }
            if store.hasSavedCredentials {
                Button("Sync Now") {
                    Task {
                        await store.refreshAll()
                        payStore.absorbCachedSnapshots()
                    }
                }
            }
            Divider()
            Picker("Widget Size", selection: $controller.sizeMode) {
                ForEach(DesktopWidgetSize.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            Picker("Layer", selection: $controller.layerMode) {
                ForEach(DesktopWidgetLayer.allCases) { layer in
                    Text(layer.title).tag(layer)
                }
            }
            Button("Reset Position") {
                controller.resetPosition()
            }
            Divider()
            Button("Hide Desktop Widget") {
                controller.isEnabled = false
            }
        }
    }

    private var hoverToolbar: some View {
        HStack(spacing: 4) {
            if store.hasSavedCredentials {
                Button {
                    Task {
                        await store.refreshAll()
                        payStore.absorbCachedSnapshots()
                    }
                } label: {
                    Image(systemName: store.isLoading ? "hourglass" : "arrow.clockwise")
                        .font(.caption2.weight(.semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .background(.thinMaterial, in: Circle())
                .disabled(store.isLoading)
                .help("Sync KnowledgePro")
            }

            Button {
                controller.sizeMode = controller.sizeMode == .compact ? .standard : .compact
            } label: {
                Image(systemName: controller.sizeMode == .compact
                      ? "arrow.up.left.and.arrow.down.right"
                      : "arrow.down.right.and.arrow.up.left")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .background(.thinMaterial, in: Circle())
            .help("Switch Widget Size")

            Button {
                onOpenDashboard()
            } label: {
                Image(systemName: "macwindow")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .background(.thinMaterial, in: Circle())
            .help("Open Dashboard")

            Button {
                controller.isEnabled = false
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .background(.thinMaterial, in: Circle())
            .help("Hide Desktop Widget (re-enable from Menu Bar)")
        }
    }

    // MARK: - Compact (Small) Desktop Widget

    @ViewBuilder
    private var compactBody: some View {
        let eval = payStore.evaluation
        let pct = eval.currentPercentage

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(todayTint)
                    .frame(width: 7, height: 7)
                Text(todayStatusTitle)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if store.policy.winterTimingsEnabled {
                    Image(systemName: "snowflake")
                        .font(.caption2)
                        .foregroundStyle(.cyan)
                }

                if store.isUsingFallbackData {
                    Text("ESPro")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.blue.opacity(0.15), in: Capsule())
                }

                Spacer()
            }

            if !store.hasSavedCredentials {
                Spacer()
                Text("Sign in to KP")
                    .font(.headline)
                Button("Open App") { onOpenDashboard() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
            } else if let today = store.todayRecord {
                let mode = store.mode(for: today)
                let worked = today.workedDuration(at: store.now, policy: store.policy, mode: mode)
                let target = store.policy.targetSeconds(for: today.date, mode: mode)
                let progress = target > 0 ? min(max(worked / target, 0), 1.0) : 1.0

                Text(today.status == .inProgress
                     ? TimeFormatting.hms(worked)
                     : (today.inDate != nil ? TimeFormatting.hoursMinutes(worked) : today.status.label))
                    .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                if target > 0 && today.inDate != nil {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.12))
                            Capsule()
                                .fill(todayTint)
                                .frame(width: max(4, geo.size.width * progress))
                        }
                    }
                    .frame(height: 5)
                }

                Spacer(minLength: 0)

                HStack {
                    if let targetOut = today.targetPunchOutDate(policy: store.policy, mode: mode),
                       today.status == .inProgress {
                        Text("Out \(TimeFormatting.timeOfDay12h(targetOut))")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if let inD = today.inDate {
                        Text("In \(TimeFormatting.timeOfDay12h(inD))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No campus hours")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if let pct {
                        Text(String(format: "%.1f%%", pct))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((pct >= payStore.targetPercentage ? Color.green : Color.red).opacity(0.16), in: Capsule())
                            .foregroundStyle(pct >= payStore.targetPercentage ? Color.green : Color.red)
                    }
                }
            } else {
                Spacer()
                Text("Waiting for sync…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Standard (Medium) Desktop Widget

    @ViewBuilder
    private var standardBody: some View {
        let eval = payStore.evaluation
        let pct = eval.currentPercentage

        HStack(spacing: 14) {
            // Left: Today Live Timer
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(todayTint)
                        .frame(width: 7, height: 7)
                    Text(todayStatusTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if store.policy.winterTimingsEnabled {
                        HStack(spacing: 2) {
                            Image(systemName: "snowflake")
                            Text("+1h")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.cyan.opacity(0.12), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }

                if !store.hasSavedCredentials {
                    Spacer()
                    Text("Not Signed In")
                        .font(.headline)
                    Button("Open Dashboard") { onOpenDashboard() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Spacer()
                } else if let today = store.todayRecord {
                    let mode = store.mode(for: today)
                    let worked = today.workedDuration(at: store.now, policy: store.policy, mode: mode)
                    let target = store.policy.targetSeconds(for: today.date, mode: mode)
                    let progress = target > 0 ? min(max(worked / target, 0), 1.0) : 1.0

                    Text(today.status == .inProgress
                         ? TimeFormatting.hms(worked)
                         : (today.inDate != nil ? TimeFormatting.hoursMinutes(worked) : today.status.label))
                        .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    if target > 0 && today.inDate != nil {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.12))
                                Capsule()
                                    .fill(todayTint)
                                    .frame(width: max(4, geo.size.width * progress))
                            }
                        }
                        .frame(height: 5)
                    }

                    Spacer(minLength: 0)

                    HStack(spacing: 6) {
                        if let inD = today.inDate {
                            Text("In \(TimeFormatting.timeOfDay12h(inD))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if let targetOut = today.targetPunchOutDate(policy: store.policy, mode: mode),
                           today.status == .inProgress {
                            Text("• Out \(TimeFormatting.timeOfDay12h(targetOut))")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.orange)
                        } else if let outD = today.outDate {
                            Text("• Out \(TimeFormatting.timeOfDay12h(outD))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                } else {
                    Spacer()
                    Text("Waiting for sync…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            // Right: 85% Pay Period Summary
            VStack(alignment: .leading, spacing: 5) {
                Text("85% CYCLE")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)

                if let pct {
                    let safe = pct + 1e-6 >= payStore.targetPercentage
                    Text(String(format: "%.1f%%", pct))
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(safe ? AppTheme.metColor : AppTheme.deficitColor)
                } else {
                    Text("—")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                let budget = eval.remainingLeaveBudgetWeight
                Text(budget >= 0
                     ? String(format: "%.1fd leave left", budget)
                     : String(format: "Over by %.1fd", abs(budget)))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(budget >= 0 ? .primary : AppTheme.deficitColor)
                    .lineLimit(1)

                Spacer(minLength: 0)

                Text(payStore.selectedPeriod.displayTitle)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(width: 112, alignment: .leading)
        }
    }

    private var todayStatusTitle: String {
        guard let today = store.todayRecord else { return "Today" }
        switch today.status {
        case .inProgress: return "Clocked In"
        case .present: return "Completed"
        case .sunday: return "Sunday"
        case .holiday: return "Holiday"
        case .absent: return "Absent"
        case .partial: return "Partial"
        case .other: return today.status.label
        }
    }

    private var todayTint: Color {
        guard let today = store.todayRecord else { return .secondary }
        let mode = store.mode(for: today)
        return today.badgeColor(policy: store.policy, mode: mode, at: store.now)
    }
}
