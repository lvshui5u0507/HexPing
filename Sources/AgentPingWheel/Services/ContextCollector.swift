import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ScreenCaptureKit

struct CapturedContext: Sendable {
    var appName: String
    var bundleIdentifier: String
    var windowTitle: String?
    var selectedText: String?
    var windowVisibleText: String?
    var transcriptSource: String?
    var localTranscriptTail: String?
    var screenshotJPEGData: Data?

    var summaryBadges: [String] {
        var tags: [String] = []
        if screenshotJPEGData != nil { tags.append("窗口截图") }
        if let t = localTranscriptTail, !t.isEmpty {
            tags.append(transcriptSource.map { "\($0)会话" } ?? "会话历史")
        }
        if let w = windowVisibleText, !w.isEmpty { tags.append("窗口文本") }
        if let s = selectedText, !s.isEmpty { tags.append("选中文本") }
        return tags
    }

    func toSnapshot() -> ContextSnapshot {
        ContextSnapshot(
            hasScreenshot: screenshotJPEGData != nil,
            screenshotKB: screenshotJPEGData.map { max(1, $0.count / 1024) },
            screenshotFilename: nil,
            transcriptSource: (localTranscriptTail?.isEmpty == false) ? transcriptSource : nil,
            transcriptChars: localTranscriptTail?.count ?? 0,
            transcriptPreview: localTranscriptTail,
            windowTextChars: windowVisibleText?.count ?? 0,
            windowTextPreview: windowVisibleText,
            selectedTextChars: selectedText?.count ?? 0,
            selectedTextPreview: selectedText
        )
    }

    func formattedTextBlock() -> String {
        var sections: [String] = []

        var appLine = "当前前台应用: \(appName)"
        if let title = windowTitle, !title.isEmpty {
            appLine += " | 窗口标题: \(title)"
        }
        sections.append(appLine)

        if let selected = selectedText, !selected.isEmpty {
            sections.append("【用户当前鼠标选中的文本（高权重焦点）】\n\(selected)")
        }

        if let transcript = localTranscriptTail, !transcript.isEmpty {
            sections.append("【当前 Agent 最近会话记录】\n\(transcript)")
        }

        if let visible = windowVisibleText, !visible.isEmpty {
            sections.append("【前台窗口可见文本摘录】\n\(visible)")
        }

        return sections.joined(separator: "\n\n")
    }
}

final class ContextCollector: Sendable {
    static func isScreenRecordingGranted() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Captures all enabled context sources without stealing focus from the frontmost Agent window.
    func capture(aiConfig: AIConfig) async -> CapturedContext {
        let appInfo = await MainActor.run { () -> (name: String, bundleID: String, pid: pid_t) in
            let front = NSWorkspace.shared.frontmostApplication
            return (
                name: front?.localizedName ?? "Unknown",
                bundleID: front?.bundleIdentifier ?? "",
                pid: front?.processIdentifier ?? 0
            )
        }

        let axGranted = AXIsProcessTrusted()

        // 1. Accessibility metadata (window title, optional selected text, visible text)
        var windowTitle: String? = nil
        var selectedText: String? = nil
        var windowVisibleText: String? = nil

        if axGranted, appInfo.pid > 0 {
            windowTitle = Self.readFocusedWindowTitle(pid: appInfo.pid)
            if aiConfig.includeSelectedText {
                selectedText = Self.readSelectedText()
            }
            if aiConfig.includeWindowText {
                windowVisibleText = Self.extractWindowVisibleText(pid: appInfo.pid)
            }
        }

        // 2. Recent local session transcript — strictly matched to the active frontmost Agent app!
        let isAntigravityFrontmost = appInfo.name.localizedCaseInsensitiveContains("antigravity")
            || appInfo.bundleID.localizedCaseInsensitiveContains("antigravity")
        let isCodexFrontmost = appInfo.name.localizedCaseInsensitiveContains("codex")
            || appInfo.bundleID.localizedCaseInsensitiveContains("codex")

        var transcriptSource: String? = nil
        var transcriptTail: String? = nil
        if aiConfig.includeLocalTranscript {
            if isAntigravityFrontmost {
                transcriptSource = "Antigravity"
                transcriptTail = Self.readRecentAntigravityTranscript()
            } else if isCodexFrontmost {
                transcriptSource = "Codex"
                transcriptTail = Self.readRecentCodexTranscript()
            }
        }

        // 3. Frontmost window screenshot via ScreenCaptureKit (only if permission already granted)
        var screenshotData: Data? = nil
        if aiConfig.includeWindowScreenshot, appInfo.pid > 0, Self.isScreenRecordingGranted() {
            screenshotData = await Self.captureWindowScreenshot(pid: appInfo.pid)
        }

        return CapturedContext(
            appName: appInfo.name,
            bundleIdentifier: appInfo.bundleID,
            windowTitle: windowTitle,
            selectedText: selectedText,
            windowVisibleText: windowVisibleText,
            transcriptSource: transcriptSource,
            localTranscriptTail: transcriptTail,
            screenshotJPEGData: screenshotData
        )
    }

