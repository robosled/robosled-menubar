import AppKit
import SwiftUI

/// A colour as 0xRRGGBB in sRGB, one for the light appearance and one for the dark.
struct Hue: Hashable {
    let light: UInt32, dark: UInt32

    init(_ light: UInt32, _ dark: UInt32) { (self.light, self.dark) = (light, dark) }

    var color: Color {
        let (light, dark) = (light, dark)
        return Color(nsColor: NSColor(name: nil) { Self.rgb($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light) })
    }

    private static func rgb(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

/// Draws as a `Canvas` would, but as ordinary path and text views. Each redraw of a `Canvas`
/// takes about 50 MiB of graphics memory for a moment, and the views redraw on every reading;
/// paths and text take none.
struct Sketch: View {
    let draw: (inout Sketcher, CGSize) -> Void

    init(_ draw: @escaping (inout Sketcher, CGSize) -> Void) { self.draw = draw }

    var body: some View {
        GeometryReader { g in
            let items = Sketcher.items(draw, g.size)
            ZStack(alignment: .topLeading) {
                ForEach(items.indices, id: \.self) { items[$0].view }
            }
        }
        .contentShape(Rectangle())
    }
}

/// What a `Sketch` draws: fills, strokes and text, in order.
struct Sketcher {
    enum Item {
        case fill(Path, Color), stroke(Path, Color, StrokeStyle), text(Text, CGPoint)

        @ViewBuilder var view: some View {
            switch self {
            case .fill(let p, let c): p.fill(c)
            case .stroke(let p, let c, let style): p.stroke(c, style: style)
            case .text(let t, let at): t.position(at)
            }
        }
    }

    fileprivate(set) var items: [Item] = []

    fileprivate static func items(_ draw: (inout Sketcher, CGSize) -> Void, _ size: CGSize) -> [Item] {
        var s = Sketcher()
        draw(&s, size)
        return s.items
    }

    mutating func fill(_ path: Path, with color: Color) { items.append(.fill(path, color)) }

    mutating func stroke(_ path: Path, with color: Color, lineWidth: CGFloat = 1) {
        stroke(path, with: color, style: StrokeStyle(lineWidth: lineWidth))
    }

    mutating func stroke(_ path: Path, with color: Color, style: StrokeStyle) { items.append(.stroke(path, color, style)) }

    /// Centred at the point, as `GraphicsContext.draw(_:at:)` places it.
    mutating func draw(_ text: Text, at point: CGPoint) { items.append(.text(text, point)) }
}

/// Places its children in rows, wrapping where the next does not fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 10
    var lineSpacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, width)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, bounds.width) {
            for (i, x) in zip(row.items, row.xs) {
                subviews[i].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + row.y), proposal: .unspecified)
            }
        }
    }

    private struct Row { var items: [Int] = []; var xs: [CGFloat] = []; var width: CGFloat = 0; var height: CGFloat = 0; var y: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, _ width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + lineSpacing))
            }
            var row = rows[rows.count - 1]
            let x = row.items.isEmpty ? 0 : row.width + spacing
            row.items.append(i)
            row.xs.append(x)
            row.width = x + size.width
            row.height = max(row.height, size.height)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
