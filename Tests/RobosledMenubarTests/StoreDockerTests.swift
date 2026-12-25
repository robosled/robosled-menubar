import RobosledKit
import Foundation
import Synchronization
import Testing
@testable import RobosledMenubar

/// The rule that `status --docker` is asked only while the popover, which draws it, is open lives
/// in `Store.ingest`, so it is tested there, over a fake `robosled`.
@MainActor @Suite(.timeLimit(.minutes(1))) struct StoreDockerTests {
    private final class Count: Sendable {
        private let n = Mutex(0)
        func add() { n.withLock { $0 += 1 } }
        var value: Int { n.withLock { $0 } }
    }

    private func store(asked: Count, clock: TestClock = TestClock(Date(timeIntervalSince1970: 1_000_000))) -> Store {
        let runner = Runner { _, args, _, _ in
            switch args.first {
            case "version": return RunResult(exitCode: 0, stdout: Data("robosled 0.8.0 (protocol formats: 2)".utf8))
            case "status" where args.contains("--docker"):
                asked.add()
                return RunResult(exitCode: 0, stdout: Data(#"{"schema":1,"docker":{"state":"other_engine","reason":"","vm":{"mem_mib":null,"identified":false,"footprint_mib":null},"free_est_mib":null,"containers":[]}}"#.utf8))
            case "status": return RunResult(exitCode: 0, stdout: Data(#"{"schema":2}"#.utf8))
            default: return RunResult(exitCode: 64)
            }
        }
        // The fake never runs the file; it only has to exist.
        return Store(feed: Feed(find: { _ in URL(filePath: "/bin/sh") }, runner: runner, stateDir: FileManager.default.temporaryDirectory, clock: { clock.now }))
    }

    // Mutation: call `refreshDocker()` whatever is open in `ingest`; the hidden app asks, red.
    // Mutation: call it while any surface is open; the timeline alone asks, red.
    @Test func itAsksOnlyWhileThePopoverIsOpen() async {
        let asked = Count()
        let store = store(asked: asked)
        await store.readOnce() // it ends once whatever the reading asked for has its answer
        #expect(store.reading != nil && asked.value == 0 && store.docker == nil, "hidden")
        store.setVisible(.timeline, true)
        await store.readOnce()
        #expect(asked.value == 0, "the timeline alone")
        store.setVisible(.popover, true)
        defer { store.setVisible(.popover, false) }
        await store.readOnce()
        #expect(asked.value == 1 && store.docker != nil)
    }

    // Mutation: no `loop?.cancel()` in `stopPolling()`; the loop keeps the store, red at the time limit.
    // Mutation: call `refreshDocker()` from `run(_:)` after each reading; the hidden loop asks, red.
    @Test func aStoppedStorePollsNoMore() async {
        let asked = Count()
        weak var left: Store?
        do {
            let store = store(asked: asked)
            left = store
            store.start()
            await waitFor("the first reading") { store.reading != nil }
            store.stopPolling()
        }
        await waitFor("the loop's end") { left == nil }
        #expect(asked.value == 0, "hidden")
    }

    // Mutation: return `docker` from `dockerShown` without `DockerSource.shown`, or leave `dockerAt`
    // unset when the reading lands; the ten-minute-old reading is drawn, or none is, red.
    @Test func aReadingFromBeforeThePopoverClosedIsNotDrawn() async {
        let (asked, clock) = (Count(), TestClock(Date(timeIntervalSince1970: 1_000_000)))
        let store = store(asked: asked, clock: clock)
        store.start()
        defer { store.stopPolling() }
        await waitFor("the first reading") { store.reading != nil }
        store.setVisible(.popover, true)
        await waitFor("the Docker reading") { store.dockerShown != nil }
        store.setVisible(.popover, false)
        clock.advance(10 * 60)
        #expect(store.docker != nil && store.dockerShown == nil, "ten minutes old")
    }
}

/// The Docker block and the main bar's Docker part over a container job's document.
@MainActor @Suite(.timeLimit(.minutes(1))) struct DockerBlockTests {
    private func store() async -> (FakeRobosled, Store) {
        let fake = FakeRobosled("v2-docker")
        fake.answerDocker("docker-ok.json")
        let store = fake.store()
        store.setVisible(.popover, true)
        await store.readOnce()
        store.setVisible(.popover, false)
        return (fake, store)
    }

    // A container job runs, yet the VM bar has no part reserved by jobs and no line says a job
    // waits for Docker: robosled's VM wait is not shown.
    // Mutation: draw the VM itself as `free_est_mib` less the containers; it falls short of the footprint, red.
    @Test func theVMBarIsWhatItsProcessHolds() async {
        let (_, store) = await store()
        let m = DockerModel(store.dockerShown)
        #expect(m.bar.map(\.kind) == [.containers, .vm] && m.bar.reduce(0) { $0 + $1.mib } == 16494)
        let lines = [m.onMac, m.freeInVM, m.note].compactMap { $0 } + m.bar.map(\.text)
        #expect(lines == ["On the Mac 16.1 GiB, more than its 15.6 GiB VM", "14.4 GiB free in the VM", "containers 1.3 GiB", "the VM itself 14.8 GiB"])
    }

    // Mutation: say the age from 0 s (`>= 0`); the fresh reading carries "0 s ago", red.
    // Mutation: say it from 10 s (`>= 10`); the 10 s old reading carries it, red.
    // Mutation: never say the age; the 40 s old reading reads as fresh, red.
    @Test func theDockerItemSaysItsAgePast10s() async {
        let (fake, store) = await store()
        let docker = { store.live?.memory.legend.first { $0.kind == .docker }?.text }
        #expect(docker() == "Docker 16.1 GiB")
        fake.advance(10)
        #expect(docker() == "Docker 16.1 GiB")
        fake.advance(30)
        #expect(docker() == "Docker 16.1 GiB · 40 s ago")
    }

    // Open, the plain rest of the Docker part says what it is, with its own figure; closed, the one
    // part is all of Docker. Mutation: leave the rest its legend item's text; red. Mutation: name
    // the closed part as the rest; red. Mutation: the rest before the zones, or zones of outside's; red.
    @Test func theRestOfTheOpenDockerPartNamesItself() async {
        let (_, store) = await store()
        let segments = store.live?.memory.segments ?? []
        let docker = { (open: Bool) in
            MemoryModel.collapsed(segments, outside: false, docker: open).filter { if case .zone(docker: true, _) = $0.kind { true } else { $0.kind == .docker } }.map(\.hover)
        }
        #expect(docker(true).last == "the VM itself: about 14.8 GiB" && docker(true).first == "ci-job-1: about 1.1 GiB")
        #expect(docker(false) == ["Docker 16.1 GiB"])
        let kinds = segments.map(\.kind).filter { if case .zone(docker: true, _) = $0 { true } else { $0 == .docker } }
        #expect(kinds.count > 2 && kinds == (0..<kinds.count - 1).map { .zone(docker: true, index: $0) } + [.docker])
    }
}
