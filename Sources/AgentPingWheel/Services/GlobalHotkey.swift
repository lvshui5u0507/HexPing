import AppKit
import Carbon
import Foundation

/// Global hotkey engine supporting both Carbon key combos AND pure Command-key gestures
/// (Right ⌘ hold, Long-Hold ⌘, Double-Tap ⌘) with zero conflict against ⌘C / ⌘V / ⌘Tab.
@MainActor
final class GlobalHotkeyManager {
    private nonisolated(unsafe) var hotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?

    private var currentBinding: HotkeyBinding = .disabled
    private var isComboKeyDown = false

    // Pure-Command gesture state
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalInterruptMonitor: Any?
    private var localInterruptMonitor: Any?

    private var cmdPressedAt: TimeInterval? = nil
    private var cmdInterrupted = false
    private var cmdTriggeredWheel = false
    private var holdWorkItem: DispatchWorkItem?
    private var lastCleanCmdReleaseAt: TimeInterval = 0

    var onPress: (() -> Void)?
    /// Passes `keepStickyIfDeadzone = true` for quick double-tap releases
    var onRelease: ((Bool) -> Void)?

    private static weak var sharedInstance: GlobalHotkeyManager?

    init() {
        GlobalHotkeyManager.sharedInstance = self
        installCarbonHandler()
    }

    func register(_ binding: HotkeyBinding) {
        unregister()
        currentBinding = binding

        switch binding.kind {
        case .disabled:
            return

        case .keyCombo:
            let hotKeyID = EventHotKeyID(signature: OSType(0x41505748), id: 1) // 'APWH'
            RegisterEventHotKey(
                binding.keyCode,
                binding.carbonModifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &hotKeyRef
            )

        case .rightCommand, .holdCommand, .doubleTapCommand:
            installCommandMonitors()
        }
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        isComboKeyDown = false
        removeCommandMonitors()
        resetCommandState()
        lastCleanCmdReleaseAt = 0
    }

    /// Cancels any pending or active gesture cleanly WITHOUT firing `onRelease`
    /// (e.g., when the user holds ⌘ to drag the floating orb).
    func cancelActiveGesture() {
        isComboKeyDown = false
        resetCommandState()
        lastCleanCmdReleaseAt = 0
    }

    // MARK: - Carbon Key Combo Handler

    private func installCarbonHandler() {
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]

        let callback: EventHandlerUPP = { _, event, _ in
            guard let event else { return noErr }
            let kind = GetEventKind(event)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let manager = GlobalHotkeyManager.sharedInstance else { return }
                    if kind == UInt32(kEventHotKeyPressed) {
                        if !manager.isComboKeyDown {
                            manager.isComboKeyDown = true
                            manager.onPress?()
                        }
                    } else if kind == UInt32(kEventHotKeyReleased) {
                        if manager.isComboKeyDown {
                            manager.isComboKeyDown = false
                            manager.onRelease?(false)
                        }
                    }
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            eventTypes.count,
            &eventTypes,
            nil,
            &eventHandlerRef
        )
    }

    // MARK: - Pure Command-Key Gesture Monitor

    private func installCommandMonitors() {
        removeCommandMonitors()

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let code = event.keyCode
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleFlagsChanged(keyCode: code, modifiers: mods)
                }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleFlagsChanged(keyCode: code, modifiers: mods)
                    }
                }
            }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let code = event.keyCode
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleFlagsChanged(keyCode: code, modifiers: mods)
                }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleFlagsChanged(keyCode: code, modifiers: mods)
                    }
                }
            }
            return event
        }

        let interruptMask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown]
        globalInterruptMonitor = NSEvent.addGlobalMonitorForEvents(matching: interruptMask) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleInterrupt()
                }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleInterrupt()
                    }
                }
            }
        }
        localInterruptMonitor = NSEvent.addLocalMonitorForEvents(matching: interruptMask) { [weak self] event in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleInterrupt()
                }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleInterrupt()
                    }
                }
            }
            return event
        }
    }

    private func removeCommandMonitors() {
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m); globalFlagsMonitor = nil }
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m); localFlagsMonitor = nil }
        if let m = globalInterruptMonitor { NSEvent.removeMonitor(m); globalInterruptMonitor = nil }
        if let m = localInterruptMonitor { NSEvent.removeMonitor(m); localInterruptMonitor = nil }
    }

    private func resetCommandState() {
        holdWorkItem?.cancel()
        holdWorkItem = nil
        cmdPressedAt = nil
        cmdInterrupted = false
        cmdTriggeredWheel = false
    }

    private func handleInterrupt() {
        // Always invalidate pending double-tap chain even if Command is currently up
        // (prevents `⌘ -> click/type -> ⌘` from false-triggering double-tap).
        lastCleanCmdReleaseAt = 0
        guard cmdPressedAt != nil else { return }
        cmdInterrupted = true
        holdWorkItem?.cancel()
        holdWorkItem = nil
    }

    private func handleFlagsChanged(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        let isOnlyCommand = (modifiers == .command)
        let isCommandDown = modifiers.contains(.command)
        let now = Date().timeIntervalSinceReferenceDate

        // Other modifier pressed alongside Command (e.g. ⌘⇧4, ⌘⌥I) -> cancel pending gesture
        if isCommandDown && !isOnlyCommand {
            handleInterrupt()
            return
        }

        if isOnlyCommand && cmdPressedAt == nil {
            // Require the flagsChanged event to originate from a Command key itself,
            // so releasing ⇧/⌥/⌃ from a chord like ⌘⇧P while ⌘ is still down never false-triggers.
            guard keyCode == UInt16(kVK_Command) || keyCode == UInt16(kVK_RightCommand) else {
                return
            }
            if currentBinding.kind == .rightCommand && keyCode != UInt16(kVK_RightCommand) {
                return
            }

            cmdPressedAt = now
            cmdInterrupted = false
            cmdTriggeredWheel = false

            switch currentBinding.kind {
            case .rightCommand:
                // Near-instant 60ms debounce so accidental chord like Right⌘+C won't trigger
                scheduleHoldTrigger(delay: 0.06)

            case .holdCommand:
                // 300ms hold threshold keeps ⌘C / ⌘V / ⌘Tab 100% conflict-free
                scheduleHoldTrigger(delay: 0.30)

            case .doubleTapCommand:
                if (now - lastCleanCmdReleaseAt) <= 0.34 {
                    lastCleanCmdReleaseAt = 0
                    cmdTriggeredWheel = true
                    onPress?()
                }

            default:
                break
            }
        } else if !isCommandDown && cmdPressedAt != nil {
            // Command released
            let pressedAt = cmdPressedAt ?? now
            let elapsed = now - pressedAt
            let wasInterrupted = cmdInterrupted
            let wasTriggered = cmdTriggeredWheel

            holdWorkItem?.cancel()
            holdWorkItem = nil
            cmdPressedAt = nil
            cmdInterrupted = false
            cmdTriggeredWheel = false

            if wasTriggered {
                // For double-tap, a quick second tap without dragging keeps wheel open in click mode
                let keepSticky = (currentBinding.kind == .doubleTapCommand && elapsed < 0.28)
                onRelease?(keepSticky)
            } else if currentBinding.kind == .doubleTapCommand && !wasInterrupted && elapsed < 0.35 {
                lastCleanCmdReleaseAt = now
            }
        }
    }

    private func scheduleHoldTrigger(delay: TimeInterval) {
        holdWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.cmdPressedAt != nil, !self.cmdInterrupted, !self.cmdTriggeredWheel else { return }
                self.cmdTriggeredWheel = true
                self.onPress?()
            }
        }
        holdWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    deinit {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }
}
