import AppKit
import SwiftUI
import Observation
import KPAttendanceCore

public enum DesktopWidgetSize: String, CaseIterable, Identifiable {
    case compact = "Compact"
    case standard = "Standard"

    public var id: String { rawValue }

    var dimensions: CGSize {
        switch self {
        case .compact: return CGSize(width: 222, height: 132)
        case .standard: return CGSize(width: 344, height: 146)
        }
    }
}

public enum DesktopWidgetLayer: String, CaseIterable, Identifiable {
    case desktop = "Desktop"
    case floating = "Floating"

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .desktop: return "Pin to Desktop"
        case .floating: return "Float Above Windows"
        }
    }
}

/// Borderless, non-activating panel for the macOS Desktop Widget.
final class DesktopWidgetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
@Observable
final class DesktopWidgetController {
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Keys.enabled)
            syncVisibility()
        }
    }

    var sizeMode: DesktopWidgetSize {
        didSet {
            defaults.set(sizeMode.rawValue, forKey: Keys.size)
            applyPanelSizeAndPosition()
        }
    }

    var layerMode: DesktopWidgetLayer {
        didSet {
            defaults.set(layerMode.rawValue, forKey: Keys.layer)
            applyPanelLevel()
        }
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var panel: DesktopWidgetPanel?
    @ObservationIgnored private var moveObserver: NSObjectProtocol?
    @ObservationIgnored private weak var store: AttendanceStore?
    @ObservationIgnored private weak var payStore: PayPeriodStore?
    @ObservationIgnored private var openDashboardAction: (() -> Void)?

    private enum Keys {
        static let enabled = "kp.macos.desktopWidget.enabled"
        static let size = "kp.macos.desktopWidget.size"
        static let layer = "kp.macos.desktopWidget.layer"
        static let originX = "kp.macos.desktopWidget.originX"
        static let originY = "kp.macos.desktopWidget.originY"
    }

    init() {
        if defaults.object(forKey: Keys.enabled) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = defaults.bool(forKey: Keys.enabled)
        }
        let rawSize = defaults.string(forKey: Keys.size) ?? DesktopWidgetSize.standard.rawValue
        self.sizeMode = DesktopWidgetSize(rawValue: rawSize) ?? .standard
        let rawLayer = defaults.string(forKey: Keys.layer) ?? DesktopWidgetLayer.desktop.rawValue
        self.layerMode = DesktopWidgetLayer(rawValue: rawLayer) ?? .desktop
    }

    func attach(
        store: AttendanceStore,
        payStore: PayPeriodStore,
        openDashboard: @escaping () -> Void
    ) {
        self.store = store
        self.payStore = payStore
        self.openDashboardAction = openDashboard
        syncVisibility()
    }

    func resetPosition() {
        defaults.removeObject(forKey: Keys.originX)
        defaults.removeObject(forKey: Keys.originY)
        applyDefaultPosition()
    }

    func closeAll() {
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
            self.moveObserver = nil
        }
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    private func syncVisibility() {
        if isEnabled {
            ensurePanelCreated()
            panel?.orderFrontRegardless()
        } else {
            panel?.orderOut(nil)
        }
    }

    private func ensurePanelCreated() {
        guard panel == nil, let store, let payStore else { return }
        let size = sizeMode.dimensions
        let rect = initialFrame(for: size)

        let panel = DesktopWidgetPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let rootView = DesktopWidgetView(
            store: store,
            payStore: payStore,
            controller: self,
            onOpenDashboard: { [weak self] in
                self?.openDashboardAction?()
            }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        self.panel = panel
        applyPanelLevel()

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: panel,
            queue: .main
        ) { [weak self, weak panel] _ in
            Task { @MainActor in
                guard let panel else { return }
                self?.saveOrigin(panel.frame.origin)
            }
        }
    }

    private func applyPanelLevel() {
        guard let panel else { return }
        switch layerMode {
        case .desktop:
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            panel.level = NSWindow.Level(rawValue: desktopLevel)
        case .floating:
            panel.level = .floating
        }
    }

    private func applyPanelSizeAndPosition() {
        guard let panel else { return }
        let newSize = sizeMode.dimensions
        let currentFrame = panel.frame
        let newX = currentFrame.maxX - newSize.width
        let newY = currentFrame.maxY - newSize.height
        let candidate = NSRect(origin: CGPoint(x: newX, y: newY), size: newSize)
        let clamped = clampToScreen(candidate)
        panel.setFrame(clamped, display: true, animate: true)
        saveOrigin(clamped.origin)
    }

    private func applyDefaultPosition() {
        guard let panel else { return }
        let frame = defaultFrame(for: sizeMode.dimensions)
        panel.setFrame(frame, display: true, animate: true)
        saveOrigin(frame.origin)
    }

    private func initialFrame(for size: CGSize) -> NSRect {
        if defaults.object(forKey: Keys.originX) != nil && defaults.object(forKey: Keys.originY) != nil {
            let x = defaults.double(forKey: Keys.originX)
            let y = defaults.double(forKey: Keys.originY)
            return clampToScreen(NSRect(origin: CGPoint(x: x, y: y), size: size))
        }
        return defaultFrame(for: size)
    }

    private func defaultFrame(for size: CGSize) -> NSRect {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        return NSRect(
            x: visible.maxX - size.width - 20,
            y: visible.maxY - size.height - 20,
            width: size.width,
            height: size.height
        )
    }

    private func clampToScreen(_ rect: NSRect) -> NSRect {
        let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(rect) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return rect }
        let minX = visible.minX + 8
        let maxX = max(minX, visible.maxX - rect.width - 8)
        let minY = visible.minY + 8
        let maxY = max(minY, visible.maxY - rect.height - 8)
        return NSRect(
            x: min(max(rect.origin.x, minX), maxX),
            y: min(max(rect.origin.y, minY), maxY),
            width: rect.width,
            height: rect.height
        )
    }

    private func saveOrigin(_ origin: CGPoint) {
        defaults.set(origin.x, forKey: Keys.originX)
        defaults.set(origin.y, forKey: Keys.originY)
    }
}
