import AppKit
import SwiftUI

@main
@MainActor
struct AgentPingWheelApp {
    // Keep a strong reference so ARC never deallocates the weak NSApplication.delegate under -O release builds.
    private static var retainedDelegate: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        self.retainedDelegate = delegate
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let configStore = ConfigStore()
    private let logStore = ExecutionLogStore()
    private let textInjector = TextInjector()
    private let contextCollector = ContextCollector()
    private let aiClient = AIClient()
    private let soundPlayer = PingSoundPlayer()
    private let hotkeyManager = GlobalHotkeyManager()
    private let emotionTracker = EmotionTracker(cooldown: 300)

    private var orbController: OrbController!
    private var wheelController: WheelController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var toastPanel: NonActivatingPanel?
    private var toastHideWorkItem: DispatchWorkItem?
    private var activeAITask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let savedOrigin: CGPoint?
        if let x = configStore.config.orbX, let y = configStore.config.orbY {
            savedOrigin = CGPoint(x: x, y: y)
        } else {
            savedOrigin = nil
        }

        wheelController = WheelController()
        orbController = OrbController(initialOrigin: savedOrigin)

        wireOrbAndWheel()
        wireGlobalHotkey()
        setupMainMenu()
        setupStatusBar()

        orbController.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        activeAITask?.cancel()
        hotkeyManager.unregister()
    }

    private func wireOrbAndWheel() {
        orbController.onPositionChanged = { [weak self] origin in
            self?.configStore.setOrbPosition(origin)
        }
        orbController.onOpenSettings = { [weak self] in
            self?.openSettings(tab: .slots, selecting: .top)
        }
        orbController.onOpenStats = { [weak self] in
            self?.openSettings(tab: .stats, selecting: .top)
        }
        orbController.onResetPosition = { [weak self] in
            self?.orbController.resetPosition()
        }
        orbController.onToggleVisibility = { [weak self] in
            self?.toggleOrbVisibility()
        }
        orbController.onQuit = {
            NSApp.terminate(nil)
        }
        orbController.onBeginMoveOrb = { [weak self] in
            guard let self else { return }
            self.hotkeyManager.cancelActiveGesture()
            if self.wheelController.isShowing {
                self.wheelController.hide()
            }
        }

        orbController.onBeginWheelDrag = { [weak self] orbCenter in
            guard let self else { return }
            if self.orbController.viewModel.isGeneratingAI {
                self.activeAITask?.cancel()
                self.activeAITask = nil
                self.orbController.setGeneratingAI(false)
                self.orbController.setWheelActive(false)
                self.showPill("已取消", accentHex: "#C89B3C", duration: 1.2)
                return
            }
            if self.wheelController.isShowing {
                self.wheelController.hide()
                return
            }
            let identity = ContextCollector.currentWindowIdentity()
            let previewLevels = self.emotionTracker.previewLevels(
                windowKey: identity.windowKey,
                enabled: self.configStore.config.emotionEscalationEnabled
            )
            self.wheelController.show(
                at: orbCenter,
                slots: self.configStore.config.slots,
                sticky: false,
                previewLevels: previewLevels,
                isPreview: false
            )
        }

        orbController.onUpdateWheelDrag = { [weak self] screenPoint in
            self?.wheelController.updateCursor(at: screenPoint)
        }

        orbController.onEndWheelDrag = { [weak self] isTap in
            guard let self else { return }
            guard self.wheelController.isShowing else { return }
            if isTap && self.wheelController.viewModel.hoveredDirection == nil {
                self.wheelController.enterStickyMode()
            } else {
                _ = self.wheelController.finishAndTrigger()
            }
        }

        wheelController.onHoverSectorChanged = { [weak self] direction in
            guard let self, direction != nil, self.configStore.config.soundEnabled else { return }
            self.soundPlayer.playSectorTick()
        }

        wheelController.onSelectDirection = { [weak self] direction, isPreview in
            self?.handleDirectionTriggered(direction, isPreview: isPreview)
        }

        wheelController.onDismiss = { [weak self] in
            self?.orbController.setWheelActive(false)
        }
    }

    private func wireGlobalHotkey() {
        hotkeyManager.onPress = { [weak self] in
            guard let self else { return }
            let cursor = NSEvent.mouseLocation
            let identity = ContextCollector.currentWindowIdentity()
            let previewLevels = self.emotionTracker.previewLevels(
                windowKey: identity.windowKey,
                enabled: self.configStore.config.emotionEscalationEnabled
            )
            self.orbController.setWheelActive(true)
            self.wheelController.show(
                at: cursor,
                slots: self.configStore.config.slots,
                sticky: false,
                previewLevels: previewLevels,
                isPreview: false
            )
        }

        hotkeyManager.onRelease = { [weak self] keepStickyIfDeadzone in
            guard let self else { return }
            if self.wheelController.isShowing {
                if keepStickyIfDeadzone && self.wheelController.viewModel.hoveredDirection == nil {
                    self.wheelController.enterStickyMode()
                } else {
                    _ = self.wheelController.finishAndTrigger()
                }
            }
        }

        hotkeyManager.register(configStore.config.hotkeyBinding)
    }

    private func handleDirectionTriggered(_ direction: WheelDirection, isPreview: Bool) {
        let slot = configStore.slot(for: direction)

        if slot.isEmpty {
            if isPreview {
                showPill("预览：空位 \(direction.slotIndex)", accentHex: slot.colorHex, duration: 1.4)
            } else {
                openSettings(tab: .slots, selecting: direction)
            }
            return
        }

        if isPreview {
            wheelController.hideWithBurst(slot: slot, level: 1)
            if configStore.config.soundEnabled {
                soundPlayer.playPing(for: direction, iconName: slot.icon, escalationLevel: 1)
            }
            orbController.pulse(color: Color(hex: slot.colorHex))
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            showPill("预览：\(slot.displayTitle)", accentHex: slot.colorHex, duration: 1.5)
            return
        }

        let identity = ContextCollector.currentWindowIdentity()
        let level = emotionTracker.recordTrigger(
            direction: direction,
            windowKey: identity.windowKey,
            enabled: configStore.config.emotionEscalationEnabled
        )
        let directive = EmotionTracker.escalationDirective(forIcon: slot.icon, level: level)

        wheelController.hideWithBurst(slot: slot, level: level)

        if configStore.config.soundEnabled {
            soundPlayer.playPing(for: direction, iconName: slot.icon, escalationLevel: level)
        }

        switch slot.mode {
        case .staticCommand:
            executeStaticSlot(slot, identity: identity, escalationLevel: level)
        case .aiContext:
            executeAISlot(slot, identity: identity, escalationLevel: level, escalationDirective: directive)
        }
    }

    private func executeStaticSlot(
        _ slot: CommandSlot,
        identity: (appName: String, bundleID: String, windowTitle: String?, windowKey: String),
        escalationLevel: Int
    ) {
        let start = CFAbsoluteTimeGetCurrent()
        let frontApp = identity.appName.isEmpty
            ? (NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown")
            : identity.appName

        orbController.pulse(color: Color(hex: slot.colorHex))
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)

        let injected = textInjector.inject(
            text: slot.prompt,
            autoSend: slot.autoSend,
            restoreClipboard: configStore.config.restoreClipboard
        )

        let elapsedMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
        logStore.append(
            record: ExecutionRecord(
                id: UUID(),
                timestamp: Date(),
                direction: slot.direction,
                slotLabel: slot.displayTitle,
                slotIcon: slot.icon,
                slotColorHex: slot.colorHex,
                slotMode: .staticCommand,
                targetAppName: frontApp,
                windowTitle: identity.windowTitle,
                modelName: nil,
                durationMs: elapsedMs,
                succeeded: true,
                errorMessage: nil,
                autoSend: slot.autoSend,
                injectedToInput: injected,
                context: .empty,
                signalPrompt: slot.prompt,
                generatedResult: slot.prompt,
                rating: nil,
                escalationLevel: escalationLevel
            )
        )

        let badge = escalationLevel >= 2 ? " \(EmotionTracker.badgeText(for: escalationLevel))" : ""
        if injected {
            showPill("\(slot.displayTitle)\(badge) · \(slot.autoSend ? "已发送" : "已填入")", accentHex: slot.colorHex, duration: 1.5)
        } else {
            showPill("已复制（需辅助功能权限）", accentHex: "#F0B232", duration: 2.5)
        }
    }

    private func executeAISlot(
        _ slot: CommandSlot,
        identity: (appName: String, bundleID: String, windowTitle: String?, windowKey: String),
        escalationLevel: Int,
        escalationDirective: String?
    ) {
        activeAITask?.cancel()
        orbController.setGeneratingAI(true)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)

        let start = CFAbsoluteTimeGetCurrent()
        let aiConfig = configStore.config.ai
        let restoreClipboard = configStore.config.restoreClipboard
        let targetBundleID = identity.bundleID
        let badge = escalationLevel >= 2 ? " \(EmotionTracker.badgeText(for: escalationLevel))" : ""

        showPill("\(slot.displayTitle)\(badge) · 思考中...", accentHex: slot.colorHex, isLoading: true, duration: 20.0)

        activeAITask = Task { [weak self] in
            guard let self else { return }
            let context = await self.contextCollector.capture(aiConfig: aiConfig)
            guard !Task.isCancelled else { return }

            do {
                let generated = try await self.aiClient.generateCommand(
                    signalLabel: slot.displayTitle,
                    signalIntent: slot.prompt,
                    context: context,
                    config: aiConfig,
                    escalationLevel: escalationLevel,
                    escalationDirective: escalationDirective,
                    signalIcon: slot.icon
                )
                guard !Task.isCancelled else { return }

                let elapsedMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))

                self.orbController.setGeneratingAI(false)
                self.orbController.pulse(color: Color(hex: slot.colorHex))
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)

                let currentBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
                let switchedApp = !targetBundleID.isEmpty && currentBundleID != targetBundleID
                let injected: Bool
                if switchedApp {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(generated, forType: .string)
                    injected = false
                } else {
                    injected = self.textInjector.inject(
                        text: generated,
                        autoSend: slot.autoSend,
                        restoreClipboard: restoreClipboard
                    )
                }

                self.logStore.append(
                    record: ExecutionRecord(
                        id: UUID(),
                        timestamp: Date(),
                        direction: slot.direction,
                        slotLabel: slot.displayTitle,
                        slotIcon: slot.icon,
                        slotColorHex: slot.colorHex,
                        slotMode: .aiContext,
                        targetAppName: context.appName,
                        windowTitle: context.windowTitle,
                        modelName: aiConfig.model,
                        durationMs: elapsedMs,
                        succeeded: true,
                        errorMessage: nil,
                        autoSend: slot.autoSend,
                        injectedToInput: injected,
                        context: context.toSnapshot(),
                        signalPrompt: slot.prompt,
                        generatedResult: generated,
                        rating: nil,
                        escalationLevel: escalationLevel
                    ),
                    screenshotData: context.screenshotJPEGData
                )

                if switchedApp {
                    self.showPill("已切窗 · 指令已复制到剪贴板", accentHex: "#F0B232", duration: 2.6)
                } else if injected {
                    self.showPill(
                        "\(slot.displayTitle)\(badge) · \(slot.autoSend ? "已发送" : "已填入")",
                        accentHex: slot.colorHex,
                        duration: 1.6
                    )
                } else {
                    self.showPill("已复制（需辅助功能权限）", accentHex: "#F0B232", duration: 2.6)
                }
            } catch {
                guard !Task.isCancelled else { return }
                let elapsedMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
                self.orbController.setGeneratingAI(false)

                self.logStore.append(
                    record: ExecutionRecord(
                        id: UUID(),
                        timestamp: Date(),
                        direction: slot.direction,
                        slotLabel: slot.displayTitle,
                        slotIcon: slot.icon,
                        slotColorHex: slot.colorHex,
                        slotMode: .aiContext,
                        targetAppName: context.appName,
                        windowTitle: context.windowTitle,
                        modelName: aiConfig.model,
                        durationMs: elapsedMs,
                        succeeded: false,
                        errorMessage: error.localizedDescription,
                        autoSend: slot.autoSend,
                        injectedToInput: false,
                        context: context.toSnapshot(),
                        signalPrompt: slot.prompt,
                        generatedResult: "",
                        rating: nil,
                        escalationLevel: escalationLevel
                    ),
                    screenshotData: context.screenshotJPEGData
                )

                self.showPill("生成失败：\(error.localizedDescription)", accentHex: "#E84057", duration: 3.2)
                if case AIClientError.missingAPIKey = error {
                    self.openSettings(tab: .aiAndContext, selecting: slot.direction)
                }
            }
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出 HexPing", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Standard Edit menu so ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z work in all TextFields, SecureFields, and TextEditors
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window menu so ⌘W closes settings cleanly
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            if let lolQ = LoLIconCache.shared.image(for: LoLIconID.missing)?.copy() as? NSImage {
                lolQ.size = NSSize(width: 18, height: 18)
                lolQ.isTemplate = false
                button.image = lolQ
            } else {
                button.image = NSImage(systemSymbolName: "questionmark", accessibilityDescription: "HexPing")
                button.image?.isTemplate = true
            }
        }
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        let menu = NSMenu()

        let openConfig = NSMenuItem(title: "槽位与设置...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        openConfig.target = self
        menu.addItem(openConfig)

        let openAIConfig = NSMenuItem(title: "模型配置...", action: #selector(menuOpenAISettings), keyEquivalent: "")
        openAIConfig.target = self
        menu.addItem(openAIConfig)

        let openStatsItem = NSMenuItem(title: "执行统计...", action: #selector(menuOpenStats), keyEquivalent: "")
        openStatsItem.target = self
        menu.addItem(openStatsItem)

        menu.addItem(.separator())

        let toggleOrb = NSMenuItem(
            title: orbController.isVisible ? "隐藏悬浮球" : "显示悬浮球",
            action: #selector(menuToggleOrb),
            keyEquivalent: ""
        )
        toggleOrb.target = self
        menu.addItem(toggleOrb)

        let resetOrb = NSMenuItem(title: "重置悬浮球位置", action: #selector(menuResetOrb), keyEquivalent: "")
        resetOrb.target = self
        menu.addItem(resetOrb)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    @objc private func menuOpenSettings() {
        openSettings(tab: .slots, selecting: .top)
    }

    @objc private func menuOpenAISettings() {
        openSettings(tab: .aiAndContext, selecting: .top)
    }

    @objc private func menuOpenStats() {
        openSettings(tab: .stats, selecting: .top)
    }

    @objc private func menuToggleOrb() {
        toggleOrbVisibility()
    }

    @objc private func menuResetOrb() {
        orbController.resetPosition()
        if !orbController.isVisible {
            orbController.show()
            rebuildStatusMenu()
        }
    }

    @objc private func menuRequestAccessibility() {
        _ = TextInjector.requestAccessibilityPermission()
    }

    @objc private func menuRequestScreenRecording() {
        _ = ContextCollector.requestScreenRecordingPermission()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    private func toggleOrbVisibility() {
        if orbController.isVisible {
            orbController.hide()
        } else {
            orbController.show()
        }
        rebuildStatusMenu()
    }

    func openSettings(tab: SettingsTab = .slots, selecting direction: WheelDirection = .top) {
        let view = SettingsView(
            store: configStore,
            logStore: logStore,
            initialTab: tab,
            initialDirection: direction,
            onHotkeyChanged: { [weak self] binding in
                self?.hotkeyManager.register(binding)
            },
            onHotkeyRecordingChanged: { [weak self] recording in
                guard let self else { return }
                if recording {
                    self.hotkeyManager.unregister()
                } else {
                    self.hotkeyManager.register(self.configStore.config.hotkeyBinding)
                }
            },
            onPreviewWheel: { [weak self] in
                guard let self else { return }
                let center = NSEvent.mouseLocation
                self.wheelController.show(
                    at: center,
                    slots: self.configStore.config.slots,
                    sticky: true,
                    previewLevels: [:],
                    isPreview: true
                )
            }
        )

        if let existing = settingsWindow {
            existing.contentViewController = NSHostingController(rootView: view)
            existing.setContentSize(NSSize(width: 760, height: 530))
            existing.makeKeyAndOrderFront(nil)
        } else {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 760, height: 530),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "HexPing"
            window.isReleasedWhenClosed = false
            window.center()
            window.contentViewController = NSHostingController(rootView: view)
            window.makeKeyAndOrderFront(nil)
            self.settingsWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    private func showPill(_ message: String, accentHex: String = "#0AC8B9", isLoading: Bool = false, duration: TimeInterval = 1.8) {
        toastHideWorkItem?.cancel()

        let pillWidth: CGFloat = 280
        let pillHeight: CGFloat = 36
        let screen = NSScreen.nearest(to: NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let origin = CGPoint(
            x: visible.midX - pillWidth / 2,
            y: visible.maxY - pillHeight - 16
        )

        let panel = toastPanel ?? NonActivatingPanel(contentRect: NSRect(origin: origin, size: CGSize(width: pillWidth, height: pillHeight)))
        panel.ignoresMouseEvents = true
        panel.setFrame(NSRect(origin: origin, size: CGSize(width: pillWidth, height: pillHeight)), display: true)

        let view = DynamicPillHUD(message: message, accent: Color(hex: accentHex), isLoading: isLoading)
        panel.contentView = NSHostingView(rootView: view)
        panel.orderFrontRegardless()
        self.toastPanel = panel

        let workItem = DispatchWorkItem { [weak self] in
            self?.toastPanel?.orderOut(nil)
        }
        toastHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: workItem)
    }
}

private struct DynamicPillHUD: View {
    let message: String
    let accent: Color
    let isLoading: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isLoading {
                ProgressView()
                    .controlSize(.mini)
                    .tint(accent)
            } else {
                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)
                    .shadow(color: accent.opacity(0.9), radius: 4)
            }

            Text(message)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(HextechTheme.goldLight)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(
            Capsule()
                .fill(HextechTheme.obsidian.opacity(0.94))
                .overlay(
                    Capsule()
                        .stroke(accent.opacity(0.55), lineWidth: 1.1)
                )
        )
        .shadow(color: Color.black.opacity(0.42), radius: 8, y: 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
