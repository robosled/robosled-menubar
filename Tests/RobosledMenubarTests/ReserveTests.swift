import RobosledKit
import Foundation
import Testing
@testable import RobosledMenubar

/// A 48 GiB machine whose outside uses `outside` MiB, the reserve at `pct`.
private func mem(_ pct: Int, outside: Int = 29491) -> [String: Any] {
    ["reserved_mib": 0, "free_mib": 0, "machine_mib": 49152, "reserve_mib": 49152 * pct / 100, "reserve_pct": pct,
     "headroom_mib": 49152 - outside, "room_mib": 0, "outside_mib": outside, "outside_pct": outside * 100 / 49152]
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct ReserveTests {
    // Mutation: show the reserve's figure at 0 too; the line reads "0.0 GiB · 0 %", red. Mutation:
    // show it from a robosled without `reserve_pct` (`Optional(… ?? 0)`); the older reading has a line, red.
    @Test func thePopoversLine() async {
        let fake = FakeRobosled()
        let store = fake.store()
        await store.readOnce()
        #expect(store.live!.memory.reserve == nil)
        fake.edit { $0["mem"] = mem(0) }
        await store.readOnce()
        #expect(store.live!.memory.reserve == "none")
        fake.edit { $0["mem"] = mem(20) }
        await store.readOnce()
        #expect(store.live!.memory.reserve == "9.6 GiB · 20 %")
    }

    // One warning, the reserve's, while it is above what the outside leaves; the jobs' own while
    // they alone are short. Mutation: put the jobs' warning first (`shortfallMiB.map … ?? …`); the
    // 25 % reading says the jobs', red. Mutation: never say the reserve is above; red.
    @Test func aboveWhatIsAvailable() async {
        let fake = FakeRobosled()
        fake.edit { $0["mem"] = mem(25, outside: 39533).merging(["room_mib": 9619 - 12288]) { $1 } }
        let store = fake.store()
        await store.readOnce()
        #expect(store.live!.memory.shortfall == "Above the 9.4 GiB available, so nothing new starts.")
        fake.edit { $0["mem"] = ["reserved_mib": 12492, "free_mib": 0, "machine_mib": 49152, "reserve_mib": 0, "reserve_pct": 0,
                                 "headroom_mib": 10000, "room_mib": -2492, "outside_mib": 29778, "outside_pct": 60] }
        await store.readOnce()
        #expect(store.live!.memory.shortfall == "Jobs hold 2.4 GiB more than is free")
    }

    // 29491 of 49152 MiB outside is 59.99 %: 19661 MiB, 40 %, is left. Mutation: take what is left
    // as 100 − the outside's rounded-down percent; 41 % is said, red. Mutation: warn at the limit
    // too (`>=`); 40 % warns, red.
    @Test(arguments: [
        (20, "Right now everything outside robosled uses **60 %** (28.8 GiB), so about **40 %** is actually available to robosled.",
         " A reserve above 40 % means nothing starts on this Mac until that use drops.", false),
        (40, "Right now everything outside robosled uses **60 %** (28.8 GiB), so about **40 %** is actually available to robosled.",
         " A reserve above 40 % means nothing starts on this Mac until that use drops.", false),
        (55, "Right now everything outside robosled uses **60 %** (28.8 GiB), so about **40 %** is actually available to robosled.",
         " At 55 % nothing new starts on this Mac until that use drops.", true),
    ])
    func theHintFromTheReading(_ pct: Int, _ facts: String, _ limit: String, _ over: Bool) throws {
        let read = try JSONDecoder().decode(StatusDocument.Mem.self, from: JSONSerialization.data(withJSONObject: mem(20)))
        #expect(CustomReserve.hint(read, pct: pct) == CustomReserve.Hint(facts: facts, limit: limit, over: over))
        #expect(CustomReserve.hint(nil, pct: pct) == nil)
    }

    // Rounded down, as robosled keeps it: 1 % of 128050 MiB is 1280 MiB. Mutation: round up
    // (`(m * p + 99) / 100`); 1281 MiB reads 1.3 GiB, red.
    @Test func theValueBesideTheSlider() {
        #expect(CustomReserve.value(20, machineMiB: 49152) == "20 % · 9.6 GiB")
        #expect(CustomReserve.value(1, machineMiB: 128050) == "1 % · 1.25 GiB")
        #expect(CustomReserve.value(0, machineMiB: 49152) == "0 %")
        #expect(CustomReserve.value(30, machineMiB: nil) == "30 %")
    }

    // † Let go at 30, back at 20 while 30 is written, then the reading of 30: the knob stays at 20
    // and 20 is written after. Mutation: skip a value the reading already has (the guard this
    // replaced); 20 is never written and the knob goes to 30, red. Mutation: no `reserveWriting` guard
    // in `askReserve`; a move starts a second write beside the first, red.
    @Test func aMoveDuringTheWriteIsWrittenAfterIt() async {
        let fake = FakeRobosled()
        fake.edit { $0["mem"] = mem(20) }
        let store = fake.store()
        await store.readOnce()
        fake.holdsWrites.withLock { $0 = true }
        store.askReserve(30)
        await waitFor { fake.calls.count == 1 }
        let writing = store.reserveWrite
        store.askReserve(25)
        store.askReserve(20)
        #expect(store.reserveWrite == writing && writing?.isCancelled == false)
        fake.edit { $0["mem"] = mem(30) }
        await store.readOnce()
        #expect(store.reservePct == 30 && store.reserveAsked == 20)
        fake.holdsWrites.withLock { $0 = false }
        await waitFor { !store.reserveWriting && fake.calls.count == 2 }
        #expect(fake.calls == [["memory", "30%"], ["memory", "20%"]])
        fake.edit { $0["mem"] = mem(20) }
        await store.readOnce()
        #expect(store.reserveAsked == nil && store.reservePct == 20)
    }

    // Steps in a row, as the keyboard makes, are one write of the last. A refused write gives the
    // knob back to the reading. Mutation: write at once on every step; 25 and 26 are written, red.
    // Mutation: keep the asked figure after a refusal; the knob stays at 40, red.
    @Test func stepsAreOneWriteAndARefusalSnapsBack() async {
        let fake = FakeRobosled()
        fake.edit { $0["mem"] = mem(0) }
        let store = fake.store()
        await store.readOnce()
        (25...27).forEach(store.askReserve)
        await waitFor { !store.reserveWriting && !fake.calls.isEmpty }
        #expect(fake.calls == [["memory", "27%"]])
        fake.answer("memory", 64, stderr: "robosled: usage")
        store.askReserve(40)
        await waitFor { fake.calls.count == 2 && !store.reserveWriting }
        #expect(store.reserveAsked == nil)
    }

    // Settings says why under the slider, until the next move. Mutation: say it in the popover alone; red.
    @Test func aRefusalIsSaidWhereTheSliderIs() async {
        let fake = FakeRobosled()
        fake.edit { $0["mem"] = mem(20) }
        let store = fake.store()
        store.reserveDelay = .zero
        await store.readOnce()
        fake.answer("memory", 1, stderr: "robosled: the configuration cannot be written")
        store.askReserve(40)
        await waitFor { fake.calls.count == 1 && !store.reserveWriting }
        #expect(store.reserveFailure == "robosled: the configuration cannot be written" && store.live!.failure == store.reserveFailure)
        store.askReserve(41)
        #expect(store.reserveFailure == nil)
    }

    // † Moved to 40 while 30 is written and refused: 40 is written after it.
    // Mutation: give the knob back to the reading after any refusal; 40 is never written, red.
    @Test func aMoveDuringARefusedWriteIsWritten() async {
        let fake = FakeRobosled()
        fake.edit { $0["mem"] = mem(20) }
        let store = fake.store()
        store.reserveDelay = .zero
        await store.readOnce()
        fake.holdsWrites.withLock { $0 = true }
        fake.answer("memory", 64, stderr: "robosled: usage")
        store.askReserve(30)
        await waitFor("the first write") { fake.calls.count == 1 }
        store.askReserve(40)
        fake.holdsWrites.withLock { $0 = false }
        await waitFor("the second write") { fake.calls.count == 2 && !store.reserveWriting }
        #expect(fake.calls == [["memory", "30%"], ["memory", "40%"]] && store.reserveAsked == nil)
    }

    // A drag goes on when a write ends: what it passes is not written, only where it rests.
    // Mutation: write the newer value as soon as the write before it ends; 31 is written, red.
    @Test func aDragPastTheEndOfAWriteIsOneMoreWrite() async {
        let fake = FakeRobosled()
        fake.edit { $0["mem"] = mem(20) }
        let store = fake.store()
        store.reserveDelay = .zero
        await store.readOnce()
        fake.holdsWrites.withLock { $0 = true }
        store.askReserve(30)
        await waitFor("the first write") { fake.calls.count == 1 }
        store.reserveDelay = .seconds(3600)
        store.askReserve(31)
        fake.holdsWrites.withLock { $0 = false }
        await waitFor("its end") { !store.reserveWriting }
        store.reserveDelay = .zero
        store.askReserve(32)
        await waitFor("the last write") { fake.calls.count > 1 && !store.reserveWriting }
        #expect(fake.calls == [["memory", "30%"], ["memory", "32%"]])
    }

    // The reserve is set in Terminal after the app's write: the knob follows the reading.
    // Mutation: let go only of a figure the reading shows; the knob stays at 30, red.
    @Test func theReadingAfterAWriteMovesTheKnob() async {
        let fake = FakeRobosled()
        fake.edit { $0["mem"] = mem(20) }
        let store = fake.store()
        store.reserveDelay = .zero
        await store.readOnce()
        store.askReserve(30)
        await waitFor { fake.calls.count == 1 && !store.reserveWriting }
        #expect(store.reserveAsked == 30)
        fake.edit { $0["mem"] = mem(40) }
        await store.readOnce()
        #expect(store.reserveAsked == nil && store.reservePct == 40)
    }

    // † A reading that lands between a move and its write leaves the move, after an earlier write too.
    // Mutation: let any reading clear the figure asked while no write runs; red. Mutation: keep
    // `reserveTaken` at a move; the reading takes the move for the write before it, red.
    @Test func aReadingBeforeTheWriteLeavesTheMove() async {
        let fake = FakeRobosled()
        fake.edit { $0["mem"] = mem(20) }
        let store = fake.store()
        store.reserveDelay = .zero
        await store.readOnce()
        store.askReserve(30)
        await waitFor("the first write") { store.reserveTaken }
        store.reserveDelay = .seconds(3600)
        store.askReserve(40)
        await store.readOnce()
        #expect(store.reserveAsked == 40 && fake.calls.count == 1)
        store.reserveWrite?.cancel()
    }

    // Another robosled is chosen while a write runs: a move made then does not wait for that write.
    // Mutation: leave `reserveWriting` set in `restart()`; 40 is never written, red at the time limit.
    // Mutation: let the old write's end pass the generation check; it ends the new write's turn, red.
    @Test func aMoveAfterARestartIsWritten() async {
        let fake = FakeRobosled()
        fake.edit { $0["mem"] = mem(20) }
        let store = fake.store()
        store.reserveDelay = .zero
        await store.readOnce()
        fake.holdsWrites.withLock { $0 = true }
        store.askReserve(30)
        await waitFor("the first write") { fake.calls.count == 1 }
        let old = store.reserveWrite
        store.choose(binary: nil)
        defer { store.stopPolling() }
        await waitFor("the new reading") { store.binary != nil }
        store.askReserve(40)
        await waitFor("the write after it") { fake.calls.count == 2 }
        #expect(fake.calls == [["memory", "30%"], ["memory", "40%"]])
        // The old write ends while the new one runs.
        fake.released.withLock { $0 = "30%" }
        await old?.value
        #expect(store.reserveWriting && store.reserveAsked == 40)
        fake.holdsWrites.withLock { $0 = false }
        await waitFor("its end") { !store.reserveWriting }
    }

    // robosled's two parts are two legend items, each in its own colour, the reserved one under
    // a shortfall in its warning colour. Mutation: give the reserved item robosled's kind; red.
    @Test func robosledsTwoItems() async {
        let fake = FakeRobosled()
        let store = fake.store()
        await store.readOnce()
        let legend = store.live!.memory.legend
        #expect(legend.first { $0.kind == .used }?.text == "robosled used 9.2 GiB")
        #expect(legend.first { $0.kind == .reserved(short: false) }?.text == "robosled reserved 3.0 GiB")
    }

    // The custom reserve is named in the legend, hatched, before free memory as on the bar,
    // wherever its part is drawn, with the figure drawn and, past what is free, the one set. Its
    // item and part carry how to change it. Mutation: never add it; red. Mutation: add it at 0 %;
    // red. Mutation: add it last; red. Mutation: say reserve_mib alone; red. Mutation: no tip; red.
    @Test func theLegendNamesTheReserve() async {
        let fake = FakeRobosled()
        fake.edit { $0["mem"] = mem(20) }
        let store = fake.store()
        await store.readOnce()
        let legend = store.live!.memory.legend
        #expect(legend.suffix(2).map(\.kind) == [.reserve, .room] && legend.first { $0.kind == .reserve }?.help == CustomReserve.tip)
        #expect(legend.first { $0.kind == .reserve }?.text == "custom reserve 9.6 GiB")
        fake.edit { $0["mem"] = mem(25, outside: 39533) }
        await store.readOnce()
        #expect(store.live!.memory.legend.first { $0.kind == .reserve }?.text == "custom reserve 9.4 of 12.0 GiB")
        fake.edit { $0["mem"] = mem(0) }
        await store.readOnce()
        #expect(!store.live!.memory.legend.contains { $0.kind == .reserve })
    }

    // The reserve's part is the custom reserve under the pointer and in the legend, an older
    // robosled's too, so it has one name; only a reading with the percent tells how to set it. The
    // bar's parts fill it either way. Mutation: drop its case; it says nothing, red. Mutation: drop
    // the part without the percent; the bar ends short, red. Mutation: the tip always; red.
    @Test func theReservePartsHover() async {
        let fake = FakeRobosled()
        let store = fake.store()
        await store.readOnce()
        let filled = { abs(store.live!.memory.segments.reduce(0) { $0 + $1.fraction } - 1) < 1e-9 }
        #expect(filled())
        #expect(store.live!.memory.segments.first { $0.kind == .reserve }?.hover == "custom reserve 8.0 GiB")
        #expect(store.live!.memory.legend.first { $0.kind == .reserve }.map { [$0.text, $0.help] } == ["custom reserve 8.0 GiB", nil])
        fake.edit { $0["mem"] = mem(20) }
        await store.readOnce()
        #expect(filled())
        #expect(store.live!.memory.segments.first { $0.kind == .reserve }?.hover == "custom reserve 9.6 GiB")
    }

    // The slider's figure is the reading's, kept while a reading has no `mem`. Mutation: clear it
    // on a reading without `mem`; the slider goes away, red. Mutation: report a refusal as done;
    // the second call returns true, red.
    @Test func theWriteAndTheReadingAfterIt() async {
        let fake = FakeRobosled()
        fake.edit { $0["mem"] = mem(0) }
        let store = fake.store()
        await store.readOnce()
        #expect(store.reservePct == 0)
        #expect(await store.setReservePercent(25))
        #expect(fake.calls == [["memory", "25%"]] && store.reservePct == 0)
        fake.edit { $0["mem"] = NSNull() }
        await store.readOnce()
        #expect(store.reservePct == 0)
        fake.edit { $0["mem"] = mem(25) }
        await store.readOnce()
        #expect(store.reservePct == 25)
        fake.answer("memory", 64, stderr: "robosled: usage")
        #expect(await !store.setReservePercent(30))
        #expect(store.live!.failure != nil)
    }
}
