import AppKit
import SwiftUI

@MainActor
final class OrbController {
    private let panel: NonActivatingPanel
    let viewModel = OrbViewModel()
    private let panelSize: CGFloat = 64

    private var flagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var isPanelMovingOrb = false
    private var panelMoveStartMouse: CGPoint = .zero
    private var panelMoveStartOrigin: CGPoint = .zero

    var onOpenSettings: (() -> Void)?
    var onOpenStats: (() -> Void)?
    var onResetPosition: (() -> Void)?
    var onToggleVisibility: (() -> Void)?
    var onQuit: (() -> Void)?
    var onPositionChanged: ((CGPoint) -> Void)?

    // Wheel interaction hooks
    var onBeginWheelDrag: ((CGPoint) -> Void)?
    var onUpdateWheelDrag: ((CGPoint) -> Void)?
    var onEndWheelDrag: ((Bool) -> Void)? // isTap

    init(initialOrigin: CGPoint?) {
        let origin = initialOrigin ?? OrbController.defaultOrigin(size: 64)
        self.panel = NonActivatingPanel(contentRect: NSRect(origin: origin, size: CGSize(width: 64, height: 64)))

        let container = OrbInteractionView(frame: NSRect(x: 0, y: 0, width: 64, height: 64))
        let hosting = NSHostingView(rootView: FloatingOrbView(viewModel: viewModel))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        container.onHoverChanged = { [weak self] hovering in
            self?.viewModel.isHovered = hovering
        }
        container.onMoveOrb = { [weak self] newOrigin in
            guard let self else { return }
            let clamped = self.clampOriginToScreen(newOrigin)
            self.panel.setFrameOrigin(clamped)
            self.onPositionChanged?(clamped)
        }
        container.onWheelDown = { [weak self] in
            guard let self else { return }
            self.viewModel.isWheelActive = true
            let center = CGPoint(x: self.panel.frame.midX, y: self.panel.frame.midY)
            self.onBeginWheelDrag?(center)
        }
        container.onWheelDrag = { [weak self] screenPoint in
            self?.onUpdateWheelDrag?(screenPoint)
        }
        container.onWheelUp = { [weak self] isTap in
            self?.onEndWheelDrag?(isTap)
        }
        container.onBuildContextMenu = { [weak self] in
            self?.buildContextMenu()
        }

        self.panel.contentView = container
        self.panel.onInterceptEvent = { [weak self] event in
            self?.handlePanelEvent(event) ?? false
        }
        installModifierMonitors()
    }

