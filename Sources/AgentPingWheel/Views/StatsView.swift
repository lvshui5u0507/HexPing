import AppKit
import SwiftUI

private enum HistoryFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case aiOnly = "仅 AI"
    case failed = "失败"
    case needsTuning = "👎 待优化"

    var id: String { rawValue }
}

struct StatsView: View {
    @ObservedObject var logStore: ExecutionLogStore
    @State private var filter: HistoryFilter = .all
    @State private var selectedID: UUID? = nil

    private var filteredRecords: [ExecutionRecord] {
        logStore.records.filter { rec in
            switch filter {
            case .all: return true
            case .aiOnly: return rec.slotMode == .aiContext
            case .failed: return !rec.succeeded
            case .needsTuning: return rec.rating == -1
            }
        }
    }

    private var selectedRecord: ExecutionRecord? {
        if let id = selectedID, let found = filteredRecords.first(where: { $0.id == id }) {
            return found
        }
        return filteredRecords.first
    }

    var body: some View {
        VStack(spacing: 0) {
            summaryHeader
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

            Divider().background(HextechTheme.goldMid.opacity(0.25))

            if logStore.records.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    historyListPane
                        .frame(width: 265)
                    Divider().background(HextechTheme.goldMid.opacity(0.25))
                    detailPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear {
            if selectedID == nil {
                selectedID = logStore.records.first?.id
            }
        }
    }

    // MARK: - Top Stats Strip

    private var summaryHeader: some View {
        let stats = logStore.summary

        return VStack(spacing: 10) {
            // 4 KPI Cards
            HStack(spacing: 10) {
                kpiCard(
                    title: "触发次数",
                    value: "\(stats.totalCount)",
                    sub: "今日 \(stats.todayCount)",
                    accent: HextechTheme.goldLight
                )
                kpiCard(
                    title: "成功率",
                    value: stats.totalCount == 0 ? "—" : "\(Int(round(stats.successRate * 100)))%",
                    sub: "AI \(stats.aiCount)",
                    accent: stats.successRate >= 0.9 || stats.totalCount == 0 ? Color.green : Color.orange
                )
                kpiCard(
                    title: "平均耗时",
                    value: stats.averageAIMs == 0 ? "—" : formatDuration(stats.averageAIMs),
                    sub: "AI 响应",
                    accent: HextechTheme.tealGlow
                )
                kpiCard(
                    title: "评价",
                    value: "👍\(stats.goodRatingCount)  👎\(stats.badRatingCount)",
                    sub: "质检标注",
                    accent: Color(hex: "#F0B232")
                )
            }

            // Direction breakdown + Context source hit rates
            HStack(spacing: 12) {
                // 4-Direction counts
                HStack(spacing: 10) {
                    Text("四向分布")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(HextechTheme.mutedText)

                    ForEach(WheelDirection.allCases) { dir in
                        let count = stats.directionCounts[dir] ?? 0
                        HStack(spacing: 4) {
                            PingIconView(iconName: dir.defaultIcon, color: Color(hex: dir.defaultColorHex), size: 13)
                            Text("\(count)")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(HextechTheme.goldLight)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 6))

                // Context hit rates (AI runs)
                HStack(spacing: 9) {
                    Text("AI 上下文命中")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(HextechTheme.mutedText)
                    hitRatePill("截图", rate: stats.screenshotHitRate, active: stats.aiCount > 0)
                    hitRatePill("会话", rate: stats.transcriptHitRate, active: stats.aiCount > 0)
                    hitRatePill("窗文", rate: stats.windowTextHitRate, active: stats.aiCount > 0)
                    hitRatePill("选中", rate: stats.selectedTextHitRate, active: stats.aiCount > 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 6))

                Spacer()
            }
        }
    }

    private func kpiCard(title: String, value: String, sub: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(HextechTheme.mutedText)
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(accent)
                .lineLimit(1)
            Text(sub)
                .font(.system(size: 10))
                .foregroundStyle(HextechTheme.mutedText.opacity(0.85))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(HextechTheme.slateBlue.opacity(0.65))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(HextechTheme.goldMid.opacity(0.24), lineWidth: 1)
                )
        )
    }

