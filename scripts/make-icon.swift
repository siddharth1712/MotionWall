// Draws MotionWall's 1024×1024 app icon: a dark rounded square with a glowing gradient
// "screen" and flowing wave lines. Usage: swift scripts/make-icon.swift out.png
import AppKit

let size = 1024.0
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: 824 pt body centred in 1024, corner radius ~185.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: NSColor.black.withAlphaComponent(0.35).cgColor)
ctx.addPath(bodyPath); ctx.setFillColor(NSColor(red: 0.05, green: 0.05, blue: 0.09, alpha: 1).cgColor); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
let space = CGColorSpaceCreateDeviceRGB()
// Background glow.
let bg = CGGradient(colorsSpace: space, colors: [
    NSColor(red: 0.16, green: 0.07, blue: 0.30, alpha: 1).cgColor,
    NSColor(red: 0.03, green: 0.03, blue: 0.07, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(bg, startCenter: CGPoint(x: 512, y: 600), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 600), endRadius: 620, options: [.drawsAfterEndLocation])

// Flowing waves across the icon.
let waveColors: [(CGFloat, CGFloat, CGFloat)] = [(1.0, 0.36, 0.55), (0.62, 0.40, 1.0), (0.25, 0.78, 1.0)]
for (i, c) in waveColors.enumerated() {
    let path = CGMutablePath()
    let baseY = 360.0 + Double(i) * 120
    path.move(to: CGPoint(x: 60, y: baseY))
    for x in stride(from: 60.0, through: 964.0, by: 8) {
        let y = baseY + 70 * sin((x / 964) * .pi * 2.2 + Double(i) * 0.9)
        path.addLine(to: CGPoint(x: x, y: y))
    }
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 40, color: NSColor(red: c.0, green: c.1, blue: c.2, alpha: 0.9).cgColor)
    ctx.addPath(path); ctx.setLineWidth(34); ctx.setLineCap(.round)
    ctx.setStrokeColor(NSColor(red: c.0, green: c.1, blue: c.2, alpha: 0.95).cgColor); ctx.strokePath()
    ctx.restoreGState()
}

// A play triangle, frosted.
let tri = CGMutablePath()
tri.move(to: CGPoint(x: 430, y: 610)); tri.addLine(to: CGPoint(x: 430, y: 820)); tri.addLine(to: CGPoint(x: 610, y: 715))
tri.closeSubpath()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 24, color: NSColor.black.withAlphaComponent(0.5).cgColor)
ctx.addPath(tri); ctx.setFillColor(NSColor.white.withAlphaComponent(0.95).cgColor); ctx.fillPath()
ctx.restoreGState()

// Subtle top highlight.
let hi = CGGradient(colorsSpace: space, colors: [NSColor.white.withAlphaComponent(0.10).cgColor,
                                                  NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(hi, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
ctx.restoreGState()

ctx.addPath(bodyPath); ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.08).cgColor); ctx.setLineWidth(3); ctx.strokePath()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: out)
