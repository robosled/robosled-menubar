import AppKit
import RobosledKit
import SwiftUI

/// Apple's system colours, split: the jobs' own, and the rest's, so no job's colour is ever seen on
/// anything else. A job's reserve beyond use is a paler tone of its colour.
enum Palette {
    /// The jobs' colours, solid, each label's in turn (`LabelColors`). Neither these nor their near
    /// twins (red for pink, teal for cyan) colour anything else.
    static let jobColors: [Color] = [.blue, .purple, .pink, .yellow]
    /// robosled's use; what its jobs reserve is `reserved`.
    static let robosled = Color.indigo
    /// Every zone's, hatched: outside's `Zone.named` largest, then Other's grey; Docker's take the
    /// same, in the same order, as the two blocks sit apart on the bar. Orange means memory is short
    /// or tight; no app, zone or job uses it.
    static let zoneColors: [Color] = [.cyan, .mint, .green, .brown, .gray]
    static let otherIndex = 4
    /// The containers on Docker's own bar; the VM itself is Other's grey there and on the main bar.
    static let docker = Color.teal
    /// Outside's and Docker's closed parts on the main bar: a neutral grey and a steel blue-grey,
    /// well apart, and apart from the reserve's grey and Other's, which an open block's rest takes.
    static let outsideHue = Hue(0x5C5C61, 0x737378), dockerHue = Hue(0x6A93C8, 0x4F86D6)
    static let (outsideClosed, dockerClosed) = (outsideHue.color, dockerHue.color)
    /// What robosled's jobs reserve beyond their use: a lighter indigo than its use.
    static let reserved = Hue(0xA9A7EE, 0x9C9AF0).color
    /// Outside robosled in the timeline's chart.
    static let outside = Color.secondary.opacity(0.55)
    /// The compressor's RAM: a grey darker than Other's in the light, lighter in the dark.
    static let compressed = Hue(0x48484A, 0xD1D1D6).color
    /// Free for robosled: a green apart from the reserve's grey and the empty track; in the light a
    /// deep one, at least 3:1 against the popover, as a pale green there is barely seen.
    static let free = freeHue.color
    /// Free memory and the reserve, the room on the bar: light in the dark, as the reserve is in the light.
    static let freeHue = Hue(0x2A8F43, 0xA9D3B0), reserveHue = Hue(0xB8B8BE, 0xC4C4CA)
    static let reserve = reserveHue.color

    static func label(_ index: Int) -> Color { jobColors[index % jobColors.count] }

    static func fill(_ kind: MemoryModel.Kind) -> Color {
        switch kind {
        case .hold(let c): label(c)
        case .holdReserved(let c): label(c).opacity(0.5)
        case .outside: outsideClosed
        case .docker: dockerClosed
        case .zone(_, let i): zoneColors[i % zoneColors.count]
        case .compressed: compressed
        case .used: robosled
        case .reserved(let short): short ? .orange : reserved
        case .room: free
        case .reserve: reserve
        }
    }

    /// A bar part or swatch of this kind, hatched or plain.
    static func draw(_ sketch: inout Sketcher, _ rect: CGRect, _ kind: MemoryModel.Kind) {
        if hatched(kind) { hatch(&sketch, rect, fill(kind)) } else { sketch.fill(Path(rect), with: fill(kind)) }
    }

    /// Hatched is what robosled does not manage: outside, Docker and the custom reserve; its own
    /// parts and free memory are flat.
    static func hatched(_ kind: MemoryModel.Kind) -> Bool {
        switch kind {
        case .hold, .holdReserved, .used, .reserved, .room: false
        case .reserve, .outside, .zone, .docker, .compressed: true
        }
    }

    /// The one hatching: broad bands rising left to right, each half the part's height wide, in two
    /// close tones of the colour with no gap between them, cut to the part.
    static func hatch(_ sketch: inout Sketcher, _ rect: CGRect, _ color: Color) {
        guard rect.width > 0, rect.height > 0 else { return }
        sketch.fill(Path(rect), with: color.opacity(0.45))
        sketch.fill(bands(rect), with: color.opacity(0.65))
    }

    /// The deeper tone's bands in `rect`, counted from the drawing's left edge, so that parts of one
    /// bar at one height continue each other's bands.
    static func bands(_ rect: CGRect) -> Path {
        let h = rect.height
        var bands = Path()
        var x = ((rect.minX - h) / h).rounded(.down) * h
        while x < rect.maxX {
            bands.addLines([CGPoint(x: x, y: rect.maxY), CGPoint(x: x + h / 2, y: rect.maxY),
                            CGPoint(x: x + h / 2 + h, y: rect.minY), CGPoint(x: x + h, y: rect.minY)])
            bands.closeSubpath()
            x += h
        }
        return bands.intersection(Path(rect))
    }

    /// `r` less what `cuts` cover, left to right.
    static func minus(_ r: CGRect, _ cuts: [CGRect]) -> [CGRect] {
        var (x, out) = (r.minX, [CGRect]())
        for c in cuts.sorted(by: { $0.minX < $1.minX }) where c.maxX > x && c.minX < r.maxX {
            if c.minX > x { out.append(CGRect(x: x, y: r.minY, width: c.minX - x, height: r.height)) }
            x = max(x, c.maxX)
        }
        return x < r.maxX ? out + [CGRect(x: x, y: r.minY, width: r.maxX - x, height: r.height)] : out
    }

    /// Parts of `widths` laid left to right across `size`, parted as `parted` parts them.
    static func bar(_ widths: [CGFloat], _ size: CGSize) -> [CGRect] {
        var x: CGFloat = 0
        return parted(widths.map { w in
            defer { x += w }
            return CGRect(x: x, y: 0, width: w, height: size.height)
        })
    }

    /// The parts with a 1 pt gap where two touch, cut from the wider of the two so that a part under
    /// 2 pt still shows; none between two parts under 3 pt.
    static func parted(_ parts: [CGRect]) -> [CGRect] {
        var out = parts
        let shown = parts.indices.filter { parts[$0].width > 0 }
        for (i, j) in zip(shown, shown.dropFirst()) where abs(parts[i].maxX - parts[j].minX) < 0.5 && max(parts[i].width, parts[j].width) >= 3 {
            if parts[i].width >= parts[j].width { out[i].size.width -= 1 } else { (out[j].origin.x, out[j].size.width) = (out[j].minX + 1, out[j].width - 1) }
        }
        return out
    }
}

/// A legend item's or a row's 8 pt square, drawn as its part of a bar is; empty, it keeps the room.
struct Swatch: View {
    let draw: (inout Sketcher, CGRect) -> Void

    init(draw: @escaping (inout Sketcher, CGRect) -> Void) { self.draw = draw }
    init(_ kind: MemoryModel.Kind?) { draw = { c, r in if let kind { Palette.draw(&c, r, kind) } } }

    var body: some View {
        Sketch { context, size in draw(&context, CGRect(origin: .zero, size: size)) }
            .frame(width: 8, height: 8).clipShape(RoundedRectangle(cornerRadius: 2)).accessibilityHidden(true)
    }
}

/// A reason's colour, always beside its name in the legend: the tone of its row of `Words.reasons`;
/// grey for a code this app does not know.
func reasonColor(_ key: String) -> Color { toneColor(Words.reasonTone(key)) }

/// A tone of a reason, a chip or a badge, as a system colour.
func toneColor(_ tone: ReasonTone?) -> Color {
    switch tone {
    case .orange: .orange
    case .cyan: .cyan
    case .gray: .gray
    case .red: .red
    case .mint: .mint
    case .green: .green
    case .brown: .brown
    case nil: .gray
    }
}
