import AppKit
import SwiftUI

@MainActor
final class WheelController {
    private let panel: NonActivatingPanel
    private let captureView: WheelCaptureView
    let viewModel = WheelViewModel()

    /// Visual center of the wheel panel on screen (clamped inside visibleFrame)
    private var wheelCenterScreen: CGPoint = .zero
    /// Actual starting cursor coordinate for drag-mode flicks (prevents edge-clamping misfires!)
    private var gestureAnchorScreen: CGPoint = .zero
    private var isPreviewSession: Bool = false

    private var globalMouseMoveMonitor: Any?
    private var localMouseMoveMonitor: Any?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var keyMonitor: Any?
    private var localKeyMonitor: Any?
    private var hideWorkItem: DispatchWorkItem?

    var onHoverSectorChanged: ((WheelDirection?) -> Void)?
    var onSelectDirection: ((WheelDirection, Bool) -> Void)?
    var onDismiss: (() -> Void)?

    var isShowing: Bool {
        viewModel.isVisible
    }

    init() {
        let size = WheelViewModel.panelSize
        let rect = NSRect(x: 0, y: 0, width: size, height: size)
        self.panel = NonActivatingPanel(contentRect: rect)
        self.panel.ignoresMouseEvents = true
        self.panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)

        let container = WheelCaptureView(frame: rect)
        let hosting = NSHostingView(rootView: RadialWheelView(viewModel: viewModel))
        hosting.frame = rect
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        self.captureView = container
        self.panel.contentView = container

