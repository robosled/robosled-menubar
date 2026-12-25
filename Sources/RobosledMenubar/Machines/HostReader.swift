import RobosledKit
import Foundation
import Observation

/// Another machine as the app knows it: its readings, when the next is due, and its action.
@MainActor struct Machine {
    var state = HostState()
    /// When the next read is due; nil for at once.
    var due: Date?
    /// The action running there, until it fails or the read made after it ends, and its words:
    /// "Cancelling on test-host…".
    var acting: (action: RobosledAction, words: String)?
    /// How the last action ended when it did not end well, said under the lists for 10 s.
    var note: (text: String, until: Date)?
    /// Reads still owed after an action: at once, then 5 s later.
    var rereads = 0
    /// Its slider in Settings.
    let reserve = ReserveWriter()
    /// Its outside, from `ps` there, read every 60 s while its detail is shown, or why the last read
    /// gave none: never an old list over a failed read. Dropped when its detail closes.
    var outside: RemoteOutside?
    var outsideAt: Date?
}

/// Reads each host of Settings over `ssh` while the popover or Settings is visible, at most every
/// 30 s and one read per host at a time, hosts in parallel; it keeps what it read in memory only. It runs the
/// actions on them too, one at a time per host.
@MainActor @Observable
final class HostReader {
    /// The hosts as typed in Settings, in their order.
    private(set) var hosts: [String] = []
    var machines: [String: Machine] = [:]
    @ObservationIgnored private let feed: Feed
    @ObservationIgnored private var reads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private(set) var loop: Task<Void, Never>?
    /// The action running on each host, by name: it goes on when its host is removed from Settings.
    @ObservationIgnored private var running: [String: Task<ActionOutcome, Never>] = [:]
    /// Told of each reading as it is taken.
    @ObservationIgnored var landed: (String) -> Void = { _ in }
    @ObservationIgnored private var outsideReads: [String: Task<Void, Never>] = [:]
    /// The machine whose detail is shown: only its outside is read, and another's is dropped.
    @ObservationIgnored var shown: String? {
        didSet { if let old = oldValue, old != shown { dropOutside(old) } }
    }
    /// Which of the popover and Settings is visible: either reads the hosts, only the popover their outside.
    @ObservationIgnored private var surfaces: Set<Surface> = []
    /// Counts the seconds the hosts are read: `blocked` reads it, so a reading that turns 60 s old
    /// disables the actions it shows without waiting for another change.
    private(set) var tick = 0

    /// Each host's name in the CI pool as last read, kept with the settings: asleep it cannot say.
    var names: [String: String] { didSet { feed.defaults?.set(names, forKey: "machineNames") } }

    init(feed: Feed) { (self.feed, names) = (feed, feed.defaults?.dictionary(forKey: "machineNames") as? [String: String] ?? [:]) }

    private var now: Date { feed.clock() }

    /// A new list from Settings: a host no longer in it is forgotten, and a read or a reserve's
    /// write of it in flight finishes into nothing.
    func set(hosts new: [String]) {
        hosts = new
        for (h, m) in machines where !new.contains(h) { m.reserve.end() }
        machines = machines.filter { new.contains($0.key) }
        for h in new where machines[h] == nil { machines[h] = Machine() }
    }

