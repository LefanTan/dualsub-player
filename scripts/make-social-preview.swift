// Renders docs/social-preview.png (1280×640) for GitHub's social preview and the landing page's Open Graph image.
// Run from the repo root: swift scripts/make-social-preview.swift [screenshot.png] [out.png]
import AppKit
let args = CommandLine.arguments
let shotPath = args.count > 1 ? args[1] : "docs/screenshots/lookup.png"
let outPath = args.count > 2 ? args[2] : "docs/social-preview.png"

let W: CGFloat = 1280, H: CGFloat = 640
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

NSGradient(colors: [NSColor(red: 0.10, green: 0.11, blue: 0.20, alpha: 1), NSColor(red: 0.20, green: 0.14, blue: 0.30, alpha: 1)])!
    .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -30)

if let icon = NSImage(contentsOfFile: "Resources/AppIcon.icns") {
    icon.draw(in: NSRect(x: 64, y: H - 64 - 120, width: 120, height: 120))
}
func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ rect: NSRect) {
    let p = NSMutableParagraphStyle(); p.lineSpacing = 4
    NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
                                               .paragraphStyle: p]).draw(in: rect)
}
text("DualSub Player", 58, .bold, .white, NSRect(x: 64, y: H - 64 - 120 - 90, width: 560, height: 80))
text("Learn languages from the shows you love", 28, .semibold, NSColor(white: 0.92, alpha: 1),
     NSRect(x: 64, y: H - 340 - 80, width: 520, height: 90))
text("Two subtitles at once · click any word to look it up · AI grammar explanations · episode vocab prep",
     20, .regular, NSColor(white: 0.75, alpha: 1), NSRect(x: 64, y: 70, width: 500, height: 110))

if let shot = NSImage(contentsOfFile: shotPath) {
    let w: CGFloat = 640, h = w * shot.size.height / shot.size.width
    let r = NSRect(x: W - w - 48, y: (H - h) / 2, width: w, height: h)
    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowBlurRadius = 30; shadow.shadowColor = NSColor(white: 0, alpha: 0.6); shadow.set()
    NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12).fill()
    NSGraphicsContext.current?.restoreGraphicsState()
    NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12).addClip()
    shot.draw(in: r)
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outPath))
print("Wrote", outPath)
