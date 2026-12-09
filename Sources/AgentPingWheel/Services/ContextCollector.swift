import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ScreenCaptureKit

struct SessionTurn: Equatable, Sendable {
    var user: String?
    var assistantFinal: String?
}

struct CapturedContext: Sendable {
    var appName: String
    var bundleIdentifier: String
    var windowTitle: String?
    var selectedText: String?
    var windowVisibleText: String?
    var transcriptSource: String?
    var localTranscriptTail: String?
    var screenshotJPEGData: Data?
    var userStyleSamples: [String] = []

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

        if !userStyleSamples.isEmpty {
            let sampleLines = userStyleSamples.map { "- \($0)" }.joined(separator: "\n")
            sections.append("【用户历史真实表达样本（请模仿其口吻、长短句偏好与用词习惯）】\n\(sampleLines)")
        }

        let hasLocalSkeleton = (localTranscriptTail?.isEmpty == false)
        if let transcript = localTranscriptTail, !transcript.isEmpty {
            sections.append("【当前 Agent 会话骨架与最近焦点】\n\(transcript)")
        }

        if let visible = windowVisibleText, !visible.isEmpty {
            if hasLocalSkeleton, visible.count > 1400 {
                sections.append("【前台窗口可见文本摘录】\n\(String(visible.suffix(1400)))")
            } else {
                sections.append("【前台窗口可见文本摘录】\n\(visible)")
            }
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

    @MainActor
    static func currentWindowIdentity() -> (appName: String, bundleID: String, windowTitle: String?, windowKey: String) {
        let front = NSWorkspace.shared.frontmostApplication
        let appName = front?.localizedName ?? "Unknown"
        let bundleID = front?.bundleIdentifier ?? ""
        let pid = front?.processIdentifier ?? 0

        var windowTitle: String? = nil
        var activeHeading: String? = nil
        if AXIsProcessTrusted(), pid > 0 {
            windowTitle = readFocusedWindowTitle(pid: pid)
            activeHeading = readActiveSessionHeading(pid: pid, appName: appName)
        }

        let isCodexFrontmost = appName.localizedCaseInsensitiveContains("codex")
            || bundleID.localizedCaseInsensitiveContains("codex")

        var codexSessionID: String? = nil
        if isCodexFrontmost {
            let candidates = [activeHeading, windowTitle].compactMap { $0 }
            if !candidates.isEmpty {
                let indexURL = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(".codex/session_index.jsonl", isDirectory: false)
                if let data = try? Data(contentsOf: indexURL), !data.isEmpty {
                    let content = String(decoding: data, as: UTF8.self)
                    codexSessionID = matchCodexSessionID(indexContent: content, candidateTitles: candidates)
                }
            }
        }

        let windowKey = buildWindowKey(
            appName: appName,
            bundleID: bundleID,
            windowTitle: windowTitle,
            activeHeading: activeHeading,
            codexSessionID: codexSessionID
        )
        return (appName: appName, bundleID: bundleID, windowTitle: windowTitle, windowKey: windowKey)
    }

    static func buildWindowKey(
        appName: String,
        bundleID: String,
        windowTitle: String?,
        activeHeading: String?,
        codexSessionID: String?
    ) -> String {
        let keyPrefix = bundleID.isEmpty ? appName : bundleID
        if let sid = codexSessionID?.trimmingCharacters(in: .whitespacesAndNewlines), !sid.isEmpty {
            return "\(keyPrefix)::codex::\(sid)"
        }
        if let heading = activeHeading?.trimmingCharacters(in: .whitespacesAndNewlines),
           !heading.isEmpty,
           heading.caseInsensitiveCompare(appName) != .orderedSame,
           (windowTitle == nil || heading.caseInsensitiveCompare(windowTitle!) != .orderedSame) {
            return "\(keyPrefix)::\(windowTitle ?? "")::\(heading)"
        }
        return "\(keyPrefix)::\(windowTitle ?? "")"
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

        // 1. Accessibility metadata (window title, active session heading, optional selected text, visible text)
        var windowTitle: String? = nil
        var activeHeading: String? = nil
        var selectedText: String? = nil
        var windowVisibleText: String? = nil

        if axGranted, appInfo.pid > 0 {
            windowTitle = Self.readFocusedWindowTitle(pid: appInfo.pid)
            activeHeading = Self.readActiveSessionHeading(pid: appInfo.pid, appName: appInfo.name)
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
        var userStyleSamples: [String] = []
        if aiConfig.includeLocalTranscript {
            if isAntigravityFrontmost {
                transcriptSource = "Antigravity"
                let session = Self.readAntigravitySession()
                transcriptTail = session.transcript
                userStyleSamples = session.userStyleSamples
            } else if isCodexFrontmost {
                transcriptSource = "Codex"
                let candidates = [activeHeading, windowTitle].compactMap { $0 }
                let session = Self.readCodexSession(candidateTitles: candidates)
                transcriptTail = session.transcript
                userStyleSamples = session.userStyleSamples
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
            screenshotJPEGData: screenshotData,
            userStyleSamples: userStyleSamples
        )
    }

    // MARK: - Accessibility Readers

    private static func readFocusedWindowTitle(pid: pid_t) -> String? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.25)
        var focusedWindow: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow)
        guard err == .success, let windowRef = focusedWindow else { return nil }
        let windowElement = windowRef as! AXUIElement
        AXUIElementSetMessagingTimeout(windowElement, 0.25)

        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(windowElement, kAXTitleAttribute as CFString, &titleRef) == .success,
           let title = titleRef as? String, !title.isEmpty {
            return title
        }
        return nil
    }

