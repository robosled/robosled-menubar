import RobosledKit
import Foundation
import Synchronization
import Testing
@testable import RobosledMenubar

/// A shuntman and three hosts, all made up: `pc-host` is PC, `air-host` AIR; This Mac is PRO.
private final class FakePool: Sendable {
    let calls = Mutex<[[String]]>([])
    /// The machines as shuntman lists them, `-` before one not available; nil for no shuntman.
    let machines = Mutex<String?>("PC AIR PRO")
    let refusal = Mutex<RunResult?>(nil)
    let clock = TestClock(Date(timeIntervalSince1970: 1_798_156_377))

    @MainActor func store() async -> Store {
        let runner = Runner { exe, args, _, _ in
            if exe.lastPathComponent == "shuntman" {
                self.calls.withLock { $0.append(args) }
                if args[0] == "order" { return self.refusal.withLock { $0 } ?? RunResult(exitCode: 0) }
                guard let m = self.machines.withLock({ $0 })?.split(separator: " ") else { return RunResult(exitCode: nil) }
                let names = m.map { "\"\($0.drop { $0 == "-" })\"" }
                let list = zip(m, names).map { #"{"machine":\#($1),"available":\#(!$0.hasPrefix("-"))}"# }.joined(separator: ",")
                return RunResult(exitCode: 1, stdout: Data(#"{"machine":"pro","order":{"set_ms":1,"machines":[\#(names.joined(separator: ","))]},"machines":[\#(list)]}"#.utf8))
            }
            let host = args.dropLast().last ?? "", name = host.prefix { $0 != "-" }.uppercased()
            if host == "old-host" || self.machines.withLock({ $0 })?.contains("-" + name) == true { return RunResult(exitCode: 255, stderr: Data("Connection refused".utf8)) }
            var raw = try! JSONSerialization.jsonObject(with: Data(contentsOf: FakeRobosled.fixtures.appending(path: "status-idle.json"))) as! [String: Any]
            raw["machine"] = name
            return RunResult(exitCode: 0, stdout: try! JSONSerialization.data(withJSONObject: raw))
        }
        var feed = Feed(find: { _ in nil }, runner: runner, clock: { self.clock.now })
        feed.shuntman = URL(filePath: "/fake/shuntman")
        let store = Store(feed: feed)
        store.hostNames = ["old-host", "air-host", "pc-host"]
        await store.hostReader.readAll()
        await store.poolReader.read()
        return store
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct OrderTests {
    // The PC sleeps after its name was read: it is found by the name remembered.
    // Mutation: forget the name with a failed read; the PC is a second row, red. Mutation: judge by `ssh`; red. Mutation: no row for LAB, not in Settings; red.
    @Test func awakeFirstThenTheRest() async throws {
        let fake = FakePool(), store = await fake.store()
        #expect(store.machineRows.awake.map(\.id) == ["pc-host", "air-host", "This Mac"] && store.machineRows.rest.map(\.id) == ["old-host"])
        fake.machines.withLock { $0 = "-PC LAB AIR" }
        await store.hostReader.readAll()
        await store.poolReader.read()
        let rows = store.machineRows
        #expect(rows.awake.map(\.id) == ["pool LAB", "air-host"] && rows.rest.map(\.id) == ["pc-host", "This Mac", "old-host"])
        #expect(rows.rest.map(\.line).first == "asleep or off · returns to place 1" && rows.awake[0].line == "not in Settings")
        #expect(rows.rest.map(\.tag) == [nil, "no CI pool here", nil])
    }

    // Mutation: keep the last pool when shuntman stops answering; the rows can still be dragged, red.
    @Test func withoutShuntmanTheListIsAsToday() async {
        let fake = FakePool(), store = await fake.store()
        fake.machines.withLock { $0 = nil }
        await store.poolReader.read()
        #expect(store.machineRows.awake.map(\.id) == ["This Mac", "old-host", "air-host", "pc-host"] && store.poolReader.shown == nil)
    }

    // One `order` a drop, then a fresh read. The pool takes up to 15 s to see it: the rows stay as
    // dropped until it does, 20 s at most. Mutation: show the read after the drop as it is; the row
    // jumps back, red. Mutation: never give up; red. Mutation: no read after it; red.
    @Test func aDropIsOneCallAndStays() async throws {
        let fake = FakePool(), store = await fake.store()
        fake.calls.withLock { $0 = [] }
        await store.poolReader.store(["PRO", "PC", "AIR"])?.value
        #expect(fake.calls.withLock { $0 } == [["order", "PRO", "PC", "AIR"], ["status", "--json"]])
        #expect(store.machineRows.awake.map(\.id) == ["This Mac", "pc-host", "air-host"])
        fake.clock.advance(21)
        await store.poolReader.read()
        #expect(store.machineRows.awake.map(\.id) == ["pc-host", "air-host", "This Mac"])
    }

    // Mutation: keep the rows as dropped after a refusal; red. Mutation: say nothing; red. Mutation:
    // keep the line until the next drop; it is there after 11 s, red.
    @Test(arguments: [(RunResult(exitCode: 1, stderr: Data("shuntman: cannot write order.json\n".utf8)), "shuntman: cannot write order.json"),
                      (RunResult(exitCode: 143, timedOut: true), "shuntman did not answer in time; it may have stored the order")])
    func aRefusedDropGoesBack(end: RunResult, why: String) async {
        let fake = FakePool(), store = await fake.store()
        fake.refusal.withLock { $0 = end }
        await store.poolReader.store(["PRO", "PC", "AIR"])?.value
        #expect(store.machineRows.awake.map(\.id) == ["pc-host", "air-host", "This Mac"] && store.poolReader.failure?.text == why)
        fake.clock.advance(11)
        await store.poolReader.read()
        #expect(store.poolReader.failure == nil)
    }

    // The Pro is lifted over the Air, then over the PC too, and past the top: the row follows the
    // pointer inside the awake rows, the others make place, and one order is stored, once.
    // Mutation: let it follow past the line; red. Mutation: move no other row; red. Mutation: store
    // at a drop where it was, or after Esc; a second order, red.
    @Test func aRowIsLiftedAndTheOthersMakePlace() async throws {
        let fake = FakePool(), store = await fake.store()
        fake.calls.withLock { $0 = [] }
        let shifts = { (y: CGFloat) in
            store.dragMachine("PRO", by: y, height: 37)
            return (0..<3).map { store.machineDrag?.shift($0) }
        }
        #expect(shifts(-10) == [0, 0, -10] && shifts(-30) == [0, 37, -30] && shifts(200) == [0, 0, 0])
        #expect(store.endMachineDrag() == nil && store.machineDrag == nil)
        #expect(shifts(-70) == [37, 37, -70])
        store.machineDrag?.cancelled = true
        #expect(shifts(-70) == [0, 0, 0] && store.endMachineDrag() == nil && fake.calls.withLock { $0 }.isEmpty)
        #expect(shifts(-500) == [37, 37, -74])
        await store.endMachineDrag()?.value
        #expect(fake.calls.withLock { $0 } == [["order", "PRO", "PC", "AIR"], ["status", "--json"]])
        store.dragMachine("PRO", by: 74, height: 37)
        store.setVisible(.popover, false)
        #expect(store.machineDrag == nil)
    }

    // † A reading in the middle of a drag moves nothing: the drop is where the person saw it, with the
    // machine that fell asleep meanwhile. Mutation: draw, or store from, the new reading; red.
    @Test func aReadingDuringADragMovesNothing() async throws {
        let fake = FakePool(), store = await fake.store()
        store.dragMachine("PRO", by: -37, height: 37)
        fake.machines.withLock { $0 = "-PC AIR PRO" }
        await store.poolReader.read()
        #expect(store.machineRows.awake.map(\.name) == ["PC", "AIR", "PRO"])
        await store.endMachineDrag()?.value
        #expect(fake.calls.withLock { $0 }.contains(["order", "PC", "PRO", "AIR"]))
        #expect(store.machineRows.awake.map(\.name) == ["PRO", "AIR"] && store.machineRows.rest.first?.line == "asleep or off · returns to place 1")
    }
}
