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

    @MainActor func store(suite: String? = nil) async -> Store {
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
        (feed.shuntman, feed.suite, feed.keepsChoices) = (URL(filePath: "/fake/shuntman"), suite, suite != nil)
        let store = Store(feed: feed)
        store.hostNames = ["old-host", "air-host", "pc-host"]
        await store.hostReader.readAll()
        await store.poolReader.read()
        return store
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct OrderTests {
    // The PC sleeps after its name was read: it is found by the name remembered, also by the app's
    // next run. Mutation: forget the name with a failed read, or keep it in memory alone; the PC is
    // a second row, red. Mutation: judge by `ssh`; red. Mutation: no row for LAB, not in Settings; red.
    @Test func awakeFirstThenTheRest() async throws {
        let fake = FakePool(), suite = "robosled-test-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let first = await fake.store(suite: suite)
        #expect(first.machineRows.awake.map(\.id) == ["pc-host", "air-host", "This Mac"] && first.machineRows.rest.map(\.id) == ["old-host"])
        fake.machines.withLock { $0 = "-PC LAB AIR" }
        let store = await fake.store(suite: suite)
        let rows = store.machineRows
        #expect(rows.awake.map(\.id) == ["LAB", "air-host"] && rows.rest.map(\.id) == ["pc-host", "This Mac", "old-host"])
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
        await store.poolReader.store(["PRO", "PC", "AIR"])
        #expect(fake.calls.withLock { $0 } == [["order", "PRO", "PC", "AIR"], ["status", "--json"]])
        #expect(store.machineRows.awake.map(\.id) == ["This Mac", "pc-host", "air-host"])
        fake.clock.advance(21)
        await store.poolReader.read()
        #expect(store.machineRows.awake.map(\.id) == ["pc-host", "air-host", "This Mac"])
    }

    // Mutation: keep the rows as dropped after a refusal; red. Mutation: say nothing; red.
    @Test(arguments: [(RunResult(exitCode: 1, stderr: Data("shuntman: cannot write order.json\n".utf8)), "shuntman: cannot write order.json"),
                      (RunResult(exitCode: 143, timedOut: true), "shuntman did not answer in time; it may have stored the order")])
    func aRefusedDropGoesBack(end: RunResult, why: String) async {
        let fake = FakePool(), store = await fake.store()
        fake.refusal.withLock { $0 = end }
        await store.poolReader.store(["PRO", "PC", "AIR"])
        #expect(store.machineRows.awake.map(\.id) == ["pc-host", "air-host", "This Mac"] && store.poolReader.failure == why)
    }
}
