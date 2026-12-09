import SwiftUI

enum HextechTheme {
    // LoL Hextech signature palette
    static let obsidian = Color(hex: "#091428")
    static let deepNavy = Color(hex: "#0A1B2E")
    static let slateBlue = Color(hex: "#112238")
    static let goldLight = Color(hex: "#F0E6D2")
    static let goldMid = Color(hex: "#C89B3C")
    static let goldDark = Color(hex: "#785A28")
    static let tealGlow = Color(hex: "#0AC8B9")
    static let mutedText = Color(hex: "#A09B8C")

    static let goldLinear = LinearGradient(
        colors: [goldLight, goldMid, goldDark, goldMid],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let goldRimAngular = AngularGradient(
        colors: [goldMid, goldLight, goldDark, goldMid, goldLight, goldDark, goldMid],
        center: .center
    )

    static let presetIcons: [String] = [
        LoLIconID.danger,
        LoLIconID.onMyWay,
        LoLIconID.assist,
        LoLIconID.missing,
        "play.fill",
        "bolt.fill",
        "sparkles",
        "wand.and.stars",
        "lightbulb.fill",
        "list.bullet.rectangle.portrait.fill",
        "checkmark.shield.fill",
        "ladybug.fill",
        "doc.text.magnifyingglass",
        "terminal.fill",
        "hammer.fill",
        "paperplane.fill"
    ]

    static let presetColors: [(name: String, hex: String)] = [
        ("海克斯青", "#0AC8B9"),
        ("信号金", "#F0B232"),
        ("警戒红", "#E84057"),
        ("奥术蓝", "#4C9AFF"),
        ("虚空紫", "#A855F7"),
        ("翡翠绿", "#22C55E")
    ]
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (200, 155, 60)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}

/// Annular wedge (sector) shape for the LoL-style radial menu
struct RadialWedgeShape: Shape {
    var startAngle: Angle
    var endAngle: Angle
    var innerRadius: CGFloat
    var outerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(innerRadius, outerRadius) }
        set {
            innerRadius = newValue.first
            outerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.addArc(
            center: center,
            radius: outerRadius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: false
        )
        path.addArc(
            center: center,
            radius: innerRadius,
            startAngle: endAngle,
            endAngle: startAngle,
            clockwise: true
        )
        path.closeSubpath()
        return path
    }
}

/// Outer arc highlight stroke for an active sector
struct RadialArcShape: Shape {
    var startAngle: Angle
    var endAngle: Angle
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.addArc(
            center: center,
            radius: radius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: false
        )
        return path
    }
}
