import Carbon.HIToolbox
import Foundation
import SwiftUI

enum WheelDirection: String, Codable, CaseIterable, Identifiable, Sendable {
    case top
    case right
    case bottom
    case left

    var id: String { rawValue }

    var chineseName: String {
        switch self {
        case .top: return "上"
        case .right: return "右"
        case .bottom: return "下"
        case .left: return "左"
        }
    }

    var slotIndex: Int {
        switch self {
        case .top: return 1
        case .right: return 2
        case .bottom: return 3
        case .left: return 4
        }
    }

    /// Center angle in SwiftUI screen coordinates (0° = right, 90° = down, -90° = up, 180° = left)
    var centerAngleDegrees: Double {
        switch self {
        case .top: return -90
        case .right: return 0
        case .bottom: return 90
        case .left: return 180
        }
    }

    var defaultColorHex: String {
        switch self {
        case .top: return "#E84057"    // Danger ! (Crimson)
        case .right: return "#0AC8B9"  // On My Way ↗ (Hextech Teal)
        case .bottom: return "#4C9AFF" // Assist Me ⚑ (Arcane Blue)
        case .left: return "#F0B232"   // Enemy Missing ? (Ping Gold)
        }
    }

    var defaultIcon: String {
        switch self {
        case .top: return LoLIconID.danger
        case .right: return LoLIconID.onMyWay
        case .bottom: return LoLIconID.assist
        case .left: return LoLIconID.missing
        }
    }

    /// Determine direction from vector (dx, dy) where +x is right and +y is UP (AppKit screen coordinates)
    static func fromAppKitDelta(dx: CGFloat, dy: CGFloat, deadzone: CGFloat) -> WheelDirection? {
        let distance = hypot(dx, dy)
        guard distance >= deadzone else { return nil }
        if abs(dx) >= abs(dy) {
            return dx >= 0 ? .right : .left
        } else {
            return dy >= 0 ? .top : .bottom
        }
    }
}

enum SlotMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case staticCommand
    case aiContext

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .staticCommand: return "固定命令"
        case .aiContext: return "AI 解读上下文"
        }
    }
}

struct CommandSlot: Codable, Equatable, Identifiable, Sendable {
    var direction: WheelDirection
    var mode: SlotMode
    var label: String
    /// Static command text (in staticCommand mode) OR abstract ping signal / intent instruction (in aiContext mode)
    var prompt: String
    var icon: String
    var colorHex: String
    var autoSend: Bool

    var id: WheelDirection { direction }

    var isEmpty: Bool {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var displayTitle: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        if !isEmpty {
            let firstLine = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .newlines).first ?? ""
            return String(firstLine.prefix(8))
        }
        return "空位 \(direction.slotIndex)"
    }

    init(
        direction: WheelDirection,
        mode: SlotMode = .staticCommand,
        label: String,
        prompt: String,
        icon: String,
        colorHex: String,
        autoSend: Bool
    ) {
        self.direction = direction
        self.mode = mode
        self.label = label
        self.prompt = prompt
        self.icon = icon
        self.colorHex = colorHex
        self.autoSend = autoSend
    }

    // Backward-compatible decoding if older config.json lacks `mode`
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.direction = try container.decode(WheelDirection.self, forKey: .direction)
        self.mode = try container.decodeIfPresent(SlotMode.self, forKey: .mode) ?? .staticCommand
        self.label = try container.decode(String.self, forKey: .label)
        self.prompt = try container.decode(String.self, forKey: .prompt)
        self.icon = try container.decode(String.self, forKey: .icon)
        self.colorHex = try container.decode(String.self, forKey: .colorHex)
        self.autoSend = try container.decode(Bool.self, forKey: .autoSend)
    }

    static func empty(for direction: WheelDirection) -> CommandSlot {
        CommandSlot(
            direction: direction,
            mode: .aiContext,
            label: "",
            prompt: "",
            icon: direction.defaultIcon,
            colorHex: direction.defaultColorHex,
            autoSend: false
        )
    }
}

enum HotkeyKind: String, Codable, Equatable, Sendable {
    case disabled
    case keyCombo
    case rightCommand
    case holdCommand
    case doubleTapCommand
}

struct HotkeyBinding: Codable, Equatable, Sendable {
    var kind: HotkeyKind
    var keyCode: UInt32
    var carbonModifiers: UInt32

    var isEnabled: Bool { kind != .disabled }

