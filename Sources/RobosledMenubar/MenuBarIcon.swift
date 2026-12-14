import AppKit
import CoreText
import RobosledKit

/// The robot's head on the sled runner, the job box riding behind it: one colour, the state
/// carried by shape alone. Drawn in a 22 by 18 box, y down.
@MainActor
enum MenuBarIcon {
    static let size = NSSize(width: 22, height: 18)
    private static var cache: [String: NSImage] = [:]

    static func image(for state: IconState) -> NSImage {
        let key = "\(state)"
        if let image = cache[key] { return image }
        let image = NSImage(size: size, flipped: true) { _ in
            draw(state)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = words(state)
        cache[key] = image
        return image
    }

    /// The full counts, never capped.
    static func words(_ state: IconState) -> String {
        switch state {
        case .idle: "Robosled: nothing running"
        case .running(let n): "Robosled: \(n) running"
        case .waiting(0, let m): "Robosled: nothing running, \(m) waiting"
        case .waiting(let n, let m): "Robosled: \(n) running, \(m) waiting"
        case .pressure: "Robosled: memory pressure"
        case .unavailable: "Robosled: unavailable"
        }
    }

    /// The running count as the box shows it: two digits at most.
    nonisolated static func digits(_ n: Int) -> String { n > 99 ? "99" : "\(n)" }

    /// The count's size in points: one digit larger, so it fills the box.
    nonisolated static func points(_ digits: String) -> CGFloat { digits.count == 1 ? 8.6 : 6.3 }

    /// The waiting bars over the box: at most two.
    nonisolated static func bars(waiting: Int) -> Int { min(max(waiting, 0), 2) }

    /// The box's corners and the runner's front curl share one radius.
    nonisolated private static let box = NSRect(x: 11.3, y: 6.2, width: 9.3, height: 8.8), curl: CGFloat = 3.2

    nonisolated private static func draw(_ state: IconState) {
        guard let context = NSGraphicsContext.current else { return }
        let (running, waiting) = switch state {
        case .running(let n): (n, 0)
        case .waiting(let n, let m): (n, m)
        default: (0, 0)
        }
        let faint = NSColor.black.withAlphaComponent(0.45)
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }
        if state == .unavailable { context.cgContext.setAlpha(0.45) }
        context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
        knockout(context, { head(calm: state == .unavailable || (state != .pressure && running == 0)) }, cut: {
            stroke(NSBezierPath(roundedRect: NSRect(x: 1.85, y: 4.35, width: 6.7, height: 6.3), xRadius: 2.1, yRadius: 2.1), 0.7)
            NSBezierPath(roundedRect: NSRect(x: 3.9, y: 5.9, width: 1.05, height: 2.5), xRadius: 0.52, yRadius: 0.52).fill()
            NSBezierPath(roundedRect: NSRect(x: 6.0, y: 5.9, width: 1.05, height: 2.5), xRadius: 0.52, yRadius: 0.52).fill()
            stroke(curve((0.9, 11.6), [(2.8, 12.8, 7.4, 12.8, 9.7, 11.4)]), 0.6, cap: .butt)
        })
        let hollow = NSBezierPath(roundedRect: box.insetBy(dx: 0.6, dy: 0.6), xRadius: curl - 0.6, yRadius: curl - 0.6)
        let slash = NSBezierPath()
        slash.move(to: NSPoint(x: 10.9, y: 15.6))
        slash.line(to: NSPoint(x: 21.0, y: 5.6))
        let filled = { NSBezierPath(roundedRect: box, xRadius: curl, yRadius: curl).fill() }
        if state == .unavailable {
            knockout(context, { stroke(hollow, 1.2) }, cut: { stroke(slash, 2.6) })
            stroke(slash, 1.2)
        } else if state == .pressure {
            knockout(context, filled, cut: {
                NSBezierPath(roundedRect: NSRect(x: 15.25, y: 7.56, width: 1.4, height: 4.46), xRadius: 0.7, yRadius: 0.7).fill()
                NSBezierPath(ovalIn: NSRect(x: 15.95 - 0.8, y: 13.34 - 0.8, width: 1.6, height: 1.6)).fill()
            })
        } else if running == 0 {
            faint.set()
            stroke(hollow, 1.2)
        } else {
            let text = digits(running), size = points(text)
            knockout(context, filled, cut: { glyphs(text, points: size, centre: box.midX, baseline: box.midY + size * 0.36).fill() })
        }
        faint.set()
        for i in 0..<bars(waiting: waiting) {
            let d = CGFloat(i)
            NSBezierPath(roundedRect: NSRect(x: box.minX + 1 + d * 0.6, y: box.minY - 2.3 - d * 2.2, width: box.width - 2 - d * 1.2, height: 1.6), xRadius: 0.8, yRadius: 0.8).fill()
        }
        context.cgContext.endTransparencyLayer()
    }

