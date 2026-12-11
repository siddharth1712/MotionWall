import AppKit

/// MotionWall's mark: one flowing line that forms an M. The app icon (scripts/icon/main.swift),
/// the menu bar symbol and the website's SVG all draw this same line.
enum Mark {
    /// The line in a 100 × 100 box, y up. The website's SVG is the same curve with y flipped:
    /// M18 68 C28 68 30 32 40 32 C49 32 46 58 50 58 C54 58 51 32 60 32 C70 32 72 68 82 68
    static func path(in rect: CGRect) -> CGPath {
        let s = min(rect.width, rect.height) / 100
        let o = CGPoint(x: rect.midX - 50 * s, y: rect.midY - 50 * s)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
        let path = CGMutablePath()
        path.move(to: p(18, 32))
        path.addCurve(to: p(40, 68), control1: p(28, 32), control2: p(30, 68))
        path.addCurve(to: p(50, 42), control1: p(49, 68), control2: p(46, 42))
        path.addCurve(to: p(60, 68), control1: p(54, 42), control2: p(51, 68))
        path.addCurve(to: p(82, 32), control1: p(70, 68), control2: p(72, 32))
        return path
    }

    /// Line width in the same 100-unit box.
    static let lineWidth: CGFloat = 6.5

    static func stroke(_ ctx: CGContext, in rect: CGRect, lineWidth: CGFloat? = nil) {
        ctx.addPath(path(in: rect))
        ctx.setLineWidth(lineWidth ?? Self.lineWidth * min(rect.width, rect.height) / 100)
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.strokePath()
    }

    /// The menu bar symbol, a template image. Dimmed while paused.
    static func menuBarImage(paused: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(paused ? 0.45 : 1).cgColor)
            // Slightly wider than the icon's box, with a line that reads at 18 pt.
            stroke(ctx, in: rect.insetBy(dx: -2, dy: -2), lineWidth: 1.9)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "MotionWall"
        return image
    }
}
