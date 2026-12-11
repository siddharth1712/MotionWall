// Draws MotionWall's 1024 × 1024 app icon: the Wave M (Sources/Mark.swift) in white on a black
// rounded square. scripts/build.sh compiles this with Sources/Mark.swift and runs it: icon out.png
import AppKit

let size = 1024
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let space = CGColorSpaceCreateDeviceRGB()
func gray(_ v: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [v, v, v, a])! }

// macOS icon grid: an 824-point body centred in 1024, corner radius about 185.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: gray(0, 0.4))
ctx.addPath(bodyPath); ctx.setFillColor(gray(0.03)); ctx.fillPath()
ctx.restoreGState()

// Near-black, a touch lighter at the top, like polished glass.
ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
let fill = CGGradient(colorsSpace: space, colors: [gray(0.13), gray(0.02)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(fill, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
ctx.restoreGState()

// The mark, with a faint glow so it lifts off the black.
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 18, color: gray(1, 0.18))
ctx.setStrokeColor(gray(1))
Mark.stroke(ctx, in: body)
ctx.restoreGState()

// A hairline edge so the icon holds its shape on a dark Dock.
ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 184, cornerHeight: 184, transform: nil))
ctx.setStrokeColor(gray(1, 0.10)); ctx.setLineWidth(3); ctx.strokePath()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: out)
