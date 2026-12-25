import Foundation
import Testing
@testable import RobosledKit

/// `shuntman status --json` with these machines, ranked, `-` before one not available.
private func pool(_ machines: String, order: String? = nil) -> Pool? {
    let list = machines.split(separator: " ").map { m in
        #"{"machine":"\#(m.drop { $0 == "-" })","arch":"arm64","available":\#(!m.hasPrefix("-")),"free":0,"seen_unix":0}"#
    }
    let order = order.map { o in #"{"set_ms":1798156377000,"machines":[\#(o.split(separator: " ").map { "\"\($0)\"" }.joined(separator: ","))]}"# } ?? "null"
    return Pool(Data(#"{"machine":"pro","slots":2,"order":\#(order),"machines":[\#(list.joined(separator: ","))]}"#.utf8))
}

@Suite struct PoolTests {
    // Mutation: keep the lower-case `machine`; This Mac is never found, red. Mutation: take any name
    // or a repeated one; it would reach shuntman's command line, red.
    @Test func whatShuntmanSays() throws {
        let p = try #require(pool("PC -AIR PRO PRO --all A.B ABCDEFGHIJKLM", order: "PC AIR --clear"))
        #expect(p.here == "PRO" && p.awake == ["PC", "PRO"] && p.machines.map(\.name) == ["PC", "AIR", "PRO"] && p.order == ["PC", "AIR"])
    }

    // Shuntman could read no repository: the order is still in force, and nothing is known of its
    // machines. Mutation: take an empty `machines` for no pool; red. Mutation: call them asleep; red.
    @Test func anOrderAlone() {
        let p = pool("", order: "PC AIR")
        #expect(p?.awake == [] && p?.machines.map(\.name) == ["PC", "AIR"] && p?.asleep("AIR") == nil && p?.unlisted("AIR") == 2)
    }

    // An older shuntman, one without its token, and one before its first read know no pool.
    // Mutation: take a missing `machines` as none; every machine has "no CI pool here", red.
    @Test(arguments: ["", "{}", #"{"machine":"pro","slots":2,"redacted":true}"#, #"{"machine":"pro","order":null,"machines":[]}"#])
    func noPool(json: String) { #expect(Pool(Data(json.utf8)) == nil) }

    // † The Pro dropped above the Air while the PC sleeps: the list as shown, so the PC goes last.
    // Mutation: put the sleeping ones back at their old numbers; red. Mutation: leave them out; red.
    @Test(arguments: [("PRO", 0, "PRO AIR PC"), ("AIR", 2, "PRO AIR PC"), ("AIR", 0, nil), ("AIR", 1, nil), ("PRO", 3, nil), ("AIR", -1, nil), ("PC", 0, nil)])
    func aDrop(name: String, gap: Int, stored: String?) throws {
        let p = try #require(pool("-PC AIR PRO", order: "PC AIR PRO"))
        #expect(p.stored(moving: name, to: gap)?.joined(separator: " ") == stored)
    }

    // † shuntman could not read a repository for a minute: a machine of the order is missing from
    // `machines`. It keeps its place, as a sleeping one does. Mutation: rank `machines` alone; red.
    @Test func aMachineOfTheOrderIsNeverLost() throws {
        let p = try #require(pool("AIR PRO LAB", order: "PC AIR PRO PC"))
        #expect(p.asleep("PC") == nil && p.unlisted("PC") == 1 && p.unlisted("AIR") == nil && p.awake == ["AIR", "PRO", "LAB"])
        #expect(p.stored(moving: "PRO", to: 0) == ["PRO", "AIR", "LAB", "PC"])
        #expect(p.showing(["PRO", "AIR", "LAB", "PC"]).unlisted("PC") == 4)
    }

    // Mutation: count from 0; red. Mutation: say a place with no order in force; red. Mutation: rank
    // by the pool's own order while another is asked; "place 1" after the drop, red. Mutation: call
    // this Mac, in use, asleep; red.
    @Test func whereASleepingMachineReturns() throws {
        let p = try #require(pool("-PC AIR PRO", order: "PC AIR PRO"))
        #expect(p.asleep("PC") == "asleep or off · returns to place 1" && p.asleep("AIR") == nil)
        #expect(p.showing(["PRO", "AIR", "PC"]).asleep("PC") == "asleep or off · returns to place 3" && p.showing(["PRO", "AIR", "PC"]).awake == ["PRO", "AIR"])
        #expect(pool("AIR -PC")?.asleep("PC") == "asleep or off")
        #expect(pool("-PRO AIR", order: "PRO AIR")?.asleep("PRO") == "no sign of its CI pool · returns to place 1")
    }

    // Mutation: take any text as the name; red.
    @Test(arguments: [("AIR", "AIR"), ("air", nil), ("--clear", nil), ("", nil), (nil, nil), (7, nil)] as [((any Sendable)?, String?)])
    func aMachinesName(raw: (any Sendable)?, name: String?) throws {
        #expect(try StatusDocument.decode(Fixture.data("status-v2-busy.json") { $0["machine"] = raw }).machine == name)
    }
}
