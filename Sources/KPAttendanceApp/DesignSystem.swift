import SwiftUI
import KPAttendanceCore

enum AppTheme {
    static let accentGradient = LinearGradient(
        colors: [Color(red: 0.12, green: 0.56, blue: 0.96), Color(red: 0.25, green: 0.78, blue: 0.68)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let metColor = Color(red: 0.16, green: 0.72, blue: 0.45)
    static let activeColor = Color(red: 0.95, green: 0.58, blue: 0.12)
    static let deficitColor = Color(red: 0.90, green: 0.30, blue: 0.32)
    static let offDayColor = Color(red: 0.45, green: 0.52, blue: 0.78)
}

extension AttendanceDay {
    func badgeColor(
        policy: SchedulePolicy,
        mode: DayScheduleMode = .standard,
        at now: Date
    ) -> Color {
        switch status {
        case .present:
            return meetsTarget(policy: policy, mode: mode, at: now) ? AppTheme.metColor : AppTheme.activeColor
        case .inProgress:
            return meetsTarget(policy: policy, mode: mode, at: now) ? AppTheme.metColor : AppTheme.activeColor
        case .absent:
            return AppTheme.deficitColor
        case .partial:
            return meetsTarget(policy: policy, mode: mode, at: now) ? AppTheme.metColor : AppTheme.deficitColor
        case .sunday, .holiday:
            return AppTheme.offDayColor
        case .other:
            return .secondary
        }
    }
}

struct SurfaceCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.regularMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

extension View {
    func surfaceCard(cornerRadius: CGFloat = 16, padding: CGFloat = 18) -> some View {
        modifier(SurfaceCardModifier(cornerRadius: cornerRadius, padding: padding))
    }
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct CircularProgressRing: View {
    let progress: Double
    let lineWidth: CGFloat
    let tint: Color

    var clampedProgress: Double {
        min(max(progress, 0), 1)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.09), lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: clampedProgress)
                .stroke(
                    AngularGradient(
                        colors: [tint.opacity(0.75), tint],
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360 * clampedProgress)
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.45), value: clampedProgress)
        }
    }
}
