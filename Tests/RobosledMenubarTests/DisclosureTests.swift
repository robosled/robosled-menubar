import RobosledKit
import Foundation
import SwiftUI
import Testing
@testable import RobosledMenubar

@Suite struct DisclosureTests {
    // Mutation: a block starts open; red, for each block.
    @Test(arguments: [Disclosures.Block.outside, .docker])
    func closedUntilClicked(_ block: Disclosures.Block) {
        let d = Disclosures()
        #expect(!d[block].isOpen && d[block].state == "collapsed" && d[block].chevronDegrees == 0)
    }

    // Mutation: a click only opens (`if !isOpen { toggle }`); the second does not close, red.
    // Mutation: a click does nothing; red. Mutation: one block's click toggles the other; red.
    // Mutation: read out "collapsed" whatever the state; red.
    @Test(arguments: [Disclosures.Block.outside, .docker])
    func theBarTheLegendAndTheLineDriveOneState(_ block: Disclosures.Block) {
        var d = Disclosures()
        let opened = d.toggle(block)
        #expect(opened && d[block].isOpen && d[block].state == "expanded" && d[block].chevronDegrees == 90)
        #expect(!d[block == .outside ? .docker : .outside].isOpen)
        let reopened = d.toggle(block)
        #expect(!reopened && !d[block].isOpen)
        #expect(d == Disclosures())
    }

    // Mutation: open by a toggle; the second closes it, red.
    @Test func aFixtureOpensABlockHoweverOftenItAppears() {
        var d = Disclosures()
        for _ in 1...2 { d.open(.outside) }
        #expect(d[.outside].isOpen && !d[.docker].isOpen)
    }

    // What a click on the bar or the legend opens. Mutation: Docker's zones open outside; red.
    // Mutation: outside's open its block without a list to show; red. Mutation: compressed memory opens none; red.
    @Test func whichBlockAPartOpens() {
        let outside: [MemoryModel.Kind] = [.outside, .zone(docker: false, index: 0), .compressed], docker: [MemoryModel.Kind] = [.docker, .zone(docker: true, index: 0)]
        let none: [MemoryModel.Kind?] = [nil, .used, .reserved(short: false), .room, .reserve, .hold(color: 0), .holdReserved(color: 0)]
        for list in [true, false] {
            let m = MemoryModel(outsideList: list)
            #expect(outside.allSatisfy { m.block($0) == (list ? .outside : nil) } && docker.allSatisfy { m.block($0) == .docker } && none.allSatisfy { m.block($0) == nil })
        }
    }

    // Mutation: animate under Reduce Motion; red. Mutation: never animate; red.
    @Test func reduceMotionOpensAtOnce() {
        #expect(Disclosures.animation(reduceMotion: true) == nil && Disclosures.animation(reduceMotion: false) != nil)
    }

    // Mutation: drop the reset; red.
    @Test func closingThePopoverClosesBoth() {
        var d = Disclosures()
        d.toggle(.outside)
        d.toggle(.docker)
        d.popoverClosed()
        #expect(d == Disclosures())
    }
}

