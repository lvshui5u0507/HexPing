import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
final class TextInjector {
    private var pendingPasteWorkItem: DispatchWorkItem?
    private var pendingSendWorkItem: DispatchWorkItem?
    private var pendingRestoreWorkItem: DispatchWorkItem?

    private var savedOriginalSnapshot: [[(NSPasteboard.PasteboardType, Data)]]?
    private var savedOriginalString: String?
    private var activeInjectedChangeCount: Int?

    /// Lightweight text/markup pasteboard types that avoid triggering expensive lazy promises
    /// (e.g., high-res images or file promises from Figma/Chrome/Preview/Excel) on MainActor.
    private static let safeSnapshotTypes: [NSPasteboard.PasteboardType] = [
        .string,
        .rtf,
        .html,
        .URL
    ]
    private static let maxSnapshotBytesPerType = 512 * 1024

    static func isAccessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    static func requestAccessibilityPermission() -> Bool {
        let options: NSDictionary = ["AXTrustedCheckOptionPrompt": true]
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Injects text into the currently focused Agent input box via pasteboard + synthetic ⌘V (+ optional Return).
    /// Returns true if injected, false if Accessibility permission is missing (copied to clipboard as fallback).
    func inject(text: String, autoSend: Bool, restoreClipboard: Bool) -> Bool {
        let pasteboard = NSPasteboard.general

        // Cancel any in-flight paste/send/restore from a previous rapid ping so keystrokes never interleave
        cancelPendingWorkItems()

        // If our previous injection's text is still sitting on the pasteboard awaiting restore,
        // preserve the user's true original clipboard snapshot and string instead of overwriting it.
        let isStillHoldingPreviousInjection = (activeInjectedChangeCount != nil && pasteboard.changeCount == activeInjectedChangeCount)

        let originalString: String?
        if isStillHoldingPreviousInjection {
            originalString = savedOriginalString
        } else {
            originalString = pasteboard.string(forType: .string)
            savedOriginalSnapshot = nil
            savedOriginalString = nil
            activeInjectedChangeCount = nil
        }

        // Expand {{clipboard}} template variable before overwriting pasteboard
        let finalText = text.replacingOccurrences(of: "{{clipboard}}", with: originalString ?? "")

        if restoreClipboard {
            if !isStillHoldingPreviousInjection {
                savedOriginalSnapshot = snapshotPasteboard(pasteboard)
                savedOriginalString = originalString
            }
        } else {
            savedOriginalSnapshot = nil
            savedOriginalString = nil
            activeInjectedChangeCount = nil
        }

        pasteboard.clearContents()
        pasteboard.setString(finalText, forType: .string)
        let injectedChangeCount = pasteboard.changeCount

        guard TextInjector.isAccessibilityGranted() else {
            savedOriginalSnapshot = nil
            savedOriginalString = nil
            activeInjectedChangeCount = nil
            _ = TextInjector.requestAccessibilityPermission()
            return false
        }

        if restoreClipboard {
            activeInjectedChangeCount = injectedChangeCount
        }

        // Comfortable timing for Electron apps (Cursor / VS Code / Antigravity):
        // 45ms -> ⌘V, +110ms -> Return, +420ms -> restore clipboard
        let pasteDelay: TimeInterval = 0.045
        let sendOffset: TimeInterval = 0.110
        let restoreOffset: TimeInterval = 0.420

        let pasteWork = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingPasteWorkItem = nil
                Self.postKey(keyCode: CGKeyCode(kVK_ANSI_V), flags: .maskCommand)
            }
        }
        pendingPasteWorkItem = pasteWork
        DispatchQueue.main.asyncAfter(deadline: .now() + pasteDelay, execute: pasteWork)

        if autoSend {
            let sendWork = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pendingSendWorkItem = nil
                    Self.postKey(keyCode: CGKeyCode(kVK_Return), flags: [])
                }
            }
            pendingSendWorkItem = sendWork
            DispatchQueue.main.asyncAfter(deadline: .now() + pasteDelay + sendOffset, execute: sendWork)
        }

        if restoreClipboard, savedOriginalSnapshot?.isEmpty == false {
            let totalRestoreDelay = pasteDelay + (autoSend ? sendOffset : 0) + restoreOffset
            let restoreWork = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pendingRestoreWorkItem = nil
                    defer {
                        self.savedOriginalSnapshot = nil
                        self.savedOriginalString = nil
                        self.activeInjectedChangeCount = nil
                    }
                    let currentPasteboard = NSPasteboard.general
                    // Only restore if nothing else modified the clipboard in the meantime
                    if currentPasteboard.changeCount == injectedChangeCount,
                       let originalItems = self.savedOriginalSnapshot,
                       !originalItems.isEmpty {
                        Self.restorePasteboard(currentPasteboard, items: originalItems)
                    }
                }
            }
            pendingRestoreWorkItem = restoreWork
            DispatchQueue.main.asyncAfter(deadline: .now() + totalRestoreDelay, execute: restoreWork)
        } else if restoreClipboard {
            // Original clipboard had no restorable lightweight items; clear tracking once paste finishes
            let clearDelay = pasteDelay + (autoSend ? sendOffset : 0) + restoreOffset
            let clearWork = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pendingRestoreWorkItem = nil
                    self.savedOriginalSnapshot = nil
                    self.savedOriginalString = nil
                    self.activeInjectedChangeCount = nil
                }
            }
            pendingRestoreWorkItem = clearWork
            DispatchQueue.main.asyncAfter(deadline: .now() + clearDelay, execute: clearWork)
        }

        return true
    }

    private func cancelPendingWorkItems() {
        pendingPasteWorkItem?.cancel()
        pendingPasteWorkItem = nil
        pendingSendWorkItem?.cancel()
        pendingSendWorkItem = nil
        pendingRestoreWorkItem?.cancel()
        pendingRestoreWorkItem = nil
    }

    private nonisolated static func postKey(keyCode: CGKeyCode, flags: CGEventFlags) {
        // Use .privateState + .cgSessionEventTap so physically held hotkey modifiers (e.g. ⌃/⌥)
        // never leak into synthetic ⌘V or Return events.
        guard let source = CGEventSource(stateID: .privateState) else { return }
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cgSessionEventTap)
        keyUp.post(tap: .cgSessionEventTap)
    }

    private func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.compactMap { item in
            let availableTypes = Set(item.types)
            let entries: [(NSPasteboard.PasteboardType, Data)] = Self.safeSnapshotTypes.compactMap { type in
                guard availableTypes.contains(type),
                      let data = item.data(forType: type),
                      data.count <= Self.maxSnapshotBytesPerType else {
                    return nil
                }
                return (type, data)
            }
            return entries.isEmpty ? nil : entries
        }
    }

    private static func restorePasteboard(_ pasteboard: NSPasteboard, items: [[(NSPasteboard.PasteboardType, Data)]]) {
        pasteboard.clearContents()
        let restored: [NSPasteboardItem] = items.compactMap { entries in
            guard !entries.isEmpty else { return nil }
            let item = NSPasteboardItem()
            for (type, data) in entries {
                item.setData(data, forType: type)
            }
            return item
        }
        if !restored.isEmpty {
            pasteboard.writeObjects(restored)
        }
    }
}
