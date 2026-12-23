import AppKit
import SwiftUI

/// Canonical Sentinel geometric brand mark (1:1 identical with `app/makeicon.swift`).
struct SentinelBrandMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(SentinelBrandMark.cgPath(in: rect, flippedY: true))
    }
}

enum SentinelBrandMark {
    /// Abstract Eclipse crescent emblem matching `assets/AppIcon-source.png`.
    static func cgPath(in rect: CGRect, flippedY: Bool = false) -> CGPath {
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
        // Outer arc goes counter-clockwise around the left side (π); inner arc returns clockwise.
        path.addArc(center: c1, radius: r1, startAngle: a1Top, endAngle: a1Bot, clockwise: false)
        path.addArc(center: c2, radius: r2, startAngle: a2Bot, endAngle: a2Top, clockwise: true)
        path.closeSubpath()
        return path
    }

    private static let normalMenuIcon: NSImage = renderMenuBarIcon(showBadge: false, dimmed: false)
    private static let alertMenuIcon: NSImage = renderMenuBarIcon(showBadge: true, dimmed: false)
    private static let pausedMenuIcon: NSImage = renderMenuBarIcon(showBadge: false, dimmed: true)

    static func menuBarImage(hasAlert: Bool, isInactive: Bool) -> NSImage {
        if hasAlert { return alertMenuIcon }
        if isInactive { return pausedMenuIcon }
        return normalMenuIcon
    }

    /// Renders a crisp 18×18pt (@3x / 54px) native macOS template NSImage matching the exact app icon mark.
    private static func renderMenuBarIcon(showBadge: Bool, dimmed: Bool) -> NSImage {
        let ptSize: CGFloat = 18
        let scale: CGFloat = 3
        let px = Int(ptSize * scale)

        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: px,
                height: px,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return NSImage(size: NSSize(width: ptSize, height: ptSize))
        }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let alpha: CGFloat = dimmed ? 0.45 : 1.0
        let drawRect = CGRect(x: 1.5 * scale, y: 1.5 * scale, width: (ptSize - 3) * scale, height: (ptSize - 3) * scale)
        // CoreGraphics bitmap has bottom-left origin matching makeicon.swift.
        let path = cgPath(in: drawRect, flippedY: false)
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0, 0, 0, alpha])!)
        ctx.addPath(path)
        ctx.fillPath(using: .evenOdd)

        if showBadge {
            // Clean native template indicator dot in the top-right corner with a crisp cutout ring.
            let dotCenter = CGPoint(x: (ptSize - 2.6) * scale, y: (ptSize - 2.6) * scale)
            let cutoutR: CGFloat = 3.2 * scale
            let dotR: CGFloat = 2.0 * scale

            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: CGRect(x: dotCenter.x - cutoutR, y: dotCenter.y - cutoutR, width: cutoutR * 2, height: cutoutR * 2))

            ctx.setBlendMode(.normal)
            ctx.setFillColor(CGColor(colorSpace: cs, components: [0, 0, 0, 1.0])!)
            ctx.fillEllipse(in: CGRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2))
        }

        guard let cg = ctx.makeImage() else {
            return NSImage(size: NSSize(width: ptSize, height: ptSize))
        }
        let img = NSImage(cgImage: cg, size: NSSize(width: ptSize, height: ptSize))
        img.isTemplate = true
        return img
    }
}
