import Foundation

/// Tracks consecutive same-direction pings within the same frontmost window to escalate
/// prompt tone, audio punch, and visual feedback (Lv.1 -> Lv.2 ×2 -> Lv.3 ×3 MAX).
@MainActor
final class EmotionTracker {
    static let defaultCooldown: TimeInterval = 300

    private struct LastTrigger {
        let windowKey: String
        let direction: WheelDirection
        let level: Int
        let timestamp: Date
    }

    private let cooldown: TimeInterval
    private var lastTriggersBySession: [String: LastTrigger] = [:]

    init(cooldown: TimeInterval = EmotionTracker.defaultCooldown) {
        self.cooldown = cooldown
    }

    func previewNextLevel(
        for direction: WheelDirection,
        windowKey: String,
        enabled: Bool,
        now: Date = Date()
    ) -> Int {
        guard enabled, let last = lastTriggersBySession[windowKey] else { return 1 }
        guard last.direction == direction,
              now.timeIntervalSince(last.timestamp) <= cooldown else {
            return 1
        }
        return min(3, max(1, last.level) + 1)
    }

    func previewLevels(
        windowKey: String,
        enabled: Bool,
        now: Date = Date()
    ) -> [WheelDirection: Int] {
        var result: [WheelDirection: Int] = [:]
        for direction in WheelDirection.allCases {
            result[direction] = previewNextLevel(
                for: direction,
                windowKey: windowKey,
                enabled: enabled,
                now: now
            )
        }
        return result
    }

    func recordTrigger(
        direction: WheelDirection,
        windowKey: String,
        enabled: Bool,
        now: Date = Date()
    ) -> Int {
        guard enabled else {
            lastTriggersBySession.removeAll()
            return 1
        }
        let nextLevel = previewNextLevel(
            for: direction,
            windowKey: windowKey,
            enabled: true,
            now: now
        )
        lastTriggersBySession[windowKey] = LastTrigger(
            windowKey: windowKey,
            direction: direction,
            level: nextLevel,
            timestamp: now
        )
        // Prune expired sessions outside the cooldown window
        lastTriggersBySession = lastTriggersBySession.filter { _, entry in
            now.timeIntervalSince(entry.timestamp) <= cooldown
        }
        return nextLevel
    }

    func reset() {
        lastTriggersBySession.removeAll()
    }

    static func escalationDirective(forIcon iconName: String, level: Int) -> String? {
        guard level > 1 else { return nil }
        let isMax = level >= 3

        switch iconName {
        case LoLIconID.missing, "questionmark":
            if isMax {
                return "Lv.3 灵魂三连问（最高级质疑）：我已连续多次发出问号，对当前方向或结论高度存疑。请立刻停手不要再继续盲改，从头彻底复盘根因，逐条列出关键代码/日志证据、推理假设与核查结果，彻底讲明白前绝不要动下一步。"
            } else {
                return "Lv.2 明确质疑：我再次打出了问号，说明前面的解释或改动仍有明显疑点。请收起客套，直接针对当前最可疑的实现/逻辑逐项核查，并拿出具体代码或运行依据正面回应。"
            }

        case LoLIconID.danger, "exclamationmark.triangle.fill":
            if isMax {
                return "Lv.3 最高警报（紧急拉闸）：立刻停止一切修改，严禁再触碰任何文件或继续试错！马上完整列出目前已改动的所有文件清单、风险点以及可直接执行的回退步骤，等我确认后再动手。"
            } else {
                return "Lv.2 紧急叫停：再次发出危险警告，当前方案风险过高或已明显跑偏。请果断中止当前思路，不要继续扩大影响面，直接给出一个改动最小、最稳妥的保守替代方案等我拍板。"
            }

        case LoLIconID.onMyWay, "arrow.up.right":
            if isMax {
                return "Lv.3 All-In 全速冲刺：我已多次催促推进，跳过多余的确认与阶段性汇报，直接端到端全速把剩余工作一次性全部做完并交付到可运行、可验收的状态，最后附上完整自测结果。"
            } else {
                return "Lv.2 加速闭环：方向已经非常明确，不用再停在半路反复请示。请直接一口气把剩下的具体步骤全部实现完，并顺手完成关键构建或测试验证后直接给结果。"
            }

        case LoLIconID.assist, "flag.fill":
            if isMax {
                return "Lv.3 兜底救命模式：我连续求助已经彻底卡住了。请从零开始用最直白的大白话手把手把根因和原理讲透，并直接给出完整、可直接复制执行的修复代码与一步步操作清单。"
            } else {
                return "Lv.2 深度排查求助：前面的说明还不够解渴，我现在依然卡在这里。请把问题的核心根因逐步拆解讲清，结合当前上下文里的具体例子或对应代码行给出清晰可落地的解决步骤。"
            }

        default:
            if isMax {
                return "Lv.3 MAX（最高紧迫度）：我已连续多次触发此信号，情绪与紧迫度拉满。请高度重视当前卡点，跳过敷衍与铺垫，直接给出最彻底、可立即落地的明确回应。"
            } else {
                return "Lv.2 语气升级：我已连续第 2 次触发此信号，说明之前的回应尚未满足预期。请收起客套，更直接、明确地回应核心诉求并给出具体细节。"
            }
        }
    }

    static func escalationDirective(for direction: WheelDirection, level: Int) -> String? {
        escalationDirective(forIcon: direction.defaultIcon, level: level)
    }

    nonisolated static func baseMeaning(forIcon iconName: String) -> String {
        switch iconName {
        case LoLIconID.missing, "questionmark":
            return "问号（?）：表示疑惑或质疑，希望对方先解释清楚原因、依据或确认是否存在遗漏"
        case LoLIconID.danger, "exclamationmark.triangle.fill":
            return "感叹号（!）：表示危险警告或叫停，希望先暂停当前思路/改动，控制风险并给出更稳妥简单的方案"
        case LoLIconID.onMyWay, "arrow.up.right":
            return "正在路上（↗）：表示认可当前方向，希望顺着继续推进后续步骤并做好验证"
        case LoLIconID.assist, "flag.fill":
            return "请求协助（⚑）：表示卡住或没看懂，希望用通俗直接的话帮我讲透原理/根因并给出解决建议"
        default:
            return "自定义快捷信号：按用户配置的信号意图简洁自然地发出指令"
        }
    }

    static func badgeText(for level: Int) -> String {
        switch level {
        case 2:
            return "×2"
        case 3...:
            return "×3 MAX"
        default:
            return ""
        }
    }
}