    /// Antenna (up at rest, bent back while working), hood, scarf with two tails, and the runner
    /// curling up at the front with the box's corner radius.
    nonisolated private static func head(calm: Bool) {
        NSColor.black.set()
        if calm {
            stroke(curve((6.5, 3.4), [(6.5, 3.4, 6.5, 1.9, 6.5, 1.9)]), 0.95)
            NSBezierPath(ovalIn: NSRect(x: 6.5 - 1.15, y: 1.2 - 1.15, width: 2.3, height: 2.3)).fill()
        } else {
            stroke(curve((6.7, 3.4), [(6.9, 2.4, 6.4, 1.7, 5.3, 1.4)]), 0.95)
            NSBezierPath(ovalIn: NSRect(x: 4.35 - 1.15, y: 1.25 - 1.15, width: 2.3, height: 2.3)).fill()
        }
        curve((0.8, 7.6), [(0.7, 5.4, 1.1, 3.9, 2.2, 3.2), (3.6, 2.8, 5.6, 2.7, 7.3, 3.1), (9.3, 3.6, 10.4, 5.2, 10.3, 7.6),
                           (10.2, 10.2, 8.6, 11.8, 5.6, 11.8), (2.6, 11.8, 0.9, 10.3, 0.8, 7.6)]).fill()
        curve((1.3, 11.9), [(3.2, 13.2, 7.6, 13.2, 9.6, 11.8), (9.6, 11.8, 9.9, 13.3, 9.9, 13.3), (7.6, 14.8, 3, 14.8, 1, 13.4)]).fill()
        curve((1.6, 12.4), [(1, 12, 0.5, 11.9, 0, 12.1), (0, 12.1, 0.1, 13, 0.1, 13), (0.6, 12.8, 1.1, 12.9, 1.6, 13.3)]).fill()
        curve((1.6, 13.5), [(1, 13.7, 0.6, 14.1, 0.3, 14.6), (0.3, 14.6, 0.9, 15, 0.9, 15), (1.2, 14.6, 1.6, 14.3, 2.1, 14.2)]).fill()
        let (k, x) = (curl * 0.5523, 21.25 - curl) // a quarter circle as one cubic, rising just clear of the box
        stroke(curve((1.4, 16.6), [(1.4, 16.6, x, 16.6, x, 16.6), (x + k, 16.6, x + curl, 16.6 - curl + k, x + curl, 16.6 - curl)]), 1.4)
    }

    /// A path from `start` through cubic segments (c1x, c1y, c2x, c2y, x, y); a straight segment
    /// repeats its ends as controls.
    nonisolated private static func curve(_ start: (CGFloat, CGFloat), _ segments: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: start.0, y: start.1))
        for s in segments { p.curve(to: NSPoint(x: s.4, y: s.5), controlPoint1: NSPoint(x: s.0, y: s.1), controlPoint2: NSPoint(x: s.2, y: s.3)) }
        return p
    }

    nonisolated private static func stroke(_ path: NSBezierPath, _ width: CGFloat, cap: NSBezierPath.LineCapStyle = .round) {
        path.lineWidth = width
        path.lineCapStyle = cap
        path.lineJoinStyle = .round
        path.stroke()
    }

    /// Draws `shape`, then clears what `cut` draws from it alone.
    nonisolated private static func knockout(_ context: NSGraphicsContext, _ shape: () -> Void, cut: () -> Void) {
        context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
        shape()
        context.compositingOperation = .destinationOut
        cut()
        context.compositingOperation = .sourceOver
        context.cgContext.endTransparencyLayer()
    }

    /// `text`'s outlines in the bold system font with tabular figures, centred on `centre`, y down.
    nonisolated private static func glyphs(_ text: String, points: CGFloat, centre: CGFloat, baseline: CGFloat) -> NSBezierPath {
        let font = NSFont.monospacedDigitSystemFont(ofSize: points, weight: .bold)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .kern: -0.04 * points]))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let outline = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run)
            var ids = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(), &ids)
            CTRunGetPositions(run, CFRange(), &at)
            let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            for (id, p) in zip(ids, at) {
                if let g = CTFontCreatePathForGlyph(runFont, id, nil) { outline.addPath(g, transform: CGAffineTransform(translationX: p.x, y: p.y)) }
            }
        }
        let path = NSBezierPath(cgPath: outline)
        path.transform(using: AffineTransform(m11: 1, m12: 0, m21: 0, m22: -1, tX: centre - width / 2, tY: baseline))
        return path
    }
}