@Suite struct PaletteTests {
    // Mutation: give the jobs green, outside's third; red. Mutation: give them teal, cyan's twin; red.
    // Mutation: one colour for two zones; red. Mutation: a reason, chip or badge tone back to blue
    // (`case .cyan: .blue`); red. Mutation: the header's tight dot back to yellow; red.
    // Orange means memory is short or tight: no zone or job has it. Mutation: orange back among the
    // zones; red. Mutation: orange among the jobs; red.
    @MainActor @Test func noJobColourOrItsTwinColoursAnythingElse() {
        let twins: [Color: Color] = [.pink: .red, .red: .pink, .cyan: .teal, .teal: .cyan]
        let jobs = Set(Palette.jobColors + Palette.jobColors.compactMap { twins[$0] })
        let bar = Palette.zoneColors + [Palette.docker, Palette.robosled, Palette.compressed, Palette.free, .orange]
        // Red, pink's twin, is kept where it means danger: a reason, a badge, the header's dot; never on the bar.
        let tones = ReasonTone.allCases.map(toneColor) + [PopoverModel.Tone.calm, .tight, .critical, .unknown].map(HeaderView.dot)
        #expect(Palette.jobColors.count == 4 && Set(Palette.jobColors).count == 4)
        #expect(Palette.zoneColors.count == 5 && Set(Palette.zoneColors).count == 5 && Palette.zoneColors[Palette.otherIndex] == .gray)
        #expect(Palette.zoneColors.count == Zone.named + 1 && !(Palette.zoneColors + Palette.jobColors).contains(.orange))
        // Each zone of either block has the colour of its place. Mutation: one colour for every zone, or for Docker's; red.
        for docker in [false, true] { #expect(Palette.zoneColors.indices.map { Palette.fill(.zone(docker: docker, index: $0)) } == Palette.zoneColors) }
        // Closed, outside and Docker are two greys well apart, and apart from the reserve's and from
        // the grey of an open block's rest. Mutation: outside in Other's grey; red. Mutation: the
        // greys of 0.3.0's successor, systemGray and slate; red. Mutation: robosled's reserved part
        // in its use's colour, or a job's; red.
        #expect(Set([Palette.fill(.outside), Palette.fill(.docker), Palette.fill(.reserve), Palette.fill(.zone(docker: true, index: Palette.otherIndex))]).count == 4)
        func apart(_ a: UInt32, _ b: UInt32) -> Double {
            var sum = 0.0
            for shift: UInt32 in [16, 8, 0] {
                let d = Double(Int((a >> shift) & 0xFF) - Int((b >> shift) & 0xFF))
                sum += d * d
            }
            return sum.squareRoot()
        }
        #expect(apart(Palette.outsideHue.light, Palette.dockerHue.light) > 90)
        #expect(apart(Palette.outsideHue.dark, Palette.dockerHue.dark) > 90)
        #expect(Palette.fill(.reserved(short: false)) != Palette.fill(.used) && Palette.fill(.holdReserved(color: 0)) != Palette.fill(.hold(color: 0)))
        // Free memory and the reserve are light in the dark, so they read as room there; the
        // reserve is light in the light too. Mutation: the old dark green, or a dark grey reserve; red.
        func luminance(_ v: UInt32) -> Double {
            let (r, g, b): (Double, Double, Double) = (Double((v >> 16) & 0xFF), Double((v >> 8) & 0xFF), Double(v & 0xFF))
            return 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        #expect([Palette.freeHue, Palette.reserveHue].allSatisfy { luminance($0.dark) > 150 } && luminance(Palette.reserveHue.light) > 180 && Palette.freeHue != Palette.reserveHue)
        // Free memory in the light is seen against the popover: WCAG's 3:1 for non-text contrast,
        // against white and against a light grey popover. Mutation: the old pale green (1.2:1); red.
        func relative(_ v: UInt32) -> Double {
            let lin = { (c: UInt32) -> Double in let s = Double(c & 0xFF) / 255; return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(v >> 16) + 0.7152 * lin(v >> 8) + 0.0722 * lin(v)
        }
        let contrast = { (a: UInt32, b: UInt32) in (max(relative(a), relative(b)) + 0.05) / (min(relative(a), relative(b)) + 0.05) }
        #expect([0xFFFFFF, 0xECECEC].allSatisfy { contrast(Palette.freeHue.light, $0) >= 3 })
        #expect(jobs.isDisjoint(with: bar) && jobs.subtracting([.red]).isDisjoint(with: tones))
    }

    // Hatched is what robosled does not manage: outside, Docker and the custom reserve; robosled's
    // own parts and free memory are flat. Mutation: draw zones solid (drop `.zone` from the
    // hatched); red. Mutation: hatch a job's use; red. Mutation: draw compressed memory solid;
    // red. Mutation: hatch robosled's reserved part; red. Mutation: leave the reserve flat; red.
    @Test func hatchedIsWhatRobosledDoesNotManage() {
        let plain: [MemoryModel.Kind] = [.hold(color: 0), .holdReserved(color: 0), .used, .reserved(short: false), .reserved(short: true), .room]
        let hatched: [MemoryModel.Kind] = [.reserve, .outside, .zone(docker: false, index: 0), .zone(docker: true, index: 4), .docker, .compressed]
        #expect(plain.allSatisfy { !Palette.hatched($0) } && hatched.allSatisfy(Palette.hatched))
    }

    // The hatching is broad bands, each half the part's height wide, rising left to right with no
    // gap between the two tones, cut to the part, and in step from one part to the next.
    // Mutation: bands 1.5 pt wide; red. Mutation: no cut to the part; red. Mutation: falling
    // bands; red. Mutation: each part starts its bands afresh; red. Mutation: start the bands at
    // the part's left edge, losing the top-left one; red. Mutation: stop a band early, losing the
    // bottom-right one; red. Mutation: swap the two tones, or drop the lighter one; red.
    @Test func theHatchingIsBroadBandsCutToThePart() {
        let bands = Palette.bands(CGRect(x: 0, y: 0, width: 60, height: 14))
        #expect(CGRect(x: 0, y: 0, width: 60, height: 14).insetBy(dx: -0.01, dy: -0.01).contains(bands.boundingRect))
        let bottom = stride(from: 0.5, through: 27.5, by: 1).map { bands.contains(CGPoint(x: $0, y: 13.9)) }
        #expect(bottom == (0..<28).map { $0 % 14 < 7 })
        #expect(bands.contains(CGPoint(x: 6.5, y: 10.4)) && !bands.contains(CGPoint(x: 0.5, y: 10.4)))
        #expect(Palette.bands(CGRect(x: 75, y: 0, width: 30, height: 14)).contains(CGPoint(x: 84.5, y: 13.9)))
        #expect(bands.contains(CGPoint(x: 0.5, y: 0.5)) && bands.contains(CGPoint(x: 59.5, y: 13.9)))
        var sketch = Sketcher(), rect = CGRect(x: 0, y: 0, width: 60, height: 14)
        Palette.hatch(&sketch, rect, .cyan)
        guard case .fill(let base, let light) = sketch.items.first, case .fill(let deep, let dark) = sketch.items.last else { Issue.record("not two fills"); return }
        #expect(sketch.items.count == 2 && base == Path(rect) && light == .cyan.opacity(0.45) && deep == bands && dark == .cyan.opacity(0.65))
    }

    // Two parts side by side are parted by a 1 pt gap, cut from the wider of the two, so a part
    // under 2 pt still shows; none between two parts under 3 pt, nor where they do not touch.
    // Mutation: cut half from each; red. Mutation: always cut the left part; red. Mutation: part
    // two narrow parts; red. Mutation: part parts that do not touch; red. Mutation: keep the
    // empty parts, cutting both sides of one; red.
    @Test func neighboursArePartedWithoutLosingANarrowPart() {
        let r = { (x: CGFloat, w: CGFloat) in CGRect(x: x, y: 0, width: w, height: 4) }
        #expect(Palette.parted([r(0, 40), r(40, 1.5), r(41.5, 0), r(41.5, 58.5)]) == [r(0, 39), r(40, 1.5), r(41.5, 0), r(42.5, 57.5)])
        #expect(Palette.parted([r(0, 2), r(2, 2), r(10, 20)]) == [r(0, 2), r(2, 2), r(10, 20)])
        #expect(Palette.parted([r(0, 40), r(40, 0), r(40, 60)]) == [r(0, 40), r(40, 0), r(41, 59)])
    }

    // A wait's hatch is drawn only where no reason covers it, so the gap between them is clear.
    // Mutation: leave the wait whole; red. Mutation: drop the piece after the last reason; red.
    @Test func aWaitIsCutWhereItsReasonsAre() {
        let r = { (x: CGFloat, w: CGFloat) in CGRect(x: x, y: 0, width: w, height: 4) }
        #expect(Palette.minus(r(0, 100), [r(60, 10), r(20, 10)]) == [r(0, 20), r(30, 30), r(70, 30)])
        #expect(Palette.minus(r(0, 10), [r(0, 10)]).isEmpty)
    }

    // Overlapping and touching waits are one span, so that a wait's pieces and the reasons between
    // them are neighbours, which `parted` parts. Mutation: leave overlapping waits apart; red.
    // Mutation: end a span with the last wait to start; the long first one is cut short, red.
    @Test func overlappingWaitsAreOneSpan() {
        let spans = TimelineModel.merged([(50, 60), (0, 30), (10, 20), (30, 40), (55, 70)])
        #expect(spans.map(\.fromNS) == [0, 50] && spans.map(\.toNS) == [40, 70])
    }

    // The strip under the timeline draws those spans. Mutation: give it the rows' waits as they are; red.
    @MainActor @Test func theTimelinesStripHasTheSpans() async throws {
        let store = FakeRobosled().store()
        await store.readOnce()
        let model = try #require(store.timeline(range: .day, end: nil, label: nil)), waits = try #require(model.strip).waits
        #expect(model.rows.filter { $0.waitFromNS != nil }.count > waits.count && !waits.isEmpty)
        #expect(zip(waits, waits.dropFirst()).allSatisfy { $0.toNS < $1.fromNS })
    }

    // The bar's part under the pointer. Mutation: compare with `<=`; the edge is the left part's, red.
    @Test func thePartUnderThePointer() {
        let bar = [0.25, 0, 0.25, 0.5].map { MemoryModel.Segment(kind: .used, fraction: $0) }
        #expect([0, 0.2, 0.25, 0.4, 0.5, 0.99].map { MemorySection.index(at: $0, bar) } == [0, 0, 2, 2, 3, 3] && MemorySection.index(at: 1, bar) == nil)
    }

    // A closed block is one part of the bar in its own colour, named as its legend item; open, its
    // zones, the VM's rest among them in a kind of its own. Mutation: never merge; red. Mutation:
    // merge Docker's zones into outside's; red. Mutation: leave compressed memory apart; red.
    // Mutation: keep a zone's text; red. Mutation: leave the open VM's rest in Docker's kind, or
    // outside's open rest in outside's; red.
    @Test func aClosedBlockIsOnePart() {
        let parts: [(MemoryModel.Kind, Double, String)] = [(.zone(docker: false, index: 0), 0.2, "Safari"), (.compressed, 0.1, "compressed"),
            (.outside, 0.1, "outside 19.2 GiB"), (.zone(docker: true, index: 0), 0.05, "db"), (.docker, 0.05, "Docker 4.8 GiB"), (.used, 0.5, "robosled")]
        let bar = parts.map { MemoryModel.Segment(kind: $0.0, fraction: $0.1, hover: $0.2) }
        let closed = MemoryModel.collapsed(bar, outside: false, docker: false)
        #expect(closed.map(\.kind) == [.outside, .docker, .used])
        #expect(closed.map(\.hover) == ["outside 19.2 GiB", "Docker 4.8 GiB", "robosled"] && abs(closed[0].fraction - 0.4) < 1e-9)
        // What VoiceOver reads of the bar. Mutation: read the parts of size 0 too; red.
        #expect(MemoryModel.spoken(closed + [.init(kind: .room, fraction: 0, hover: "free")]) == "outside 19.2 GiB, Docker 4.8 GiB, robosled")
        #expect(MemoryModel.collapsed(bar, outside: true, docker: false).map(\.kind) == [.zone(docker: false, index: 0), .compressed, .zone(docker: false, index: Palette.otherIndex), .docker, .used])
        #expect(MemoryModel.collapsed(bar, outside: false, docker: true).map(\.kind) == [.outside, .zone(docker: true, index: 0), .zone(docker: true, index: Palette.otherIndex), .used])
    }
}

@Suite struct WindowBackgroundTests {
    // In 0.2.1 the bar's label had a `.regularMaterial` background, and while it showed, the menu
    // bar extra's whole window turned see-through. No view of the app draws on a material.
    // Mutation: put back `.background(.regularMaterial, …)` on the label, or `.background(.bar, …)`; red.
    @Test func noViewDrawsOnAMaterial() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/RobosledMenubar")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" })
        #expect(files.count > 10)
        let materials = ["ultraThinMaterial", "thinMaterial", "regularMaterial", "thickMaterial", "ultraThickMaterial", "Material.", "(.bar)", "(.bar,", "glassEffect", "NSVisualEffectView"]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for m in materials { #expect(!text.contains(m), "\(file.lastPathComponent) uses \(m)") }
        }
    }
}