    static let controlG = HotkeyBinding(kind: .keyCombo, keyCode: UInt32(kVK_ANSI_G), carbonModifiers: UInt32(controlKey))
    static let optionSpace = HotkeyBinding(kind: .keyCombo, keyCode: UInt32(kVK_Space), carbonModifiers: UInt32(optionKey))
    static let optionG = HotkeyBinding(kind: .keyCombo, keyCode: UInt32(kVK_ANSI_G), carbonModifiers: UInt32(optionKey))
    static let rightCommand = HotkeyBinding(kind: .rightCommand, keyCode: UInt32(kVK_RightCommand), carbonModifiers: 0)
    static let holdCommand = HotkeyBinding(kind: .holdCommand, keyCode: UInt32(kVK_Command), carbonModifiers: 0)
    static let doubleTapCommand = HotkeyBinding(kind: .doubleTapCommand, keyCode: UInt32(kVK_Command), carbonModifiers: 0)
    static let disabled = HotkeyBinding(kind: .disabled, keyCode: 0, carbonModifiers: 0)

    init(kind: HotkeyKind, keyCode: UInt32, carbonModifiers: UInt32) {
        self.kind = kind
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case isEnabled
        case keyCode
        case carbonModifiers
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.keyCode = try container.decodeIfPresent(UInt32.self, forKey: .keyCode) ?? 0
        self.carbonModifiers = try container.decodeIfPresent(UInt32.self, forKey: .carbonModifiers) ?? 0
        if let decodedKind = try container.decodeIfPresent(HotkeyKind.self, forKey: .kind) {
            self.kind = decodedKind
        } else {
            let enabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
            self.kind = enabled ? .keyCombo : .disabled
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(keyCode, forKey: .keyCode)
        try container.encode(carbonModifiers, forKey: .carbonModifiers)
    }

    var displayName: String {
        switch kind {
        case .disabled:
            return "已关闭"
        case .rightCommand:
            return "按住右 ⌘"
        case .holdCommand:
            return "长按 ⌘"
        case .doubleTapCommand:
            return "双击 ⌘"
        case .keyCombo:
            var parts = ""
            if (carbonModifiers & UInt32(controlKey)) != 0 { parts += "⌃" }
            if (carbonModifiers & UInt32(optionKey)) != 0 { parts += "⌥" }
            if (carbonModifiers & UInt32(shiftKey)) != 0 { parts += "⇧" }
            if (carbonModifiers & UInt32(cmdKey)) != 0 { parts += "⌘" }
            parts += Self.keyName(for: keyCode)
            return parts
        }
    }

    static func from(eventKeyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) -> HotkeyBinding? {
        let code = UInt32(eventKeyCode)
        var mods: UInt32 = 0
        if modifierFlags.contains(.control) { mods |= UInt32(controlKey) }
        if modifierFlags.contains(.option) { mods |= UInt32(optionKey) }
        if modifierFlags.contains(.shift) { mods |= UInt32(shiftKey) }
        if modifierFlags.contains(.command) { mods |= UInt32(cmdKey) }

        // Require at least one modifier unless it's a function key (F1-F19)
        let isFunctionKey = Self.functionKeyCodes.contains(code)
        guard mods != 0 || isFunctionKey else { return nil }
        // Disallow lone Shift + normal typing key so typing capital letters isn't hijacked
        if mods == UInt32(shiftKey) && !isFunctionKey && code != UInt32(kVK_Space) && code != UInt32(kVK_Tab) {
            return nil
        }

        return HotkeyBinding(kind: .keyCombo, keyCode: code, carbonModifiers: mods)
    }

    private static let functionKeyCodes: Set<UInt32> = [
        UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4),
        UInt32(kVK_F5), UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8),
        UInt32(kVK_F9), UInt32(kVK_F10), UInt32(kVK_F11), UInt32(kVK_F12),
        UInt32(kVK_F13), UInt32(kVK_F14), UInt32(kVK_F15), UInt32(kVK_F16),
        UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19)
    ]

    static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_ANSI_Grave: return "`"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        default: return "Key(\(keyCode))"
        }
    }
}

/// Legacy enum retained solely for seamless migration of older config.json files
private enum LegacyHotkeyPreset: String, Codable {
    case optionSpace
    case controlG
    case optionG
    case disabled

    var toBinding: HotkeyBinding {
        switch self {
        case .optionSpace: return .optionSpace
        case .controlG: return .controlG
        case .optionG: return .optionG
        case .disabled: return .disabled
        }
    }
}

