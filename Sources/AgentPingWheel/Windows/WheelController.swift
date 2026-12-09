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

    private var globalMouseMoveMonitor: Any?
    private var localMouseMoveMonitor: Any?
    private var globalClickMonitor: Any?
    private var keyMonitor: Any?
    private var hideWorkItem: DispatchWorkItem?

    var onHoverSectorChanged: ((WheelDirection?) -> Void)?
    var onSelectDirection: ((WheelDirection) -> Void)?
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

    func show(at screenCenter: CGPoint, slots: [CommandSlot], sticky: Bool = false) {
        hideWorkItem?.cancel()
        viewModel.activeBurst = nil

        let clampedCenter = clampCenterToScreen(screenCenter)
        self.wheelCenterScreen = clampedCenter
        // Anchor flicks to actual mouse position so edge-parked orbs start cleanly at (0,0) deadzone
        self.gestureAnchorScreen = sticky ? clampedCenter : NSEvent.mouseLocation

        let size = WheelViewModel.panelSize
        let origin = CGPoint(x: clampedCenter.x - size / 2, y: clampedCenter.y - size / 2)
        panel.setFrame(NSRect(origin: origin, size: CGSize(width: size, height: size)), display: true)

        viewModel.slots = slots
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

        let newDirection = WheelDirection.fromAppKitDelta(
            dx: dx,
            dy: dy,
            deadzone: WheelViewModel.deadzoneRadius
        )

        if newDirection != viewModel.hoveredDirection {
            viewModel.hoveredDirection = newDirection
            if newDirection != nil {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                onHoverSectorChanged?(newDirection)
            }
        }
    }

    func finishAndTrigger() -> WheelDirection? {
        let selected = viewModel.hoveredDirection
        if let selected {
            let slot = viewModel.slot(for: selected)
            if !slot.isEmpty {
                hideWithBurst(slot: slot)
            } else {
                hide()
            }
            onSelectDirection?(selected)
        } else {
            hide()
        }
        return selected
    }

    func hide() {
        hideWorkItem?.cancel()
        removeMonitors()
        let wasVisible = viewModel.isVisible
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

    private func hideWithBurst(slot: CommandSlot) {
        hideWorkItem?.cancel()
        removeMonitors()
        let wasVisible = viewModel.isVisible

        viewModel.isVisible = false
        viewModel.isStickyMode = false
        viewModel.hoveredDirection = nil
        viewModel.pointerDistance = 0
        panel.ignoresMouseEvents = true

        viewModel.activeBurst = PingBurstState(
            iconName: slot.icon,
            colorHex: slot.colorHex,
            title: slot.displayTitle
        )

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.viewModel.activeBurst = nil
            if !self.viewModel.isVisible {
                self.panel.orderOut(nil)
            }
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.48, execute: work)

        if wasVisible {
            onDismiss?()
        }
    }

    private func clampCenterToScreen(_ point: CGPoint) -> CGPoint {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main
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
        // Right-click or Esc cancels even mid-drag
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.hide()
            }
        }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor in
                    self?.hide()
                }
            }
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

        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let code = event.keyCode
            if code == 53 { // Escape
                Task { @MainActor in
                    self?.hide()
                }
            }
        }
    }

    private func removeMonitors() {
        if let m = globalMouseMoveMonitor { NSEvent.removeMonitor(m); globalMouseMoveMonitor = nil }
        if let m = localMouseMoveMonitor { NSEvent.removeMonitor(m); localMouseMoveMonitor = nil }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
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