    // MARK: - Accessibility Readers

    private static func readFocusedWindowTitle(pid: pid_t) -> String? {
        let appElement = AXUIElementCreateApplication(pid)
        var focusedWindow: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow)
        guard err == .success, let windowRef = focusedWindow else { return nil }
        let windowElement = windowRef as! AXUIElement

        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(windowElement, kAXTitleAttribute as CFString, &titleRef) == .success,
           let title = titleRef as? String, !title.isEmpty {
            return title
        }
        return nil
    }

    private static func readSelectedText() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedElement: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedElement) == .success,
              let elemRef = focusedElement else {
            return nil
        }
        let element = elemRef as! AXUIElement

        var selectedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedRef) == .success,
           let text = selectedRef as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return String(trimmed.prefix(1500))
            }
        }
        return nil
    }

    private static func extractWindowVisibleText(pid: pid_t) -> String? {
        let appElement = AXUIElementCreateApplication(pid)
        var focusedWindow: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
              let windowRef = focusedWindow else {
            return nil
        }

        let startTime = CFAbsoluteTimeGetCurrent()
        let timeBudget: CFAbsoluteTime = 0.14
        let maxNodes = 420
        let maxDepth = 16

        var stack: [(AXUIElement, Int)] = [(windowRef as! AXUIElement, 0)]
        var visited = 0
        var snippets: [String] = []
        var seen = Set<String>()

        while let (element, depth) = stack.popLast() {
            visited += 1
            if visited > maxNodes || (CFAbsoluteTimeGetCurrent() - startTime) > timeBudget {
                break
            }

            let role = copyStringAttribute(element, attribute: kAXRoleAttribute as CFString) ?? ""

            if role == "AXStaticText" || role == "AXTextArea" || role == "AXTextField" || role == "AXHeading" {
                let candidate = copyStringAttribute(element, attribute: kAXValueAttribute as CFString)
                    ?? copyStringAttribute(element, attribute: kAXTitleAttribute as CFString)
                    ?? copyStringAttribute(element, attribute: kAXDescriptionAttribute as CFString)

                if let raw = candidate {
                    let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if cleaned.count >= 2 && !seen.contains(cleaned) {
                        seen.insert(cleaned)
                        snippets.append(cleaned)
                    }
                }
            }

            if depth < maxDepth {
                var childrenRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                   let children = childrenRef as? [AXUIElement] {
                    // Push in reverse so top-to-bottom order is preserved
                    for child in children.reversed().prefix(60) {
                        stack.append((child, depth + 1))
                    }
                }
            }
        }

        guard !snippets.isEmpty else { return nil }
        let combined = snippets.joined(separator: "\n")
        // Keep the tail (most recent conversation lines near the bottom of the chat window)
        if combined.count > 3600 {
            return String(combined.suffix(3600))
        }
        return combined
    }

    private static func copyStringAttribute(_ element: AXUIElement, attribute: CFString) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &ref) == .success else { return nil }
        return ref as? String
    }

    // MARK: - Local Antigravity Transcript Reader

    private static func readRecentAntigravityTranscript() -> String? {
        let fm = FileManager.default
        let brainDir = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)

        guard let entries = try? fm.contentsOfDirectory(
            at: brainDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var newestFile: URL?
        var newestDate: Date = .distantPast
        let cutoff = Date().addingTimeInterval(-7200) // Active within last 2 hours

        for dir in entries {
            let transcriptURL = dir
                .appendingPathComponent(".system_generated/logs/transcript.jsonl", isDirectory: false)
            guard let attrs = try? fm.attributesOfItem(atPath: transcriptURL.path),
                  let modDate = attrs[.modificationDate] as? Date,
                  modDate >= cutoff else {
                continue
            }
            if modDate > newestDate {
                newestDate = modDate
                newestFile = transcriptURL
            }
        }

        guard let fileURL = newestFile,
              let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer { try? handle.close() }

        // Read only the tail (~80 KB) for sub-millisecond performance
        let fileSize = (try? handle.seekToEnd()) ?? 0
        let readBytes: UInt64 = min(fileSize, 81_920)
        if fileSize > readBytes {
            try? handle.seek(toOffset: fileSize - readBytes)
        } else {
            try? handle.seek(toOffset: 0)
        }

        guard let data = try? handle.readToEnd(),
              let rawText = String(data: data, encoding: .utf8) else {
            return nil
        }

        var lines = rawText.components(separatedBy: .newlines)
        if fileSize > readBytes, !lines.isEmpty {
            lines.removeFirst() // Drop potentially truncated first line
        }

        var turns: [String] = []
        for line in lines where !line.isEmpty {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let source = obj["source"] as? String,
                  let type = obj["type"] as? String,
                  let content = obj["content"] as? String else {
                continue
            }
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if source == "USER_EXPLICIT" && type == "USER_INPUT" {
                turns.append("用户: \(String(trimmed.prefix(500)))")
            } else if source == "MODEL" && type == "PLANNER_RESPONSE" {
                turns.append("Agent: \(String(trimmed.prefix(700)))")
            }
        }

        guard !turns.isEmpty else { return nil }
        let recent = turns.suffix(8).joined(separator: "\n---\n")
        if recent.count > 3600 {
            return String(recent.suffix(3600))
        }
        return recent
    }

    // MARK: - Local Codex Session Transcript Reader

    private static func readRecentCodexTranscript() -> String? {
        let fm = FileManager.default
        let sessionsDir = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/sessions", isDirectory: true)

        guard let enumerator = fm.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var newestFile: URL?
        var newestDate: Date = .distantPast
        let cutoff = Date().addingTimeInterval(-21_600) // Active within last 6 hours

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl" else { continue }
            guard let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let modDate = values.contentModificationDate,
                  modDate >= cutoff else {
                continue
            }
            if modDate > newestDate {
                newestDate = modDate
                newestFile = fileURL
            }
        }

        guard let fileURL = newestFile,
              let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer { try? handle.close() }

        // Read the tail (~200 KB) since Codex rollouts contain tool outputs & reasoning metadata
        let fileSize = (try? handle.seekToEnd()) ?? 0
        let readBytes: UInt64 = min(fileSize, 204_800)
        if fileSize > readBytes {
            try? handle.seek(toOffset: fileSize - readBytes)
        } else {
            try? handle.seek(toOffset: 0)
        }

        guard let data = try? handle.readToEnd(),
              let rawText = String(data: data, encoding: .utf8) else {
            return nil
        }

        var lines = rawText.components(separatedBy: .newlines)
        if fileSize > readBytes, !lines.isEmpty {
            lines.removeFirst() // Drop potentially truncated first line
        }

        var turns: [(role: String, text: String)] = []

        func appendTurn(role: String, raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            // Filter out Codex injected system/environment wrappers
            if trimmed.hasPrefix("<environment_context>")
                || trimmed.hasPrefix("<INSTRUCTIONS>")
                || trimmed.hasPrefix("# AGENTS.md")
                || trimmed.hasPrefix("<turn_aborted>") {
                return
            }
            let capped = String(trimmed.prefix(role == "用户" ? 500 : 750))
            if let last = turns.last, last.role == role, last.text == capped {
                return // Deduplicate event_msg + response_item mirrors
            }
            turns.append((role, capped))
        }

        for line in lines where !line.isEmpty {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let topType = obj["type"] as? String,
                  let payload = obj["payload"] as? [String: Any] else {
                continue
            }

            if topType == "event_msg", let eventType = payload["type"] as? String {
                if eventType == "user_message", let msg = payload["message"] as? String {
                    appendTurn(role: "用户", raw: msg)
                } else if eventType == "agent_message", let msg = payload["message"] as? String {
                    appendTurn(role: "Agent", raw: msg)
                } else if eventType == "task_complete", let msg = payload["last_agent_message"] as? String {
                    appendTurn(role: "Agent", raw: msg)
                }
            } else if topType == "response_item",
                      let itemType = payload["type"] as? String,
                      itemType == "message",
                      let role = payload["role"] as? String,
                      (role == "user" || role == "assistant") {
                var textParts: [String] = []
                if let contentArray = payload["content"] as? [[String: Any]] {
                    for part in contentArray {
                        if let t = part["text"] as? String, !t.isEmpty {
                            textParts.append(t)
                        }
                    }
                } else if let contentStr = payload["content"] as? String {
                    textParts.append(contentStr)
                }
                let joined = textParts.joined(separator: "\n")
                appendTurn(role: role == "user" ? "用户" : "Agent", raw: joined)
            }
        }

        guard !turns.isEmpty else { return nil }
        let recent = turns.suffix(8)
            .map { "\($0.role): \($0.text)" }
            .joined(separator: "\n---\n")
        if recent.count > 3600 {
            return String(recent.suffix(3600))
        }
        return recent
    }

    // MARK: - Window Screenshot via ScreenCaptureKit

    private static func captureWindowScreenshot(pid: pid_t) async -> Data? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let candidateWindows = content.windows.filter { win in
                win.owningApplication?.processID == pid
                    && win.isOnScreen
                    && win.frame.width >= 160
                    && win.frame.height >= 120
            }
            guard let targetWindow = candidateWindows.max(by: {
                ($0.frame.width * $0.frame.height) < ($1.frame.width * $1.frame.height)
            }) else {
                return nil
            }

            let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
            let config = SCStreamConfiguration()
            let maxDim: CGFloat = 1280
            let scale = min(1.0, maxDim / max(targetWindow.frame.width, targetWindow.frame.height))
            config.width = max(1, Int(targetWindow.frame.width * scale))
            config.height = max(1, Int(targetWindow.frame.height * scale))
            config.showsCursor = false

            let cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )

            let rep = NSBitmapImageRep(cgImage: cgImage)
            return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72])
        } catch {
            return nil
        }
    }
}