enum AIProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case openAICompatible
    case gemini

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAICompatible: return "OpenAI 兼容接口（通用 / 网关 / DeepSeek / Ollama）"
        case .gemini: return "Google Gemini 原生接口"
        }
    }
}

struct AIConfig: Codable, Equatable, Sendable {
    var provider: AIProviderKind
    var baseURL: String
    var apiKey: String
    var model: String
    var includeWindowScreenshot: Bool
    var includeWindowText: Bool
    var includeLocalTranscript: Bool
    var includeSelectedText: Bool
    var customSystemPrompt: String

    enum CodingKeys: String, CodingKey {
        case provider
        case baseURL
        case apiKey
        case model
        case includeWindowScreenshot
        case includeWindowText
        case includeLocalTranscript
        case includeSelectedText
        case customSystemPrompt
    }

    init(
        provider: AIProviderKind,
        baseURL: String,
        apiKey: String,
        model: String,
        includeWindowScreenshot: Bool,
        includeWindowText: Bool,
        includeLocalTranscript: Bool,
        includeSelectedText: Bool,
        customSystemPrompt: String
    ) {
        self.provider = provider
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.includeWindowScreenshot = includeWindowScreenshot
        self.includeWindowText = includeWindowText
        self.includeLocalTranscript = includeLocalTranscript
        self.includeSelectedText = includeSelectedText
        self.customSystemPrompt = customSystemPrompt
    }

    // Backward-compatible decoding so partial or older "ai" JSON objects never reset the user's config
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.default()
        self.provider = try container.decodeIfPresent(AIProviderKind.self, forKey: .provider) ?? defaults.provider
        self.baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? defaults.baseURL
        self.apiKey = try container.decodeIfPresent(String.self, forKey: .apiKey) ?? defaults.apiKey
        self.model = try container.decodeIfPresent(String.self, forKey: .model) ?? defaults.model
        self.includeWindowScreenshot = try container.decodeIfPresent(Bool.self, forKey: .includeWindowScreenshot) ?? defaults.includeWindowScreenshot
        self.includeWindowText = try container.decodeIfPresent(Bool.self, forKey: .includeWindowText) ?? defaults.includeWindowText
        self.includeLocalTranscript = try container.decodeIfPresent(Bool.self, forKey: .includeLocalTranscript) ?? defaults.includeLocalTranscript
        self.includeSelectedText = try container.decodeIfPresent(Bool.self, forKey: .includeSelectedText) ?? defaults.includeSelectedText
        self.customSystemPrompt = try container.decodeIfPresent(String.self, forKey: .customSystemPrompt) ?? defaults.customSystemPrompt
    }

    static let defaultSystemPrompt = """
你是用户的“LOL 信号轮盘 → Agent 快捷指令翻译官”。
用户正在和 AI Agent 对话或查看代码/页面时，随手发出了一个抽象快捷信号（例如一个“?”表示疑惑质疑，“!”表示危险叫停，“↗”表示继续推进，“⚑”表示请求协助）。
请结合附带的当前上下文（全量低噪会话骨架、用户历史真实表达样本、最近 1~2 轮详细上下文、窗口截图、选中文本、应用名），直接生成一句自然、具体、第一人称的指令，用来填入用户的 Agent 对话框。

严格规则：
1. 只输出最终要填入 Agent 对话框的那一句/一小段指令本身，绝不输出任何前缀、解释或多余引号。
2. 深度模仿用户本人的语气风格：参考「用户历史真实表达样本」和全量用户原话里的语言习惯（口语化程度、句子长短、直接/简练风格、标点与中英混用偏好），听起来必须像用户亲手敲的，严禁官腔、客套或 AI 味（「综上所述」「请问能否」「感谢协助」等）。
3. 全局骨架 + 最近焦点结合：先借历史骨架理解整体目标，再紧扣最近 1~2 轮对话和当前窗口截图里的具体代码/报错/观点发问或指挥。
4. 意图不明确时按图标基础含义兜底：如果上下文信息不足、话题刚切换或无法确切判断用户的具体切入点，绝不要胡编上下文里不存在的文件名或细节，直接以「信号图标基础含义」兜底，用用户的口吻生成一句自然简短的指令。
"""

    static func `default`() -> AIConfig {
        AIConfig(
            provider: .openAICompatible,
            baseURL: "https://api.openai.com/v1",
            apiKey: "",
            model: "gpt-4o-mini",
            includeWindowScreenshot: true,
            includeWindowText: true,
            includeLocalTranscript: true,
            includeSelectedText: true,
            customSystemPrompt: ""
        )
    }

    var effectiveSystemPrompt: String {
        let trimmed = customSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultSystemPrompt : trimmed
    }
}

