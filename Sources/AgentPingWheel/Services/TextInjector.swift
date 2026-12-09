import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
final class TextInjector {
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
        let originalString = pasteboard.string(forType: .string)

        // Expand {{clipboard}} template variable before overwriting pasteboard
        let finalText = text.replacingOccurrences(of: "{{clipboard}}", with: originalString ?? "")

        // Snapshot previous pasteboard items for clean restoration
        let savedItems = restoreClipboard ? snapshotPasteboard(pasteboard) : []

        pasteboard.clearContents()
        pasteboard.setString(finalText, forType: .string)
        let injectedChangeCount = pasteboard.changeCount

        guard TextInjector.isAccessibilityGranted() else {
            _ = TextInjector.requestAccessibilityPermission()
            return false
        }

        // Brief delay to ensure non-activating wheel dismisses cleanly before posting keystrokes
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) {
            Self.postKey(keyCode: CGKeyCode(kVK_ANSI_V), flags: .maskCommand)

            if autoSend {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.085) {
                    Self.postKey(keyCode: CGKeyCode(kVK_Return), flags: [])
                }
            }

            if restoreClipboard, !savedItems.isEmpty {
                let restoreDelay: TimeInterval = autoSend ? 0.36 : 0.28
                DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
                    // Only restore if nothing else modified the clipboard in the meantime
                    if pasteboard.changeCount == injectedChangeCount {
                        Self.restorePasteboard(pasteboard, items: savedItems)
                    }
                }
            }
        }

        return true
    }

    private nonisolated static func postKey(keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    private func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.map { item in
            item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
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
