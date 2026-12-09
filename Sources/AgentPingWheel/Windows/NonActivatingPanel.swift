import AppKit

/// A borderless floating NSPanel that NEVER steals keyboard focus from the active Agent app.
final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Optional pre-dispatch event hook (prevents macOS from swallowing ⌘+drag on background panels).
    var onInterceptEvent: ((NSEvent) -> Bool)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = true
        self.hidesOnDeactivate = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.level = .statusBar
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isMovable = false
        self.isMovableByWindowBackground = false
        self.ignoresMouseEvents = false
    }

    override func sendEvent(_ event: NSEvent) {
        if let interceptor = onInterceptEvent, interceptor(event) {
            return
        }
        super.sendEvent(event)
    }
}
