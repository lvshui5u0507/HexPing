import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 3 else {
    fatalError("Usage: generate_icon.swift <missing_png_path> <out_iconset_dir>")
}

let sourcePNGPath = CommandLine.arguments[1]
let outDir = CommandLine.arguments[2]

guard let nsSource = NSImage(contentsOfFile: sourcePNGPath),
      let sourceCG = nsSource.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("Failed to load source PNG at \(sourcePNGPath)")
}

func renderLoLQuestionAppIcon(size: Int, questionMark: CGImage) -> CGImage? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Clean macOS squircle with subtle Hextech obsidian backdrop + golden aura
    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.08, green: 0.13, blue: 0.22, alpha: 1.0),
        CGColor(red: 0.04, green: 0.07, blue: 0.13, alpha: 1.0),
        CGColor(red: 0.02, green: 0.04, blue: 0.08, alpha: 1.0)
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawRadialGradient(
            bgGrad,
            startCenter: CGPoint(x: s * 0.5, y: s * 0.55),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.5, y: s * 0.5),
            endRadius: s * 0.58,
            options: [.drawsAfterEndLocation]
        )
    }

    // Warm golden ambient glow behind the iconic LoL "?"
    let glowColors = [
        CGColor(red: 0.96, green: 0.78, blue: 0.16, alpha: 0.34),
        CGColor(red: 0.96, green: 0.78, blue: 0.16, alpha: 0.0)
    ] as CFArray
    if let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glowGrad,
            startCenter: CGPoint(x: s * 0.5, y: s * 0.50),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.5, y: s * 0.50),
            endRadius: s * 0.40,
            options: []
        )
    }

    // Draw the authentic League of Legends "?" icon front and center!
    let iconSize = s * 0.68
    let iconRect = CGRect(
        x: (s - iconSize) / 2,
        y: (s - iconSize) / 2,
        width: iconSize,
        height: iconSize
    )
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.015),
        blur: s * 0.045,
        color: CGColor(red: 0.96, green: 0.78, blue: 0.12, alpha: 0.55)
    )
    ctx.draw(questionMark, in: iconRect)
    ctx.restoreGState()

    // Subtle metallic gold border on squircle
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(red: 0.80, green: 0.64, blue: 0.26, alpha: 0.75))
    ctx.setLineWidth(max(1.2, s * 0.011))
    ctx.strokePath()
    ctx.restoreGState()

    return ctx.makeImage()
}

try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let specs: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for spec in specs {
    guard let img = renderLoLQuestionAppIcon(size: spec.px, questionMark: sourceCG) else {
        fatalError("Failed to render \(spec.name)")
    }
    let rep = NSBitmapImageRep(cgImage: img)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode \(spec.name)")
    }
    try png.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(spec.name))
}
print("Generated LoL ? iconset in \(outDir)")
