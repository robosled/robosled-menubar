import Foundation
import RobosledKit
import Testing
@testable import RobosledMenubar

/// The runs this Mac sent to another machine, among the running ones.
@MainActor @Suite(.timeLimit(.minutes(1))) struct SentRunTests {
    private let id = "01794508102851040000-0000092760-000004"

    private func store(_ sent: [[String: Any]]) async -> (FakeRobosled, Store) {
        let fake = FakeRobosled()
        fake.edit { $0["sent"] = sent.map { ["label": "web-app:test", "host": "air", "since_ns": 5].merging($0) { $1 } } }
        let store = fake.store()
        await store.readOnce()
        return (fake, store)
    }

    // Mutation: offer Cancel without an id; red. Mutation: "on" for one that asks; red.
    @Test func aRowSaysWhereItsRunIs() async {
        let (_, store) = await store([["id": id], ["id": id, "asking": true, "host": "air, home\u{202E}pc"], [:]])
        let rows = store.live?.sent ?? []
        #expect(rows.map(\.place) == ["on air", "asking air, home\\u{202E}pc", "on air"])
        #expect(rows.map(\.menu) == [[.cancelRun], [.cancel], []] && rows[0].command == "test" && rows[0].repo == "web-app")
        #expect(store.live?.running.count == 3)
        #expect(await self.store([]).1.live?.sent.isEmpty == true)
    }

    // Asked first; then the row says so until the run is gone. Mutation: cancel without asking; red.
    // Mutation: keep the request once the run is gone, or drop it at the next reading; red.
    @Test func cancelAsksThenWaitsForTheEnd() async throws {
        let (fake, store) = await store([["id": id]])
        let run = try #require(store.document?.sent.first)
        var asked: [String] = []
        store.ask = { asked.append($0.title); return false }
        await store.askToCancel(run)
        #expect(fake.calls.isEmpty && asked == ["End web-app:test on air?"] && store.cancelling.isEmpty)
        store.ask = { _ in true }
        await store.askToCancel(run)
        #expect(fake.calls == [["cancel", id]])
        await store.readOnce()
        #expect(store.live?.sent.map(\.state) == ["Cancel requested"] && store.live?.sent.first?.menu.isEmpty == true)
        fake.edit { $0["sent"] = [Any]() }
        await store.readOnce()
        #expect(store.live?.sent.isEmpty == true && store.cancelling.isEmpty)
    }

    // Mutation: keep the request after a refusal; "Cancel requested" stays, red.
    @Test func aRefusedCancelIsSaid() async throws {
        let (fake, store) = await store([["id": id, "asking": true]])
        fake.answer("cancel", 75, stderr: "robosled: no such ticket is waiting\n")
        store.ask = { $0.title == "Withdraw the request for web-app:test?" }
        await store.askToCancel(try #require(store.document?.sent.first))
        #expect(store.live?.sent.first?.state == nil && store.live?.failure == "robosled: no such ticket is waiting")
    }

    // Beside a sent run under Running. Mutation: "No job runs now." whatever was sent; red.
    @Test func theWatchLineSpeaksOfThisMachine() async {
        let fake = FakeRobosled("idle")
        let store = fake.store()
        await store.readOnce()
        #expect(store.live?.watch.text == "No job runs now.")
        fake.edit { $0["sent"] = [["label": "a:b", "host": "air", "since_ns": 5]] }
        await store.readOnce()
        #expect(store.live?.watch.text == "No job runs on this machine now.")
    }

    // Mutation: offer Cancel on another machine's own sent run; its click would cancel here, red.
    @Test func anotherMachinesRunHasNoCancel() async throws {
        let rig = try Rig()
        try rig.edit { $0["sent"] = [["id": id, "label": "a:b", "host": "air", "since_ns": 5]] }
        let store = rig.store()
        await store.hostReader.readAll()
        guard case .live(let live) = store.popover(host: "test-host").body else { Issue.record("no document"); return }
        #expect(live.sent.map(\.place) == ["on air"] && live.sent[0].menu.isEmpty)
    }
}
