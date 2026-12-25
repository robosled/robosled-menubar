import AppKit
import CoreText
import RobosledKit

/// The robot's head, its visor the screen: eyes when nothing runs, the running count, or a
/// warning. Waiting commands stand beside it as parcels. One colour, the state carried by shape
/// alone. Drawn in a 22 by 18 box, y down.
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
        case .idle: "Robosled: nothing running on this Mac"
        case .running(let n): "Robosled: \(n) running"
        case .waiting(0, let m): "Robosled: nothing running on this Mac, \(m) waiting"
        case .waiting(let n, let m): "Robosled: \(n) running, \(m) waiting"
        case .pressure: "Robosled: memory pressure"
        case .unavailable: "Robosled: unavailable"
        }
    }

    /// The running count as the screen shows it: two digits at most.
    nonisolated static func digits(_ n: Int) -> String { n > 99 ? "99" : "\(n)" }

    /// The count's size in points: one digit larger, two as wide as the screen allows.
    nonisolated static func points(_ digits: String) -> CGFloat { digits.count == 1 ? 11.5 : 9.6 }

    /// The parcels beside the head, from the ground up: one per waiting command, as many as have a place.
    nonisolated private static let parcelTops: [CGFloat] = [14.4, 10.0, 5.6, 1.2]
    nonisolated static func parcels(waiting: Int) -> Int { min(max(waiting, 0), parcelTops.count) }

    /// The screen and its corner radius; the marks on it are cut through the head.
    nonisolated private static let screen = NSRect(x: 2.0, y: 4.2, width: 13.6, height: 11.6), corner: CGFloat = 3.4

    nonisolated private static func draw(_ state: IconState) {
        guard let context = NSGraphicsContext.current else { return }
        let (running, waiting) = switch state {
        case .running(let n): (n, 0)
        case .waiting(let n, let m): (n, m)
        default: (0, 0)
        }
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }
        if state == .unavailable { context.cgContext.setAlpha(0.45) }
        context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
        NSColor.black.set()
        knockout(context, { head(calm: state == .unavailable || (state != .pressure && running == 0)) }, cut: {
            stroke(NSBezierPath(roundedRect: screen, xRadius: corner, yRadius: corner), 0.8)
            switch state {
            case .unavailable:
                for x in [4.45, 9.96] { rounded(x, 9.42, 3.19, 1.30, 0.65) }
            case .pressure:
                rounded(7.71, 6.08, 2.17, 5.65, 1.09)
                NSBezierPath(ovalIn: NSRect(x: 8.8 - 1.23, y: 13.48 - 1.23, width: 2.46, height: 2.46)).fill()
            case _ where running > 0:
                let text = digits(running), size = points(text)
                glyphs(text, points: size, centre: screen.midX, baseline: screen.midY + size * 0.36).fill()
            default:
                for x in [4.89, 10.39] { rounded(x, 7.25, 2.32, 5.51, 1.16) }
            }
        })
        NSColor.black.withAlphaComponent(0.45).set()
        for y in parcelTops.prefix(parcels(waiting: waiting)) { rounded(18.4, y, 3.6, 3.6, 1.1) }
        context.cgContext.endTransparencyLayer()
    }

    /// The antenna (straight up while nothing runs, bent back while working) and the head.
    nonisolated private static func head(calm: Bool) {
        if calm {
            stroke(curve((8.8, 3.0), [(8.8, 3.0, 8.8, 1.9, 8.8, 1.9)]), 1)
            NSBezierPath(ovalIn: NSRect(x: 8.8 - 1.15, y: 1.2 - 1.15, width: 2.3, height: 2.3)).fill()
        } else {
            stroke(curve((9.0, 3.0), [(9.2, 2.1, 8.6, 1.5, 7.4, 1.3)]), 1)
            NSBezierPath(ovalIn: NSRect(x: 6.5 - 1.15, y: 1.25 - 1.15, width: 2.3, height: 2.3)).fill()
        }
        let hood = curve((0, 10.2), [(0, 5.6, 1.4, 3.2, 4.0, 2.8), (5.8, 2.5, 11.8, 2.5, 13.6, 2.8), (16.2, 3.2, 17.6, 5.6, 17.6, 10.2),
                                     (17.6, 15.5, 15.6, 18, 8.8, 18), (2.0, 18, 0, 15.5, 0, 10.2)])
        hood.close()
        hood.fill()
    }

    /// Fills a rounded rect at (x, y), y down.
    nonisolated private static func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
    }

    /// A path from `start` through cubic segments (c1x, c1y, c2x, c2y, x, y); a straight segment
    /// repeats its ends as controls.
    nonisolated private static func curve(_ start: (CGFloat, CGFloat), _ segments: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: start.0, y: start.1))
        for s in segments { p.curve(to: NSPoint(x: s.4, y: s.5), controlPoint1: NSPoint(x: s.0, y: s.1), controlPoint2: NSPoint(x: s.2, y: s.3)) }
        return p
    }

    nonisolated private static func stroke(_ path: NSBezierPath, _ width: CGFloat) {
        path.lineWidth = width
        path.lineCapStyle = .round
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
