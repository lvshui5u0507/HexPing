import AppKit
import SwiftUI

extension NSScreen {
    /// Returns the screen containing `point` (inclusive of maxX/maxY edge pixels), or the nearest connected display.
    static func nearest(to point: CGPoint) -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return NSScreen.main }
        if let exact = screens.first(where: { screen in
            let f = screen.frame
            return point.x >= f.minX && point.x <= f.maxX && point.y >= f.minY && point.y <= f.maxY
        }) {
            return exact
        }
        return screens.min { a, b in
            squaredDistance(from: point, to: a.frame) < squaredDistance(from: point, to: b.frame)
        } ?? NSScreen.main
    }

    private static func squaredDistance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let clampedX = min(max(point.x, rect.minX), rect.maxX)
        let clampedY = min(max(point.y, rect.minY), rect.maxY)
        let dx = point.x - clampedX
        let dy = point.y - clampedY
        return dx * dx + dy * dy
    }
}

@MainActor
final class OrbController {
    private let panel: NonActivatingPanel
    let viewModel = OrbViewModel()
    private let panelSize: CGFloat = 64

    private var flagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var resignObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var isPanelMovingOrb = false
    private var panelMoveStartMouse: CGPoint = .zero
    private var panelMoveStartOrigin: CGPoint = .zero

    var onOpenSettings: (() -> Void)?
    var onOpenStats: (() -> Void)?
    var onResetPosition: (() -> Void)?
    var onToggleVisibility: (() -> Void)?
    var onQuit: (() -> Void)?
    var onPositionChanged: ((CGPoint) -> Void)?
    var onBeginMoveOrb: (() -> Void)?

    // Wheel interaction hooks
    var onBeginWheelDrag: ((CGPoint) -> Void)?
    var onUpdateWheelDrag: ((CGPoint) -> Void)?
    var onEndWheelDrag: ((Bool) -> Void)? // isTap

    init(initialOrigin: CGPoint?) {
        let rawOrigin = initialOrigin ?? OrbController.defaultOrigin(size: 64)
        let origin = OrbController.clampOriginToScreen(rawOrigin, size: 64)
        self.panel = NonActivatingPanel(contentRect: NSRect(origin: origin, size: CGSize(width: 64, height: 64)))

        let container = OrbInteractionView(frame: NSRect(x: 0, y: 0, width: 64, height: 64))
        let hosting = NSHostingView(rootView: FloatingOrbView(viewModel: viewModel))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        container.onHoverChanged = { [weak self] hovering in
            self?.viewModel.isHovered = hovering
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
        installSystemObservers()
    }

    /// Intercepts ⌘/⌥ + drag before NSWindow's background-window handler can swallow ⌘+leftMouseDown.
    private func handlePanelEvent(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            // Recover cleanly if a previous drag lost its .leftMouseUp (e.g., Spaces switch)
            if isPanelMovingOrb {
                finishOrbMove(snap: false)
            }
            let flags = event.modifierFlags
            if flags.contains(.command) || flags.contains(.option) {
                isPanelMovingOrb = true
                panelMoveStartMouse = NSEvent.mouseLocation
                panelMoveStartOrigin = panel.frame.origin
                viewModel.isDraggingOrb = true
                onBeginMoveOrb?()
                return true
            }
            return false

        case .leftMouseDragged:
            guard isPanelMovingOrb else { return false }
            if (NSEvent.pressedMouseButtons & 1) == 0 {
                finishOrbMove(snap: true)
                return true
            }
            let current = NSEvent.mouseLocation
            let dx = current.x - panelMoveStartMouse.x
            let dy = current.y - panelMoveStartMouse.y
            let newOrigin = CGPoint(x: panelMoveStartOrigin.x + dx, y: panelMoveStartOrigin.y + dy)
            let clamped = clampOriginToScreen(newOrigin)
            panel.setFrameOrigin(clamped)
            return true

        case .leftMouseUp:
            guard isPanelMovingOrb else { return false }
            finishOrbMove(snap: true)
            return true

        default:
            return false
        }
    }

    private func finishOrbMove(snap: Bool) {
        guard isPanelMovingOrb else { return }
        isPanelMovingOrb = false
        viewModel.isDraggingOrb = false
        if snap {
            snapToScreenEdgeIfClose()
        } else {
            let clamped = clampOriginToScreen(panel.frame.origin)
            if clamped != panel.frame.origin {
                panel.setFrameOrigin(clamped)
            }
            onPositionChanged?(clamped)
        }
    }

