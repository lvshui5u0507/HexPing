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
