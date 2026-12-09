import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case slots
    case aiAndContext
    case stats

    var id: String { rawValue }

    var title: String {
        switch self {
        case .slots: return "槽位"
        case .aiAndContext: return "模型"
        case .stats: return "统计"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var store: ConfigStore
    @ObservedObject var logStore: ExecutionLogStore
    @State var selectedTab: SettingsTab
    @State var selectedDirection: WheelDirection

    @State private var accessibilityGranted: Bool = TextInjector.isAccessibilityGranted()
    @State private var screenRecordingGranted: Bool = ContextCollector.isScreenRecordingGranted()
    @State private var showAPIKey: Bool = false
    @State private var showAdvancedPrompt: Bool = false
    @State private var isTestingAI: Bool = false
    @State private var aiTestResult: String? = nil
    @State private var aiTestSucceeded: Bool = false

    private let aiClient = AIClient()

    var onHotkeyChanged: ((HotkeyBinding) -> Void)?
    var onHotkeyRecordingChanged: ((Bool) -> Void)?
    var onPreviewWheel: (() -> Void)?

    init(
        store: ConfigStore,
        logStore: ExecutionLogStore,
        initialTab: SettingsTab = .slots,
        initialDirection: WheelDirection = .top,
        onHotkeyChanged: ((HotkeyBinding) -> Void)? = nil,
        onHotkeyRecordingChanged: ((Bool) -> Void)? = nil,
        onPreviewWheel: (() -> Void)? = nil
    ) {
        self.store = store
        self.logStore = logStore
        self._selectedTab = State(initialValue: initialTab)
        self._selectedDirection = State(initialValue: initialDirection)
        self.onHotkeyChanged = onHotkeyChanged
        self.onHotkeyRecordingChanged = onHotkeyRecordingChanged
        self.onPreviewWheel = onPreviewWheel
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().background(HextechTheme.goldMid.opacity(0.22))

            Group {
                switch selectedTab {
                case .slots:
                    HStack(spacing: 0) {
                        leftSidebar
                            .frame(width: 218)
                        Divider().background(HextechTheme.goldMid.opacity(0.20))
                        slotEditorPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                case .aiAndContext:
                    aiSettingsPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .stats:
                    StatsView(logStore: logStore)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            Divider().background(HextechTheme.goldMid.opacity(0.22))
            footerBar
        }
        .frame(width: 760, height: 530)
        .background(
            LinearGradient(
                colors: [HextechTheme.obsidian, HextechTheme.deepNavy],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .preferredColorScheme(.dark)
        .onAppear {
            refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    private func refreshPermissions() {
        accessibilityGranted = TextInjector.isAccessibilityGranted()
        screenRecordingGranted = ContextCollector.isScreenRecordingGranted()
    }

    // MARK: - Minimal Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(HextechTheme.slateBlue)
                        .frame(width: 26, height: 26)
                    Circle()
                        .strokeBorder(HextechTheme.goldLinear, lineWidth: 1.4)
                        .frame(width: 26, height: 26)
                    PingIconView(iconName: LoLIconID.missing, color: Color(hex: "#F0B232"), size: 17, isHighlighted: true)
                }
                Text("HexPing")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(HextechTheme.goldLight)
            }

            Spacer()

            Picker("", selection: $selectedTab) {
                ForEach(SettingsTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 220)

            Spacer()

            Button {
                onPreviewWheel?()
            } label: {
                Label("试呼", systemImage: "viewfinder")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .tint(HextechTheme.tealGlow)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Tab 1: Slots (Clean & Focused)

    private var leftSidebar: some View {
        VStack(spacing: 14) {
            miniWheelSelector
                .padding(.top, 16)

            VStack(spacing: 6) {
                ForEach(WheelDirection.allCases) { dir in
                    let slot = store.slot(for: dir)
                    let isSelected = selectedDirection == dir
                    let accent = Color(hex: slot.colorHex)

                    Button {
                        selectedDirection = dir
                    } label: {
                        HStack(spacing: 9) {
                            Text(dir.chineseName)
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(isSelected ? HextechTheme.obsidian : accent)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(isSelected ? accent : accent.opacity(0.16)))

                            Text(slot.isEmpty ? "空位 \(dir.slotIndex)" : slot.displayTitle)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(slot.isEmpty ? HextechTheme.mutedText : HextechTheme.goldLight)
                                .lineLimit(1)

                            Spacer()

                            if !slot.isEmpty {
                                if slot.mode == .aiContext {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(HextechTheme.tealGlow)
                                }
                                PingIconView(iconName: slot.icon, color: accent, size: 15, isHighlighted: isSelected)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(isSelected ? HextechTheme.slateBlue : Color.white.opacity(0.03))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(isSelected ? accent.opacity(0.85) : HextechTheme.goldMid.opacity(0.15), lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)

            Spacer()

            HStack(spacing: 12) {
                Button("LOL 预设") {
                    store.fillLOLSampleSlots()
                }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.bordered)
                .tint(HextechTheme.goldMid)

                Button("清空") {
                    store.clearAllSlots()
                }
                .font(.system(size: 11))
                .buttonStyle(.plain)
                .foregroundStyle(HextechTheme.mutedText)
            }
            .padding(.bottom, 14)
        }
    }

    private var miniWheelSelector: some View {
        ZStack {
            ForEach(WheelDirection.allCases) { dir in
                let slot = store.slot(for: dir)
                let isSelected = selectedDirection == dir
                let accent = Color(hex: slot.colorHex)
                let start = Angle.degrees(dir.centerAngleDegrees - 43)
                let end = Angle.degrees(dir.centerAngleDegrees + 43)

                RadialWedgeShape(startAngle: start, endAngle: end, innerRadius: 19, outerRadius: isSelected ? 57 : 52)
                    .fill(isSelected ? accent.opacity(0.45) : (slot.isEmpty ? Color.white.opacity(0.04) : accent.opacity(0.16)))
                    .overlay(
                        RadialWedgeShape(startAngle: start, endAngle: end, innerRadius: 19, outerRadius: isSelected ? 57 : 52)
                            .stroke(isSelected ? accent : HextechTheme.goldMid.opacity(0.30), lineWidth: isSelected ? 1.8 : 1)
                    )
                    .contentShape(RadialWedgeShape(startAngle: start, endAngle: end, innerRadius: 19, outerRadius: 57))
                    .onTapGesture {
                        selectedDirection = dir
                    }

                let rad = dir.centerAngleDegrees * .pi / 180.0
                if slot.isEmpty {
                    Text(dir.chineseName)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(HextechTheme.mutedText)
                        .offset(x: cos(rad) * 37, y: sin(rad) * 37)
                        .allowsHitTesting(false)
                } else {
                    PingIconView(iconName: slot.icon, color: accent, size: 15, isHighlighted: isSelected)
                        .offset(x: cos(rad) * 37, y: sin(rad) * 37)
                        .allowsHitTesting(false)
                }
            }

            Circle()
                .fill(HextechTheme.obsidian)
                .frame(width: 34, height: 34)
                .overlay(Circle().stroke(HextechTheme.goldLinear, lineWidth: 1.4))
            Text(selectedDirection.chineseName)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(HextechTheme.goldLight)
        }
        .frame(width: 120, height: 120)
    }

    private var slotEditorPane: some View {
        let binding = slotBinding(for: selectedDirection)
        let current = store.slot(for: selectedDirection)

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Top row: Name + Mode + Auto-send + Clear
                HStack(spacing: 10) {
                    TextField("名称（如：疑惑 / 危险）", text: binding.label)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)

                    Picker("", selection: binding.mode) {
                        Text("AI 解读").tag(SlotMode.aiContext)
                        Text("固定命令").tag(SlotMode.staticCommand)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)

                    Toggle("自动回车", isOn: binding.autoSend)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))

                    Spacer()

                    if !current.isEmpty {
                        Button {
                            store.clearSlot(selectedDirection)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                                .foregroundStyle(HextechTheme.mutedText)
                        }
                        .buttonStyle(.plain)
                        .help("清空此槽位")
                    }
                }

                // Prompt Editor
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(current.mode == .aiContext ? "信号意图" : "命令内容")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(HextechTheme.mutedText)
                        Spacer()
                        if current.mode == .staticCommand {
                            Button("+ {{clipboard}}") {
                                var updated = current
                                updated.prompt += "{{clipboard}}"
                                store.updateSlot(updated)
                            }
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(HextechTheme.tealGlow)
                            .buttonStyle(.plain)
                        } else if store.config.ai.apiKey.isEmpty
                            && !store.config.ai.baseURL.contains("localhost")
                            && !store.config.ai.baseURL.contains("127.0.0.1") {
                            Button("未填 Key → 去配置") {
                                selectedTab = .aiAndContext
                            }
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.orange)
                            .buttonStyle(.plain)
                        }
                    }

                    TextEditor(text: binding.prompt)
                        .font(.system(size: 12.5))
                        .scrollContentBackground(.hidden)
                        .padding(9)
                        .frame(height: 175)
                        .background(Color.black.opacity(0.32))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(HextechTheme.goldMid.opacity(0.28), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                // Color Row
                HStack(spacing: 12) {
                    Text("颜色")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(HextechTheme.mutedText)
                        .frame(width: 32, alignment: .leading)

                    HStack(spacing: 9) {
                        ForEach(HextechTheme.presetColors, id: \.hex) { item in
                            let isChosen = current.colorHex.uppercased() == item.hex.uppercased()
                            Button {
                                var updated = current
                                updated.colorHex = item.hex
                                store.updateSlot(updated)
                            } label: {
                                Circle()
                                    .fill(Color(hex: item.hex))
                                    .frame(width: 20, height: 20)
                                    .overlay(
                                        Circle()
                                            .stroke(Color.white, lineWidth: isChosen ? 2.2 : 0)
                                            .padding(-2)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Icon Row
                HStack(alignment: .top, spacing: 12) {
                    Text("图标")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(HextechTheme.mutedText)
                        .frame(width: 32, alignment: .leading)
                        .padding(.top, 5)

                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 6), count: 8), alignment: .leading, spacing: 6) {
                        ForEach(HextechTheme.presetIcons, id: \.self) { iconName in
                            let isChosen = current.icon == iconName
                            let accent = Color(hex: current.colorHex)
                            Button {
                                var updated = current
                                updated.icon = iconName
                                store.updateSlot(updated)
                            } label: {
                                PingIconView(
                                    iconName: iconName,
                                    color: isChosen ? .white : (LoLIconID.isCustomLoLIcon(iconName) ? accent : HextechTheme.goldLight.opacity(0.8)),
                                    size: 16,
                                    isHighlighted: isChosen
                                )
                                .frame(width: 30, height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(isChosen ? accent.opacity(0.45) : Color.white.opacity(0.05))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6)
                                                .stroke(isChosen ? accent : (LoLIconID.isCustomLoLIcon(iconName) ? HextechTheme.goldMid.opacity(0.32) : Color.clear), lineWidth: 1.1)
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(18)
        }
    }

    // MARK: - Tab 2: Model & Context (Minimalist)

    private var aiSettingsPane: some View {
        let ai = aiBinding()

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Provider + Quick Presets
                HStack(spacing: 10) {
                    Picker("", selection: ai.provider) {
                        Text("OpenAI 兼容").tag(AIProviderKind.openAICompatible)
                        Text("Gemini 原生").tag(AIProviderKind.gemini)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                    .onChange(of: store.config.ai.provider) { _, newProvider in
                        var updated = store.config.ai
                        if newProvider == .gemini && updated.baseURL.contains("openai") {
                            updated.baseURL = "https://generativelanguage.googleapis.com/v1beta"
                            updated.model = "gemini-2.5-flash"
                            store.updateAI(updated)
                        } else if newProvider == .openAICompatible && updated.baseURL.contains("googleapis") {
                            updated.baseURL = "https://api.openai.com/v1"
                            updated.model = "gpt-6-luna"
                            store.updateAI(updated)
                        }
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        presetChip("GPT-6 Luna") {
                            applyAIPreset(provider: .openAICompatible, baseURL: "https://api.openai.com/v1", model: "gpt-6-luna")
                        }
                        presetChip("GPT-6 Sol") {
                            applyAIPreset(provider: .openAICompatible, baseURL: "https://api.openai.com/v1", model: "gpt-6-sol")
                        }
                        presetChip("Gemini Flash") {
                            applyAIPreset(provider: .gemini, baseURL: "https://generativelanguage.googleapis.com/v1beta", model: "gemini-2.5-flash")
                        }
                        presetChip("DeepSeek") {
                            applyAIPreset(provider: .openAICompatible, baseURL: "https://api.deepseek.com/v1", model: "deepseek-chat")
                        }
                        presetChip("Ollama") {
                            applyAIPreset(provider: .openAICompatible, baseURL: "http://localhost:11434/v1", model: "qwen2.5:7b")
                        }
                    }
                }

                // Clean 3-row Form
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("Base URL")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(HextechTheme.mutedText)
                            .frame(width: 68, alignment: .leading)
                        TextField("https://api.openai.com/v1", text: ai.baseURL)
                            .textFieldStyle(.roundedBorder)
                    }

                    GridRow {
                        Text("Model")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(HextechTheme.mutedText)
                        TextField("gpt-6-luna", text: ai.model)
                            .textFieldStyle(.roundedBorder)
                    }

                    GridRow {
                        Text("API Key")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(HextechTheme.mutedText)
                        HStack(spacing: 6) {
                            if showAPIKey {
                                TextField("sk-...", text: ai.apiKey)
                                    .textFieldStyle(.roundedBorder)
                            } else {
                                SecureField("sk-...", text: ai.apiKey)
                                    .textFieldStyle(.roundedBorder)
                            }
                            Button("粘贴") {
                                if let str = NSPasteboard.general.string(forType: .string) {
                                    var updated = store.config.ai
                                    updated.apiKey = str.trimmingCharacters(in: .whitespacesAndNewlines)
                                    store.updateAI(updated)
                                }
                            }
                            .font(.system(size: 11))
                            .buttonStyle(.bordered)
                            Button {
                                showAPIKey.toggle()
                            } label: {
                                Image(systemName: showAPIKey ? "eye.slash" : "eye")
                                    .font(.system(size: 11.5))
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                // Connection test
                HStack(spacing: 10) {
                    Button {
                        runConnectionTest()
                    } label: {
                        HStack(spacing: 6) {
                            if isTestingAI {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "bolt.fill")
                            }
                            Text(isTestingAI ? "测试中" : "测试连接")
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(HextechTheme.tealGlow)
                    .disabled(isTestingAI)

                    if let result = aiTestResult {
                        Text(result)
                            .font(.system(size: 11.5))
                            .foregroundStyle(aiTestSucceeded ? Color.green : Color.orange)
                            .lineLimit(1)
                    }
                }

                Divider().background(HextechTheme.goldMid.opacity(0.18))

                // 2x2 Minimal Context Source Grid
                VStack(alignment: .leading, spacing: 8) {
                    Text("上下文来源")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(HextechTheme.mutedText)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        contextChip(
                            title: "前台窗口截图",
                            icon: "camera.viewfinder",
                            isOn: ai.includeWindowScreenshot,
                            warningAction: (store.config.ai.includeWindowScreenshot && !screenRecordingGranted)
                                ? ("需录屏授权", {
                                    _ = ContextCollector.requestScreenRecordingPermission()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { refreshPermissions() }
                                })
                                : nil
                        )

                        contextChip(
                            title: "本地会话历史（Antigravity / Codex）",
                            icon: "text.bubble",
                            isOn: ai.includeLocalTranscript
                        )

                        contextChip(
                            title: "窗口可见文本",
                            icon: "doc.plaintext",
                            isOn: ai.includeWindowText
                        )

                        contextChip(
                            title: "当前选中文本",
                            icon: "selection.pin.in.out",
                            isOn: ai.includeSelectedText
                        )
                    }
                }

                // Collapsible Advanced System Prompt
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showAdvancedPrompt.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: showAdvancedPrompt ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 10, weight: .bold))
                                Text("高级 · 系统提示词")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(HextechTheme.mutedText)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        if showAdvancedPrompt && !store.config.ai.customSystemPrompt.isEmpty {
                            Button("恢复默认") {
                                var updated = store.config.ai
                                updated.customSystemPrompt = ""
                                store.updateAI(updated)
                            }
                            .font(.system(size: 10.5))
                            .foregroundStyle(HextechTheme.tealGlow)
                            .buttonStyle(.plain)
                        }
                    }

                    if showAdvancedPrompt {
                        TextEditor(text: ai.customSystemPrompt)
                            .font(.system(size: 11.5))
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .frame(height: 82)
                            .background(Color.black.opacity(0.32))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(HextechTheme.goldMid.opacity(0.25), lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            .padding(20)
        }
    }

    private func contextChip(
        title: String,
        icon: String,
        isOn: Binding<Bool>,
        warningAction: (String, () -> Void)? = nil
    ) -> some View {
        HStack(spacing: 8) {
            Toggle(isOn: isOn) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 12))
                        .foregroundStyle(isOn.wrappedValue ? HextechTheme.tealGlow : HextechTheme.mutedText)
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isOn.wrappedValue ? HextechTheme.goldLight : HextechTheme.mutedText)
                        .lineLimit(1)
                }
            }
            .toggleStyle(.checkbox)

            Spacer()

            if let (btnTitle, action) = warningAction {
                Button(btnTitle, action: action)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.orange)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.white.opacity(isOn.wrappedValue ? 0.05 : 0.02))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(isOn.wrappedValue ? HextechTheme.tealGlow.opacity(0.28) : Color.white.opacity(0.06), lineWidth: 1)
                )
        )
    }

    private func presetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 10.5, weight: .medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(Color.white.opacity(0.07))
            .foregroundStyle(HextechTheme.goldLight)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .buttonStyle(.plain)
    }

    private func applyAIPreset(provider: AIProviderKind, baseURL: String, model: String) {
        var updated = store.config.ai
        updated.provider = provider
        updated.baseURL = baseURL
        updated.model = model
        if model == "deepseek-chat" {
            updated.includeWindowScreenshot = false
        }
        store.updateAI(updated)
    }

    private func runConnectionTest() {
        isTestingAI = true
        aiTestResult = nil
        let cfg = store.config.ai
        Task {
            do {
                let (reply, ms) = try await aiClient.testConnection(config: cfg)
                await MainActor.run {
                    isTestingAI = false
                    aiTestSucceeded = true
                    aiTestResult = "✓ \(ms)ms · \(reply)"
                }
            } catch {
                await MainActor.run {
                    isTestingAI = false
                    aiTestSucceeded = false
                    aiTestResult = "✕ \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Minimal Footer

    private var footerBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Text("热键")
                    .font(.system(size: 11.5))
                    .foregroundStyle(HextechTheme.mutedText)
                HotkeyRecorderView(
                    binding: Binding(
                        get: { store.config.hotkeyBinding },
                        set: { store.setHotkey($0) }
                    ),
                    onRecordingChanged: { recording in
                        onHotkeyRecordingChanged?(recording)
                    },
                    onCommit: { newBinding in
                        onHotkeyChanged?(newBinding)
                    }
                )
            }

            Toggle("音效", isOn: Binding(
                get: { store.config.soundEnabled },
                set: { store.setSoundEnabled($0) }
            ))
            .font(.system(size: 11.5))
            .toggleStyle(.checkbox)

            Toggle("还原剪贴板", isOn: Binding(
                get: { store.config.restoreClipboard },
                set: { store.setRestoreClipboard($0) }
            ))
            .font(.system(size: 11.5))
            .toggleStyle(.checkbox)

            Toggle("情绪递增", isOn: Binding(
                get: { store.config.emotionEscalationEnabled },
                set: { store.setEmotionEscalationEnabled($0) }
            ))
            .font(.system(size: 11.5))
            .toggleStyle(.checkbox)
            .help("同一窗口短时间内重复触发同方向信号时，语气与反馈自动递增至 ×2 / ×3 MAX")

            Spacer()

            if accessibilityGranted {
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                    Text("就绪")
                        .font(.system(size: 11))
                        .foregroundStyle(HextechTheme.mutedText)
                }
            } else {
                Button("授权辅助功能") {
                    _ = TextInjector.requestAccessibilityPermission()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        refreshPermissions()
                    }
                }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private func slotBinding(for direction: WheelDirection) -> Binding<CommandSlot> {
        Binding(
            get: { store.slot(for: direction) },
            set: { store.updateSlot($0) }
        )
    }

    private func aiBinding() -> Binding<AIConfig> {
        Binding(
            get: { store.config.ai },
            set: { store.updateAI($0) }
        )
    }
}