    func show() {
        reclampToConnectedScreens(persistIfChanged: false)
        panel.orderFrontRegardless()
    }

    func hide() {
        if isPanelMovingOrb {
            finishOrbMove(snap: false)
        }
        if viewModel.isMoveModifierHeld {
            viewModel.isMoveModifierHeld = false
        }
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

    private func reclampToConnectedScreens(persistIfChanged: Bool) {
        let current = panel.frame.origin
        let clamped = clampOriginToScreen(current)
        if abs(clamped.x - current.x) > 0.5 || abs(clamped.y - current.y) > 0.5 {
            panel.setFrameOrigin(clamped)
            if persistIfChanged {
                onPositionChanged?(clamped)
            }
        }
    }

    /// Gently snaps the floating orb to left/right screen edges with a clean 12pt breathing margin when released nearby,
    /// and persists the final resting origin once.
    private func snapToScreenEdgeIfClose() {
        let origin = clampOriginToScreen(panel.frame.origin)
        let center = CGPoint(x: origin.x + panelSize / 2, y: origin.y + panelSize / 2)
        guard let visible = (NSScreen.nearest(to: center) ?? NSScreen.main)?.visibleFrame else {
            onPositionChanged?(origin)
            return
        }

        let margin: CGFloat = 12
        let snapThreshold: CGFloat = 34
        var target = origin

        if origin.x - visible.minX < snapThreshold {
            target.x = visible.minX + margin
        } else if visible.maxX - (origin.x + panelSize) < snapThreshold {
            target.x = visible.maxX - panelSize - margin
        }

        if target != panel.frame.origin {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrameOrigin(target)
            }
        }
        onPositionChanged?(target)
    }

    private func clampOriginToScreen(_ origin: CGPoint) -> CGPoint {
        OrbController.clampOriginToScreen(origin, size: panelSize)
    }

    private static func clampOriginToScreen(_ origin: CGPoint, size: CGFloat) -> CGPoint {
        let center = CGPoint(x: origin.x + size / 2, y: origin.y + size / 2)
        guard let visible = (NSScreen.nearest(to: center) ?? NSScreen.main)?.visibleFrame else {
            return origin
        }
        let maxX = max(visible.minX, visible.maxX - size)
        let maxY = max(visible.minY, visible.maxY - size)
        let x = min(max(origin.x, visible.minX), maxX)
        let y = min(max(origin.y, visible.minY), maxY)
        return CGPoint(x: x, y: y)
    }

    private func updateMoveModifierState(_ held: Bool) {
        guard isVisible else {
            if viewModel.isMoveModifierHeld {
                viewModel.isMoveModifierHeld = false
            }
            return
        }
        if viewModel.isMoveModifierHeld != held {
            viewModel.isMoveModifierHeld = held
        }
    }

    private func installModifierMonitors() {
        flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let held = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option)
            Task { @MainActor in
                self?.updateMoveModifierState(held)
            }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let held = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option)
            Task { @MainActor in
                self?.updateMoveModifierState(held)
            }
            return event
        }
    }

    private func installSystemObservers() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.reclampToConnectedScreens(persistIfChanged: true)
            }
        }

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.finishOrbMove(snap: true)
            }
        }

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.finishOrbMove(snap: true)
            }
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

/// Custom NSView inside the floating orb panel to handle zero-latency drag-wheel and click-toggle without stealing focus.
/// Note: ⌘/⌥-drag moving is intercepted directly at NonActivatingPanel.sendEvent.
private final class OrbInteractionView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onWheelDown: (() -> Void)?
    var onWheelDrag: ((CGPoint) -> Void)?
    var onWheelUp: ((Bool) -> Void)?
    var onBuildContextMenu: (() -> NSMenu?)?

    private var trackingArea: NSTrackingArea?
    private var isDraggingWheel = false
    private var dragStartMouse: CGPoint = .zero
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
        dragStartMouse = NSEvent.mouseLocation
        maxDragDistance = 0
        mouseDownTime = Date().timeIntervalSinceReferenceDate
        isDraggingWheel = true
        onWheelDown?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggingWheel else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartMouse.x
        let dy = current.y - dragStartMouse.y
        maxDragDistance = max(maxDragDistance, hypot(dx, dy))
        onWheelDrag?(current)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDraggingWheel else { return }
        isDraggingWheel = false
        let elapsed = Date().timeIntervalSinceReferenceDate - mouseDownTime
        let isTap = (maxDragDistance < 10 && elapsed < 0.35)
        onWheelUp?(isTap)
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = onBuildContextMenu?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }
}