struct AppConfig: Codable, Equatable, Sendable {
    var slots: [CommandSlot]
    var hotkeyBinding: HotkeyBinding
    var orbX: Double?
    var orbY: Double?
    var restoreClipboard: Bool
    var soundEnabled: Bool
    var emotionEscalationEnabled: Bool
    var ai: AIConfig

    enum CodingKeys: String, CodingKey {
        case slots
        case hotkeyBinding
        case legacyHotkey = "hotkey"
        case orbX
        case orbY
        case restoreClipboard
        case soundEnabled
        case emotionEscalationEnabled
        case ai
    }

    init(
        slots: [CommandSlot],
        hotkeyBinding: HotkeyBinding,
        orbX: Double?,
        orbY: Double?,
        restoreClipboard: Bool,
        soundEnabled: Bool = true,
        emotionEscalationEnabled: Bool = true,
        ai: AIConfig = .default()
    ) {
        self.slots = slots
        self.hotkeyBinding = hotkeyBinding
        self.orbX = orbX
        self.orbY = orbY
        self.restoreClipboard = restoreClipboard
        self.soundEnabled = soundEnabled
        self.emotionEscalationEnabled = emotionEscalationEnabled
        self.ai = ai
    }

    // Backward-compatible decoding for existing config.json
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.slots = try container.decode([CommandSlot].self, forKey: .slots)
        if let custom = try container.decodeIfPresent(HotkeyBinding.self, forKey: .hotkeyBinding) {
            self.hotkeyBinding = custom
        } else if let legacy = try container.decodeIfPresent(LegacyHotkeyPreset.self, forKey: .legacyHotkey) {
            self.hotkeyBinding = legacy.toBinding
        } else {
            self.hotkeyBinding = .controlG
        }
        self.orbX = try container.decodeIfPresent(Double.self, forKey: .orbX)
        self.orbY = try container.decodeIfPresent(Double.self, forKey: .orbY)
        self.restoreClipboard = try container.decodeIfPresent(Bool.self, forKey: .restoreClipboard) ?? true
        self.soundEnabled = try container.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? true
        self.emotionEscalationEnabled = try container.decodeIfPresent(Bool.self, forKey: .emotionEscalationEnabled) ?? true
        self.ai = try container.decodeIfPresent(AIConfig.self, forKey: .ai) ?? .default()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(slots, forKey: .slots)
        try container.encode(hotkeyBinding, forKey: .hotkeyBinding)
        try container.encodeIfPresent(orbX, forKey: .orbX)
        try container.encodeIfPresent(orbY, forKey: .orbY)
        try container.encode(restoreClipboard, forKey: .restoreClipboard)
        try container.encode(soundEnabled, forKey: .soundEnabled)
        try container.encode(emotionEscalationEnabled, forKey: .emotionEscalationEnabled)
        try container.encode(ai, forKey: .ai)
    }

    static func initialEmpty() -> AppConfig {
        AppConfig(
            slots: WheelDirection.allCases.map { CommandSlot.empty(for: $0) },
            hotkeyBinding: .controlG,
            orbX: nil,
            orbY: nil,
            restoreClipboard: true,
            soundEnabled: true,
            emotionEscalationEnabled: true,
            ai: .default()
        )
    }

    /// Classic 4-way LoL Smart Ping Wheel presets (Top: !, Right: ↗, Bottom: ⚑, Left: ?)
    static var lolPingSampleSlots: [CommandSlot] {
        [
            CommandSlot(
                direction: .top,
                mode: .aiContext,
                label: "危险",
                prompt: """
信号：！（LOL 感叹号：危险警告、立刻叫停、方向不对或改复杂了）
结合当前上下文中 Agent 正在推进的方案、刚做的改动或出现的报错，判断其中最明显的高风险点、偏离原需求之处，或过度复杂的趋势。
以我（开发者）第一人称口吻，直接生成 1~2 句果断的叫停指令：
1. 明确要求立刻暂停当前思路/改动，不要继续扩大影响范围或动无关代码；
2. 指出当前方案最危险或不合理的地方；
3. 让 Agent 给一个更简单稳妥的替代方案（或先说明回退方式），等我确认后再动手。
语气果断简洁，像实战指挥，不要长篇大论。
""",
                icon: LoLIconID.danger,
                colorHex: "#E84057",
                autoSend: false
            ),
            CommandSlot(
                direction: .right,
                mode: .aiContext,
                label: "正在路上",
                prompt: """
信号：↗（LOL 正在路上：方向认可、继续推进、直接开干）
结合当前上下文中已经对齐的方案或进行到一半的步骤，以我（开发者）第一人称口吻，直接生成 1~2 句干脆的推进指令：
1. 明确确认当前方向没问题，让 Agent 直接接着完成接下来的具体步骤（带上上下文里具体的目标或文件）；
2. 要求做完后顺手做一次关键验证或测试，直接汇报结果。
语气干脆利落，像队友呼应开团。
""",
                icon: LoLIconID.onMyWay,
                colorHex: "#0AC8B9",
                autoSend: false
            ),
            CommandSlot(
                direction: .bottom,
                mode: .aiContext,
                label: "请求协助",
                prompt: """
信号：⚑（LOL 请求协助：遇到卡点、报错或没看懂，请求帮我排查/讲明白）
结合当前上下文中出现的报错、异常现象、复杂代码或概念，以我（开发者）第一人称口吻，直接生成 1~2 句清晰的求助指令：
1. 点出我当前卡住或没看懂的具体报错/代码段/结论；
2. 让 Agent 用通俗简洁的大白话先帮我讲清楚根因或原理，并给出最直接的解决建议。
语气自然直接，不要客套。
""",
                icon: LoLIconID.assist,
                colorHex: "#4C9AFF",
                autoSend: false
            ),
            CommandSlot(
                direction: .left,
                mode: .aiContext,
                label: "疑惑",
                prompt: """
信号：？（LOL 问号：疑惑、质疑、觉得哪里不对劲或遗漏了什么）
结合当前上下文中 Agent 最近的回复、代码改动或屏幕焦点，找出最可能让我感到疑惑、反直觉、逻辑可疑或遗漏边界条件的具体点。
以我（开发者）第一人称口吻，直接生成 1~2 句简短具体的追问：
1. 直接点出让我疑惑的具体位置（带上上下文里真实的文件名、函数、参数或结论）；
2. 追问为什么这么做，或者这里是否存在遗漏/潜在 Bug；
3. 让 Agent 先解释清楚，暂不要盲目继续修改。
语气自然口语化、直奔主题，不要客套。
""",
                icon: LoLIconID.missing,
                colorHex: "#F0B232",
                autoSend: false
            )
        ]
    }
}

