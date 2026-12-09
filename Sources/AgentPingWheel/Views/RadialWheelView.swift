import SwiftUI

struct PingBurstState: Equatable {
    let id = UUID()
    let iconName: String
    let colorHex: String
    let title: String
}

@MainActor
final class WheelViewModel: ObservableObject {
    @Published var isVisible: Bool = false
    @Published var isStickyMode: Bool = false
    @Published var hoveredDirection: WheelDirection? = nil
    @Published var pointerAngleDegrees: Double = -90
    @Published var pointerDistance: CGFloat = 0
    @Published var slots: [CommandSlot] = WheelDirection.allCases.map { .empty(for: $0) }
    @Published var activeBurst: PingBurstState? = nil

    static let panelSize: CGFloat = 400
    static let innerRadius: CGFloat = 50
    static let outerRadius: CGFloat = 152
    static let activeOuterRadius: CGFloat = 166
    static let deadzoneRadius: CGFloat = 44

    func slot(for direction: WheelDirection) -> CommandSlot {
        slots.first(where: { $0.direction == direction }) ?? .empty(for: direction)
    }
}

struct RadialWheelView: View {
    @ObservedObject var viewModel: WheelViewModel

    private let sectorGapDegrees: Double = 3.6

    var body: some View {
        ZStack {
            // Main LoL Smart Ping Wheel
            wheelBody
                .scaleEffect(viewModel.isVisible ? 1.0 : 0.68)
                .opacity(viewModel.isVisible ? 1.0 : 0.0)
                .animation(.spring(response: 0.16, dampingFraction: 0.76), value: viewModel.isVisible)

            // Signature LoL Ping Burst VFX on release!
            if let burst = viewModel.activeBurst {
                PingBurstOverlay(burst: burst)
                    .id(burst.id)
            }
        }
        .frame(width: WheelViewModel.panelSize, height: WheelViewModel.panelSize)
        .allowsHitTesting(false)
    }

    private var wheelBody: some View {
        let activeSlot = viewModel.hoveredDirection.map { viewModel.slot(for: $0) }
        let activeAccent: Color = activeSlot.map { Color(hex: $0.colorHex) } ?? HextechTheme.goldMid

        return ZStack {
            // Deep radial vignette backdrop for crisp contrast over bright IDEs/pages
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.black.opacity(0.50),
                            Color.black.opacity(0.24),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 36,
                        endRadius: 192
                    )
                )
                .frame(width: 384, height: 384)

            // Outer Hextech compass ring
            outerOrnamentRing(accent: activeAccent, hasSelection: activeSlot != nil)

            // 4 cardinal sectors (LoL Smart Ping 4-way layout)
            ForEach(WheelDirection.allCases) { direction in
                sectorView(for: direction)
            }

            // Crisp diagonal divider rays & Hextech diamond gems at 45°, 135°, 225°, 315°
            diagonalDividers

            // LoL-style glowing tether beam stretching from center toward cursor
            if viewModel.pointerDistance > 16 {
                tetherBeam(accent: activeAccent, hasSelection: activeSlot != nil)
            }

