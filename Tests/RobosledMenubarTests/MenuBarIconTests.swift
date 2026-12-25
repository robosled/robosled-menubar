import AppKit
import RobosledKit
import Testing
@testable import RobosledMenubar

@MainActor @Suite struct MenuBarIconTests {
    /// Every state the brand draws, with the name of its reference.
    nonisolated private static let brand: [(name: String, state: IconState)] = [
        ("menu-idle", .idle), ("menu-3", .running(3)), ("menu-3-w1", .waiting(running: 3, waiting: 1)),
        ("menu-12-w2", .waiting(running: 12, waiting: 2)), ("menu-99", .running(99)), ("menu-12-w4", .waiting(running: 12, waiting: 4)),
        ("menu-0-w3", .waiting(running: 0, waiting: 3)), ("menu-pressure", .pressure), ("menu-off", .unavailable),
    ]
    private static let states = brand.map(\.state)

    // The label says the full count, never capped. Mutation: keep the old wording
    // ("robosled: running"); red.
    @Test func wordsMatchTheBrand() {
        #expect(Self.states.map(MenuBarIcon.words) == [
            "Robosled: nothing running on this Mac", "Robosled: 3 running", "Robosled: 3 running, 1 waiting", "Robosled: 12 running, 2 waiting",
            "Robosled: 99 running", "Robosled: 12 running, 4 waiting", "Robosled: nothing running on this Mac, 3 waiting",
            "Robosled: memory pressure", "Robosled: unavailable",
        ])
        #expect(MenuBarIcon.words(.running(150)) == "Robosled: 150 running")
        #expect(MenuBarIcon.image(for: .running(150)).accessibilityDescription == "Robosled: 150 running")
    }

    // Mutation: drop the cap; 150 is three digits, red.
    @Test func digitsCappedAt99() {
        #expect(MenuBarIcon.digits(150) == "99" && MenuBarIcon.digits(100) == "99")
        #expect(MenuBarIcon.digits(99) == "99" && MenuBarIcon.digits(12) == "12" && MenuBarIcon.digits(3) == "3")
    }

    // One digit is larger than two; two are as wide as the screen allows. Mutation: one size for
    // every count; red.
    @Test func oneDigitIsLargerThanTwo() {
        #expect(MenuBarIcon.points("3") == 11.5 && MenuBarIcon.points("12") == 9.6)
        #expect(MenuBarIcon.points(MenuBarIcon.digits(150)) == 9.6)
    }

    // One parcel per waiting command, four at most. Mutation: cap at two, as the bars were; red.
    @Test func parcelsAtMostFour() {
        #expect(MenuBarIcon.parcels(waiting: 7) == 4 && MenuBarIcon.parcels(waiting: 4) == 4 && MenuBarIcon.parcels(waiting: 3) == 3)
        #expect(MenuBarIcon.parcels(waiting: 1) == 1 && MenuBarIcon.parcels(waiting: 0) == 0 && MenuBarIcon.parcels(waiting: -1) == 0)
    }

    // As many parcels are drawn as counted, for a long queue too: the runs of rows down their
    // middle covered by more than half. Mutation: a cap of its own, above the number of places; red.
    @Test func asManyParcelsAreDrawnAsCounted() throws {
        for n in [0, 1, 3, 4, 9] {
            let column = try Self.pixels(.waiting(running: 0, waiting: n)).enumerated().filter { $0.offset % 44 == 40 }.map { $0.element > 57 }
            #expect(zip([false] + column, column).count { !$0 && $1 } == MenuBarIcon.parcels(waiting: n), "\(n)")
        }
    }

    // The parcels, right of the head, and the unavailable icon are at 45 %. Mutation: either at 35 % or 55 %; red.
    @Test func parcelsAndUnavailableAreAt45Percent() throws {
        let parcels = try Self.pixels(.waiting(running: 0, waiting: 4)).enumerated().filter { $0.offset % 44 >= 38 }.map(\.element)
        for alpha in [try #require(parcels.max()), try #require(Self.pixels(.unavailable).max())] {
            #expect(abs(Double(alpha) / 255 - 0.45) < 0.02, "\(alpha)")
        }
    }

    // Mutation: keep the 18-point width; red.
    @Test func iconIsA22By18Template() {
        for state in Self.states {
            let image = MenuBarIcon.image(for: state)
            #expect(image.size == NSSize(width: 22, height: 18) && image.isTemplate, "\(state)")
        }
    }

    // State by shape: each state drawn at 2x differs from every other, idle and unavailable
    // included, and so do two running counts and one parcel from two. Mutation: draw unavailable
    // as idle; red. Mutation: draw waiting with nothing running as idle (no parcels); red.
    @Test func statesDifferByShape() throws {
        let drawn = try (Self.states + [.running(12), .waiting(running: 12, waiting: 1)]).map { (state: $0, pixels: try Self.pixels($0)) }
        for (i, a) in drawn.enumerated() {
            #expect(a.pixels.contains { $0 != 0 }, "\(a.state) draws nothing")
            for b in drawn[(i + 1)...] {
                #expect(a.pixels != b.pixels, "\(a.state) and \(b.state) look the same")
            }
        }
    }

    // The geometry: each state at 2x against the brand's reference, rendered from its vector
    // masters at 32x and averaged down. No pixel may differ by more than a quarter of full alpha;
    // the port differs by an eighth at most. Mutations: the screen 0.5 pt lower; the count's
    // baseline 1 pt lower; the parcels 1 pt to the left; the antenna ball 0.5 pt to the right;
    // each red.
    @Test(arguments: brand) func eachStateMatchesTheBrand(_ name: String, _ state: IconState) throws {
        let url = try #require(Bundle.module.url(forResource: name + "@2x", withExtension: "png", subdirectory: "Fixtures/icon"))
        let reference = try #require(NSImage(contentsOf: url))
        let want = try Self.pixels { reference.draw(in: NSRect(x: 0, y: 0, width: 44, height: 36)) }
        let got = try Self.pixels(state)
        let off = zip(want, got).enumerated().filter { abs(Int($0.element.0) - Int($0.element.1)) > 64 }.map { "(\($0.offset % 44), \($0.offset / 44))" }
        #expect(off.isEmpty, "\(name): \(off.count) pixels differ by more than 25 %: \(off.prefix(8).joined(separator: " "))")
    }

    /// The icon's alpha channel at 2x, 44 by 36 pixels.
    private static func pixels(_ state: IconState) throws -> [UInt8] {
        try pixels { MenuBarIcon.image(for: state).draw(in: NSRect(x: 0, y: 0, width: 44, height: 36)) }
    }

    /// The alpha channel of what `draw` draws into 44 by 36 pixels.
    private static func pixels(_ draw: () -> Void) throws -> [UInt8] {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 44, pixelsHigh: 36, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 44 * 4, bitsPerPixel: 32))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let data = try #require(rep.bitmapData)
        return (0..<(44 * 36)).map { data[$0 * 4 + 3] }
    }
}
