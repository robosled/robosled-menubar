import RobosledKit
import Foundation
import Synchronization
import Testing
@testable import RobosledMenubar

/// A fresh directory holding the fake `ssh` and, as `bin/robosled`, the fake robosled, with an
/// empty `home`: every remote path of the tests runs through it, never a network or a real robosled.
final class Rig: Sendable {
    let dir: URL
    private let vars: Mutex<[String: String]>
    private let clock = TestClock(Date(timeIntervalSince1970: 1_794_600_000))
    /// Each run's deadline instead of the app's, when set.
    let deadline = Mutex<Duration?>(nil)
    /// How many runs have ended.
    let ended = Mutex(0)

    init(fixture: String = "status-v2-busy.json") throws {
        let fm = FileManager.default
        dir = fm.temporaryDirectory.appending(path: "robosled-rig-\(UUID().uuidString)", directoryHint: .isDirectory)
        for sub in ["bin", "home"] { try fm.createDirectory(at: dir.appending(path: sub), withIntermediateDirectories: true) }
        let fixtures = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        for (from, to) in [("fake-ssh", "fake-ssh"), ("fake-robosled", "bin/robosled")] {
            try fm.copyItem(at: fixtures.appending(path: from), to: dir.appending(path: to))
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.appending(path: to).path)
        }
        try fm.copyItem(at: FakeRobosled.fixtures.appending(path: fixture), to: dir.appending(path: "status.json"))
        vars = Mutex([
            "FAKE_SSH_LOG": dir.appending(path: "ssh.log").path, "FAKE_ROBOSLED_LOG": dir.appending(path: "robosled.log").path,
            "FAKE_ROBOSLED_FIXTURE": dir.appending(path: "status.json").path, "FAKE_ROBOSLED_EXIT": "0", "FAKE_SSH_MODE": "", "FAKE_PS": "",
        ])
    }

    deinit { try? FileManager.default.removeItem(at: dir) }

    var ssh: URL { dir.appending(path: "fake-ssh") }
    func mode(_ m: String) { vars.withLock { $0["FAKE_SSH_MODE"] = m } }
    func exit(_ code: Int32) { vars.withLock { $0["FAKE_ROBOSLED_EXIT"] = "\(code)" } }
    /// How the fake `ps` answers: "", "fail" or "junk".
    func ps(_ m: String) { vars.withLock { $0["FAKE_PS"] = m } }
    /// Lets the runs of the "slow" mode, or of "slow2", go on.
    func release(_ mode: String = "slow") { FileManager.default.createFile(atPath: dir.appending(path: "go-\(mode)").path, contents: nil) }
    func edit(_ change: (inout [String: Any]) -> Void) throws {
        let url = dir.appending(path: "status.json")
        var raw = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        change(&raw)
        try JSONSerialization.data(withJSONObject: raw).write(to: url)
    }

    /// `Runner.process` with the fakes' variables laid over the environment.
    var runner: Runner {
        Runner { exe, args, env, timeout in
            defer { self.ended.withLock { $0 += 1 } }
            return await Runner.process.run(exe, args, environment: (env ?? [:]).merging(self.vars.withLock { $0 }) { $1 },
                                     timeout: self.deadline.withLock { $0 } ?? timeout)
        }
    }

    /// Each `ssh` run's arguments.
    var sshCalls: [[String]] { lines("ssh.log").map { $0.split(separator: "\u{1F}", omittingEmptySubsequences: false).dropLast().map(String.init) } }
    /// What the fake robosled was asked, `status --json` aside.
    var robosledCalls: [String] { lines("robosled.log") }
    private func lines(_ file: String) -> [String] {
        ((try? String(contentsOf: dir.appending(path: file), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    var now: Date { clock.now }
    func advance(_ s: TimeInterval) { clock.advance(s) }

    @MainActor func store(hosts: [String] = ["test-host"]) -> Store {
        var feed = Feed(find: { _ in nil }, runner: runner, clock: { self.now })
        feed.ssh = ssh
        let store = Store(feed: feed)
        store.hostNames = hosts
        store.ask = { _ in Issue.record("nothing asks here"); return false }
        return store
    }
}

private let remote = #"PATH="$PATH:/opt/homebrew/bin:$HOME/.local/bin"; robosled"#

@MainActor private func detail(_ store: Store) -> PopoverModel.Live? {
    if case .live(let l) = store.popover(host: "test-host").body { l } else { nil }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct HostReaderTests {
    // The `ssh` options, then `--`, then the host and the remote string. Mutation: drop
    // `BatchMode=yes` from `sshOptions`; the logged arguments differ and the fake refuses, red.
    @Test func theReadsArgumentsAreExactAndTheDocumentIsKept() async throws {
        let rig = try Rig()
        let store = rig.store()
        await store.hostReader.readAll()
        #expect(rig.sshCalls == [["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2",
                                  "--", "test-host", remote + " status --json"]])
        let mini = try #require(store.miniatures.last?.mini)
        #expect(!mini.failed && mini.name == "test-host")
        #expect(mini.line == "3 running · 3 waiting · 4.6 GiB free of 48 GiB · 0 s ago")
        #expect(store.miniatures.first?.mini.name == "This Mac")
    }

    // The guard's own test: a `robosled` the received string's PATH line finds outside `bin/`
    // stops the rig, whether it was moved there or that line puts its directory first.
    // Mutation: compare `found` with any non-empty path; the rig runs the stray robosled, red.
    // Mutation: evaluate the guard's own copy of the app's PATH line, not the received one; the
    // string that puts `~/.local/bin` first runs the stray robosled, red.
    @Test(arguments: [(true, remote), (false, #"PATH="$HOME/.local/bin:$PATH"; robosled"#)])
    func aRobosledOutsideTheRigStopsIt(moved: Bool, line: String) async throws {
        let rig = try Rig()
        let stray = rig.dir.appending(path: "home/.local/bin")
        try FileManager.default.createDirectory(at: stray, withIntermediateDirectories: true)
        let fake = rig.dir.appending(path: "bin/robosled")
        try moved ? FileManager.default.moveItem(at: fake, to: stray.appending(path: "robosled")) : FileManager.default.copyItem(at: fake, to: stray.appending(path: "robosled"))
        let r = await rig.runner.run(rig.ssh, ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2",
                                               "--", "test-host", line + " status --json"], environment: nil, timeout: .seconds(10))
        #expect(r.exitCode == 99 && r.stdout.isEmpty)
    }

    // Mutation: say a failed read in no words (`failure = nil`); the miniature shows the old
    // document, red. Mutation: the key prompt read as unreachable; red.
    @Test func aFailedReadShowsItsReasonsWords() async throws {
        let rig = try Rig()
        let store = rig.store(hosts: ["test-host", "build-host"])
        rig.mode("connect")
        await store.hostReader.readAll()
        rig.advance(65)
        #expect(store.miniatures.map(\.mini.line).dropFirst() == ["unreachable · tried 1 min ago", "unreachable · tried 1 min ago"])
        rig.mode("auth")
        await store.hostReader.readAll()
        #expect(store.miniatures[1].mini.failed && store.miniatures[1].mini.line
            == "test-host asks for a password or an unknown host key: log in once with ssh test-host in Terminal · tried 0 s ago")
    }

    // Mutation: write the result whatever the list (`machines[host, default: Machine()]`); the
    // removed host comes back with its reading, red.
    @Test func aHostRemovedMidReadDropsItsResult() async throws {
        let rig = try Rig()
        let store = rig.store(hosts: ["test-host", "build-host"])
        rig.mode("slow")
        let reading = Task { await store.hostReader.readAll() }
        await waitFor("both reads under way") { rig.sshCalls.count == 2 }
        store.hostNames = ["build-host"]
        rig.release()
        await reading.value
        #expect(rig.sshCalls.count == 2)
        #expect(store.hostReader.machines.keys.sorted() == ["build-host"] && store.miniatures.map(\.mini.name) == ["This Mac", "build-host"])
    }

    // Mutation: keep reading once the popover closes (skip `hostReader.setVisible`); the
    // reads go on, red at the time limit.
    @Test func readsStopWhenThePopoverCloses() async throws {
        let rig = try Rig()
        let store = rig.store()
        store.setVisible(.popover, true)
        await waitFor("the first read") { store.hostReader.machines["test-host"]?.state.document != nil }
        rig.advance(31)
        await waitFor("the read 30 s later") { rig.sshCalls.count == 2 }
        let loop = store.hostReader.loop
        store.setVisible(.popover, false)
        rig.advance(31)
        var ended = false
        Task { await loop?.value; ended = true }
        await waitFor("the reads' end") { ended }
        #expect(rig.sshCalls.count == 2)
    }

    // Only the machine shown gets `ps`, at once and then every 60 s, not with every 30 s read.
    // Mutation: read the outside of every host each loop; one before any is shown, red.
    // Mutation: read it with every status read (30 s); a second ps at 31 s, red.
    // Mutation: keep the list once the popover closes (no `dropOutside` in `setVisible`); red.
    @Test func theShownMachinesOutsideIsReadEveryMinute() async throws {
        let rig = try Rig()
        let store = rig.store()
        let ps = { rig.sshCalls.filter { $0.last == RemoteProcesses.command }.count }
        store.setVisible(.popover, true)
        await waitFor("the first read") { store.hostReader.machines["test-host"]?.state.document != nil }
        let tick = store.hostReader.tick
        await waitFor("two more rounds") { store.hostReader.tick > tick + 1 }
        #expect(ps() == 0)
        store.shownHost = "test-host"
        await waitFor("its outside") { store.hostReader.machines["test-host"]?.outside != nil }
        #expect(store.hostReader.machines["test-host"]?.outside?.list?.rows.map(\.name) == ["Probe"] && ps() == 1)
        rig.advance(31)
        await waitFor("the status read 30 s later") { rig.sshCalls.count == 3 }
        #expect(ps() == 1)
        rig.advance(30)
        await waitFor("the outside read 60 s later") { ps() == 2 }
        store.setVisible(.popover, false)
        #expect(store.hostReader.machines["test-host"]?.outside == nil)
    }

    // Jobs this Mac has never seen are told apart on their machine's page; a label known here has the
    // same colour there, and this Mac's colours and the timeline's labels stay as they were.
    // Mutation: colour the page by this Mac's labels alone; red. Mutation: let this Mac see the page's; red.
    // Mutation: start afresh at each reading; "y" changes colour once "x" has ended, red.
    // Mutation: colour the page only as it opens; "w", come later, is the first colour, red.
    @Test func eachJobOfAnotherMachineHasAColour() async throws {
        let rig = try Rig(), store = rig.store()
        await store.ingest(.document(try StatusDocument.decode(Data(contentsOf: rig.dir.appending(path: "status.json"))), []))
        let (known, here) = (store.labelColors.labels, store.color("api:test"))
        let colours = { (labels: [String]) async throws -> [String: Int] in
            try rig.edit { raw in
                let hold = (raw["holds"] as! [[String: Any]])[0]
                raw["holds"] = labels.map { hold.merging(["label": $0, "name": $0]) { $1 } }
                raw["tickets"] = [Any]()
            }
            await store.hostReader.readAll()
            return Dictionary(uniqueKeysWithValues: (detail(store)?.running ?? []).map { ($0.hold.label, $0.color % Palette.jobColors.count) })
        }
        store.shownHost = "test-host"
        let first = try await colours(["x", "y", "api:test", "z"])
        #expect(Set(first.values).count == 4 && first["api:test"] == here)
        let second = try await colours(["y", "w"])
        #expect(second["y"] == first["y"] && second["w"] != second["y"])
        #expect(store.labelColors.labels == known)
    }

    // A read held back while another machine is shown and this one again: it lands nowhere, though a
    // newer read of the same host gave its list. Mutation: no `guard !Task.isCancelled`; the late
    // answer's failure replaces the list, red.
    @Test func aDroppedOutsideReadLandsNowhere() async throws {
        let rig = try Rig()
        let store = rig.store(hosts: ["test-host", "build-host"])
        let (reader, outside) = (store.hostReader, { store.hostReader.machines["test-host"]?.outside })
        await reader.readAll()
        reader.shown = "test-host"
        rig.mode("slow")
        rig.ps("junk")
        reader.readOutside("test-host")
        await waitFor("the read held back") { rig.sshCalls.count == 3 }
        reader.shown = "build-host"
        reader.shown = "test-host"
        rig.mode("")
        rig.ps("")
        reader.readOutside("test-host")
        await waitFor("the newer read") { outside()?.list != nil }
        rig.release()
        await waitFor("the end of the first") { rig.ended.withLock { $0 } == 4 }
        await reader.readAll() // the first's end is taken before this one's
        #expect(outside()?.failure == nil && outside()?.list?.rows.map(\.name) == ["Probe"])
    }

    // A failed ps, then one that prints no uid first, then a good one, then another machine shown.
    // Mutation: keep the last list over a failed read; the list stays, red.
    // Mutation: no word for a first line that is not a uid (nil for both failures); red.
    // Mutation: keep the list when another machine is shown (no `dropOutside` in `shown`); red.
    @Test func aFailedOutsideReadSaysWhyAndDropsTheList() async throws {
        let rig = try Rig()
        let store = rig.store(hosts: ["test-host", "other-host"])
        let outside = { store.hostReader.machines["test-host"]?.outside }
        store.setVisible(.popover, true)
        await waitFor("the first read") { store.hostReader.machines["test-host"]?.state.document != nil }
        store.shownHost = "test-host"
        await waitFor("its outside") { outside()?.list != nil }
        rig.ps("fail")
        rig.advance(61)
        await waitFor("the failed read") { outside()?.failure != nil }
        #expect(outside()?.failure == "ps on test-host could not be read" && outside()?.list == nil)
        // The bar's outside part opens the block, which says why. Mutation: only with a list; red.
        #expect(detail(store)?.memory.outsideList == true)
        rig.ps("junk")
        rig.advance(61)
        await waitFor("the unexpected answer") { outside()?.failure?.contains("not a user id") == true }
        rig.ps("")
        rig.advance(61)
        await waitFor("a good read again") { outside()?.list != nil }
        store.shownHost = "other-host"
        #expect(outside() == nil)
        store.setVisible(.popover, false)
    }

    // A descendant that keeps stdout and stderr open, as a connection master does, must not hold
    // the result: it comes while the descendant still runs, with the deadline an hour away.
    // Mutation: read to EOF after the exit (`let done = false` in `Runner.drain`); the result waits
    // for the descendant, which the time limit ends, red.
    @Test func aLingeringChildDoesNotHoldTheResult() async throws {
        let rig = try Rig()
        let store = rig.store()
        rig.mode("linger")
        rig.deadline.withLock { $0 = .seconds(3600) }
        let lingering: @Sendable () -> pid_t? = {
            pid_t((try? String(contentsOf: rig.dir.appending(path: "linger.pid"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        }
        await withTaskCancellationHandler { await store.hostReader.readAll() } onCancel: { if let p = lingering() { kill(p, SIGKILL) } }
        let p = try #require(lingering())
        #expect(kill(p, 0) == 0, "the lingering child held the result")
        kill(p, SIGKILL)
        #expect(store.hostReader.machines["test-host"]?.state.document?.holds.count == 3)
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct RemoteActionTests {
    /// A store whose `test-host` was read once.
    private func read(_ rig: Rig) async -> (Store, StatusDocument) {
        let store = rig.store()
        await store.hostReader.readAll()
        return (store, store.document(on: "test-host")!)
    }

    // Through the confirmation naming the host, one `ssh` call whose remote string is the PATH
    // line and `cancel <id>`, the one spelling here and there. Mutation: drop the fake's
    // variables from `env -i`; nothing reaches the log, red. Mutation: v1's `cancel -- <id>`; red.
    @Test func aCancelOnTestHostReachesItsRobosled() async throws {
        let rig = try Rig()
        let (store, doc) = await read(rig)
        var asked: [String] = []
        store.ask = { asked.append($0.title); return true }
        let t = doc.tickets[0]
        store.askToCancel(t, host: "test-host")
        await waitFor("the cancel") { !rig.robosledCalls.isEmpty }
        #expect(asked == ["Withdraw the request for \(t.label) on test-host?"])
        #expect(rig.robosledCalls == ["cancel \(t.id)"])
        #expect(rig.sshCalls[1].last == remote + " cancel \(t.id)")
    }

    // `ssh` dies after the command went: "may have happened", the host read again, nothing sent
    // twice. Mutation: retry on noAnswer (`perform` again in `act`); two cancels, red.
    @Test func testNoAnswerRereadsAndNeverRetries() async throws {
        let rig = try Rig()
        let (store, doc) = await read(rig)
        rig.mode("drop")
        await store.hostReader.act(.cancel(RobosledID(doc.tickets[0].id)!), on: "test-host")
        #expect(detail(store)?.failure == "No answer from test-host: the cancel may have happened. Checking…")
        await waitFor("the read after it") { rig.sshCalls.count == 3 }
        #expect(rig.sshCalls[2].last == remote + " status --json")
        #expect(rig.robosledCalls == ["cancel \(doc.tickets[0].id)"])
    }

    // While one runs, the host's other actions wait. Mutation: let `blocked` ignore an action in
    // flight; the mark is sent too, red.
    @Test func aSecondActionWaitsWhileOneRuns() async throws {
        let rig = try Rig()
        let (store, doc) = await read(rig)
        rig.mode("slow")
        let (a, b) = (RobosledID(doc.tickets[0].id)!, RobosledID(doc.tickets[1].id)!)
        let first = Task { await store.hostReader.act(.cancel(a), on: "test-host") }
        await waitFor("the cancel in flight") { store.hostReader.machines["test-host"]?.acting != nil }
        let live = try #require(detail(store))
        #expect(live.waiting[0].state == "Cancelling on test-host…" && live.waiting.allSatisfy { $0.menu.isEmpty && !$0.movable })
        #expect(live.running.allSatisfy { $0.menu.isEmpty && !$0.stoppable && $0.quiet == "waiting for test-host" } && live.watch.blocked)
        await store.hostReader.act(.mark(quiet: true, b, on: true), on: "test-host")
        #expect(detail(store)?.failure == "The mark on test-host was not sent: another action is running there")
        rig.release()
        await first.value
        #expect(rig.robosledCalls == ["cancel \(a)"])
    }

    // A read under way when the cancel ends may show the host from before it: one more is made after
    // it, and the row says "Cancelling" until that one lands.
    // Mutation: do not wait for the read under way; no read follows it, red at the time limit.
    // Mutation: end the words with the command (`acting = nil` before the read); red.
    // Mutation: owe the reads before the wait; the old read counts as one of them, red.
    @Test func anActionIsFollowedByAReadBegunAfterIt() async throws {
        let rig = try Rig()
        let (store, doc) = await read(rig)
        let id = doc.tickets[0].id
        rig.mode("slow")
        store.hostReader.read("test-host")
        await waitFor("a read under way") { rig.sshCalls.count == 2 }
        rig.mode("")
        let act = Task { await store.hostReader.act(.cancel(RobosledID(id)!), on: "test-host") }
        await waitFor("the cancel") { !rig.robosledCalls.isEmpty }
        rig.mode("slow2")
        rig.release()
        await waitFor("the read after it") { rig.sshCalls.count == 4 }
        #expect(detail(store)?.waiting.first { $0.id == id }?.state == "Cancelling on test-host…")
        #expect(store.hostReader.blocked("test-host") == "waiting for test-host")
        try rig.edit { raw in raw["tickets"] = (raw["tickets"] as! [[String: Any]]).filter { $0["id"] as? String != id } }
        rig.release("slow2")
        await act.value
        #expect(detail(store)?.waiting.map(\.id) == doc.tickets.dropFirst().map(\.id) && store.hostReader.blocked("test-host") == nil)
        #expect(store.hostReader.machines["test-host"]?.rereads == 1 && rig.robosledCalls == ["cancel \(id)"])
    }

    // A failed action lets the next one start while it still waits for its read: when that read ends,
    // the second's words stay. Mutation: `acting = nil` after the read whatever the note; red.
    @Test func aFailedActionLeavesTheNextOnesWords() async throws {
        let rig = try Rig()
        let (store, doc) = await read(rig)
        let (a, b) = (RobosledID(doc.tickets[0].id)!, RobosledID(doc.tickets[1].id)!)
        rig.mode("slow")
        store.hostReader.read("test-host")
        await waitFor("a read under way") { rig.sshCalls.count == 2 }
        rig.mode("")
        rig.exit(64)
        let first = Task { await store.hostReader.act(.cancel(a), on: "test-host") }
        await waitFor("its failure") { store.hostReader.machines["test-host"]?.note != nil }
        #expect(store.hostReader.machines["test-host"]?.acting == nil)
        rig.exit(0)
        rig.mode("slow2")
        let second = Task { await store.hostReader.act(.cancel(b), on: "test-host") }
        await waitFor("the second under way") { rig.sshCalls.count == 4 }
        rig.mode("")
        rig.release()
        await first.value
        #expect(detail(store)?.waiting[1].state == "Cancelling on test-host…" && rig.sshCalls.count == 5)
        rig.release("slow2")
        await second.value
        #expect(rig.robosledCalls == ["cancel \(a)", "cancel \(b)"] && store.hostReader.blocked("test-host") == nil)
    }

    // Mutation: a 10 min staleness gate; the minute-old reading still acts, red. Mutation: set no
    // note when the gate refuses after the confirmation; nothing says why, red.
    @Test func aReadingOlderThan60sDisablesActions() async throws {
        let rig = try Rig()
        let (store, doc) = await read(rig)
        rig.advance(61)
        #expect(store.hostReader.blocked("test-host") == "data from 1 min ago")
        #expect(detail(store)?.running.allSatisfy { $0.menu.isEmpty && !$0.reserve.offered } == true)
        await store.hostReader.act(.stop(RobosledID(doc.holds[0].id)!), on: "test-host")
        #expect(rig.robosledCalls.isEmpty && rig.sshCalls.count == 1)
        #expect(detail(store)?.failure == "The stop on test-host was not sent: its data is from 1 min ago")
    }

    // A reading that turns 60 s old while the popover stays open is seen without another change.
    // Mutation: drop `tick &+= 1` from the open loop; no observer hears of it, red.
    @Test func aReadingTurningOldIsSeenWhileOpen() async throws {
        let rig = try Rig()
        let (store, _) = await read(rig)
        store.hostReader.machines["test-host"]?.due = .distantFuture // no read to change it instead
        store.hostReader.setVisible(.popover, true)
        defer { store.hostReader.setVisible(.popover, false) }
        rig.advance(61)
        let heard = Heard()
        withObservationTracking { _ = store.hostReader.blocked("test-host") } onChange: { heard.it.withLock { $0 = true } }
        await waitFor("a change observed") { heard.it.withLock { $0 } }
        #expect(store.hostReader.blocked("test-host") == "data from 1 min ago")
    }

    // An older robosled there answers 64. Mutation: end the stop's words as the others' ("update
    // it"); red.
    @Test func exit64SaysUpdateItOrStopItThere() async throws {
        let rig = try Rig()
        let (store, doc) = await read(rig)
        rig.exit(64)
        let hold = RobosledID(doc.holds[0].id)!
        await store.hostReader.act(.trimTo(hold, mib: 1024), on: "test-host")
        #expect(detail(store)?.failure == "robosled on test-host does not know this action: update it (robosled: fake exit 64)")
        await store.hostReader.act(.stop(hold), on: "test-host")
        #expect(detail(store)?.failure == "robosled on test-host does not know this action: stop it on test-host (robosled: fake exit 64)")
    }

    // Ids come from that host's last document only. Mutation: skip the id check; the cancel of a
    // ticket the host never listed is sent, red.
    @Test func anIDNotInTheHostsLastDocumentIsNotSent() async throws {
        let rig = try Rig()
        let (store, _) = await read(rig)
        await store.hostReader.act(.cancel(RobosledID("01794600000000000000-0000099999-000001")!), on: "test-host")
        #expect(rig.robosledCalls.isEmpty && rig.sshCalls.count == 1)
        #expect(detail(store)?.failure == "The cancel on test-host was not sent: the job is no longer in its reading")
    }

    // Other machines stay within reach whatever this Mac's reading is. Mutation: no miniatures
    // without a live reading here (`document != nil` in `miniatures`' guard); red.
    @Test func machinesShowWithoutThisMacsRobosled() async throws {
        let rig = try Rig()
        let (store, _) = await read(rig)
        await store.ingest(.problem(.notFound))
        #expect(store.miniatures.map(\.mini.line) == ["robosled was not found", "3 running · 3 waiting · 4.6 GiB free of 48 GiB · 0 s ago"])
    }
}

private final class Heard: Sendable { let it = Mutex(false) }
