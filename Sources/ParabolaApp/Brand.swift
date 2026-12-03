import AppKit
import SwiftUI

/// Parabola's mark and colors, from design/brand/README.md. The mark is drawn here from its
/// geometry instead of loaded from the SVG, so it follows light and dark mode on its own.
enum Brand {
    /// The landing dot, and the app's one accent. Lighter in dark mode so text in it stays readable.
    static let cobalt = Color(nsColor: NSColor(name: "ParabolaCobalt") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x6F / 255, green: 0x9B / 255, blue: 0xE0 / 255, alpha: 1)
            : NSColor(srgbRed: 0x23 / 255, green: 0x57 / 255, blue: 0xA5 / 255, alpha: 1)
    })
    /// Cobalt as a fill under white text. Kept at the brand value in both modes, where the
    /// lighter dark-mode cobalt would leave white text too faint.
    static let cobaltFill = Color(nsColor: NSColor(srgbRed: 0x23 / 255, green: 0x57 / 255, blue: 0xA5 / 255, alpha: 1))
    static let paper = Color(nsColor: NSColor(srgbRed: 0xF2 / 255, green: 0xED / 255, blue: 0xE3 / 255, alpha: 1))
    static let ink = Color(nsColor: NSColor(srgbRed: 0x1C / 255, green: 0x1F / 255, blue: 0x24 / 255, alpha: 1))

    // The curve in a 100 unit box: one quadratic Bézier, a true parabola.
    static let start = CGPoint(x: 10, y: 72)
    static let control = CGPoint(x: 49, y: -46.696)
    static let end = CGPoint(x: 88, y: 86.192)

    /// The menu bar icon: black on clear in an 18 pt box, drawn as a template so macOS colors
    /// it like the icons next to it.
    static func menuBarImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let t = NSAffineTransform()
            t.translateX(by: 1.468, yBy: 1.171)
            t.scaleX(by: 0.1418, yBy: 0.1418)
            let arc = NSBezierPath()
            arc.move(to: start)
            arc.curve(to: end, controlPoint1: CGPoint(x: start.x + 2 / 3 * (control.x - start.x), y: start.y + 2 / 3 * (control.y - start.y)),
                      controlPoint2: CGPoint(x: end.x + 2 / 3 * (control.x - end.x), y: end.y + 2 / 3 * (control.y - end.y)))
            arc.lineCapStyle = .round
            arc.transform(using: t as AffineTransform)
            // Transforming a path moves its points, not its line width, so scale that by hand.
            arc.lineWidth = 12.5 * 0.1418
            NSColor.black.setStroke()
            arc.stroke()
            let dot = NSBezierPath(ovalIn: NSRect(x: end.x - 14.5, y: end.y - 14.5, width: 29, height: 29))
            dot.transform(using: t as AffineTransform)
            NSColor.black.setFill()
            dot.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// The mark at any size: the arc in the text color, the dot in cobalt. Small sizes get the
/// heavier line and bigger dot the brand files use for 16 and 32 px.
struct ParabolaMark: View {
    var size: CGFloat = 20

    var body: some View {
        Canvas { context, canvas in
            let small = size < 28
            let line: CGFloat = small ? 16 : 10.5
            let radius: CGFloat = small ? 14 : 10.5
            // Fit the drawing, line and dot included, into the canvas.
            let bounds = CGRect(x: 10 - line / 2, y: 16 - line / 2, width: 78 + radius + line / 2, height: 70.2 + radius + line / 2)
            let scale = min(canvas.width / bounds.width, canvas.height / bounds.height)
            let offset = CGPoint(x: (canvas.width - bounds.width * scale) / 2 - bounds.minX * scale,
                                 y: (canvas.height - bounds.height * scale) / 2 - bounds.minY * scale)
            func p(_ point: CGPoint) -> CGPoint { CGPoint(x: offset.x + point.x * scale, y: offset.y + point.y * scale) }

            var arc = Path()
            arc.move(to: p(Brand.start))
            arc.addQuadCurve(to: p(Brand.end), control: p(Brand.control))
            context.stroke(arc, with: .style(.primary), style: StrokeStyle(lineWidth: line * scale, lineCap: .round))
            let center = p(Brand.end)
            let r = radius * scale
            context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)), with: .color(Brand.cobalt))
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Parabola")
    }
}