    /// Intercepts ⌘/⌥ + drag before NSWindow's background-window handler can swallow ⌘+leftMouseDown.
    private func handlePanelEvent(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            let flags = event.modifierFlags
            if flags.contains(.command) || flags.contains(.option) {
                isPanelMovingOrb = true
                panelMoveStartMouse = NSEvent.mouseLocation
                panelMoveStartOrigin = panel.frame.origin
                viewModel.isDraggingOrb = true
                return true
            }
            return false

        case .leftMouseDragged:
            guard isPanelMovingOrb else { return false }
            let current = NSEvent.mouseLocation
            let dx = current.x - panelMoveStartMouse.x
            let dy = current.y - panelMoveStartMouse.y
            let newOrigin = CGPoint(x: panelMoveStartOrigin.x + dx, y: panelMoveStartOrigin.y + dy)
            let clamped = clampOriginToScreen(newOrigin)
            panel.setFrameOrigin(clamped)
            onPositionChanged?(clamped)
            return true

        case .leftMouseUp:
            guard isPanelMovingOrb else { return false }
            isPanelMovingOrb = false
            viewModel.isDraggingOrb = false
            snapToScreenEdgeIfClose()
            return true

        default:
            return false
        }
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }

    var isVisible: Bool {
        panel.isVisible
    }

    func resetPosition() {
        let origin = OrbController.defaultOrigin(size: panelSize)
        panel.setFrameOrigin(origin)
        onPositionChanged?(origin)
    }

    func setWheelActive(_ active: Bool) {
        viewModel.isWheelActive = active
    }

    func setGeneratingAI(_ generating: Bool) {
        viewModel.isGeneratingAI = generating
    }

    func pulse(color: Color) {
        viewModel.triggerPulse(color: color)
    }

    static func defaultOrigin(size: CGFloat) -> CGPoint {
        guard let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else {
            return CGPoint(x: 900, y: 300)
        }
        return CGPoint(
            x: visible.maxX - size - 14,
            y: visible.midY - size / 2
        )
    }

    /// Gently snaps the floating orb to left/right screen edges with a clean 12pt breathing margin when released nearby.
    private func snapToScreenEdgeIfClose() {
        let origin = panel.frame.origin
        let center = CGPoint(x: origin.x + panelSize / 2, y: origin.y + panelSize / 2)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }

        let margin: CGFloat = 12
        let snapThreshold: CGFloat = 34
        var target = origin

        if origin.x - visible.minX < snapThreshold {
            target.x = visible.minX + margin
        } else if visible.maxX - (origin.x + panelSize) < snapThreshold {
            target.x = visible.maxX - panelSize - margin
        }

        if target != origin {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrameOrigin(target)
            }
            onPositionChanged?(target)
        }
    }

    private func clampOriginToScreen(_ origin: CGPoint) -> CGPoint {
        let center = CGPoint(x: origin.x + panelSize / 2, y: origin.y + panelSize / 2)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return origin }
        let x = min(max(origin.x, visible.minX), visible.maxX - panelSize)
        let y = min(max(origin.y, visible.minY), visible.maxY - panelSize)
        return CGPoint(x: x, y: y)
    }

    private func installModifierMonitors() {
        flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let held = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option)
            Task { @MainActor in
                self?.viewModel.isMoveModifierHeld = held
            }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let held = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option)
            Task { @MainActor in
                self?.viewModel.isMoveModifierHeld = held
            }
            return event
        }
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()

        let editItem = NSMenuItem(title: "槽位与设置...", action: #selector(MenuTarget.openSettings), keyEquivalent: ",")
        editItem.target = menuTarget
        menu.addItem(editItem)

        let statsItem = NSMenuItem(title: "执行统计...", action: #selector(MenuTarget.openStats), keyEquivalent: "")
        statsItem.target = menuTarget
        menu.addItem(statsItem)

        menu.addItem(.separator())

        let resetItem = NSMenuItem(title: "重置位置", action: #selector(MenuTarget.resetPosition), keyEquivalent: "")
        resetItem.target = menuTarget
        menu.addItem(resetItem)

        let hideItem = NSMenuItem(title: "隐藏悬浮球", action: #selector(MenuTarget.toggleVisibility), keyEquivalent: "")
        hideItem.target = menuTarget
        menu.addItem(hideItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(MenuTarget.quit), keyEquivalent: "q")
        quitItem.target = menuTarget
        menu.addItem(quitItem)

        return menu
    }

    private lazy var menuTarget = MenuTarget(controller: self)

    @MainActor
    private final class MenuTarget: NSObject {
        weak var controller: OrbController?
        init(controller: OrbController) { self.controller = controller }

        @objc func openSettings() { controller?.onOpenSettings?() }
        @objc func openStats() { controller?.onOpenStats?() }
        @objc func resetPosition() { controller?.onResetPosition?() }
        @objc func toggleVisibility() { controller?.onToggleVisibility?() }
        @objc func quit() { controller?.onQuit?() }
    }
}

/// Custom NSView inside the floating orb panel to handle zero-latency drag-wheel, click-toggle, and ⌘/⌥-move without stealing focus.
private final class OrbInteractionView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onMoveOrb: ((CGPoint) -> Void)?
    var onWheelDown: (() -> Void)?
    var onWheelDrag: ((CGPoint) -> Void)?
    var onWheelUp: ((Bool) -> Void)?
    var onBuildContextMenu: (() -> NSMenu?)?

    private var trackingArea: NSTrackingArea?
    private var isMovingOrb = false
    private var isDraggingWheel = false
    private var dragStartMouse: CGPoint = .zero
    private var dragStartWindowOrigin: CGPoint = .zero
    private var maxDragDistance: CGFloat = 0
    private var mouseDownTime: TimeInterval = 0

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // Crucial: lets a single click/drag work immediately even when another app (Antigravity/Cursor) is focused!
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let flags = event.modifierFlags
        dragStartMouse = NSEvent.mouseLocation
        dragStartWindowOrigin = window.frame.origin
        maxDragDistance = 0
        mouseDownTime = Date().timeIntervalSinceReferenceDate

        if flags.contains(.command) || flags.contains(.option) {
            isMovingOrb = true
            isDraggingWheel = false
        } else {
            isMovingOrb = false
            isDraggingWheel = true
            onWheelDown?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartMouse.x
        let dy = current.y - dragStartMouse.y
        maxDragDistance = max(maxDragDistance, hypot(dx, dy))

        if isMovingOrb {
            let newOrigin = CGPoint(x: dragStartWindowOrigin.x + dx, y: dragStartWindowOrigin.y + dy)
            onMoveOrb?(newOrigin)
        } else if isDraggingWheel {
            onWheelDrag?(current)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isMovingOrb {
            isMovingOrb = false
            return
        }
        if isDraggingWheel {
            isDraggingWheel = false
            let elapsed = Date().timeIntervalSinceReferenceDate - mouseDownTime
            let isTap = (maxDragDistance < 10 && elapsed < 0.35)
            onWheelUp?(isTap)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = onBuildContextMenu?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }
}