        container.onMouseMoved = { [weak self] in
            self?.updateCursor(at: NSEvent.mouseLocation)
        }
        container.onLeftClick = { [weak self] in
            guard let self, self.viewModel.isVisible, self.viewModel.isStickyMode else { return }
            self.updateCursor(at: NSEvent.mouseLocation)
            if self.viewModel.pointerDistance <= WheelViewModel.activeOuterRadius + 18,
               self.viewModel.hoveredDirection != nil {
                _ = self.finishAndTrigger()
            } else {
                self.hide()
            }
        }
        container.onRightClick = { [weak self] in
            self?.hide()
        }
    }

    func show(
        at screenCenter: CGPoint,
        slots: [CommandSlot],
        sticky: Bool = false,
        previewLevels: [WheelDirection: Int] = [:],
        isPreview: Bool = false
    ) {
        hideWorkItem?.cancel()
        viewModel.activeBurst = nil

        let clampedCenter = clampCenterToScreen(screenCenter)
        self.wheelCenterScreen = clampedCenter
        // Anchor flicks to actual mouse position so edge-parked orbs start cleanly at (0,0) deadzone
        self.gestureAnchorScreen = sticky ? clampedCenter : NSEvent.mouseLocation
        self.isPreviewSession = isPreview

        let size = WheelViewModel.panelSize
        let origin = CGPoint(x: clampedCenter.x - size / 2, y: clampedCenter.y - size / 2)
        panel.setFrame(NSRect(origin: origin, size: CGSize(width: size, height: size)), display: true)

        viewModel.slots = slots
        viewModel.previewLevels = previewLevels
        viewModel.isStickyMode = sticky
        viewModel.hoveredDirection = nil
        viewModel.pointerDistance = 0
        viewModel.isVisible = true

        panel.ignoresMouseEvents = !sticky
        panel.orderFrontRegardless()
        updateCursor(at: NSEvent.mouseLocation)

        if sticky {
            installStickyMonitors()
        } else {
            installTrackingOnlyMonitors()
        }
    }

    func enterStickyMode() {
        guard viewModel.isVisible else { return }
        viewModel.isStickyMode = true
        // In click-to-select mode, hover matches the visual wheel center 1:1
        gestureAnchorScreen = wheelCenterScreen
        panel.ignoresMouseEvents = false
        installStickyMonitors()
        updateCursor(at: NSEvent.mouseLocation)
    }

    func updateCursor(at screenPoint: CGPoint) {
        let origin = viewModel.isStickyMode ? wheelCenterScreen : gestureAnchorScreen
        let dx = screenPoint.x - origin.x
        let dy = screenPoint.y - origin.y
        let distance = hypot(dx, dy)
        viewModel.pointerDistance = distance

        if distance > 2 {
            // Convert AppKit (+Y up) to SwiftUI (+Y down) angle in degrees
            viewModel.pointerAngleDegrees = atan2(-dy, dx) * 180.0 / .pi
        }

        let deadzone = effectiveDeadzone(dx: dx, dy: dy, from: origin)
        let newDirection = WheelDirection.fromAppKitDelta(
            dx: dx,
            dy: dy,
            deadzone: deadzone
        )

        if newDirection != viewModel.hoveredDirection {
            viewModel.hoveredDirection = newDirection
            if newDirection != nil {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                onHoverSectorChanged?(newDirection)
            }
        }
    }

    /// Lowers the deadzone adaptively when flicking toward a nearby screen edge (< 56pt),
    /// ensuring edge-snapped orbs can effortlessly trigger the sector facing the screen border.
    private func effectiveDeadzone(dx: CGFloat, dy: CGFloat, from origin: CGPoint) -> CGFloat {
        let base = WheelViewModel.deadzoneRadius
        guard !viewModel.isStickyMode,
              let screen = NSScreen.nearest(to: origin) ?? NSScreen.main else {
            return base
        }

        let bounds = screen.visibleFrame.contains(origin) ? screen.visibleFrame : screen.frame
        let distToEdge: CGFloat
        if abs(dx) >= abs(dy) {
            distToEdge = dx >= 0 ? max(0, bounds.maxX - origin.x) : max(0, origin.x - bounds.minX)
        } else {
            distToEdge = dy >= 0 ? max(0, bounds.maxY - origin.y) : max(0, origin.y - bounds.minY)
        }

        guard distToEdge < 56 else { return base }
        return min(base, max(6, distToEdge * 0.55))
    }

    func finishAndTrigger() -> WheelDirection? {
        let selected = viewModel.hoveredDirection
        let wasPreview = isPreviewSession
        if let selected {
            let slot = viewModel.slot(for: selected)
            if slot.isEmpty {
                hide()
            } else if onSelectDirection == nil {
                hideWithBurst(slot: slot, level: wasPreview ? 1 : (viewModel.previewLevels[selected] ?? 1))
            } else {
                // Dismiss wheel immediately; onSelectDirection will call hideWithBurst(slot:level:)
                // with the authoritative recorded escalation level.
                hide()
            }
            onSelectDirection?(selected, wasPreview)
        } else {
            hide()
        }
        return selected
    }

    func hide() {
        hideWorkItem?.cancel()
        removeMonitors()
        let wasVisible = viewModel.isVisible
        isPreviewSession = false
        viewModel.isVisible = false
        viewModel.isStickyMode = false
        viewModel.hoveredDirection = nil
        viewModel.pointerDistance = 0
        panel.ignoresMouseEvents = true

        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.viewModel.isVisible, self.viewModel.activeBurst == nil else { return }
            self.panel.orderOut(nil)
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)

        if wasVisible {
            onDismiss?()
        }
    }

    func hideWithBurst(slot: CommandSlot, level: Int = 1) {
        hideWorkItem?.cancel()
        removeMonitors()
        let wasVisible = viewModel.isVisible
        let clampedLevel = max(1, min(level, 3))

        isPreviewSession = false
        viewModel.isVisible = false
        viewModel.isStickyMode = false
        viewModel.hoveredDirection = nil
        viewModel.pointerDistance = 0
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()

        viewModel.activeBurst = PingBurstState(
            iconName: slot.icon,
            colorHex: slot.colorHex,
            title: slot.displayTitle,
            level: clampedLevel
        )

        let burstDuration: TimeInterval = clampedLevel >= 3 ? 0.78 : (clampedLevel == 2 ? 0.62 : 0.50)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.viewModel.activeBurst = nil
            if !self.viewModel.isVisible {
                self.panel.orderOut(nil)
            }
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + burstDuration, execute: work)

        if wasVisible {
            onDismiss?()
        }
    }

    private func clampCenterToScreen(_ point: CGPoint) -> CGPoint {
        let screen = NSScreen.nearest(to: point) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return point }
        let margin = WheelViewModel.panelSize / 2.0
        let minX = visible.minX + margin
        let maxX = visible.maxX - margin
        let minY = visible.minY + margin
        let maxY = visible.maxY - margin
        let x = minX <= maxX ? min(max(point.x, minX), maxX) : visible.midX
        let y = minY <= maxY ? min(max(point.y, minY), maxY) : visible.midY
        return CGPoint(x: x, y: y)
    }

    private func installTrackingOnlyMonitors() {
        removeMonitors()
        globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor in
                self?.updateCursor(at: NSEvent.mouseLocation)
            }
        }
        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            Task { @MainActor in
                self?.updateCursor(at: NSEvent.mouseLocation)
            }
            return event
        }
        // Right-click or Esc cancels even mid-drag (both globally and when HexPing is frontmost)
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.hide()
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.viewModel.isVisible else { return false }
                self.hide()
                return true
            }
            return consumed ? nil : event
        }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor in
                    self?.hide()
                }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let code = event.keyCode
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.viewModel.isVisible, code == 53 else { return false }
                self.hide()
                return true
            }
            return consumed ? nil : event
        }
    }

    private func installStickyMonitors() {
        removeMonitors()

        globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor in
                self?.updateCursor(at: NSEvent.mouseLocation)
            }
        }
        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            Task { @MainActor in
                self?.updateCursor(at: NSEvent.mouseLocation)
            }
            return event
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.viewModel.isVisible, self.viewModel.isStickyMode else { return }
                self.hide()
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            let clickedWindowNumber = event.windowNumber
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.viewModel.isVisible, self.viewModel.isStickyMode else { return false }
                // Allow clicks inside the wheel panel itself to hit WheelCaptureView; dismiss on clicks elsewhere in HexPing.
                if clickedWindowNumber != self.panel.windowNumber {
                    self.hide()
                    return true
                }
                return false
            }
            return consumed ? nil : event
        }

        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let code = event.keyCode
            if code == 53 { // Escape
                Task { @MainActor in
                    self?.hide()
                }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let code = event.keyCode
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.viewModel.isVisible, code == 53 else { return false }
                self.hide()
                return true
            }
            return consumed ? nil : event
        }
    }

    private func removeMonitors() {
        if let m = globalMouseMoveMonitor { NSEvent.removeMonitor(m); globalMouseMoveMonitor = nil }
        if let m = localMouseMoveMonitor { NSEvent.removeMonitor(m); localMouseMoveMonitor = nil }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
        if let m = localClickMonitor { NSEvent.removeMonitor(m); localClickMonitor = nil }
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
    }
}

private final class WheelCaptureView: NSView {
    var onMouseMoved: (() -> Void)?
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?

    private var trackingArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        onMouseMoved?()
    }

    override func mouseDown(with event: NSEvent) {
        onLeftClick?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }
}