@MainActor
final class ConfigStore: ObservableObject {
    @Published var config: AppConfig

    private let fileURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("AgentPingWheel", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("config.json")

        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) {
            self.config = ConfigStore.normalized(decoded)
        } else {
            self.config = AppConfig.initialEmpty()
            save()
        }
    }

    private static func normalized(_ cfg: AppConfig) -> AppConfig {
        var result = cfg
        var map: [WheelDirection: CommandSlot] = [:]
        for slot in cfg.slots {
            map[slot.direction] = slot
        }
        result.slots = WheelDirection.allCases.map { dir in
            map[dir] ?? CommandSlot.empty(for: dir)
        }
        return result
    }

    func slot(for direction: WheelDirection) -> CommandSlot {
        config.slots.first(where: { $0.direction == direction }) ?? CommandSlot.empty(for: direction)
    }

    func updateSlot(_ slot: CommandSlot) {
        if let idx = config.slots.firstIndex(where: { $0.direction == slot.direction }) {
            config.slots[idx] = slot
        } else {
            config.slots.append(slot)
        }
        save()
    }

    func clearSlot(_ direction: WheelDirection) {
        updateSlot(CommandSlot.empty(for: direction))
    }

    func clearAllSlots() {
        config.slots = WheelDirection.allCases.map { CommandSlot.empty(for: $0) }
        save()
    }

    func fillLOLSampleSlots() {
        config.slots = AppConfig.lolPingSampleSlots
        save()
    }

    func updateAI(_ ai: AIConfig) {
        config.ai = ai
        save()
    }

    func setHotkey(_ binding: HotkeyBinding) {
        config.hotkeyBinding = binding
        save()
    }

    func setOrbPosition(_ point: CGPoint) {
        config.orbX = Double(point.x)
        config.orbY = Double(point.y)
        save()
    }

    func setRestoreClipboard(_ restore: Bool) {
        config.restoreClipboard = restore
        save()
    }

    func setSoundEnabled(_ enabled: Bool) {
        config.soundEnabled = enabled
        save()
    }

    func setEmotionEscalationEnabled(_ enabled: Bool) {
        config.emotionEscalationEnabled = enabled
        save()
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