            // Center hub + rotating ping pointer
            centerHubView(activeSlot: activeSlot, activeAccent: activeAccent)
        }
    }

    private func outerOrnamentRing(accent: Color, hasSelection: Bool) -> some View {
        ZStack {
            Circle()
                .stroke(
                    hasSelection ? accent.opacity(0.45) : HextechTheme.goldMid.opacity(0.32),
                    lineWidth: 1.4
                )
                .frame(width: WheelViewModel.outerRadius * 2 + 12, height: WheelViewModel.outerRadius * 2 + 12)

            ForEach(0..<24, id: \.self) { idx in
                let isMajor = idx % 6 == 0
                Rectangle()
                    .fill(HextechTheme.goldMid.opacity(isMajor ? 0.65 : 0.22))
                    .frame(width: isMajor ? 2.2 : 1, height: isMajor ? 8 : 4)
                    .offset(y: -(WheelViewModel.outerRadius + 10))
                    .rotationEffect(.degrees(Double(idx) * 15))
            }
        }
    }

    private func tetherBeam(accent: Color, hasSelection: Bool) -> some View {
        let clampedLength = min(max(viewModel.pointerDistance - WheelViewModel.innerRadius, 0), 118)
        let rad = viewModel.pointerAngleDegrees * .pi / 180.0
        let startR = WheelViewModel.innerRadius + 4
        let endR = startR + clampedLength

        return ZStack {
            // Glowing line from center rim out toward cursor direction
            Path { p in
                let c = WheelViewModel.panelSize / 2
                p.move(to: CGPoint(x: c + cos(rad) * startR, y: c + sin(rad) * startR))
                p.addLine(to: CGPoint(x: c + cos(rad) * endR, y: c + sin(rad) * endR))
            }
            .stroke(
                LinearGradient(
                    colors: [accent.opacity(0.25), accent.opacity(hasSelection ? 0.95 : 0.55)],
                    startPoint: .center,
                    endPoint: .trailing
                ),
                style: StrokeStyle(lineWidth: hasSelection ? 2.6 : 1.6, lineCap: .round)
            )
            .shadow(color: accent.opacity(0.85), radius: 5)

            // Crisp cursor anchor reticle dot at tip of tether
            if hasSelection {
                Circle()
                    .fill(Color.white)
                    .frame(width: 6, height: 6)
                    .overlay(Circle().stroke(accent, lineWidth: 2))
                    .shadow(color: accent, radius: 5)
                    .offset(x: cos(rad) * endR, y: sin(rad) * endR)
            }
        }
    }

    private func sectorView(for direction: WheelDirection) -> some View {
        let slot = viewModel.slot(for: direction)
        let isSelected = viewModel.hoveredDirection == direction
        let accent = Color(hex: slot.colorHex)

        let startDeg = direction.centerAngleDegrees - 45.0 + sectorGapDegrees / 2.0
        let endDeg = direction.centerAngleDegrees + 45.0 - sectorGapDegrees / 2.0
        let outerR = isSelected ? WheelViewModel.activeOuterRadius : WheelViewModel.outerRadius
        let innerR = WheelViewModel.innerRadius + 3

        let wedge = RadialWedgeShape(
            startAngle: .degrees(startDeg),
            endAngle: .degrees(endDeg),
            innerRadius: innerR,
            outerRadius: outerR
        )

        let labelRadius: CGFloat = isSelected ? 112 : 104
        let rad = direction.centerAngleDegrees * .pi / 180.0
        let offsetX = cos(rad) * labelRadius
        let offsetY = sin(rad) * labelRadius

        return ZStack {
            // Sector Hextech glass fill
            wedge
                .fill(
                    RadialGradient(
                        colors: isSelected
                            ? [
                                accent.opacity(slot.isEmpty ? 0.28 : 0.56),
                                accent.opacity(slot.isEmpty ? 0.16 : 0.28),
                                HextechTheme.obsidian.opacity(0.92)
                              ]
                            : [
                                HextechTheme.slateBlue.opacity(0.88),
                                HextechTheme.obsidian.opacity(0.93)
                              ],
                        center: .center,
                        startRadius: innerR,
                        endRadius: outerR
                    )
                )

            // Crisp metallic border
            wedge
                .stroke(
                    isSelected
                        ? accent
                        : HextechTheme.goldMid.opacity(slot.isEmpty ? 0.32 : 0.62),
                    lineWidth: isSelected ? 2.4 : 1.2
                )

            // Outer glowing flare arc when active (authentic LoL highlight)
            if isSelected {
                RadialArcShape(
                    startAngle: .degrees(startDeg + 1.5),
                    endAngle: .degrees(endDeg - 1.5),
                    radius: outerR
                )
                .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .shadow(color: accent.opacity(0.95), radius: 10)
            } else if !slot.isEmpty {
                RadialArcShape(
                    startAngle: .degrees(startDeg + 10),
                    endAngle: .degrees(endDeg - 10),
                    radius: outerR - 3
                )
                .stroke(accent.opacity(0.50), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            }

            // Icon & minimal label
            VStack(spacing: 6) {
                if slot.isEmpty {
                    ZStack {
                        Circle()
                            .strokeBorder(
                                (isSelected ? accent : HextechTheme.goldMid).opacity(isSelected ? 0.9 : 0.42),
                                style: StrokeStyle(lineWidth: 1.5, dash: [3.5, 3])
                            )
                            .frame(width: 38, height: 38)
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(isSelected ? HextechTheme.goldLight : HextechTheme.mutedText)
                    }

                    Text("空位 \(direction.slotIndex)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(isSelected ? HextechTheme.goldLight : HextechTheme.mutedText)
                } else {
                    ZStack {
                        // Subtle glowing emblem halo
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        accent.opacity(isSelected ? 0.45 : 0.20),
                                        accent.opacity(0.0)
                                    ],
                                    center: .center,
                                    startRadius: 4,
                                    endRadius: 26
                                )
                            )
                            .frame(width: 50, height: 50)

                        PingIconView(
                            iconName: slot.icon,
                            color: accent,
                            size: isSelected ? 34 : 30,
                            isHighlighted: isSelected
                        )
                    }

                    Text(slot.displayTitle)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(isSelected ? Color.white : HextechTheme.goldLight)
                        .lineLimit(1)
                        .frame(maxWidth: 88)
                        .shadow(color: Color.black.opacity(0.75), radius: 2)
                }
            }
            .offset(x: offsetX, y: offsetY)
            .scaleEffect(isSelected ? 1.09 : 1.0)
        }
        .animation(.spring(response: 0.14, dampingFraction: 0.76), value: isSelected)
    }

    private var diagonalDividers: some View {
        ZStack {
            ForEach([45.0, 135.0, 225.0, 315.0], id: \.self) { angle in
                Group {
                    // Thin gold divider seam
                    Rectangle()
                        .fill(HextechTheme.goldMid.opacity(0.45))
                        .frame(width: WheelViewModel.outerRadius - WheelViewModel.innerRadius - 8, height: 1)
                        .offset(x: (WheelViewModel.innerRadius + WheelViewModel.outerRadius) / 2)

                    // Inner diamond stud
                    Rectangle()
                        .fill(HextechTheme.goldLinear)
                        .frame(width: 6, height: 6)
                        .rotationEffect(.degrees(45))
                        .offset(x: WheelViewModel.innerRadius + 2)

                    // Outer diamond stud
                    Rectangle()
                        .fill(HextechTheme.goldLinear)
                        .frame(width: 7, height: 7)
                        .rotationEffect(.degrees(45))
                        .offset(x: WheelViewModel.outerRadius + 5)
                }
                .rotationEffect(.degrees(angle))
            }
        }
    }

    private func centerHubView(activeSlot: CommandSlot?, activeAccent: Color) -> some View {
        ZStack {
            // Rotating LoL directional chevron around center ring
            if viewModel.pointerDistance > 10 {
                HextechPointerArrow()
                    .fill(activeAccent)
                    .frame(width: 15, height: 13)
                    .shadow(color: activeAccent.opacity(0.95), radius: 6)
                    .offset(x: WheelViewModel.innerRadius + 6)
                    .rotationEffect(.degrees(viewModel.pointerAngleDegrees))
            }

            // Center obsidian hub
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            HextechTheme.slateBlue,
                            HextechTheme.obsidian
                        ],
                        center: .center,
                        startRadius: 2,
                        endRadius: WheelViewModel.innerRadius
                    )
                )
                .frame(width: WheelViewModel.innerRadius * 2, height: WheelViewModel.innerRadius * 2)
                .shadow(color: Color.black.opacity(0.70), radius: 10)

            // Double Hextech gold / active rim
            Circle()
                .strokeBorder(
                    activeSlot != nil
                        ? LinearGradient(colors: [activeAccent, HextechTheme.goldLight], startPoint: .top, endPoint: .bottom)
                        : HextechTheme.goldLinear,
                    lineWidth: 2.6
                )
                .frame(width: WheelViewModel.innerRadius * 2, height: WheelViewModel.innerRadius * 2)

            Circle()
                .strokeBorder(HextechTheme.goldMid.opacity(0.35), lineWidth: 1)
                .frame(width: WheelViewModel.innerRadius * 2 - 10, height: WheelViewModel.innerRadius * 2 - 10)

            // Center status readout (ultra-clean)
            VStack(spacing: 3) {
                if let slot = activeSlot {
                    Text(slot.isEmpty ? "空位 \(slot.direction.slotIndex)" : slot.displayTitle)
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .frame(maxWidth: 80)

                    if !slot.isEmpty {
                        HStack(spacing: 4) {
                            if slot.mode == .aiContext {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            if slot.autoSend {
                                Image(systemName: "return")
                                    .font(.system(size: 9, weight: .bold))
                            }
                        }
                        .foregroundStyle(activeAccent)
                    }
                } else {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HextechTheme.goldLight.opacity(0.55))
                }
            }
        }
    }
}

// MARK: - LoL Ping Burst Ripple VFX on Release

private struct PingBurstOverlay: View {
    let burst: PingBurstState
    @State private var animate = false

    var body: some View {
        let color = Color(hex: burst.colorHex)

        ZStack {
            // Outer shockwave ring
            Circle()
                .stroke(color, lineWidth: animate ? 1.5 : 4.5)
                .frame(width: 60, height: 60)
                .scaleEffect(animate ? 3.2 : 0.65)
                .opacity(animate ? 0.0 : 0.92)

            // Secondary inner ring
            Circle()
                .stroke(HextechTheme.goldLight, lineWidth: animate ? 1.0 : 2.8)
                .frame(width: 48, height: 48)
                .scaleEffect(animate ? 2.3 : 0.5)
                .opacity(animate ? 0.0 : 0.85)

            // Floating glowing ping emblem
            PingIconView(iconName: burst.iconName, color: color, size: 44, isHighlighted: true)
                .scaleEffect(animate ? 1.38 : 0.72)
                .offset(y: animate ? -22 : 0)
                .opacity(animate ? 0.0 : 1.0)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.46)) {
                animate = true
            }
        }
    }
}

private struct HextechPointerArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + 4.5, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
