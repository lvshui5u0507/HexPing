import SwiftUI

@MainActor
final class OrbViewModel: ObservableObject {
    @Published var isHovered: Bool = false
    @Published var isWheelActive: Bool = false
    @Published var isMoveModifierHeld: Bool = false
    @Published var isDraggingOrb: Bool = false
    @Published var isGeneratingAI: Bool = false
    @Published var pulseColor: Color? = nil
    private var pulseTask: Task<Void, Never>?

    var showsMoveIndicator: Bool {
        isDraggingOrb || (isHovered && isMoveModifierHeld)
    }

    var isEngaged: Bool {
        isHovered || isWheelActive || isDraggingOrb || isGeneratingAI || pulseColor != nil
    }

    func triggerPulse(color: Color) {
        pulseTask?.cancel()
        pulseColor = color
        pulseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled else { return }
            self?.pulseColor = nil
            self?.pulseTask = nil
        }
    }
}

struct FloatingOrbView: View {
    @ObservedObject var viewModel: OrbViewModel
    @State private var spinDegrees: Double = 0

    var body: some View {
        ZStack {
            // Subtle ambient glow
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            activeGlowColor.opacity(viewModel.isEngaged ? 0.45 : 0.14),
                            activeGlowColor.opacity(0.0)
                        ],
                        center: .center,
                        startRadius: 15,
                        endRadius: 32
                    )
                )
                .frame(width: 64, height: 64)

            // Obsidian glass core
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(hex: "#152B46"),
                            HextechTheme.obsidian
                        ],
                        center: .topLeading,
                        startRadius: 4,
                        endRadius: 28
                    )
                )
                .frame(width: 44, height: 44)
                .shadow(color: Color.black.opacity(viewModel.isEngaged ? 0.55 : 0.30), radius: 6, x: 0, y: 2)

            // Crisp metallic Hextech rim
            Circle()
                .strokeBorder(
                    viewModel.showsMoveIndicator
                        ? LinearGradient(colors: [HextechTheme.tealGlow, HextechTheme.goldLight], startPoint: .top, endPoint: .bottom)
                        : HextechTheme.goldLinear,
                    lineWidth: viewModel.isEngaged ? 2.2 : 1.6
                )
                .frame(width: 44, height: 44)

            // Spinning Hextech arc while AI is generating
            if viewModel.isGeneratingAI {
                Circle()
                    .trim(from: 0.0, to: 0.65)
                    .stroke(
                        AngularGradient(
                            colors: [HextechTheme.tealGlow.opacity(0.05), HextechTheme.tealGlow, HextechTheme.goldLight],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 2.6, lineCap: .round)
                    )
                    .frame(width: 50, height: 50)
                    .rotationEffect(.degrees(spinDegrees))
                    .onAppear {
                        withTransaction(Transaction(animation: nil)) {
                            spinDegrees = 0
                        }
                        withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                            spinDegrees = 360
                        }
                    }
                    .onDisappear {
                        withTransaction(Transaction(animation: nil)) {
                            spinDegrees = 0
                        }
                    }
            }

            // 4 minimal cardinal micro-ticks
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: 0.8)
                    .fill(HextechTheme.goldLight.opacity(viewModel.isEngaged ? 0.90 : 0.45))
                    .frame(width: 1.8, height: 4)
                    .offset(y: -22)
                    .rotationEffect(.degrees(Double(index) * 90))
            }

            // Center emblem
            Group {
                if viewModel.showsMoveIndicator {
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(HextechTheme.tealGlow)
                } else if viewModel.isGeneratingAI {
                    Image(systemName: viewModel.isHovered ? "xmark" : "sparkles")
                        .font(.system(size: viewModel.isHovered ? 14 : 15, weight: .bold))
                        .foregroundStyle(viewModel.isHovered ? Color.orange : HextechTheme.goldLight)
                } else {
                    PingIconView(
                        iconName: LoLIconID.missing,
                        color: Color(hex: "#F0B232"),
                        size: 26,
                        isHighlighted: viewModel.isHovered || viewModel.isWheelActive
                    )
                }
            }
            .shadow(color: activeGlowColor.opacity(0.55), radius: 3)

            // Completion pulse ring
            if let pulseColor = viewModel.pulseColor {
                Circle()
                    .stroke(pulseColor, lineWidth: 2.5)
                    .frame(width: 52, height: 52)
                    .opacity(0.88)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 64, height: 64)
        .opacity(viewModel.isEngaged ? 1.0 : 0.58)
        .scaleEffect(viewModel.isWheelActive ? 0.92 : (viewModel.isHovered ? 1.06 : 1.0))
        .animation(.spring(response: 0.20, dampingFraction: 0.76), value: viewModel.isHovered)
        .animation(.spring(response: 0.20, dampingFraction: 0.76), value: viewModel.isWheelActive)
        .animation(.easeOut(duration: 0.22), value: viewModel.isEngaged)
    }

    private var activeGlowColor: Color {
        if let pulse = viewModel.pulseColor { return pulse }
        if viewModel.isGeneratingAI { return viewModel.isHovered ? .orange : HextechTheme.tealGlow }
        if viewModel.showsMoveIndicator { return HextechTheme.tealGlow }
        return viewModel.isWheelActive ? HextechTheme.goldMid : HextechTheme.tealGlow
    }
}