    /// Fast shallow AX scan for the active conversation/thread heading inside the focused window
    /// (bounded DFS: depth <= 8, max 90 nodes, time budget 0.03s).
    static func readActiveSessionHeading(pid: pid_t, appName: String? = nil) -> String? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.25)
        var focusedWindow: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
              let windowRef = focusedWindow else {
            return nil
        }

        let windowElement = windowRef as! AXUIElement
        AXUIElementSetMessagingTimeout(windowElement, 0.25)
        let windowTopY = copyPosition(windowElement)?.y
        let effectiveAppName = appName ?? copyStringAttribute(appElement, attribute: kAXTitleAttribute as CFString)

        let startTime = CFAbsoluteTimeGetCurrent()
        let timeBudget: CFAbsoluteTime = 0.03
        let maxNodes = 90
        let maxDepth = 8

        var stack: [(AXUIElement, Int)] = [(windowElement, 0)]
        var visited = 0
        var firstTopStaticText: String? = nil

        func isMeaningfulHeading(_ text: String) -> Bool {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2 && trimmed.count <= 160 else { return false }
            if let app = effectiveAppName, !app.isEmpty,
               trimmed.caseInsensitiveCompare(app) == .orderedSame {
                return false
            }
            return true
        }

        while let (element, depth) = stack.popLast() {
            visited += 1
            if visited > maxNodes || (CFAbsoluteTimeGetCurrent() - startTime) > timeBudget {
                break
            }

            let role = copyStringAttribute(element, attribute: kAXRoleAttribute as CFString) ?? ""

            if role == "AXHeading" {
                let direct = copyStringAttribute(element, attribute: kAXTitleAttribute as CFString)
                    ?? copyStringAttribute(element, attribute: kAXValueAttribute as CFString)
                    ?? copyStringAttribute(element, attribute: kAXDescriptionAttribute as CFString)

                if let raw = direct, isMeaningfulHeading(raw) {
                    return raw.trimmingCharacters(in: .whitespacesAndNewlines)
                }

                // Chromium/Electron headings often hold text inside a direct AXStaticText child
                var headingChildrenRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &headingChildrenRef) == .success,
                   let headingChildren = headingChildrenRef as? [AXUIElement] {
                    for child in headingChildren.prefix(6) {
                        let childText = copyStringAttribute(child, attribute: kAXValueAttribute as CFString)
                            ?? copyStringAttribute(child, attribute: kAXTitleAttribute as CFString)
                        if let raw = childText, isMeaningfulHeading(raw) {
                            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                }
            } else if role == "AXStaticText", firstTopStaticText == nil {
                var inTopRegion = (windowTopY == nil)
                if let topY = windowTopY, let pos = copyPosition(element) {
                    inTopRegion = (pos.y >= topY - 4 && pos.y <= topY + 110)
                }
                if inTopRegion {
                    let candidate = copyStringAttribute(element, attribute: kAXValueAttribute as CFString)
                        ?? copyStringAttribute(element, attribute: kAXTitleAttribute as CFString)
                    if let raw = candidate, isMeaningfulHeading(raw) {
                        firstTopStaticText = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }

            if depth < maxDepth {
                var childrenRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                   let children = childrenRef as? [AXUIElement] {
                    for child in children.reversed().prefix(40) {
                        stack.append((child, depth + 1))
                    }
                }
            }
        }

        return firstTopStaticText
    }

    private static func readSelectedText() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.25)
        var focusedElement: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedElement) == .success,
              let elemRef = focusedElement else {
            return nil
        }
        let element = elemRef as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)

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
        AXUIElementSetMessagingTimeout(appElement, 0.25)
        var focusedWindow: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
              let windowRef = focusedWindow else {
            return nil
        }
        let windowElement = windowRef as! AXUIElement
        AXUIElementSetMessagingTimeout(windowElement, 0.25)

        let startTime = CFAbsoluteTimeGetCurrent()
        let timeBudget: CFAbsoluteTime = 0.14
        let maxNodes = 420
        let maxDepth = 16

        var stack: [(AXUIElement, Int)] = [(windowElement, 0)]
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

    private static func copyPosition(_ element: AXUIElement) -> CGPoint? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &ref) == .success,
              let cfVal = ref,
              CFGetTypeID(cfVal) == AXValueGetTypeID() else {
            return nil
        }
        let axVal = cfVal as! AXValue
        var point = CGPoint.zero
        guard AXValueGetValue(axVal, .cgPoint, &point) else { return nil }
        return point
    }

    // MARK: - Full-Session Low-Noise Skeleton Helpers

    static func headTailTruncate(_ text: String, head: Int, tail: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > head + tail + 10 else { return trimmed }
        let safeHead = max(0, head)
        let safeTail = max(0, tail)
        return "\(trimmed.prefix(safeHead)) ...[略]... \(trimmed.suffix(safeTail))"
    }

    /// Strips fenced code blocks and verbose raw log runs from earlier assistant turns
    /// while preserving conclusions and decisions.
    static func stripCodeBlocksAndLogs(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        var result: [String] = []
        var inFence = false
        var fenceToken = ""
        var logRun: [String] = []

        func flushLogRun() {
            guard !logRun.isEmpty else { return }
            if logRun.count >= 6 {
                if result.last != "[日志略]" {
                    result.append("[日志略]")
                }
            } else {
                result.append(contentsOf: logRun)
            }
            logRun.removeAll(keepingCapacity: true)
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inFence {
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    flushLogRun()
                    inFence = true
                    fenceToken = trimmed.hasPrefix("```") ? "```" : "~~~"
                    if result.last != "[代码块略]" {
                        result.append("[代码块略]")
                    }
                    continue
                }
            } else {
                if trimmed.hasPrefix(fenceToken) {
                    inFence = false
                    fenceToken = ""
                }
                continue
            }

            if isVerboseLogLine(trimmed) {
                logRun.append(line)
            } else {
                flushLogRun()
                result.append(line)
            }
        }
        flushLogRun()

        // Collapse excessive blank lines
        var compacted: [String] = []
        var prevBlank = false
        for line in result {
            let isBlank = line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if isBlank {
                if !prevBlank {
                    compacted.append("")
                }
            } else {
                compacted.append(line)
            }
            prevBlank = isBlank
        }
        return compacted.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isVerboseLogLine(_ trimmed: String) -> Bool {
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("[INFO]")
            || trimmed.hasPrefix("[DEBUG]")
            || trimmed.hasPrefix("[WARN]")
            || trimmed.hasPrefix("[ERROR]")
            || trimmed.hasPrefix("at ")
            || trimmed.hasPrefix("Traceback ") {
            return true
        }
        // Raw JSON log line or ISO timestamp log line
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}") && trimmed.count > 80) {
            return true
        }
        if trimmed.count >= 24,
           trimmed.range(of: #"^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    /// Builds a low-noise full-session skeleton (100% of earlier User utterances + condensed earlier
    /// Assistant final replies + high-fidelity recent 1–2 turns) alongside verbatim user tone samples.
    static func buildSessionSkeleton(turns: [SessionTurn]) -> (skeleton: String, userStyleSamples: [String]) {
        let validTurns: [SessionTurn] = turns.compactMap { turn in
            let u = turn.user?.trimmingCharacters(in: .whitespacesAndNewlines)
            let a = turn.assistantFinal?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanU = (u?.isEmpty == false) ? u : nil
            let cleanA = (a?.isEmpty == false) ? a : nil
            guard cleanU != nil || cleanA != nil else { return nil }
            return SessionTurn(user: cleanU, assistantFinal: cleanA)
        }
        guard !validTurns.isEmpty else { return ("", []) }

        // Extract up to 8 representative verbatim user utterances across the session
        let userStyleSamples = extractUserStyleSamples(from: validTurns)

        let recentCount = min(2, validTurns.count)
        let earlierCount = validTurns.count - recentCount
        let earlierTurns = Array(validTurns.prefix(earlierCount))
        let recentTurns = Array(validTurns.suffix(recentCount))

        var sections: [String] = []

        if !earlierTurns.isEmpty {
            let earlierBudget = 3200
            let userLines: [String?] = earlierTurns.map { turn in
                guard let u = turn.user else { return nil }
                return u.count <= 240 ? u : headTailTruncate(u, head: 140, tail: 80)
            }
            let cleanedAssistants: [String?] = earlierTurns.map { turn in
                guard let a = turn.assistantFinal else { return nil }
                let stripped = stripCodeBlocksAndLogs(a)
                return stripped.isEmpty ? nil : stripped
            }

            // Pass A: standard condensed assistant summaries (head 130, tail 90 if > 230)
            var assistantLines: [String?] = cleanedAssistants.map { a in
                guard let a else { return nil }
                return a.count <= 230 ? a : headTailTruncate(a, head: 130, tail: 90)
            }

            func renderEarlier(_ assistants: [String?]) -> String {
                var rows: [String] = ["【历史轮次低噪骨架（全量用户原话 + 每轮助手最终结论）】"]
                for i in 0..<earlierTurns.count {
                    let tag = "R\(i + 1)"
                    if let u = userLines[i] {
                        rows.append("\(tag) 用户: \(u)")
                    }
                    if let a = assistants[i] {
                        rows.append("\(tag) Agent: \(a)")
                    }
                }
                return rows.joined(separator: "\n")
            }

            var earlierBlock = renderEarlier(assistantLines)

            // Pass B: if over budget, tighten older assistant replies first (head 70, tail 50)
            if earlierBlock.count > earlierBudget {
                for i in 0..<earlierTurns.count {
                    if let raw = cleanedAssistants[i], raw.count > 130 {
                        assistantLines[i] = headTailTruncate(raw, head: 70, tail: 50)
                        earlierBlock = renderEarlier(assistantLines)
                        if earlierBlock.count <= earlierBudget {
                            break
                        }
                    }
                }
            }

            // Pass C: if still over budget, omit oldest assistant summaries while keeping 100% of user utterances
            if earlierBlock.count > earlierBudget {
                for i in 0..<earlierTurns.count {
                    if assistantLines[i] != nil {
                        assistantLines[i] = nil
                        earlierBlock = renderEarlier(assistantLines)
                        if earlierBlock.count <= earlierBudget {
                            break
                        }
                    }
                }
            }

            sections.append(earlierBlock)
        }

        // Recent 1–2 turns at high fidelity (preserving code, file names, and errors)
        var recentRows: [String] = ["【最近 1~2 轮详细上下文（当前焦点）】"]
        for (offset, turn) in recentTurns.enumerated() {
            let tag = "R\(earlierCount + offset + 1)"
            if let u = turn.user {
                let formattedU = u.count <= 700 ? u : headTailTruncate(u, head: 420, tail: 220)
                recentRows.append("\(tag) 用户: \(formattedU)")
            }
            if let a = turn.assistantFinal {
                let formattedA = a.count <= 1500 ? a : headTailTruncate(a, head: 850, tail: 550)
                recentRows.append("\(tag) Agent: \(formattedA)")
            }
        }
        sections.append(recentRows.joined(separator: "\n"))

        return (skeleton: sections.joined(separator: "\n\n"), userStyleSamples: userStyleSamples)
    }

    private static func extractUserStyleSamples(from turns: [SessionTurn]) -> [String] {
        var preferred: [String] = []
        var fallback: [String] = []
        var seen = Set<String>()

        for turn in turns {
            guard let raw = turn.user else { continue }
            let singleLine = raw
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            guard singleLine.count >= 2 else { continue }
            let dedupKey = singleLine.lowercased()
            guard seen.insert(dedupKey).inserted else { continue }

            if singleLine.count <= 120 {
                preferred.append(singleLine)
            } else {
                fallback.append(String(singleLine.prefix(120)))
            }
        }

        if !preferred.isEmpty {
            guard preferred.count > 8 else { return preferred }
            // Sample 8 evenly spaced utterances across the entire conversation (including first & last)
            var sampled: [String] = []
            let n = preferred.count
            for k in 0..<8 {
                let idx = (k * (n - 1)) / 7
                sampled.append(preferred[idx])
            }
            return sampled
        }

        return Array(fallback.suffix(4))
    }

    /// Streams lines from a JSONL file in 64 KB chunks without loading multi-MB logs into memory.
    /// Lines exceeding `maxLineBytes` (e.g. giant base64/tool dumps) are skipped cleanly.
    private static func streamJSONLLines(
        from fileURL: URL,
        maxLineBytes: Int = 512 * 1024,
        onLine: (Data) -> Void
    ) {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return }
        defer { try? handle.close() }

        let newlineByte: UInt8 = 0x0A
        let chunkSize = 64 * 1024
        var buffer = Data()
        buffer.reserveCapacity(chunkSize)
        var skippingOversizedLine = false

        while let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty {
            var searchStart = chunk.startIndex
            while searchStart < chunk.endIndex {
                if let nlIndex = chunk[searchStart..<chunk.endIndex].firstIndex(of: newlineByte) {
                    if skippingOversizedLine {
                        skippingOversizedLine = false
                        buffer.removeAll(keepingCapacity: true)
                    } else {
                        let segment = chunk[searchStart..<nlIndex]
                        if buffer.count + segment.count <= maxLineBytes {
                            if buffer.isEmpty {
                                if !segment.isEmpty {
                                    onLine(Data(segment))
                                }
                            } else {
                                buffer.append(segment)
                                if !buffer.isEmpty {
                                    onLine(buffer)
                                }
                                buffer.removeAll(keepingCapacity: true)
                            }
                        } else {
                            buffer.removeAll(keepingCapacity: true)
                        }
                    }
                    searchStart = chunk.index(after: nlIndex)
                } else {
                    if !skippingOversizedLine {
                        let tail = chunk[searchStart..<chunk.endIndex]
                        if buffer.count + tail.count <= maxLineBytes {
                            buffer.append(tail)
                        } else {
                            buffer.removeAll(keepingCapacity: true)
                            skippingOversizedLine = true
                        }
                    }
                    break
                }
            }
        }

        if !skippingOversizedLine && !buffer.isEmpty {
            onLine(buffer)
        }
    }

    // MARK: - Local Antigravity Transcript Reader

    static func parseAntigravityTurns(from fileURL: URL) -> [SessionTurn] {
        let userExplicitMarker = Data("USER_EXPLICIT".utf8)
        let plannerResponseMarker = Data("PLANNER_RESPONSE".utf8)
        var turns: [SessionTurn] = []

        streamJSONLLines(from: fileURL) { lineData in
            guard lineData.range(of: userExplicitMarker) != nil
                    || lineData.range(of: plannerResponseMarker) != nil else {
                return
            }
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let source = obj["source"] as? String,
                  let type = obj["type"] as? String,
                  let content = obj["content"] as? String else {
                return
            }
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }

            if source == "USER_EXPLICIT" && type == "USER_INPUT" {
                if let last = turns.last, last.user == trimmed, last.assistantFinal == nil {
                    return
                }
                turns.append(SessionTurn(user: trimmed, assistantFinal: nil))
            } else if source == "MODEL" && type == "PLANNER_RESPONSE" {
                if turns.isEmpty {
                    turns.append(SessionTurn(user: nil, assistantFinal: trimmed))
                } else {
                    // Overwrite with latest substantive response so intermediate progress chatter is stripped
                    turns[turns.count - 1].assistantFinal = trimmed
                }
            }
        }

        return turns
    }

    static func readAntigravitySession(brainDir: URL? = nil) -> (transcript: String?, userStyleSamples: [String]) {
        let fm = FileManager.default
        let resolvedBrainDir = brainDir ?? fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)

        guard let entries = try? fm.contentsOfDirectory(
            at: resolvedBrainDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return (nil, [])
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

        guard let fileURL = newestFile else { return (nil, []) }
        let turns = parseAntigravityTurns(from: fileURL)
        let built = buildSessionSkeleton(turns: turns)
        guard !built.skeleton.isEmpty else { return (nil, []) }
        return (built.skeleton, built.userStyleSamples)
    }

    static func readRecentAntigravityTranscript(brainDir: URL? = nil) -> String? {
        readAntigravitySession(brainDir: brainDir).transcript
    }

    // MARK: - Local Codex Session Transcript Reader

    private struct CodexIndexEntry {
        let id: String
        let threadName: String
        let updatedAt: Date
        let updatedAtRaw: String
        let lineOrder: Int
    }

    /// Parses `~/.codex/session_index.jsonl` content (keeping the latest `updated_at` per `id`)
    /// and matches `candidateTitles` against `thread_name`:
    /// 1. Exact trimmed match (case-insensitive) first
    /// 2. Substring/contains match for non-trivial names (>= 2 chars)
    /// Tie-breaks by latest `updated_at` (then later append order).
    static func matchCodexSessionID(indexContent: String, candidateTitles: [String]) -> String? {
        var normalizedCandidates: [String] = []
        var seenCandidates = Set<String>()
        for raw in candidateTitles {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seenCandidates.insert(key).inserted {
                normalizedCandidates.append(trimmed)
            }
        }
        guard !normalizedCandidates.isEmpty else { return nil }

        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()
        isoBasic.formatOptions = [.withInternetDateTime]

        func parseDate(_ raw: String) -> Date {
            if let d = isoFractional.date(from: raw) { return d }
            if let d = isoBasic.date(from: raw) { return d }
            return .distantPast
        }

        var latestByID: [String: CodexIndexEntry] = [:]
        let lines = indexContent.components(separatedBy: .newlines)
        for (idx, line) in lines.enumerated() where !line.isEmpty {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let rawID = obj["id"] as? String,
                  let rawName = obj["thread_name"] as? String else {
                continue
            }
            let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            let threadName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !threadName.isEmpty else { continue }

            let updatedRaw = (obj["updated_at"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let updatedDate = parseDate(updatedRaw)
            let entry = CodexIndexEntry(
                id: id,
                threadName: threadName,
                updatedAt: updatedDate,
                updatedAtRaw: updatedRaw,
                lineOrder: idx
            )

            if let existing = latestByID[id] {
                if isNewer(entry, than: existing) {
                    latestByID[id] = entry
                }
            } else {
                latestByID[id] = entry
            }
        }

        let entries = Array(latestByID.values)
        guard !entries.isEmpty else { return nil }

        // Pass 1: exact trimmed match (case-insensitive)
        for candidate in normalizedCandidates {
            let matches = entries.filter {
                $0.threadName.caseInsensitiveCompare(candidate) == .orderedSame
            }
            if let best = matches.max(by: { isNewer($1, than: $0) }) {
                return best.id
            }
        }

        // Pass 2: substring/contains match for non-trivial names (>= 2 chars)
        for candidate in normalizedCandidates {
            let cleanCandidate = candidate
                .trimmingCharacters(in: CharacterSet(charactersIn: "….") .union(.whitespacesAndNewlines))
            guard cleanCandidate.count >= 2 else { continue }

            let matches = entries.filter { entry in
                guard entry.threadName.count >= 2 else { return false }
                return cleanCandidate.localizedCaseInsensitiveContains(entry.threadName)
                    || entry.threadName.localizedCaseInsensitiveContains(cleanCandidate)
            }
            if let best = matches.max(by: { isNewer($1, than: $0) }) {
                return best.id
            }
        }

        return nil
    }

    private static func isNewer(_ lhs: CodexIndexEntry, than rhs: CodexIndexEntry) -> Bool {
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt > rhs.updatedAt
        }
        if lhs.updatedAtRaw != rhs.updatedAtRaw {
            return lhs.updatedAtRaw > rhs.updatedAtRaw
        }
        return lhs.lineOrder > rhs.lineOrder
    }

    /// Locates the exact Codex rollout `.jsonl` file containing `sessionID` anywhere under `sessionsDir`
    /// without applying any age cutoff.
    static func findCodexRolloutFile(sessionsDir: URL, sessionID: String) -> URL? {
        let trimmedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return nil }

        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var matchedFile: URL?
        var newestDate: Date = .distantPast
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl",
                  fileURL.lastPathComponent.contains(trimmedID) else {
                continue
            }
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile != false else { continue }
            let modDate = values?.contentModificationDate ?? .distantPast
            if matchedFile == nil || modDate > newestDate {
                newestDate = modDate
                matchedFile = fileURL
            }
        }
        return matchedFile
    }

    private static func extractCodexSessionID(fromFilename filename: String) -> String? {
        let uuidPattern = "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
        if let range = filename.range(of: uuidPattern, options: .regularExpression) {
            return String(filename[range])
        }
        var stem = filename
        if stem.hasSuffix(".jsonl") {
            stem = String(stem.dropLast(6))
        }
        if stem.hasPrefix("rollout-") {
            stem = String(stem.dropFirst(8))
        }
        return stem.isEmpty ? nil : stem
    }

    static func parseCodexTurns(from fileURL: URL) -> [SessionTurn] {
        let eventMsgMarker = Data("event_msg".utf8)
        let responseItemMarker = Data("response_item".utf8)
        let userMsgMarker = Data("user_message".utf8)
        let agentMsgMarker = Data("agent_message".utf8)
        let taskCompleteMarker = Data("task_complete".utf8)
        let messageTypeMarker = Data("\"message\"".utf8)

        var turns: [SessionTurn] = []

        func isCodexWrapper(_ trimmed: String) -> Bool {
            trimmed.hasPrefix("<environment_context>")
                || trimmed.hasPrefix("<INSTRUCTIONS>")
                || trimmed.hasPrefix("# AGENTS.md")
                || trimmed.hasPrefix("<turn_aborted>")
                || trimmed.hasPrefix("<permissions instructions>")
                || trimmed.hasPrefix("<collaboration_mode>")
        }

        func recordUser(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !isCodexWrapper(trimmed) else { return }
            // Deduplicate event_msg.user_message + response_item(role: user) mirrors for the same turn
            if let last = turns.last, last.user == trimmed, last.assistantFinal == nil {
                return
            }
            turns.append(SessionTurn(user: trimmed, assistantFinal: nil))
        }

        func recordAssistant(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !isCodexWrapper(trimmed) else { return }
            if turns.isEmpty {
                turns.append(SessionTurn(user: nil, assistantFinal: trimmed))
            } else {
                // Keep only the final substantive assistant message for each turn
                turns[turns.count - 1].assistantFinal = trimmed
            }
        }

        streamJSONLLines(from: fileURL) { lineData in
            // Fast pre-filter to skip non-dialogue lines (function_call, function_call_output,
            // custom_tool_call, custom_tool_call_output, token_count, compacted, additional_tools, reasoning)
            let isCandidateEvent = lineData.range(of: eventMsgMarker) != nil
                && (lineData.range(of: userMsgMarker) != nil
                    || lineData.range(of: agentMsgMarker) != nil
                    || lineData.range(of: taskCompleteMarker) != nil)
            let isCandidateMessage = lineData.range(of: responseItemMarker) != nil
                && lineData.range(of: messageTypeMarker) != nil
            guard isCandidateEvent || isCandidateMessage else { return }

            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let topType = obj["type"] as? String,
                  let payload = obj["payload"] as? [String: Any] else {
                return
            }

            if topType == "event_msg", let eventType = payload["type"] as? String {
                if eventType == "user_message", let msg = payload["message"] as? String {
                    recordUser(msg)
                } else if eventType == "agent_message", let msg = payload["message"] as? String {
                    recordAssistant(msg)
                } else if eventType == "task_complete", let msg = payload["last_agent_message"] as? String {
                    recordAssistant(msg)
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
                if role == "user" {
                    recordUser(joined)
                } else {
                    recordAssistant(joined)
                }
            }
        }

        return turns
    }

    static func readCodexSession(
        candidateTitles: [String] = [],
        sessionsDir: URL? = nil,
        indexURL: URL? = nil
    ) -> (sessionID: String?, transcript: String?, userStyleSamples: [String]) {
        let fm = FileManager.default
        let resolvedSessionsDir = sessionsDir ?? fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/sessions", isDirectory: true)
        let resolvedIndexURL = indexURL ?? fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/session_index.jsonl", isDirectory: false)

        var targetFile: URL? = nil
        var matchedSessionID: String? = nil

        // 1. Exact thread lookup via session_index.jsonl (works even for older threads without new mtime!)
        if !candidateTitles.isEmpty,
           let indexData = try? Data(contentsOf: resolvedIndexURL),
           !indexData.isEmpty {
            let indexText = String(decoding: indexData, as: UTF8.self)
            if let sid = matchCodexSessionID(indexContent: indexText, candidateTitles: candidateTitles),
               let exactFile = findCodexRolloutFile(sessionsDir: resolvedSessionsDir, sessionID: sid) {
                matchedSessionID = sid
                targetFile = exactFile
            }
        }

        // 2. Fallback: newest mtime .jsonl within last 6 hours
        if targetFile == nil,
           let enumerator = fm.enumerator(
               at: resolvedSessionsDir,
               includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
               options: [.skipsHiddenFiles]
           ) {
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
            targetFile = newestFile
            if let file = newestFile {
                matchedSessionID = extractCodexSessionID(fromFilename: file.lastPathComponent)
            }
        }

        guard let fileURL = targetFile else {
            return (sessionID: matchedSessionID, transcript: nil, userStyleSamples: [])
        }

        let turns = parseCodexTurns(from: fileURL)
        let built = buildSessionSkeleton(turns: turns)
        guard !built.skeleton.isEmpty else {
            return (sessionID: matchedSessionID, transcript: nil, userStyleSamples: [])
        }
        return (sessionID: matchedSessionID, transcript: built.skeleton, userStyleSamples: built.userStyleSamples)
    }

    static func readRecentCodexTranscript(
        candidateTitles: [String] = [],
        sessionsDir: URL? = nil,
        indexURL: URL? = nil
    ) -> (sessionID: String?, transcript: String?) {
        let session = readCodexSession(
            candidateTitles: candidateTitles,
            sessionsDir: sessionsDir,
            indexURL: indexURL
        )
        return (sessionID: session.sessionID, transcript: session.transcript)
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