    /// Reads while the popover or Settings is visible, each host when due; none once both are hidden.
    func setVisible(_ surface: Surface, _ on: Bool) {
        if on { surfaces.insert(surface) } else { surfaces.remove(surface) }
        loop?.cancel()
        if !surfaces.contains(.popover) { machines.keys.forEach(dropOutside) }
        loop = surfaces.isEmpty ? nil : Task { [weak self] in
            while !Task.isCancelled, let self {
                for h in hosts where machines[h].map({ $0.due.map { now >= $0 } ?? true }) == true { read(h) }
                if surfaces.contains(.popover), let h = shown, let m = machines[h], m.outsideAt.map({ now.timeIntervalSince($0) >= 60 }) ?? true { readOutside(h) }
                tick &+= 1
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Reads `host` now, unless a read of it is in flight.
    func read(_ host: String) {
        guard reads[host] == nil, machines[host] != nil else { return }
        let started = now
        machines[host]?.due = started.addingTimeInterval(30)
        let (runner, ssh) = (feed.runner, feed.ssh)
        reads[host] = Task {
            let status = await readStatus(via: .ssh(host: host, ssh: ssh), runner: runner)
            reads[host] = nil
            guard var m = machines[host] else { return } // a host removed meanwhile takes nothing
            m.state.take(status, host: host, at: now)
            m.rereads = max(0, m.rereads - 1)
            if m.rereads > 0 { m.due = now.addingTimeInterval(5) }
            machines[host] = m
            landed(host)
            if let name = m.state.document?.machine, names[host] != name { names[host] = name }
            if m.state.failure == nil, m.state.document?.mem?.reservePct != nil { m.reserve.settle() }
        }
    }

    /// Reads `host`'s outside with `ps` there, once it has a document whose jobs it leaves out,
    /// unless a read is in flight. One more `ssh` a minute, for the one machine shown.
    func readOutside(_ host: String) {
        guard outsideReads[host] == nil, let doc = machines[host]?.state.document else { return }
        machines[host]?.outsideAt = now
        let (runner, ssh) = (feed.runner, feed.ssh)
        outsideReads[host] = Task {
            let read = await RobosledKit.readOutside(host: host, ssh: ssh, runner: runner, holds: doc.holds, tickets: doc.tickets)
            // Dropped meanwhile (closed, another shown): its task was cancelled, and it lands nowhere,
            // even when a newer read of the same host is in flight.
            guard !Task.isCancelled else { return }
            outsideReads[host] = nil
            machines[host]?.outside = read
        }
    }

    /// Forgets `host`'s outside and any read of it in flight, so the next showing reads afresh.
    private func dropOutside(_ host: String) {
        outsideReads.removeValue(forKey: host)?.cancel()
        machines[host]?.outside = nil
        machines[host]?.outsideAt = nil
    }

    /// `host`'s slider moved. By the end of the write the host was read again, so nothing is being checked.
    func askReserve(_ pct: Int, on host: String) {
        machines[host]?.reserve.ask(pct) { [self] in
            var why: String?
            await act(.reserve(pct: min(max($0, 0), 100)), on: host) { why = $0.replacing(" Checking…", with: "") }
            return why
        }
    }

    /// Runs `action` on `host`, the host captured at the click, only while no other action runs
    /// there, its last reading is at most 60 s old, and every id it carries is in that reading;
    /// then reads it at once and 5 s later; a read under way by then may show the host from before the
    /// action, so it ends first. Nothing is retried. The gate is a convenience against
    /// a double click and old figures: it refuses nothing robosled would not, and a terminal can
    /// run the same command; on that host robosled checks what it needs. Not sent, it says why
    /// under the lists for 10 s: the gate is checked after the confirmation, which can take long.
    /// `then` gets that text, or how an action that did not end well ended, once the host is read.
    func act(_ action: RobosledAction, on host: String, then: (String) -> Void = { _ in }) async {
        guard let m = machines[host] else { return Log.actions.say("\(action.argv[0]) on \(SafeText.display(host)): not sent, not in Settings") }
        let known = { (id: RobosledID) in m.state.document.map { d in d.holds.contains { $0.id == id.description } || d.tickets.contains { $0.id == id.description } } == true }
        if let why = gate(host)?.why ?? (action.ids.allSatisfy(known) ? nil : "the job is no longer in its reading") {
            let text = Words.notSent(action, host: host, why: why)
            machines[host]?.note = (text, now.addingTimeInterval(Store.failureShownFor))
            then(text)
            return Log.actions.say(text)
        }
        machines[host]?.acting = (action, "\(action.word) on \(SafeText.display(host))…")
        // Removed meanwhile, or removed and added again: it ends into nothing.
        let gone = { [self] in machines[host]?.reserve !== m.reserve }
        _ = await running[host]?.value // one from before the host was removed and added again
        guard !gone() else { return }
        let (runner, ssh) = (feed.runner, feed.ssh)
        let run = Task {
            defer { running[host] = nil }
            return await perform(action, via: .ssh(host: host, ssh: ssh), runner: runner)
        }
        running[host] = run
        let outcome = await run.value
        guard !gone() else {
            // One added since was read before this ended: again, once a read under way is over.
            await reads[host]?.value
            return read(host)
        }
        let note = Words.remote(outcome, host: host, action: action)
        Log.actions.say("\(action.argv[0]) on \(SafeText.display(host)): \(note ?? "done")", failure: note != nil)
        machines[host]?.note = note.map { ($0, now.addingTimeInterval(Store.failureShownFor)) }
        if note != nil { machines[host]?.acting = nil } // the note says how it went
        await reads[host]?.value
        machines[host]?.rereads = 2
        read(host)
        await reads[host]?.value
        guard !gone() else { return }
        if let note { then(note) } else { machines[host]?.acting = nil }
    }

    /// Why actions on `host` are disabled now, or nil: one runs there, or no reading is under 60 s old.
    func blocked(_ host: String) -> String? { gate(host)?.shown }

    /// Why actions on `host` wait: as the detail shows it, and as an action not sent says it.
    private func gate(_ host: String) -> (shown: String, why: String)? {
        _ = tick
        guard let m = machines[host] else { return nil }
        if m.acting != nil { return ("waiting for \(SafeText.display(host))", "another action is running there") }
        guard let at = m.state.readAt, m.state.document != nil else { return ("not read yet", "it has not been read yet") }
        let age = now.timeIntervalSince(at), ago = Formatting.duration(age) + " ago"
        return age > 60 ? ("data from \(ago)", "its data is from \(ago)") : nil
    }

    #if DEBUG
    /// Every host read once, for a fixture shown once.
    func readAll() async {
        hosts.forEach(read)
        for t in reads.values { await t.value }
    }
    #endif
}