    private func hitRatePill(_ name: String, rate: Double, active: Bool) -> some View {
        let pct = Int(round(rate * 100))
        let color: Color = !active ? HextechTheme.mutedText : (pct > 0 ? HextechTheme.tealGlow : .orange)
        return HStack(spacing: 3) {
            Text(name)
                .foregroundStyle(HextechTheme.mutedText)
            Text(active ? "\(pct)%" : "—")
                .fontWeight(.bold)
                .foregroundStyle(color)
        }
        .font(.system(size: 10.5, design: .monospaced))
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "chart.bar.doc.horizontal")
                .font(.system(size: 32))
                .foregroundStyle(HextechTheme.goldMid.opacity(0.5))
            Text("暂无执行记录")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(HextechTheme.mutedText)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Left History List

    private var historyListPane: some View {
        VStack(spacing: 0) {
            // Filter bar
            HStack(spacing: 5) {
                ForEach(HistoryFilter.allCases) { item in
                    let isSelected = filter == item
                    Button(item.rawValue) {
                        filter = item
                    }
                    .font(.system(size: 10.5, weight: isSelected ? .bold : .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(isSelected ? HextechTheme.tealGlow.opacity(0.24) : Color.white.opacity(0.05))
                    .foregroundStyle(isSelected ? HextechTheme.tealGlow : HextechTheme.mutedText)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .buttonStyle(.plain)
                }
                Spacer()
                Button {
                    logStore.clearAll()
                    selectedID = nil
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.red.opacity(0.8))
                }
                .buttonStyle(.plain)
                .help("清空全部执行记录")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider().background(HextechTheme.goldMid.opacity(0.18))

            if filteredRecords.isEmpty {
                VStack {
                    Spacer()
                    Text("当前筛选下无记录")
                        .font(.system(size: 11.5))
                        .foregroundStyle(HextechTheme.mutedText)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filteredRecords) { rec in
                            historyRow(rec, isSelected: selectedRecord?.id == rec.id)
                                .onTapGesture {
                                    selectedID = rec.id
                                }
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    private func historyRow(_ rec: ExecutionRecord, isSelected: Bool) -> some View {
        let accent = Color(hex: rec.slotColorHex)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                PingIconView(iconName: rec.slotIcon, color: accent, size: 15, isHighlighted: isSelected)

                Text(rec.slotLabel)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(HextechTheme.goldLight)
                    .lineLimit(1)

                if rec.escalationLevel >= 2 {
                    EscalationLevelPill(level: rec.escalationLevel, compact: true)
                }

                Text("· \(rec.targetAppName)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(HextechTheme.mutedText)
                    .lineLimit(1)

                Spacer()

                if let r = rec.rating {
                    Text(r == 1 ? "👍" : "👎")
                        .font(.system(size: 10.5))
                }

                if !rec.succeeded {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }
            }

            Text(rec.succeeded ? rec.generatedResult.replacingOccurrences(of: "\n", with: " ") : (rec.errorMessage ?? "执行失败"))
                .font(.system(size: 11))
                .foregroundStyle(rec.succeeded ? HextechTheme.goldLight.opacity(0.82) : Color.orange)
                .lineLimit(2)

            HStack(spacing: 5) {
                Text(formatTime(rec.timestamp))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(HextechTheme.mutedText)

                if rec.slotMode == .aiContext {
                    Text(formatDuration(rec.durationMs))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(HextechTheme.tealGlow.opacity(0.9))
                } else {
                    Text("固定")
                        .font(.system(size: 9.5))
                        .foregroundStyle(HextechTheme.mutedText)
                }

                Spacer()

                // Compact context source badges
                ForEach(rec.context.sourceTags.prefix(3), id: \.self) { tag in
                    Text(tag)
                        .font(.system(size: 9, weight: .medium))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(HextechTheme.tealGlow.opacity(0.14))
                        .foregroundStyle(HextechTheme.tealGlow)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? HextechTheme.slateBlue : Color.white.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isSelected ? accent.opacity(0.85) : HextechTheme.goldMid.opacity(0.16), lineWidth: 1)
                )
        )
    }

    // MARK: - Right Detail Inspector

    private var detailPane: some View {
        Group {
            if let rec = selectedRecord {
                RecordDetailView(
                    record: rec,
                    screenshotURL: logStore.screenshotURL(for: rec.context.screenshotFilename),
                    onRate: { rating in
                        logStore.setRating(id: rec.id, rating: rating)
                    }
                )
                .id(rec.id)
            } else {
                VStack {
                    Spacer()
                    Text("选择左侧任意一条记录查看上下文与生成结果")
                        .font(.system(size: 12))
                        .foregroundStyle(HextechTheme.mutedText)
                    Spacer()
                }
            }
        }
    }

    private func formatDuration(_ ms: Int) -> String {
        if ms >= 1000 {
            return String(format: "%.2fs", Double(ms) / 1000.0)
        }
        return "\(ms)ms"
    }

    @MainActor
    private static let timeFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        return fmt
    }()

    private func formatTime(_ date: Date) -> String {
        StatsView.timeFormatter.string(from: date)
    }
}

private struct EscalationLevelPill: View {
    let level: Int
    var compact: Bool = false

    var body: some View {
        let isMax = level >= 3
        let tint: Color = isMax ? Color(hex: "#FF4D4F") : Color(hex: "#F59E0B")
        Text(isMax ? "Lv.3" : "Lv.2")
            .font(.system(size: compact ? 9 : 10, weight: .bold, design: .monospaced))
            .padding(.horizontal, compact ? 4.5 : 6)
            .padding(.vertical, compact ? 1 : 2)
            .background(tint.opacity(0.20))
            .foregroundStyle(isMax ? Color(hex: "#FF7875") : Color(hex: "#FBBF24"))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(tint.opacity(0.55), lineWidth: 0.8)
            )
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: - Record Detail Inspector

private struct RecordDetailView: View {
    let record: ExecutionRecord
    let screenshotURL: URL?
    let onRate: (Int) -> Void

    @State private var showTranscript = false
    @State private var showWindowText = false
    @State private var showSelectedText = false
    @State private var showSignalPrompt = false
    @State private var copiedFeedback = false
    @State private var loadedScreenshot: NSImage? = nil

    var body: some View {
        let accent = Color(hex: record.slotColorHex)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header metadata
                HStack(alignment: .center, spacing: 10) {
                    PingIconView(iconName: record.slotIcon, color: accent, size: 22, isHighlighted: true)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("\(record.slotLabel)（\(record.direction.chineseName)）")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(HextechTheme.goldLight)
                            if record.escalationLevel >= 2 {
                                EscalationLevelPill(level: record.escalationLevel)
                            }
                            Text(record.slotMode == .aiContext ? (record.modelName ?? "AI") : "固定命令")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(HextechTheme.tealGlow.opacity(0.16))
                                .foregroundStyle(HextechTheme.tealGlow)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }

                        Text("\(record.targetAppName)\(record.windowTitle.map { " · \($0)" } ?? "")  |  耗时 \(record.durationMs)ms")
                            .font(.system(size: 11))
                            .foregroundStyle(HextechTheme.mutedText)
                            .lineLimit(1)
                    }

                    Spacer()

                    // 👍 / 👎 quick quality feedback
                    HStack(spacing: 6) {
                        ratingButton(emoji: "👍", value: 1)
                        ratingButton(emoji: "👎", value: -1)
                    }
                }

                // Generated Result Card
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(record.succeeded ? "最终生成并填入的指令" : "执行错误信息")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(record.succeeded ? HextechTheme.goldLight : .orange)
                        Spacer()
                        if record.succeeded {
                            Button(copiedFeedback ? "✓ 已复制" : "复制结果") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(record.generatedResult, forType: .string)
                                copiedFeedback = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                    copiedFeedback = false
                                }
                            }
                            .font(.system(size: 10.5, weight: .medium))
                            .buttonStyle(.bordered)
                        }
                    }

                    Text(record.succeeded ? record.generatedResult : (record.errorMessage ?? "未知错误"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(record.succeeded ? Color.white : Color.orange)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.black.opacity(0.36))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(record.succeeded ? accent.opacity(0.55) : Color.red.opacity(0.5), lineWidth: 1.1)
                                )
                        )
                }

                // Context Sources Diagnosis Section
                if record.slotMode == .aiContext {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("本次采集的上下文来源诊断")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(HextechTheme.goldLight)

                        // 4 Source Status Badges
                        HStack(spacing: 8) {
                            sourceStatusBadge(
                                title: "窗口截图",
                                detail: record.context.hasScreenshot ? "\(record.context.screenshotKB ?? 0) KB" : "未采集",
                                active: record.context.hasScreenshot
                            )
                            sourceStatusBadge(
                                title: record.context.transcriptSource.map { "\($0)会话" } ?? "本地会话",
                                detail: record.context.transcriptChars > 0 ? "\(record.context.transcriptChars) 字" : "未命中",
                                active: record.context.transcriptChars > 0
                            )
                            sourceStatusBadge(
                                title: "窗口文本(AX)",
                                detail: record.context.windowTextChars > 0 ? "\(record.context.windowTextChars) 字" : "空",
                                active: record.context.windowTextChars > 0
                            )
                            sourceStatusBadge(
                                title: "选中文本",
                                detail: record.context.selectedTextChars > 0 ? "\(record.context.selectedTextChars) 字" : "无",
                                active: record.context.selectedTextChars > 0
                            )
                        }

                        // Screenshot visual preview (loaded asynchronously & cached in @State)
                        if let url = screenshotURL, let nsImage = loadedScreenshot {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text("喂给 AI 的前台窗口截图")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(HextechTheme.mutedText)
                                    Spacer()
                                    Button("在预览中放大查看") {
                                        NSWorkspace.shared.open(url)
                                    }
                                    .font(.system(size: 10.5))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(HextechTheme.tealGlow)
                                }

                                Image(nsImage: nsImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxHeight: 175)
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7)
                                            .stroke(HextechTheme.goldMid.opacity(0.35), lineWidth: 1)
                                    )
                            }
                        }

                        // Expandable raw context text blocks
                        if let text = record.context.selectedTextPreview, !text.isEmpty {
                            collapsibleBlock(
                                title: "选中文本原文（\(record.context.selectedTextChars) 字）",
                                content: text,
                                isExpanded: $showSelectedText
                            )
                        }

                        if let text = record.context.transcriptPreview, !text.isEmpty {
                            collapsibleBlock(
                                title: "\(record.context.transcriptSource ?? "本地")会话原文（\(record.context.transcriptChars) 字）",
                                content: text,
                                isExpanded: $showTranscript
                            )
                        }

                        if let text = record.context.windowTextPreview, !text.isEmpty {
                            collapsibleBlock(
                                title: "窗口可见文本 (AX) 原文（\(record.context.windowTextChars) 字）",
                                content: text,
                                isExpanded: $showWindowText
                            )
                        }

                        collapsibleBlock(
                            title: "当时使用的槽位解读 Prompt",
                            content: record.signalPrompt,
                            isExpanded: $showSignalPrompt
                        )
                    }
                }
            }
            .padding(16)
        }
        .task(id: screenshotURL) {
            guard let url = screenshotURL else {
                loadedScreenshot = nil
                return
            }
            let data = await Task.detached(priority: .userInitiated) {
                try? Data(contentsOf: url)
            }.value
            guard !Task.isCancelled else { return }
            loadedScreenshot = data.flatMap { NSImage(data: $0) }
        }
    }

    private func ratingButton(emoji: String, value: Int) -> some View {
        let isSelected = record.rating == value
        return Button(emoji) {
            onRate(value)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(isSelected ? HextechTheme.goldMid.opacity(0.35) : Color.white.opacity(0.06))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isSelected ? HextechTheme.goldLight : Color.clear, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .buttonStyle(.plain)
    }

    private func sourceStatusBadge(title: String, detail: String, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle()
                    .fill(active ? HextechTheme.tealGlow : Color.gray.opacity(0.5))
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(active ? HextechTheme.goldLight : HextechTheme.mutedText)
            }
            Text(detail)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(active ? HextechTheme.tealGlow : HextechTheme.mutedText.opacity(0.7))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(active ? 0.06 : 0.02))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func collapsibleBlock(title: String, content: String, isExpanded: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isExpanded.wrappedValue.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(HextechTheme.goldMid)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(HextechTheme.goldLight.opacity(0.9))
                    Spacer()
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)

            if isExpanded.wrappedValue {
                Text(content)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(HextechTheme.mutedText)
                    .textSelection(.enabled)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.30))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }
}
