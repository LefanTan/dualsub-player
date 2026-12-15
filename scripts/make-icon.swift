#!/usr/bin/env swift
// Draws the DualSub Player app icon with CoreGraphics and writes
// Resources/AppIcon.icns (via iconutil) plus dist/icon-preview.png.
// Usage: swift scripts/make-icon.swift
import AppKit
import CoreText
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func font(_ names: [String], _ size: CGFloat, weight: NSFont.Weight) -> CTFont {
    for n in names { if let f = NSFont(name: n, size: size) { return f as CTFont } }
    return NSFont.systemFont(ofSize: size, weight: weight) as CTFont
}

/// Draws `text` centered (by glyph bounds) in `rect`.
func drawCentered(_ ctx: CGContext, _ text: String, font: CTFont, color c: CGColor, in rect: CGRect) {
    let attr = NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): c,
    ])
    let line = CTLineCreateWithAttributedString(attr)
    let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    ctx.textPosition = CGPoint(x: rect.midX - b.midX, y: rect.midY - b.midY)
    CTLineDraw(line, ctx)
}

func drawIcon(_ ctx: CGContext, size s: CGFloat) {
    // Everything is laid out on a 1024 canvas and scaled.
    ctx.scaleBy(x: s / 1024, y: s / 1024)
    let small = s <= 32
    // Apple macOS grid: 824×824 body centered, corner radius ≈ 185.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(bodyPath); ctx.setFillColor(color(0x4B2BA8)); ctx.fillPath()
    ctx.restoreGState()

    // Indigo → violet gradient
    ctx.saveGState()
    ctx.addPath(bodyPath); ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                          colors: [color(0x2B2A8C), color(0x4B2BA8), color(0x7A3FC4)] as CFArray,
                          locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 260, y: 924), end: CGPoint(x: 780, y: 100), options: [])
    // Soft top highlight
    let hl = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                        colors: [color(0xFFFFFF, 0.16), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(hl, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 600), options: [])
    ctx.restoreGState()

    // Screen (upper half)
    let screen = CGRect(x: 232, y: 520, width: 560, height: 318)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: color(0x120A40, 0.45))
    ctx.addPath(CGPath(roundedRect: screen, cornerWidth: 56, cornerHeight: 56, transform: nil))
    ctx.setFillColor(color(0xFFFFFF)); ctx.fillPath()
    ctx.restoreGState()
    // Play triangle (rounded)
    let cx = screen.midX + 10, cy = screen.midY
    let tri = CGMutablePath()
    let r: CGFloat = small ? 92 : 80
    tri.move(to: CGPoint(x: cx + r, y: cy))
    tri.addLine(to: CGPoint(x: cx - r * 0.55, y: cy + r * 0.92))
    tri.addLine(to: CGPoint(x: cx - r * 0.55, y: cy - r * 0.92))
    tri.closeSubpath()
    ctx.saveGState()
    ctx.addPath(tri); ctx.setLineJoin(.round); ctx.setLineWidth(26)
    ctx.setStrokeColor(color(0x4B2BA8)); ctx.setFillColor(color(0x4B2BA8))
    ctx.drawPath(using: .fillStroke)
    ctx.restoreGState()

    // Subtitle pill 1 (wider): white with bold あ
    let pill1 = CGRect(x: 262, y: 330, width: 500, height: 150)
    ctx.addPath(CGPath(roundedRect: pill1, cornerWidth: 75, cornerHeight: 75, transform: nil))
    ctx.setFillColor(color(0xFFFFFF, small ? 1 : 0.96)); ctx.fillPath()
    drawCentered(ctx, "あ", font: font(["HiraginoSans-W6", "HiraginoSans-W7"], 118, weight: .bold),
                 color: color(0x2B2A8C), in: pill1)

    // Subtitle pill 2 (narrower): coral with A
    let pill2 = CGRect(x: 352, y: 176, width: 320, height: 118)
    ctx.addPath(CGPath(roundedRect: pill2, cornerWidth: 59, cornerHeight: 59, transform: nil))
    ctx.setFillColor(color(0xFF8A6B)); ctx.fillPath()
    drawCentered(ctx, "A", font: font(["SFPro-Bold"], 84, weight: .bold),
                 color: color(0xFFFFFF), in: pill2)
}

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    let ctx = g.cgContext
    ctx.setAllowsAntialiasing(true); ctx.setShouldSmoothFonts(true); ctx.interpolationQuality = .high
    drawIcon(ctx, size: CGFloat(px))
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let dist = root.appendingPathComponent("dist")
try fm.createDirectory(at: dist, withIntermediateDirectories: true)
try render(1024).write(to: dist.appendingPathComponent("icon-preview.png"))

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns and dist/icon-preview.png" : "iconutil failed")
