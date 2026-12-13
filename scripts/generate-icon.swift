#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(2)
}
let outputPath = args[1]

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    // macOS app icon rounded squircle inset
    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    // Deep obsidian background gradient
    let bgColors = [
        CGColor(srgbRed: 0.09, green: 0.10, blue: 0.14, alpha: 1.0),
        CGColor(srgbRed: 0.035, green: 0.04, blue: 0.055, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: s * 0.2, y: s * 0.92),
            end: CGPoint(x: s * 0.8, y: s * 0.08),
            options: []
        )
    }

    // 3D lit sphere in center
    let cx = s * 0.5
    let cy = s * 0.5
    let r = s * 0.31
    let sphereColors = [
        CGColor(srgbRed: 0.23, green: 0.28, blue: 0.36, alpha: 1.0),
        CGColor(srgbRed: 0.10, green: 0.13, blue: 0.18, alpha: 1.0),
        CGColor(srgbRed: 0.04, green: 0.05, blue: 0.075, alpha: 1.0)
    ] as CFArray
    if let sphereGrad = CGGradient(colorsSpace: colorSpace, colors: sphereColors, locations: [0.0, 0.58, 1.0]) {
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        ctx.clip()
        ctx.drawRadialGradient(
            sphereGrad,
            startCenter: CGPoint(x: cx - r * 0.3, y: cy + r * 0.32),
            startRadius: r * 0.04,
            endCenter: CGPoint(x: cx, y: cy),
            endRadius: r,
            options: [.drawsAfterEndLocation]
        )

        // Subtle graticule arcs
        ctx.setStrokeColor(CGColor(srgbRed: 0.60, green: 0.66, blue: 0.74, alpha: 0.25))
        ctx.setLineWidth(max(1.0, s * 0.004))
        for factor in [0.35, 0.70] as [CGFloat] {
            let rx = r * factor
            ctx.strokeEllipse(in: CGRect(x: cx - rx, y: cy - r, width: rx * 2, height: r * 2))
        }
        for offset in [-0.45, 0.0, 0.45] as [CGFloat] {
            let y = cy + r * offset
            let halfW = sqrt(max(0, r * r - (r * offset) * (r * offset)))
            ctx.move(to: CGPoint(x: cx - halfW, y: y))
            ctx.addLine(to: CGPoint(x: cx + halfW, y: y))
            ctx.strokePath()
        }

        // Station signal dots
        let dots: [(CGFloat, CGFloat, CGFloat)] = [
            (-0.36, 0.26, 0.7), (-0.18, 0.38, 0.85), (-0.25, -0.18, 0.65),
            (0.28, 0.30, 0.9), (0.42, 0.14, 0.75), (0.34, -0.26, 0.6),
            (-0.52, 0.04, 0.55), (0.08, -0.42, 0.55), (0.14, 0.06, 0.8)
        ]
        for (dx, dy, alpha) in dots {
            let dr = max(1.5, s * 0.011)
            ctx.setFillColor(CGColor(srgbRed: 0.86, green: 0.89, blue: 0.93, alpha: alpha))
            ctx.fillEllipse(in: CGRect(x: cx + dx * r - dr, y: cy + dy * r - dr, width: dr * 2, height: dr * 2))
        }

        // Active glowing accent signal marker with concentric waves
        let ax = cx + r * 0.12
        let ay = cy + r * 0.18
        let ar = max(2.5, s * 0.024)
        ctx.setFillColor(CGColor(srgbRed: 0.56, green: 0.55, blue: 0.91, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(x: ax - ar, y: ay - ar, width: ar * 2, height: ar * 2))

        for (mult, alpha) in [(2.1, 0.85), (3.4, 0.42)] as [(CGFloat, CGFloat)] {
            let rr = ar * mult
            ctx.setStrokeColor(CGColor(srgbRed: 0.56, green: 0.55, blue: 0.91, alpha: alpha))
            ctx.setLineWidth(max(1.2, s * 0.008))
            ctx.strokeEllipse(in: CGRect(x: ax - rr, y: ay - rr, width: rr * 2, height: rr * 2))
        }
        ctx.restoreGState()
    }

    // Crisp outer sphere rim
    ctx.setStrokeColor(CGColor(srgbRed: 0.65, green: 0.70, blue: 0.78, alpha: 0.55))
    ctx.setLineWidth(max(1.2, s * 0.006))
    ctx.strokeEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))

    ctx.restoreGState()

    // Subtle card edge highlight
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.setLineWidth(max(1.0, s * 0.004))
    ctx.strokePath()

    guard let cgImage = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])
}

let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("RadioAtlasIcon-\(UUID().uuidString).iconset", isDirectory: true)
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let specs: [(String, Int)] = [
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

for (filename, px) in specs {
    guard let png = renderIcon(size: px) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try png.write(to: tempDir.appendingPathComponent(filename))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", tempDir.path, "-o", outputPath]
try process.run()
process.waitUntilExit()
if process.terminationStatus != 0 {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(1)
}
print("Generated icon at \(outputPath)")
