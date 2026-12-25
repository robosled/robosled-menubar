import Foundation
import RobosledKit
import Testing
@testable import RobosledMenubar

/// The runs this Mac sent to another machine, and those that look for one.
@MainActor @Suite(.timeLimit(.minutes(1))) struct SentRunTests {
    private let id = "01794508102851040000-0000092760-000004"

    private func store(_ sent: [[String: Any]]) async -> (FakeRobosled, Store) {
        let fake = FakeRobosled()
        fake.edit { $0["sent"] = sent.map { ["label": "web-app:test", "host": "air", "since_ns": 5].merging($0) { $1 } } }
        let store = fake.store()
        await store.readOnce()
        return (fake, store)
    }

    // Mutation: offer Cancel without an id; red. Mutation: list one that asks with those sent; red.
    @Test func aRowSaysWhereItsRunIs() async throws {
        let (_, store) = await store([["id": id], ["id": id, "asking": true, "host": "air, home\u{202E}pc"], [:]])
        let live = try #require(store.live)
        #expect(live.away.map(\.place) == ["air", "air"] && live.asking.map(\.place) == ["looking for a machine: air, home\\u{202E}pc"])
        #expect(live.away.map(\.menu) == [[.cancelRun], []] && live.asking.map(\.menu) == [[.cancel]])
        #expect(live.away[0].command == "test" && live.away[0].repo == "web-app" && live.running.count == 3)
        #expect(await self.store([]).1.live.map { $0.away.isEmpty && $0.asking.isEmpty } == true)
    }

    // Asked first; then the row says so until the run is gone. Mutation: cancel without asking; red.
    // Mutation: keep the request once the run is gone, or drop it at the next reading; red.
    @Test func cancelAsksThenWaitsForTheEnd() async throws {
        let (fake, store) = await store([["id": id]])
        let run = try #require(store.document?.sent.first)
        var asked: [String] = []
        store.ask = { asked.append($0.title); return false }
        await store.askToCancel(run)
        #expect(fake.calls.isEmpty && asked == ["End web-app:test on the machine air?"] && store.cancelling.isEmpty)
        store.ask = { _ in true }
        await store.askToCancel(run)
        #expect(fake.calls == [["cancel", id]])
        await store.readOnce()
        #expect(store.live?.away.map(\.state) == ["Cancel requested"] && store.live?.away.first?.menu.isEmpty == true)
        fake.edit { $0["sent"] = [Any]() }
        await store.readOnce()
        #expect(store.live?.away.isEmpty == true && store.cancelling.isEmpty)
    }

    // A cancel that got lost, as when a machine takes the run at that moment: the same id, still there.
    // Mutation: no end to the wait; no Cancel, red. Mutation: offer it at once; red.
    @Test func aLostCancelIsOfferedAgain() async throws {
        let (fake, store) = await store([["id": id, "asking": true]])
        store.ask = { _ in true }
        await store.askToCancel(try #require(store.document?.sent.first))
        fake.edit { $0["sent"] = [["id": id, "label": "a:b", "host": "air", "since_ns": 6]] }
        fake.advance(19)
        await store.readOnce()
        #expect(store.live?.away.first?.menu == [] && store.live?.away.first?.state == "Cancel requested")
        fake.advance(1)
        await store.readOnce()
        #expect(store.live?.away.first?.menu == [.cancelRun] && store.live?.away.first?.state == nil)
    }

    // The header, the icon and the watchdog's line of a Mac with nothing of its own.
    // Mutation: "Idle", or "No job runs now.", whatever was sent; red. Mutation: count one that runs elsewhere, or leave out one that asks; red.
    @Test func headerAndIconSpeakOfThisMac() async {
        let fake = FakeRobosled("idle")
        let sent: [String: Any] = ["label": "a:b", "host": "air", "since_ns": 5]
        fake.edit { raw in
            raw["watch"] = (raw["watch"] as! [String: Any]).merging(["level": ""]) { $1 }
            raw["sent"] = [sent]
        }
        let store = fake.store()
        await store.readOnce()
        #expect(store.live?.watch.text == "No job runs on this machine now.")
        #expect(store.popover.level == "No job on this machine" && store.icon == .idle && MenuBarIcon.words(.idle) == "Robosled: nothing running on this Mac")
        fake.edit { $0["sent"] = [sent, sent.merging(["asking": true]) { $1 }] }
        await store.readOnce()
        #expect(store.icon == .waiting(running: 0, waiting: 1))
    }

    // Beside three waiting jobs, one run elsewhere and one that looks for a machine: the icon, the
    // Waiting heading's rows and This Mac under Machines count four.
    // Mutation: leave the one that asks out of the count, or put the one elsewhere in; red.
    @Test func everyPlaceCountsTheSameWaiting() async throws {
        let (_, store) = await store([[:], ["asking": true]])
        store.hostNames = ["test-host"] // Machines has rows beside another one only
        let live = try #require(store.live)
        #expect(store.icon == .waiting(running: 3, waiting: 4) && live.waiting.count + live.asking.count == 4)
        #expect(store.miniatures.first?.mini.line.hasPrefix("3 running · 4 waiting · ") == true)
    }

    // Mutation: keep the request after a refusal; "Cancel requested" stays, red. Mutation: say it
    // under the lists alone; the popover is closed then, red.
    @Test func aRefusedCancelIsSaid() async throws {
        let (fake, store) = await store([["id": id, "asking": true]])
        fake.answer("cancel", 75, stderr: "robosled: no such ticket is waiting\n")
        store.ask = { $0.title == "Withdraw the request for web-app:test?" }
        var told: [String] = []
        store.tell = { told.append($0) }
        await store.askToCancel(try #require(store.document?.sent.first))
        #expect(told == ["test was not cancelled. robosled: no such ticket is waiting"])
        #expect(store.live?.asking.first?.state == nil && store.live?.failure == "robosled: no such ticket is waiting")
    }

    // On another machine's page, with labels this Mac has not seen, one of them still asking.
    // Mutation: leave them out of the page's colours, or ask for this Mac's; every one is the first, red.
    @Test func anotherMachinesRunsHaveColours() async throws {
        let rig = try Rig(), store = rig.store()
        try rig.edit { raw in
            (raw["holds"], raw["tickets"]) = ([Any](), [Any]())
            raw["sent"] = ["a", "b", "c"].map { ["label": $0, "host": "air", "since_ns": 5, "asking": $0 == "c"] as [String: Any] }
        }
        store.shownHost = "test-host"
        await store.hostReader.readAll()
        guard case .live(let live) = store.popover(host: "test-host").body else { Issue.record("no document"); return }
        #expect((live.away + live.asking).map { $0.color % Palette.jobColors.count } == [0, 1, 2] && store.labelColors.labels.isEmpty)
    }

    // Mutation: offer Cancel on another machine's own sent run; its click would cancel here, red.
    @Test func anotherMachinesRunHasNoCancel() async throws {
        let rig = try Rig()
        try rig.edit { $0["sent"] = [["id": id, "label": "a:b", "host": "air", "since_ns": 5]] }
        let store = rig.store()
        await store.hostReader.readAll()
        guard case .live(let live) = store.popover(host: "test-host").body else { Issue.record("no document"); return }
        #expect(live.away.map(\.place) == ["air"] && live.away[0].menu.isEmpty)
    }
}
