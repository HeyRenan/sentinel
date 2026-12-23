// Generates the 1024x1024 macOS Sentinel app icon using pure CoreGraphics
// following Apple's macOS icon grid (824x824 squircle centered on 1024x1024 canvas).
// When a source artwork PNG is supplied as argv[2], it is masked cleanly into the
// squircle with macOS Sequoia studio depth, sheen, and hairline rim lighting.
import AppKit
import CoreGraphics
import Foundation

let canvasPixels = 1024
let size = CGFloat(canvasPixels)

guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
        data: nil,
        width: canvasPixels,
        height: canvasPixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else {
    FileHandle.standardError.write(Data("Failed to allocate bitmap context\n".utf8))
    exit(1)
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.interpolationQuality = .high

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
}

func makeSquirclePath(in rect: CGRect, radius: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let x0 = rect.minX, x1 = rect.maxX
    let y0 = rect.minY, y1 = rect.maxY
    let r = radius
    let k: CGFloat = r * 0.55228475 * 1.16

    path.move(to: CGPoint(x: x0 + r, y: y1))
    path.addLine(to: CGPoint(x: x1 - r, y: y1))
    path.addCurve(to: CGPoint(x: x1, y: y1 - r), control1: CGPoint(x: x1 - r + k, y: y1), control2: CGPoint(x: x1, y: y1 - r + k))
    path.addLine(to: CGPoint(x: x1, y: y0 + r))
    path.addCurve(to: CGPoint(x: x1 - r, y: y0), control1: CGPoint(x: x1, y: y0 + r - k), control2: CGPoint(x: x1 - r + k, y: y0))
    path.addLine(to: CGPoint(x: x0 + r, y: y0))
    path.addCurve(to: CGPoint(x: x0, y: y0 + r), control1: CGPoint(x: x0 + r - k, y: y0), control2: CGPoint(x: x0, y: y0 + r - k))
    path.addLine(to: CGPoint(x: x0, y: y1 - r))
    path.addCurve(to: CGPoint(x: x0 + r, y: y1), control1: CGPoint(x: x0, y: y1 - r + k), control2: CGPoint(x: x0 + r - k, y: y1))
    path.closeSubpath()
    return path
}

/// Pure CoreGraphics fallback: Abstract Eclipse crescent matching `SentinelBrandMark`.
func makeAbstractEclipsePath(in rect: CGRect) -> CGPath {
    let cx = rect.midX
    let cy = rect.midY
    let s = min(rect.width, rect.height) * 0.5
    let c1 = CGPoint(x: cx - 0.04 * s, y: cy)
    let c2 = CGPoint(x: cx + 0.30 * s, y: cy)
    let r1 = 0.86 * s
    let r2 = 0.68 * s
    let d = c2.x - c1.x
    let a = (r1 * r1 - r2 * r2 + d * d) / (2 * d)
    let h = sqrt(max(0, r1 * r1 - a * a))

    let a1Top = atan2(h, a)
    let a1Bot = atan2(-h, a)
    let a2Bot = atan2(-h, a - d)
    let a2Top = atan2(h, a - d)

    let path = CGMutablePath()
    path.addArc(center: c1, radius: r1, startAngle: a1Top, endAngle: a1Bot, clockwise: false)
    path.addArc(center: c2, radius: r2, startAngle: a2Bot, endAngle: a2Top, clockwise: true)
    path.closeSubpath()
    return path
}

func loadCGImage(from path: String) -> CGImage? {
    let url = URL(fileURLWithPath: path)
    guard let img = NSImage(contentsOf: url) else { return nil }
    var rect = CGRect(origin: .zero, size: img.size)
    return img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
}

// 1. Apple macOS icon grid rect: 824x824 centered inside 1024x1024 with soft drop shadow.
let iconInset: CGFloat = 100
let iconRect = CGRect(x: iconInset, y: iconInset, width: size - iconInset * 2, height: size - iconInset * 2)
let iconRadius = iconRect.width * 0.2237
let iconPath = makeSquirclePath(in: iconRect, radius: iconRadius)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: color(0, 0, 0, 0.38))
ctx.addPath(iconPath)
ctx.setFillColor(color(0.031, 0.035, 0.043, 1.0))
ctx.fillPath()
ctx.restoreGState()

// 2. Clip to macOS squircle and render source artwork (or vector fallback).
ctx.saveGState()
ctx.addPath(iconPath)
ctx.clip()

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
let sourcePath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil

if let sourcePath, let srcImage = loadCGImage(from: sourcePath) {
    // Aspect-fill with slight 1.015 margin to eliminate any potential source border fringe.
    let srcW = CGFloat(srcImage.width)
    let srcH = CGFloat(srcImage.height)
    let scale = max(iconRect.width / srcW, iconRect.height / srcH) * 1.015
    let drawW = srcW * scale
    let drawH = srcH * scale
    let drawRect = CGRect(
        x: iconRect.midX - drawW * 0.5,
        y: iconRect.midY - drawH * 0.5,
        width: drawW,
        height: drawH
    )
    ctx.draw(srcImage, in: drawRect)
} else {
    let bgGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            color(0.14, 0.15, 0.17, 1.0),
            color(0.07, 0.075, 0.085, 1.0),
            color(0.04, 0.043, 0.05, 1.0),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: iconRect.midX, y: iconRect.maxY),
        end: CGPoint(x: iconRect.midX, y: iconRect.minY),
        options: []
    )
    let markRect = iconRect.insetBy(dx: 140, dy: 140)
    let eclipse = makeAbstractEclipsePath(in: markRect)
    ctx.addPath(eclipse)
    ctx.setFillColor(color(0.92, 0.94, 0.96, 1.0))
    ctx.fillPath()
}

// 3. Subtle macOS Sequoia top glass sheen.
let sheenGrad = CGGradient(
    colorsSpace: colorSpace,
    colors: [
        color(1, 1, 1, 0.06),
        color(1, 1, 1, 0.0),
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(
    sheenGrad,
    start: CGPoint(x: iconRect.midX, y: iconRect.maxY),
    end: CGPoint(x: iconRect.midX, y: iconRect.midY + 130),
    options: []
)

// 4. Crisp hairline inner rim highlight.
ctx.addPath(iconPath)
ctx.setStrokeColor(color(1, 1, 1, 0.16))
ctx.setLineWidth(3.0)
ctx.strokePath()

ctx.restoreGState()

guard let cgImage = ctx.makeImage() else {
    FileHandle.standardError.write(Data("Failed to finalize CGImage\n".utf8))
    exit(1)
}

let rep = NSBitmapImageRep(cgImage: cgImage)
rep.size = NSSize(width: canvasPixels, height: canvasPixels)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("Failed to encode PNG\n".utf8))
    exit(1)
}

do {
    try pngData.write(to: URL(fileURLWithPath: outputPath))
    print("ok -> \(outputPath)")
} catch {
    FileHandle.standardError.write(Data("Failed to write icon: \(error)\n".utf8))
    exit(1)
}
