import AppKit
import Carbon.HIToolbox
import SwiftUI

struct HotkeyRecorderView: View {
    @Binding var binding: HotkeyBinding
    var onRecordingChanged: ((Bool) -> Void)?
    var onCommit: ((HotkeyBinding) -> Void)?

    @State private var isRecording = false
    @State private var keyMonitor: Any? = nil
    @State private var flagsMonitor: Any? = nil
    @State private var sawSoloCommandCode: UInt16? = nil

    var body: some View {
        HStack(spacing: 4) {
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                HStack(spacing: 5) {
                    if isRecording {
                        Circle()
                            .fill(HextechTheme.tealGlow)
                            .frame(width: 6, height: 6)
                        Text("按下快捷键...")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(HextechTheme.tealGlow)
                    } else {
                        Text(binding.displayName)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(binding.isEnabled ? HextechTheme.goldLight : HextechTheme.mutedText)
                    }
                }
                .padding(.horizontal, 10)
                .frame(minWidth: 96, minHeight: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isRecording ? HextechTheme.tealGlow.opacity(0.14) : Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(isRecording ? HextechTheme.tealGlow : HextechTheme.goldMid.opacity(0.32), lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
            .help("点击后按任意组合键，或单按 ⌘（Esc 取消，Delete 关闭）")

            Menu {
                Button("按住右 ⌘（推荐 · 单键极速）") { apply(.rightCommand) }
                Button("长按 ⌘（按住 0.3s）") { apply(.holdCommand) }
                Button("双击 ⌘（连按两下）") { apply(.doubleTapCommand) }
                Divider()
                Button("⌃G（仿 LOL）") { apply(.controlG) }
                Button("⌥Space") { apply(.optionSpace) }
                Button("⌥G") { apply(.optionG) }
                Divider()
                Button("关闭热键") { apply(.disabled) }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(HextechTheme.mutedText)
                    .frame(width: 20, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.white.opacity(0.05))
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .onDisappear {
            stopRecording()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in
            stopRecording()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            stopRecording()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            stopRecording()
        }
    }

    private func apply(_ newBinding: HotkeyBinding) {
        stopRecording()
        binding = newBinding
        onCommit?(newBinding)
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        sawSoloCommandCode = nil
        onRecordingChanged?(true)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let code = event.keyCode
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

            // Any keyDown invalidates a solo-Command tap
            Task { @MainActor in
                sawSoloCommandCode = nil
            }

            if code == UInt16(kVK_Escape) {
                if flags.isEmpty {
                    Task { @MainActor in
                        stopRecording()
                    }
                } else {
                    NSSound.beep()
                }
                return nil
            }

            if code == UInt16(kVK_Delete) || code == UInt16(kVK_ForwardDelete) {
                if flags.isEmpty {
                    Task { @MainActor in
                        apply(.disabled)
                    }
                } else {
                    NSSound.beep()
                }
                return nil
            }

            let reservedCommandKeys: Set<UInt16> = [
                UInt16(kVK_ANSI_Q),
                UInt16(kVK_ANSI_W),
                UInt16(kVK_ANSI_H),
                UInt16(kVK_ANSI_M),
                UInt16(kVK_ANSI_Comma)
            ]
            if flags == .command && reservedCommandKeys.contains(code) {
                NSSound.beep()
                return nil
            }

            if let captured = HotkeyBinding.from(eventKeyCode: code, modifierFlags: flags) {
                Task { @MainActor in
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    apply(captured)
                }
                return nil
            }

            NSSound.beep()
            return nil
        }

        // Allow recording solo Command press & release directly!
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { event in
            let code = event.keyCode
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

            Task { @MainActor in
                if flags == .command && (code == UInt16(kVK_Command) || code == UInt16(kVK_RightCommand)) {
                    sawSoloCommandCode = code
                } else if flags.isEmpty, let soloCode = sawSoloCommandCode {
                    sawSoloCommandCode = nil
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    if soloCode == UInt16(kVK_RightCommand) {
                        apply(.rightCommand)
                    } else {
                        apply(.holdCommand)
                    }
                } else if !flags.isEmpty {
                    sawSoloCommandCode = nil
                }
            }
            return event
        }
    }

    private func stopRecording() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
        if let m = flagsMonitor {
            NSEvent.removeMonitor(m)
            flagsMonitor = nil
        }
        sawSoloCommandCode = nil
        if isRecording {
            isRecording = false
            onRecordingChanged?(false)
        }
    }
}
