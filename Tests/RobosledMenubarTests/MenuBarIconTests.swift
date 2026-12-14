import AppKit
import RobosledKit
import Testing
@testable import RobosledMenubar

@MainActor @Suite struct MenuBarIconTests {
    private static let states: [IconState] = [.idle, .running(3), .waiting(running: 12, waiting: 2), .pressure, .unavailable]

    // The label says the full count, never capped. Mutation: keep the old wording
    // ("robosled: running"); red.
    @Test func wordsMatchTheBrand() {
        #expect(Self.states.map(MenuBarIcon.words) == [
            "Robosled: nothing running", "Robosled: 3 running", "Robosled: 12 running, 2 waiting",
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

    // Mutation: drop the cap; 7 bars, red.
    @Test func waitingBarsAtMostThree() {
        #expect(MenuBarIcon.bars(waiting: 7) == 3 && MenuBarIcon.bars(waiting: 3) == 3)
        #expect(MenuBarIcon.bars(waiting: 2) == 2 && MenuBarIcon.bars(waiting: 0) == 0)
    }

    // Mutation: keep the 18-point width; red.
    @Test func iconIsA22By18Template() {
        for state in Self.states {
            let image = MenuBarIcon.image(for: state)
            #expect(image.size == NSSize(width: 22, height: 18) && image.isTemplate, "\(state)")
        }
    }

    // State by shape: each state drawn at 2x differs from every other, idle and unavailable
    // included, and so do two running counts. Mutation: draw unavailable as idle; red.
    @Test func statesDifferByShape() throws {
        let drawn = try (Self.states + [.running(12)]).map { (state: $0, pixels: try Self.pixels($0)) }
        for (i, a) in drawn.enumerated() {
            #expect(a.pixels.contains { $0 != 0 }, "\(a.state) draws nothing")
            for b in drawn[(i + 1)...] {
                #expect(a.pixels != b.pixels, "\(a.state) and \(b.state) look the same")
            }
        }
    }

    /// The icon's alpha channel at 2x, 44 by 36 pixels.
    private static func pixels(_ state: IconState) throws -> [UInt8] {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 44, pixelsHigh: 36, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 44 * 4, bitsPerPixel: 32))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        MenuBarIcon.image(for: state).draw(in: NSRect(x: 0, y: 0, width: 44, height: 36))
        NSGraphicsContext.restoreGraphicsState()
        let data = try #require(rep.bitmapData)
        return (0..<(44 * 36)).map { data[$0 * 4 + 3] }
    }
}
