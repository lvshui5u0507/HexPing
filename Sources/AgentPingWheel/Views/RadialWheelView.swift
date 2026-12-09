import SwiftUI

struct PingBurstState: Equatable {
    let id = UUID()
    let iconName: String
    let colorHex: String
    let title: String
    let level: Int

    init(iconName: String, colorHex: String, title: String, level: Int = 1) {
        self.iconName = iconName
        self.colorHex = colorHex
        self.title = title
        self.level = level
    }
}

@MainActor
final class WheelViewModel: ObservableObject {
    @Published var isVisible: Bool = false
    @Published var isStickyMode: Bool = false
    @Published var hoveredDirection: WheelDirection? = nil
    @Published var pointerAngleDegrees: Double = -90
    @Published var pointerDistance: CGFloat = 0
    @Published var slots: [CommandSlot] = WheelDirection.allCases.map { .empty(for: $0) }
    @Published var previewLevels: [WheelDirection: Int] = [:]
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
        let previewLevel = slot.isEmpty ? 1 : max(1, viewModel.previewLevels[direction] ?? 1)
        let isEscalated = previewLevel >= 2
        let escalationGlow: Color = previewLevel >= 3 ? Color(hex: "#FF4D4F") : Color(hex: "#F59E0B")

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
                                (isEscalated ? escalationGlow : accent).opacity(slot.isEmpty ? 0.28 : (previewLevel >= 3 ? 0.66 : 0.56)),
                                accent.opacity(slot.isEmpty ? 0.16 : 0.30),
                                HextechTheme.obsidian.opacity(0.92)
                              ]
                            : (isEscalated
                                ? [
                                    escalationGlow.opacity(previewLevel >= 3 ? 0.24 : 0.16),
                                    HextechTheme.slateBlue.opacity(0.90),
                                    HextechTheme.obsidian.opacity(0.93)
                                  ]
                                : [
                                    HextechTheme.slateBlue.opacity(0.88),
                                    HextechTheme.obsidian.opacity(0.93)
                                  ]),
                        center: .center,
                        startRadius: innerR,
                        endRadius: outerR
                    )
                )

            // Crisp metallic border
            wedge
                .stroke(
                    isSelected
                        ? (isEscalated ? escalationGlow : accent)
                        : (isEscalated
                            ? escalationGlow.opacity(previewLevel >= 3 ? 0.85 : 0.68)
                            : HextechTheme.goldMid.opacity(slot.isEmpty ? 0.32 : 0.62)),
                    lineWidth: isSelected ? (isEscalated ? 2.8 : 2.4) : (isEscalated ? 1.6 : 1.2)
                )

            // Outer glowing flare arc when active (authentic LoL highlight)
            if isSelected {
                RadialArcShape(
                    startAngle: .degrees(startDeg + 1.5),
                    endAngle: .degrees(endDeg - 1.5),
                    radius: outerR
                )
                .stroke(isEscalated ? escalationGlow : accent, style: StrokeStyle(lineWidth: isEscalated ? 5.8 : 5, lineCap: .round))
                .shadow(color: (isEscalated ? escalationGlow : accent).opacity(0.98), radius: isEscalated ? 14 : 10)
            } else if isEscalated {
                RadialArcShape(
                    startAngle: .degrees(startDeg + 6),
                    endAngle: .degrees(endDeg - 6),
                    radius: outerR - 2.5
                )
                .stroke(escalationGlow.opacity(previewLevel >= 3 ? 0.88 : 0.68), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                .shadow(color: escalationGlow.opacity(0.75), radius: 7)
            } else if !slot.isEmpty {
                RadialArcShape(
                    startAngle: .degrees(startDeg + 10),
                    endAngle: .degrees(endDeg - 10),
                    radius: outerR - 3
                )
                .stroke(accent.opacity(0.50), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            }

            // Icon & minimal label
            VStack(spacing: 5) {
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
                    ZStack(alignment: .topTrailing) {
                        ZStack {
                            // Subtle glowing emblem halo (intensified on Lv.2 / Lv.3)
                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [
                                            (isEscalated ? escalationGlow : accent).opacity(
                                                isSelected ? (isEscalated ? 0.64 : 0.45) : (isEscalated ? 0.38 : 0.20)
                                            ),
                                            (isEscalated ? escalationGlow : accent).opacity(0.0)
                                        ],
                                        center: .center,
                                        startRadius: 4,
                                        endRadius: previewLevel >= 3 ? 34 : (previewLevel == 2 ? 30 : 26)
                                    )
                                )
                                .frame(
                                    width: previewLevel >= 3 ? 64 : (previewLevel == 2 ? 56 : 50),
                                    height: previewLevel >= 3 ? 52 : (previewLevel == 2 ? 50 : 50)
                                )

                            EscalatedPingIconView(
                                iconName: slot.icon,
                                color: accent,
                                baseSize: isSelected ? 34 : 30,
                                level: previewLevel,
                                isHighlighted: isSelected || isEscalated
                            )
                            .id("\(direction.rawValue)-lv\(previewLevel)")
                        }

                        if isEscalated {
                            escalationBadgeView(level: previewLevel)
                                .offset(x: previewLevel >= 3 ? 12 : 8, y: -5)
                        }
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

    private func escalationBadgeView(level: Int) -> some View {
        let isMax = level >= 3
        let gradient = LinearGradient(
            colors: isMax
                ? [Color(hex: "#FF4D4F"), Color(hex: "#F97316")]
                : [Color(hex: "#FBBF24"), Color(hex: "#D97706")],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let border = isMax ? HextechTheme.goldLight : Color(hex: "#FEF3C7")
        let shadowColor = isMax ? Color(hex: "#FF4D4F") : Color(hex: "#F59E0B")

        return Text(isMax ? "×3 MAX" : "×2")
            .font(.system(size: isMax ? 8.5 : 9.5, weight: .black, design: .rounded))
            .foregroundStyle(isMax ? Color.white : HextechTheme.obsidian)
            .padding(.horizontal, isMax ? 5 : 4.5)
            .padding(.vertical, 1.5)
            .background(
                Capsule()
                    .fill(gradient)
                    .overlay(Capsule().stroke(border.opacity(0.85), lineWidth: 0.9))
            )
            .shadow(color: shadowColor.opacity(0.90), radius: isMax ? 6 : 4)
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
                        let lvl = viewModel.previewLevels[slot.direction] ?? 1
                        HStack(spacing: 4) {
                            if lvl >= 2 {
                                Text(lvl >= 3 ? "×3" : "×2")
                                    .font(.system(size: 9, weight: .black, design: .rounded))
                                    .foregroundStyle(lvl >= 3 ? Color(hex: "#FF4D4F") : Color(hex: "#FBBF24"))
                            }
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

private struct FallingPingSpec: Identifiable {
    let id: Int
    let x: CGFloat
    let startY: CGFloat
    let endY: CGFloat
    let rotation: Double
    let startScale: CGFloat
    let endScale: CGFloat
    let delay: Double
    let dropDuration: Double
    let fadeOutDelay: Double
    let fadeOutDuration: Double
}

private struct FallingPingDropView: View {
    let spec: FallingPingSpec
    let iconName: String
    let color: Color
    let glowColor: Color
    let glowRadius: CGFloat
    let baseSize: CGFloat

    @State private var visible = false
    @State private var dropped = false
    @State private var fadedOut = false

    var body: some View {
        PingIconView(
            iconName: iconName,
            color: color,
            size: baseSize,
            isHighlighted: true
        )
        .shadow(color: glowColor.opacity(0.88), radius: glowRadius)
        .rotationEffect(.degrees(spec.rotation))
        .scaleEffect(dropped ? spec.endScale : spec.startScale)
        .offset(x: spec.x, y: fadedOut ? spec.endY + 5 : (dropped ? spec.endY : spec.startY))
        .opacity(visible && !fadedOut ? 1.0 : 0.0)
        .onAppear {
            withAnimation(.easeOut(duration: 0.06).delay(spec.delay)) {
                visible = true
            }
            withAnimation(.timingCurve(0.30, 0.0, 0.22, 1.0, duration: spec.dropDuration).delay(spec.delay)) {
                dropped = true
            }
            withAnimation(.easeIn(duration: spec.fadeOutDuration).delay(spec.delay + spec.fadeOutDelay)) {
                fadedOut = true
            }
        }
    }
}

private struct PingBurstOverlay: View {
    let burst: PingBurstState
    @State private var ringAnimate = false
    @State private var badgeVisible = false
    @State private var badgeFaded = false

    private static let level1Specs: [FallingPingSpec] = [
        FallingPingSpec(
            id: 0, x: 0, startY: -46, endY: 6, rotation: 0,
            startScale: 0.95, endScale: 1.08,
            delay: 0.0, dropDuration: 0.23, fadeOutDelay: 0.25, fadeOutDuration: 0.18
        )
    ]

    private static let level2Specs: [FallingPingSpec] = [
        FallingPingSpec(
            id: 0, x: -24, startY: -62, endY: 10, rotation: -10,
            startScale: 0.78, endScale: 0.86,
            delay: 0.0, dropDuration: 0.24, fadeOutDelay: 0.26, fadeOutDuration: 0.18
        ),
        FallingPingSpec(
            id: 1, x: 26, startY: -78, endY: -4, rotation: 9,
            startScale: 0.90, endScale: 1.02,
            delay: 0.075, dropDuration: 0.24, fadeOutDelay: 0.27, fadeOutDuration: 0.18
        )
    ]

    private static let level3Specs: [FallingPingSpec] = [
        FallingPingSpec(
            id: 0, x: -8, startY: -78, endY: 8, rotation: -6,
            startScale: 1.02, endScale: 1.15,
            delay: 0.000, dropDuration: 0.23, fadeOutDelay: 0.26, fadeOutDuration: 0.18
        ),
        FallingPingSpec(
            id: 1, x: -66, startY: -96, endY: -12, rotation: -18,
            startScale: 0.74, endScale: 0.82,
            delay: 0.040, dropDuration: 0.23, fadeOutDelay: 0.25, fadeOutDuration: 0.18
        ),
        FallingPingSpec(
            id: 2, x: 58, startY: -108, endY: -18, rotation: 17,
            startScale: 0.78, endScale: 0.88,
            delay: 0.075, dropDuration: 0.24, fadeOutDelay: 0.25, fadeOutDuration: 0.18
        ),
        FallingPingSpec(
            id: 3, x: 24, startY: -64, endY: 16, rotation: 11,
            startScale: 0.86, endScale: 0.96,
            delay: 0.110, dropDuration: 0.22, fadeOutDelay: 0.25, fadeOutDuration: 0.18
        ),
        FallingPingSpec(
            id: 4, x: -44, startY: -58, endY: 22, rotation: -14,
            startScale: 0.66, endScale: 0.74,
            delay: 0.145, dropDuration: 0.22, fadeOutDelay: 0.25, fadeOutDuration: 0.18
        ),
        FallingPingSpec(
            id: 5, x: 72, startY: -86, endY: 6, rotation: 20,
            startScale: 0.60, endScale: 0.68,
            delay: 0.180, dropDuration: 0.23, fadeOutDelay: 0.25, fadeOutDuration: 0.18
        ),
        FallingPingSpec(
            id: 6, x: -72, startY: -110, endY: -16, rotation: -20,
            startScale: 0.68, endScale: 0.76,
            delay: 0.210, dropDuration: 0.24, fadeOutDelay: 0.25, fadeOutDuration: 0.18
        )
    ]

    var body: some View {
        let color = Color(hex: burst.colorHex)
        let level = max(1, min(burst.level, 3))
        let fieryColor: Color = level >= 3 ? Color(hex: "#FF4D4F") : Color(hex: "#F59E0B")
        let ringDuration: Double = level >= 3 ? 0.56 : (level == 2 ? 0.48 : 0.40)
        let specs: [FallingPingSpec] = level >= 3
            ? Self.level3Specs
            : (level == 2 ? Self.level2Specs : Self.level1Specs)

        ZStack {
            // Lv.3 intense fiery landing flash
            if level >= 3 {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                fieryColor.opacity(ringAnimate ? 0.0 : 0.54),
                                HextechTheme.goldMid.opacity(ringAnimate ? 0.0 : 0.26),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 8,
                            endRadius: 115
                        )
                    )
                    .frame(width: 230, height: 230)
                    .scaleEffect(ringAnimate ? 1.52 : 0.45)
                    .offset(y: 6)
            }

            // Outer landing shockwave ring
            Circle()
                .stroke(level >= 3 ? fieryColor : color, lineWidth: ringAnimate ? 1.5 : (level >= 2 ? 5.2 : 4.2))
                .frame(width: 60, height: 60)
                .scaleEffect(ringAnimate ? (level >= 3 ? 3.7 : (level == 2 ? 3.4 : 3.0)) : 0.60)
                .opacity(ringAnimate ? 0.0 : 0.94)
                .shadow(color: (level >= 2 ? fieryColor : color).opacity(0.80), radius: level >= 2 ? 10 : 4)
                .offset(y: 6)

            // Secondary ring (gold / amber)
            Circle()
                .stroke(level >= 2 ? Color(hex: "#FBBF24") : HextechTheme.goldLight, lineWidth: ringAnimate ? 1.0 : (level >= 2 ? 3.4 : 2.6))
                .frame(width: 48, height: 48)
                .scaleEffect(ringAnimate ? (level >= 2 ? 2.7 : 2.2) : 0.48)
                .opacity(ringAnimate ? 0.0 : 0.88)
                .offset(y: 6)

            // Lv.2+ inner double-pulse shockwave
            if level >= 2 {
                Circle()
                    .stroke(color.opacity(0.92), lineWidth: ringAnimate ? 1.2 : 3.0)
                    .frame(width: 38, height: 38)
                    .scaleEffect(ringAnimate ? (level >= 3 ? 2.2 : 1.9) : 0.40)
                    .opacity(ringAnimate ? 0.0 : 0.90)
                    .offset(y: 6)
            }

            // Lv.3 triple concentric crimson shockwave
            if level >= 3 {
                Circle()
                    .stroke(
                        LinearGradient(
                            colors: [Color(hex: "#FF4D4F"), Color(hex: "#FBBF24")],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: ringAnimate ? 1.8 : 4.6
                    )
                    .frame(width: 72, height: 72)
                    .scaleEffect(ringAnimate ? 4.1 : 0.55)
                    .opacity(ringAnimate ? 0.0 : 0.88)
                    .shadow(color: Color(hex: "#FF4D4F").opacity(0.95), radius: 13)
                    .offset(y: 6)
            }

            // Staggered top-to-bottom falling ping drops
            ForEach(specs) { spec in
                FallingPingDropView(
                    spec: spec,
                    iconName: burst.iconName,
                    color: color,
                    glowColor: level >= 2 ? fieryColor : color,
                    glowRadius: level >= 2 ? 9 : 6,
                    baseSize: 44
                )
            }

            // Escalation badge popping crisply near landing center
            if level >= 2 {
                Text(level >= 3 ? "×3 MAX" : "×2")
                    .font(.system(size: level >= 3 ? 13.5 : 11.5, weight: .black, design: .rounded))
                    .foregroundStyle(level >= 3 ? Color.white : HextechTheme.obsidian)
                    .padding(.horizontal, level >= 3 ? 9 : 7)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: level >= 3
                                        ? [Color(hex: "#FF4D4F"), Color(hex: "#F97316")]
                                        : [Color(hex: "#FBBF24"), Color(hex: "#D97706")],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .overlay(Capsule().stroke(HextechTheme.goldLight.opacity(0.9), lineWidth: 1.1))
                    )
                    .shadow(color: fieryColor.opacity(0.95), radius: level >= 3 ? 10 : 6)
                    .scaleEffect(badgeFaded ? 1.16 : (badgeVisible ? 1.05 : 0.65))
                    .offset(y: badgeFaded ? 44 : (badgeVisible ? 38 : 26))
                    .opacity(badgeVisible && !badgeFaded ? 1.0 : 0.0)
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: ringDuration).delay(0.06)) {
                ringAnimate = true
            }
            if level >= 2 {
                withAnimation(.spring(response: 0.16, dampingFraction: 0.72).delay(0.06)) {
                    badgeVisible = true
                }
                let fadeDelay = level >= 3 ? 0.50 : 0.36
                withAnimation(.easeIn(duration: 0.18).delay(fadeDelay)) {
                    badgeFaded = true
                }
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
