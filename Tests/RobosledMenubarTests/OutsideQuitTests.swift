import RobosledKit
import Foundation
import Synchronization
import Testing
@testable import RobosledMenubar

/// A made-up process table: no real process is read.
private struct Table: ProcessTable {
    let entries: [ProcessEntry]
    var reads: Reads?
    var system = SystemMemory()
    func list() -> [ProcessEntry]? { reads?.see(); return entries }
    func memory() -> SystemMemory { system }
}

/// Whether each read of the table and of the apps ran on the main thread.
private final class Reads: Sendable {
    let onMain = Mutex<[Bool]>([])
    func see() { onMain.withLock { $0.append(Thread.isMainThread) } }
}

/// A made-up app that counts the calls it gets and quits nothing.
@MainActor private final class App: RunningApp {
    nonisolated let processIdentifier: pid_t = 500
    nonisolated let localizedName: String? = "Code Editor"
    nonisolated let bundleIdentifier: String? = nil
    nonisolated let isRegular = true
    nonisolated let isTerminated = false
    nonisolated(unsafe) var terminated = 0

    nonisolated func terminate() -> Bool { terminated += 1; return true }
    nonisolated func forceTerminate() -> Bool { false }
}

/// Docker Desktop's VM on Apple Virtualization, which robosled does not read: a footprint of 3 GiB,
/// 2 GiB in RAM and 1.5 GiB compressed.
@MainActor @Suite(.timeLimit(.minutes(1))) struct DockerVMFromTheTableTests {
    private final class Desktop: RunningApp {
        let processIdentifier: pid_t = 699, localizedName: String? = "Docker Desktop", bundleIdentifier: String? = OutsideScan.dockerBundle
        let isRegular = false, isTerminated = false
        func terminate() -> Bool { false }
        func forceTerminate() -> Bool { false }
    }

    private func store(_ fake: FakeRobosled) -> Store {
        let p = { (pid: Int32, name: String, mib: Int64, ram: Int64, compressed: Int64) in
            ProcessEntry(pid: pid, ppid: 1, uid: getuid(), name: name, coalition: 7, footprint: mib << 20, resident: ram << 20, compressed: compressed << 20)
        }
        return fake.store(table: Table(entries: [p(699, "Docker Desktop", 1024, 1024, 0), p(700, "com.docker.backend", 0, 0, 0),
                                                 p(701, "com.apple.Virtualization.VirtualMachine", 3072, 2048, 1536)]), apps: { [Desktop()] })
    }

    /// The memory section once robosled has answered `--docker` and the table was read.
    private func memory(_ store: Store) async -> MemoryModel {
        store.setVisible(.popover, true)
        await store.readOnce()
        store.setVisible(.popover, false) // ends the scans of the open popover
        await store.scanOutside()
        return store.live!.memory
    }

    // Docker is a part of its own beside outside, by what the VM has in RAM, as outside's zones
    // are: together they are what outside was, and its compressed pages stay in the compressor's.
    // Mutation: the VM's footprint for the part; red. Mutation: take robosled's figure alone; no
    // part, red. Mutation: say the slower reading's age beside the table's figure; "40 s ago", red.
    @Test func dockerIsApartFromOutside() async throws {
        let fake = FakeRobosled()
        fake.answerDocker(state: "off")
        let off = await memory(store(fake))
        #expect(off.dockerMiB == nil && !off.legend.contains { $0.kind == .docker }, "off is off")
        fake.answerDocker(state: "not_running")
        let store = store(fake)
        _ = await memory(store)
        fake.advance(40)
        let m = store.live!.memory
        #expect(m.dockerMiB == 2048 && m.outsideMiB == off.outsideMiB - 2048)
        #expect(m.legend.first { $0.kind == .docker }?.text == "Docker 2.0 GiB")
        #expect(m.segments.filter { $0.kind == .docker }.map(\.hover) == ["Docker 2.0 GiB"])
        #expect(abs(m.segments.reduce(0) { $0 + $1.fraction } - 1) < 1e-9)
        // Another machine's bar has no part for this Mac's VM. Mutation: give it to every bar; red.
        store.hostNames = ["test-host"]
        store.hostReader.machines["test-host"]?.state.take(.reading(.document(store.document!, [])), host: "test-host", at: store.now)
        guard case .live(let there) = store.popover(host: "test-host").body else { Issue.record("no document"); return }
        #expect(there.memory.dockerMiB == nil && there.memory.outsideMiB == off.outsideMiB)
        // The alert gives the app with its VM, both as footprints, as its row's size is.
        // Mutation: leave the table's VM out of it; red. Mutation: its RAM there; red.
        var said = ""
        store.ask = { said = $0.message; return false }
        store.askToQuit(try #require(store.outside?.rows.first { $0.isDocker }))
        #expect(said.hasPrefix("With its VM it uses about 4.0 GiB."))
    }

    // The table is read before robosled answers, which may be `off`: nothing of Docker's shows
    // until then. An answer is good for that however old: a robosled that does not know `--docker`
    // is asked once. Mutation: draw the table's VM before an answer; it flashes up, red.
    // Mutation: only while the answer is fresh; the part goes after a minute, red.
    @Test func theTablesVMWaitsForRobosledsAnswer() async {
        let fake = FakeRobosled()
        let store = store(fake)
        await store.readOnce()
        await store.scanOutside()
        #expect(store.docker == nil && store.live!.memory.dockerMiB == nil && store.dockerModel.isEmpty)
        #expect(await memory(store).dockerMiB == 2048 && store.docker == .unsupported)
        fake.advance(600)
        #expect(store.live!.memory.dockerMiB == 2048 && store.dockerModel.headline == "2.0 GiB in RAM, 1.5 GiB compressed or in swap")
    }

    // robosled read the VM: its figure, once. Mutation: let the scan find it all the same (no
    // `!dockerVMPresent`); red.
    @Test func robosledsOwnFigureIsTheOnlyOne() async {
        let fake = FakeRobosled()
        fake.answerDocker("docker-ok.json")
        let store = store(fake)
        #expect(await memory(store).dockerMiB == 16494 && store.outside?.dockerVM == nil)
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct OutsideQuitTests {
    // A row's Quit, shown on hover, is also its keyboard and accessibility action; Force Quit when
    // offered; nothing while quitting, on another machine, or for a row that runs jobs.
    // Mutation: let a row that runs jobs quit (`quits` in `Outside.swift`); red. Mutation: offer it on
    // another machine; red.
    @Test func theRowsActionIsWhatItOffers() async throws {
        let (fake, app) = (FakeRobosled(), App())
        let me = getuid()
        let table = Table(entries: [
            ProcessEntry(pid: 500, ppid: 1, uid: me, name: "Code Editor", coalition: 5, footprint: 600 << 20),
            ProcessEntry(pid: 501, ppid: 500, uid: me, name: "zsh", coalition: 5, footprint: 10 << 20),
        ])
        let store = fake.store(table: table, apps: { [app] })
        await store.readOnce()
        await store.scanOutside()
        let row = try #require(store.outside?.rows.first)
        #expect(row.action(.quit, here: true) == .quit && row.action(.forceQuit, here: true) == .forceQuit)
        #expect(row.action(.quitting, here: true) == nil && row.action(.quit, here: false) == nil)
        fake.edit("holds", 0, ["pid": 501])
        await store.readOnce()
        await store.scanOutside()
        let busy = try #require(store.outside?.rows.first)
        #expect(busy.runsJobs && busy.action(.quit, here: true) == nil)
    }

    // The editor's group gains a hold's process between the scan and the answer.
    // Mutation: skip the job check at the answer (`ask(...)` alone); terminate() is called, red.
    @Test func aJobStartedBeforeTheAnswerKeepsTheAppRunning() async throws {
        let (fake, app) = (FakeRobosled(), App())
        let me = getuid()
        let table = Table(entries: [
            ProcessEntry(pid: 500, ppid: 1, uid: me, name: "Code Editor", coalition: 5, footprint: 600 << 20),
            ProcessEntry(pid: 501, ppid: 500, uid: me, name: "zsh", coalition: 5, footprint: 10 << 20),
        ])
        let store = fake.store(table: table, apps: { [app] })
        await store.readOnce()
        await store.scanOutside()
        let row = try #require(store.outside?.rows.first)
        #expect(row.quits)
        fake.edit("holds", 0, ["pid": 501])
        await store.readOnce()
        store.ask = { _ in true }
        store.askToQuit(row)
        #expect(app.terminated == 0)
        #expect(store.failure?.text == "Code Editor now runs a robosled job: it was not quit.")
        // The job gone again, the next answer quits it. Mutation: refuse at every answer; red.
        fake.edit("holds", 0, ["pid": 41001])
        await store.readOnce()
        store.askToQuit(row)
        #expect(app.terminated == 1)
    }

    // Compressed memory is a part of outside's, on the bar and in the legend.
    // Mutation: leave its item out of the legend, or put it last; red.
    @Test func compressedMemoryIsNamedAfterOutside() async {
        let store = FakeRobosled().store(table: Table(entries: [], system: SystemMemory(compressor: .init(occupiedMiB: 1024, storedMiB: 3072))), apps: { [] })
        await store.readOnce()
        await store.scanOutside()
        #expect(store.live?.memory.legend.prefix(2).map(\.kind) == [.outside, .compressed] && store.live?.memory.segments.contains { $0.kind == .compressed } == true)
    }

    // Mutation: scan only while the list is open (no `scanWhileOpen` in `setVisible`); no zone, red.
    // Mutation: keep the loop once the popover closes; red. Mutation: keep the list then; red.
    // Mutation: read the table and the apps on the main actor (`Self.scan` for `offMain`); red.
    // Mutation: Other in the hue of its place among the zones (index 1); red.
    // Mutation: no text for a part without a zone (drop `named`); red.
    @Test func theOpenPopoverScansAndTheBarShowsZones() async throws {
        let (fake, app, me, reads) = (FakeRobosled(), App(), getuid(), Reads())
        let table = Table(entries: [ProcessEntry(pid: 500, ppid: 1, uid: me, name: "Code Editor", coalition: 5, footprint: 610 << 20, resident: 610 << 20)], reads: reads)
        let store = fake.store(table: table, apps: { reads.see(); return [app] })
        await store.readOnce()
        store.setVisible(.popover, true)
        await waitFor { store.outside != nil }
        #expect(reads.onMain.withLock { $0 } == [false, false])
        guard case .live(let live) = store.popover.body else { Issue.record("no live body"); return }
        let kinds: [MemoryModel.Kind] = [.zone(docker: false, index: 0), .zone(docker: false, index: Palette.otherIndex), .outside]
        let parts = live.memory.segments.filter { kinds.contains($0.kind) }
        #expect(parts.map(\.kind) == kinds && parts[0].hover == "Code Editor: 0.6 GiB in RAM" && parts[1].hover?.hasPrefix("Other: about ") == true)
        #expect(abs(parts.map(\.fraction).reduce(0, +) - Double(live.memory.outsideMiB) / 49152) < 1e-12)
        #expect(live.memory.ofMachine == "of 48 GiB RAM in use")
        // A part with no zone says its legend item's words under the pointer.
        let room = try #require(live.memory.segments.first { $0.kind == .room }?.hover)
        #expect(room == live.memory.legend.first { $0.kind == .room }?.text && room.hasPrefix("free for robosled"))
        store.setVisible(.popover, false)
        #expect(store.outsideLoop == nil && store.outside == nil)
    }
}
