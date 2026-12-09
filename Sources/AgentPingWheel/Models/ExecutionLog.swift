import Foundation

struct ContextSnapshot: Codable, Equatable, Sendable {
    var hasScreenshot: Bool
    var screenshotKB: Int?
    var screenshotFilename: String?
    var transcriptSource: String?   // "Codex" / "Antigravity" / nil
    var transcriptChars: Int
    var transcriptPreview: String?
    var windowTextChars: Int
    var windowTextPreview: String?
    var selectedTextChars: Int
    var selectedTextPreview: String?

    var sourceTags: [String] {
        var tags: [String] = []
        if hasScreenshot { tags.append("截图") }
        if let src = transcriptSource, transcriptChars > 0 { tags.append("\(src)会话") }
        if windowTextChars > 0 { tags.append("窗口文本") }
        if selectedTextChars > 0 { tags.append("选中") }
        return tags
    }

    static let empty = ContextSnapshot(
        hasScreenshot: false,
        screenshotKB: nil,
        screenshotFilename: nil,
        transcriptSource: nil,
        transcriptChars: 0,
        transcriptPreview: nil,
        windowTextChars: 0,
        windowTextPreview: nil,
        selectedTextChars: 0,
        selectedTextPreview: nil
    )
}

struct ExecutionRecord: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var timestamp: Date
    var direction: WheelDirection
    var slotLabel: String
    var slotIcon: String
    var slotColorHex: String
    var slotMode: SlotMode
    var targetAppName: String
    var windowTitle: String?
    var modelName: String?
    var durationMs: Int
    var succeeded: Bool
    var errorMessage: String?
    var autoSend: Bool
    var injectedToInput: Bool
    var context: ContextSnapshot
    var signalPrompt: String
    var generatedResult: String
    /// Optional user quality feedback: 1 = 👍, -1 = 👎, nil = unrated
    var rating: Int?
}

struct ExecutionStatsSummary {
    var totalCount: Int
    var todayCount: Int
    var successRate: Double
    var aiCount: Int
    var averageAIMs: Int
    var goodRatingCount: Int
    var badRatingCount: Int
    var directionCounts: [WheelDirection: Int]
    var screenshotHitRate: Double
    var transcriptHitRate: Double
    var windowTextHitRate: Double
    var selectedTextHitRate: Double
}

@MainActor
final class ExecutionLogStore: ObservableObject {
    @Published private(set) var records: [ExecutionRecord] = []

    private let maxRecords = 100
    private let maxScreenshots = 20
    private let historyURL: URL
    private let screenshotsDir: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let baseDir = appSupport.appendingPathComponent("AgentPingWheel", isDirectory: true)
        self.historyURL = baseDir.appendingPathComponent("history.json")
        self.screenshotsDir = baseDir.appendingPathComponent("history_screenshots", isDirectory: true)

        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: screenshotsDir, withIntermediateDirectories: true)

        load()
    }

    var summary: ExecutionStatsSummary {
        let total = records.count
        let calendar = Calendar.current
        let today = records.filter { calendar.isDateInToday($0.timestamp) }.count
        let succeeded = records.filter { $0.succeeded }.count
        let successRate = total > 0 ? Double(succeeded) / Double(total) : 0

        let aiRecords = records.filter { $0.slotMode == .aiContext }
        let aiSucceeded = aiRecords.filter { $0.succeeded }
        let avgAIMs = aiSucceeded.isEmpty
            ? 0
            : aiSucceeded.reduce(0) { $0 + $1.durationMs } / aiSucceeded.count

        var dirCounts: [WheelDirection: Int] = [:]
        for dir in WheelDirection.allCases {
            dirCounts[dir] = records.filter { $0.direction == dir }.count
        }

        let aiTotal = Double(max(aiRecords.count, 1))
        let shotRate = aiRecords.isEmpty ? 0 : Double(aiRecords.filter { $0.context.hasScreenshot }.count) / aiTotal
        let transcriptRate = aiRecords.isEmpty ? 0 : Double(aiRecords.filter { $0.context.transcriptChars > 0 }.count) / aiTotal
        let winTextRate = aiRecords.isEmpty ? 0 : Double(aiRecords.filter { $0.context.windowTextChars > 0 }.count) / aiTotal
        let selRate = aiRecords.isEmpty ? 0 : Double(aiRecords.filter { $0.context.selectedTextChars > 0 }.count) / aiTotal

        return ExecutionStatsSummary(
            totalCount: total,
            todayCount: today,
            successRate: successRate,
            aiCount: aiRecords.count,
            averageAIMs: avgAIMs,
            goodRatingCount: records.filter { $0.rating == 1 }.count,
            badRatingCount: records.filter { $0.rating == -1 }.count,
            directionCounts: dirCounts,
            screenshotHitRate: shotRate,
            transcriptHitRate: transcriptRate,
            windowTextHitRate: winTextRate,
            selectedTextHitRate: selRate
        )
    }

    func append(record: ExecutionRecord, screenshotData: Data? = nil) {
        var entry = record
        if let data = screenshotData, !data.isEmpty {
            let filename = "\(entry.id.uuidString).jpg"
            let url = screenshotsDir.appendingPathComponent(filename)
            if (try? data.write(to: url, options: .atomic)) != nil {
                entry.context.screenshotFilename = filename
            }
        }

        records.insert(entry, at: 0)
        if records.count > maxRecords {
            records = Array(records.prefix(maxRecords))
        }
        pruneOldScreenshots()
        save()
    }

    func setRating(id: UUID, rating: Int?) {
        guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
        // Toggle off if clicking the same rating again
        if records[idx].rating == rating {
            records[idx].rating = nil
        } else {
            records[idx].rating = rating
        }
        save()
    }

    func deleteRecord(id: UUID) {
        if let rec = records.first(where: { $0.id == id }), let file = rec.context.screenshotFilename {
            try? FileManager.default.removeItem(at: screenshotsDir.appendingPathComponent(file))
        }
        records.removeAll { $0.id == id }
        save()
    }

    func clearAll() {
        records.removeAll()
        if let files = try? FileManager.default.contentsOfDirectory(at: screenshotsDir, includingPropertiesForKeys: nil) {
            for f in files {
                try? FileManager.default.removeItem(at: f)
            }
        }
        save()
    }

    func screenshotURL(for filename: String?) -> URL? {
        guard let filename, !filename.isEmpty else { return nil }
        let url = screenshotsDir.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func pruneOldScreenshots() {
        var kept = Set<String>()
        var keptCount = 0
        for i in records.indices {
            if let file = records[i].context.screenshotFilename {
                if keptCount < maxScreenshots {
                    kept.insert(file)
                    keptCount += 1
                } else {
                    records[i].context.screenshotFilename = nil
                }
            }
        }

        if let files = try? FileManager.default.contentsOfDirectory(at: screenshotsDir, includingPropertiesForKeys: nil) {
            for url in files where !kept.contains(url.lastPathComponent) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: historyURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([ExecutionRecord].self, from: data) {
            self.records = decoded
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(records) {
            try? data.write(to: historyURL, options: .atomic)
        }
    }
}
