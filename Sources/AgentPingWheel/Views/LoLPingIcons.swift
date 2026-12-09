import AppKit
import SwiftUI

enum LoLIconID {
    static let danger = "lol.danger"
    static let onMyWay = "lol.omw"
    static let assist = "lol.assist"
    static let missing = "lol.missing"

    static let all: [String] = [danger, onMyWay, assist, missing]

    static func isCustomLoLIcon(_ id: String) -> Bool {
        id.hasPrefix("lol.")
    }

    static func filename(for id: String) -> String? {
        switch id {
        case danger: return "danger.png"
        case onMyWay: return "omw.png"
        case assist: return "assist.png"
        case missing: return "missing.png"
        default: return nil
        }
    }
}

@MainActor
final class LoLIconCache {
    static let shared = LoLIconCache()
    private var cache: [String: NSImage] = [:]

    func image(for iconID: String) -> NSImage? {
        if let cached = cache[iconID] {
            return cached
        }
        guard let filename = LoLIconID.filename(for: iconID),
              let resURL = Bundle.main.resourceURL else {
            return nil
        }
        let url = resURL.appendingPathComponent("Icons/\(filename)")
        guard let img = NSImage(contentsOf: url) else {
            return nil
        }
        cache[iconID] = img
        return img
    }
}

/// Renders official bundled League of Legends PNG ping icons (for `lol.*` IDs) or SF Symbols.
struct PingIconView: View {
    let iconName: String
    let color: Color
    var size: CGFloat = 28
    var isHighlighted: Bool = false

    var body: some View {
        Group {
            if let nsImage = LoLIconCache.shared.image(for: iconName) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .brightness(isHighlighted ? 0.08 : 0.0)
                    .shadow(color: color.opacity(isHighlighted ? 0.90 : 0.35), radius: isHighlighted ? 8 : 3)
            } else {
                Image(systemName: fallbackSymbol(for: iconName))
                    .font(.system(size: size * 0.78, weight: .bold))
                    .foregroundStyle(isHighlighted ? Color.white : color)
                    .shadow(color: color.opacity(isHighlighted ? 0.90 : 0.40), radius: isHighlighted ? 7 : 3)
            }
        }
        .frame(width: size, height: size)
    }

    private func fallbackSymbol(for name: String) -> String {
        switch name {
        case LoLIconID.danger: return "exclamationmark.triangle.fill"
        case LoLIconID.onMyWay: return "arrow.up.right"
        case LoLIconID.assist: return "flag.fill"
        case LoLIconID.missing: return "questionmark"
        default: return name
        }
    }
}

/// Renders a single ping icon (Lv.1), a tilted double-ping pair (Lv.2), or a chaotic 5-icon
/// LoL spam-ping cluster (Lv.3 MAX) sized to stay cleanly inside a radial wheel sector.
struct EscalatedPingIconView: View {
    let iconName: String
    let color: Color
    var baseSize: CGFloat = 30
    var level: Int = 1
    var isHighlighted: Bool = false

    @State private var isPulsing = false

    private var clampedLevel: Int {
        max(1, min(level, 3))
    }

    var body: some View {
        Group {
            switch clampedLevel {
            case 2:
                doubleCluster
            case 3:
                chaosCluster
            default:
                PingIconView(
                    iconName: iconName,
                    color: color,
                    size: baseSize,
                    isHighlighted: isHighlighted
                )
            }
        }
        .scaleEffect(clampedLevel >= 2 && isPulsing ? (clampedLevel >= 3 ? 1.07 : 1.04) : 1.0)
        .onAppear {
            guard clampedLevel >= 2 else { return }
            withTransaction(Transaction(animation: nil)) {
                isPulsing = false
            }
            withAnimation(.easeInOut(duration: clampedLevel >= 3 ? 0.52 : 0.72).repeatForever(autoreverses: true)) {
                isPulsing = true
            }
        }
        .onDisappear {
            withTransaction(Transaction(animation: nil)) {
                isPulsing = false
            }
        }
    }

    private var doubleCluster: some View {
        ZStack {
            // Back-left tilted icon
            PingIconView(
                iconName: iconName,
                color: color,
                size: baseSize * 0.78,
                isHighlighted: isHighlighted
            )
            .rotationEffect(.degrees(-12))
            .offset(x: -baseSize * 0.26, y: -baseSize * 0.08)
            .opacity(0.88)

            // Front-right hero icon
            PingIconView(
                iconName: iconName,
                color: color,
                size: baseSize * 0.94,
                isHighlighted: true
            )
            .rotationEffect(.degrees(8))
            .offset(x: baseSize * 0.18, y: baseSize * 0.06)
            .shadow(color: Color(hex: "#F59E0B").opacity(0.55), radius: 5)
        }
        .frame(width: baseSize * 1.48, height: baseSize * 1.18)
    }

    private var chaosCluster: some View {
        let fieryShadow = Color(hex: "#FF4D4F")

        return ZStack {
            // Top-left back
            PingIconView(
                iconName: iconName,
                color: color,
                size: baseSize * 0.60,
                isHighlighted: isHighlighted
            )
            .rotationEffect(.degrees(-24))
            .offset(x: -baseSize * 0.46, y: -baseSize * 0.24)
            .opacity(0.84)

            // Top-right back
            PingIconView(
                iconName: iconName,
                color: color,
                size: baseSize * 0.64,
                isHighlighted: isHighlighted
            )
            .rotationEffect(.degrees(22))
            .offset(x: baseSize * 0.46, y: -baseSize * 0.22)
            .opacity(0.86)

            // Bottom-left mid
            PingIconView(
                iconName: iconName,
                color: color,
                size: baseSize * 0.72,
                isHighlighted: isHighlighted
            )
            .rotationEffect(.degrees(-14))
            .offset(x: -baseSize * 0.36, y: baseSize * 0.20)
            .opacity(0.92)

            // Bottom-right mid
            PingIconView(
                iconName: iconName,
                color: color,
                size: baseSize * 0.68,
                isHighlighted: isHighlighted
            )
            .rotationEffect(.degrees(16))
            .offset(x: baseSize * 0.38, y: baseSize * 0.18)
            .opacity(0.92)

            // Front-center hero icon
            PingIconView(
                iconName: iconName,
                color: color,
                size: baseSize * 0.96,
                isHighlighted: true
            )
            .rotationEffect(.degrees(-3))
            .offset(x: 0, y: -baseSize * 0.02)
            .shadow(color: fieryShadow.opacity(0.85), radius: 7)
        }
        .shadow(color: fieryShadow.opacity(0.50), radius: 6)
        .frame(width: baseSize * 1.78, height: baseSize * 1.32)
    }
}
