import AppKit
import RobosledKit
import Observation

/// The places that show the live view; while any but Settings, which only has the hosts read, is
/// visible the view is at most 2 s behind.
enum Surface: Hashable { case popover, timeline, settings }

/// The one store the views lay out. `RobosledKit` decides; this only keeps what it says.
@MainActor @Observable
final class Store {
    private(set) var reading: StatusReading?
    private(set) var binary: RobosledBinary?
    private(set) var record = RecordSnapshot()
    private(set) var recordState: RecordState = .unknown
    private(set) var report: Report?
    /// The last `status --docker` reading; nil until one is taken. Draw `dockerShown`.
    private(set) var docker: DockerReading?
    /// When `docker` was asked for.
    private(set) var dockerAt: Date?
    private(set) var labelColors = LabelColors()
    /// Holds whose process the app could not read: no stop button, and the quiet line says so.
    /// Only the popover shows it, so it is read only while the popover is visible.
    private(set) var unchecked: Set<String> = []
    /// Chosen in Settings: another `robosled` than the one found.
    private(set) var chosenBinary: URL?
    /// Chosen in Settings, for development: a state directory of its own, passed to every
    /// `robosled` the app runs as `ROBOSLED_STATE_DIR`.
    private(set) var chosenStateDir: URL?
    /// Reserves asked with `trim --to` that no reading shows yet, by hold name; only the actions
    /// and the readings change them.
    var reserves: [String: ReserveAsk] = [:]
    /// The reserve field open on a row; at most one is.
    var editing: ReserveEdit?
    /// A move sent, and the tickets asked to start, until a reading settles them.
    var moving: Move?
    var starting: Set<String> = []
    /// The sent runs asked to end, by id, and when: until they are gone from a reading, or for `cancelShownFor`.
    var cancelling: [RobosledID: Date] = [:]
    /// The waiting row being dragged, and the gap under the pointer: an insertion line there, or
    /// the "Start now" zone (`start`).
    var drag: (id: String, gap: Int?, start: Bool)?
    /// The machine's row being dragged into another place. Its life is the store's, not the view's:
    /// setting nil ends the drag, whatever is left of its press.
    var machineDrag: RowDrag?
    @ObservationIgnored var dragMonitor: Any?
    /// The watchdog's mode asked for, until a reading follows the call.
    var watchAsked: WatchAsk?
    /// The share of this Mac kept free for the person, from the last reading that gave it; kept
    /// while a reading has no `mem`, nil from a robosled older than `robosled memory <pct>%`.
    var reservePct: Int?
    /// This Mac's slider in Settings.
    var reserve = ReserveWriter()
    /// Why the last action failed, said under the lists until `until`.
    var failure: (text: String, until: Date)?
    /// The outside list's last scan; `outsideUnread` when the process table could not be listed.
    var outside: OutsideList?
    var outsideUnread = false
    /// Scans every 5 s while the popover is open, and only then (`scanWhileOpen`).
    @ObservationIgnored var outsideLoop: Task<Void, Never>?
    /// The apps asked to quit: "Quitting…", then "Force Quit…".
    var quitting = Quitting()
    /// Chosen in Settings: the `ssh` hosts shown under Machines, as typed; none by default.
    var hostNames: [String] {
        didSet {
            feed.defaults?.set(hostNames, forKey: Self.hostsKey)
            hostReader.set(hosts: hostNames)
        }
    }
    /// The machine whose detail the popover shows; nil for this Mac.
    var shownHost: String? {
        didSet {
            hostReader.shown = shownHost
            pageColors = nil
            colorPage()
        }
    }
    /// The colours on that machine's page while it is shown: this Mac's, and around them those of the
    /// jobs only that machine has. This Mac's own never move for them.
    private(set) var pageColors: LabelColors?
    /// Asks before an action: a standard alert; a test answers instead.
    @ObservationIgnored var ask: @MainActor (AlertText.Alert) -> Bool = Confirm.ask
    @ObservationIgnored var tell: @MainActor (String) -> Void = Confirm.tell

    @ObservationIgnored let feed: Feed
    let hostReader: HostReader
    /// This Mac's CI pool, from shuntman.
    let poolReader: PoolReader
    @ObservationIgnored private let reader = RecordReader()
    @ObservationIgnored private var source: StatusSource?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var visible: Set<Surface> = []
    @ObservationIgnored private var lastSample: Date?
    @ObservationIgnored private var holdLiveSince: Date?
    @ObservationIgnored private var reportAt: Date?
    @ObservationIgnored private var reportTask: Task<Void, Never>?
    @ObservationIgnored private var dockerTask: Task<Void, Never>?
    /// Asks for `status --docker` at most once in 30 s, and only while the popover is visible.
    @ObservationIgnored private var dockerSource: DockerSource?
    /// One confirmation at a time.
    @ObservationIgnored private var acting = false
    /// Counts the restarts a new choice in Settings makes; what an older loop brings is dropped.
    @ObservationIgnored private(set) var generation = 0
    @ObservationIgnored private var transitions = LogTransitions()

    private static let binaryKey = "robosled", stateDirKey = "stateDirectory", hostsKey = "machines"

    init(feed: Feed) {
        self.feed = feed
        let defaults = feed.defaults
        chosenBinary = defaults?.url(forKey: Self.binaryKey)
        chosenStateDir = defaults?.url(forKey: Self.stateDirKey)
        hostNames = defaults?.stringArray(forKey: Self.hostsKey) ?? []
        hostReader = HostReader(feed: feed)
        poolReader = PoolReader(feed: feed)
        hostReader.set(hosts: hostNames)
        hostReader.landed = { [weak self] in if $0 == self?.shownHost { self?.colorPage() } }
    }

    private func colorPage() {
        guard let shownHost, let doc = document(on: shownHost) else { return }
        let labels = doc.holds.map(\.label) + doc.tickets.map(\.label) + doc.sent.map(\.label)
        var colors = pageColors ?? labelColors
        colors.see(labels, live: Set(labels), palette: Palette.jobColors.count, at: now)
        pageColors = colors
    }

    /// The chosen state directory, as `robosled` reads it from the environment.
    var stateDirOverlay: [String: String] { chosenStateDir.map { ["ROBOSLED_STATE_DIR": $0.path] } ?? [:] }

    /// The feed's runner, with the chosen state directory laid over each run's environment.
    private var runner: Runner {
        let (base, extra) = (feed.runner, stateDirOverlay)
        guard !extra.isEmpty else { return base }
        return Runner { await base.run($0, $1, environment: ($2 ?? [:]).merging(extra) { $1 }, timeout: $3) }
    }

    /// Another `robosled`, or nil for the one found; the app starts over with it.
    func choose(binary url: URL?) {
        chosenBinary = url
        feed.defaults?.set(url, forKey: Self.binaryKey)
        Log.settings.say("robosled chosen: \(url?.path ?? "the one found")")
        restart()
    }

    /// Another state directory, or nil for robosled's own; the app starts over with it.
    func choose(stateDir url: URL?) {
        chosenStateDir = url
        feed.defaults?.set(url, forKey: Self.stateDirKey)
        Log.settings.say("state directory chosen: \(url?.path ?? "robosled's own")")
        restart()
    }

    /// Ends the polling: what the loop, or a run still in flight, brings later is dropped.
    func stopPolling() {
        generation += 1
        loop?.cancel()
        loop = nil
    }

    private func restart() {
        stopPolling()
        (source, binary, report, reportAt, reportTask) = (nil, nil, nil, nil, nil)
        // Asked again at once: another state directory turns Docker reading off, and without a
        // reading Docker's memory would be drawn in outside for the 30 s until the next.
        (docker, dockerAt, dockerSource) = (nil, nil, nil)
        (lastSample, holdLiveSince) = (nil, nil)
        // An action in flight finishes into nothing: what it left pending goes with it.
        (reserves, editing, moving, starting, cancelling, drag, watchAsked) = ([:], nil, nil, [], [:], nil, nil)
        reserve.end()
        (reservePct, reserve) = (nil, ReserveWriter())
        transitions.restarted()
        start()
    }

    var now: Date { feed.clock() }

    /// The Docker reading to draw: none once it is older than `DockerSource.shownFor`, as one
    /// taken before the popover was last closed is.
    var dockerShown: DockerReading? { DockerSource.shown(docker, taken: dockerAt, now: now) }

    /// Docker's VM from the process table, where robosled gives no figure; only once robosled has
    /// answered, as Docker reading may be off. An old answer will do: it says no more than that.
    private var tableVM: OutsideList.Named? { docker.map { !$0.isOff } == true && MemoryBar.docker(dockerShown) == nil ? outside?.dockerVM : nil }

    /// The bar's Docker part: robosled's figure, the VM's footprint, else what the table's VM has in RAM.
    var dockerPartMiB: Int64? { MemoryBar.docker(dockerShown) ?? tableVM?.ramMiB }

    /// The VM's footprint, as the outside rows' sizes are.
    var dockerVMMiB: Int64? { MemoryBar.docker(dockerShown) ?? tableVM?.mib }

    var dockerModel: DockerModel { DockerModel(dockerShown, backend: outside?.dockerBackend, vm: tableVM) }

    var icon: IconState { reading.map(IconState.init) ?? .idle }

    /// The document; a reading of notices alone has none, and feeds nothing.
    var document: StatusDocument? {
        guard case .document(let doc, _) = reading else { return nil }
        return doc
    }

    func start() {
        guard loop == nil else { return }
        let generation = generation
        loop = Task { await run(generation) }
    }

    func setVisible(_ surface: Surface, _ on: Bool) {
        if surface != .timeline { hostReader.setVisible(surface, on) }
        if surface == .settings { return }
        if on { visible.insert(surface) } else { visible.remove(surface) }
        #if DEBUG
        Present.log("visible \(surface) \(on)")
        #endif
        let interval = StatusSource.interval(visible: !visible.isEmpty)
        if on { refreshReport() }
        if on, surface == .popover { checkHolds() }
        if surface == .popover { scanWhileOpen(on); poolReader.setOpen(on); watchDrags(on) }
        guard let source else { return }
        Task {
            await source.setInterval(interval)
            if on { await source.readNow() }
        }
    }

    /// This Mac's document, or with `host` that machine's last.
    func document(on host: String?) -> StatusDocument? { host.map { hostReader.machines[$0]?.state.document } ?? document }

    /// Asks before withdrawing a waiting request, then runs `robosled cancel`, on `host` when given.
    func askToCancel(_ ticket: StatusDocument.Ticket, host: String? = nil) {
        let id = SafeText.display(ticket.id)
        if let host { return remote(AlertText.cancel(ticket, host: host), RobosledID(ticket.id).map { .cancel($0) }, on: host) }
        guard let cid = RobosledID(ticket.id) else { return Log.actions.say("cancel not asked, its id was not understood: ticket \(id)") }
        guard let binary, !acting else { return Log.actions.say("cancel not asked, \(acting ? "another action is in flight" : "no robosled"): ticket \(id)") }
        acting = true
        Log.actions.say("cancel asked: ticket \(id)")
        Task {
            defer { acting = false }
            guard ask(AlertText.cancel(ticket)) else { return Log.actions.say("cancel declined: ticket \(id)") }
            switch await cancel(cid, using: binary, runner: runner) {
            case .requested:
                Log.actions.say("cancel requested: ticket \(id)")
                await source?.readNow() // `status` lists the request, as it does one made elsewhere
            case .refused(let now):
                Log.actions.say("cancel refused, exit 75; status now \(LogTransitions.Kind(now).text): ticket \(id)")
                await ingest(now)
                Confirm.tell(AlertText.cancelRefused(ticketID: ticket.id, now: now))
            case .failed(let problem):
                Log.actions.say("cancel failed: \(AlertText.cancelFailed(problem)) Ticket \(id)", failure: true)
                Confirm.tell(AlertText.cancelFailed(problem))
            }
        }
    }

    /// Checks the hold's process, asks, checks again, and only then sends `SIGTERM`. On another
    /// machine, asks and runs `robosled stop`, which checks the process there.
    func askToStop(_ hold: StatusDocument.Hold, host: String? = nil) {
        if let host { return remote(AlertText.stop(hold, host: host), RobosledID(hold.id).map { .stop($0) }, on: host) }
        let (runner, inspector, name) = (runner, feed.inspector, SafeText.display(hold.name))
        let who = "pid \(hold.pid), started unknown, hold \(name)"
        guard let binary, !acting else { return Log.actions.say("stop not asked, \(acting ? "another action is in flight" : "no robosled"): \(who)") }
        acting = true
        Log.actions.say("stop asked: \(who)")
        Task {
            defer { acting = false }
            let end = await stop(holdName: hold.name, using: binary, runner: runner, inspector: inspector,
                                 ask: { @MainActor [ask] in ask(AlertText.stop(hold, pid: $0, facts: $1)) }, signal: feed.signal)
            // The pid and the start time of one read: the check that ended it, or the last before the signal.
            let who = { (r: (pid: pid_t?, started: Int64?)) in "pid \(r.pid.map(String.init) ?? String(hold.pid)), started \(r.started.map(String.init) ?? "unknown"), hold \(name)" }
            switch end {
            case .notAsked(let c), .notSent(let c):
                guard let words = AlertText.refusal(c) else { return }
                Log.actions.say("stop not sent, \(words.log): \(who(c.read))", failure: words.failure)
                Confirm.tell(words.alert)
            case .declined(let c): Log.actions.say("stop declined: \(who(c.read))")
            case .signalled(let outcome, let c):
                let words = AlertText.stopOutcome(outcome)
                let started = if case .changed(let s) = outcome { s } else { c.read.started }
                Log.actions.say("stop \(words.log): SIGTERM to \(who((c.read.pid, started)))", failure: outcome != .sent)
                if let alert = words.alert { Confirm.tell(alert) }
                await source?.readNow()
            }
        }
    }

    /// Asks `alert`, then runs `action` on `host`; nothing for an id outside the grammar.
    private func remote(_ alert: AlertText.Alert, _ action: RobosledAction?, on host: String) {
        guard let action else { return }
        Task { if ask(alert) { await hostReader.act(action, on: host) } }
    }

    /// Runs `action` with the `robosled` in use; `then` sees how it ended before the next reading
    /// is asked for. A failure is said under the lists for 10 s, escaped; a 64 in the words
    /// `tooOld`. An answer that comes after a new choice in Settings is dropped.
    func act(_ action: RobosledAction, tooOld: String = "robosled on this Mac is too old for this: update it",
             then: (ActionOutcome) -> Void = { _ in }) async {
        let (generation, what) = (generation, action.argv.joined(separator: " "))
        guard let binary else { return fail(what, "robosled was not found") }
        let outcome = await perform(action, via: .local(binary.url), runner: runner)
        guard generation == self.generation else { return }
        then(outcome)
        switch outcome {
        case .done: Log.actions.say("\(what): done")
        case .refused(let line): fail(what, line.isEmpty ? "robosled refused" : SafeText.display(line))
        case .tooOld: fail(what, tooOld)
        case .noAnswer: fail(what, "robosled did not answer in time; it may have acted")
        case .notFound: fail(what, "robosled was not found")
        case .unreachable(let line): fail(what, SafeText.display(line))
        case .authNeeded: fail(what, "ssh asks for a password or a host key")
        }
        await source?.readNow()
    }

    private func fail(_ what: String, _ text: String) {
        showFailure(text)
        Log.actions.say("\(what): \(text)", failure: true)
    }

    /// How long a failure line, or a machine's note, stays.
    static let failureShownFor: TimeInterval = 10

    /// The failure line under the lists, for `failureShownFor`.
    func showFailure(_ text: String) { failure = (text, now.addingTimeInterval(Self.failureShownFor)) }

    /// The one polling loop; a new choice in Settings cancels it from outside and starts another.
    private func run(_ generation: Int) async {
        let source = newSource()
        self.source = source
        await source.setInterval(StatusSource.interval(visible: !visible.isEmpty))
        for await polled in source.readings() where generation == self.generation { await take(polled) }
    }

    private func newSource() -> StatusSource {
        let (find, chosen) = (feed.find, chosenBinary)
        return StatusSource(find: { find(chosen) }, runner: runner)
    }

    /// The `robosled` a reading came from, then the reading.
    private func take(_ p: Polled) async {
        transitions.located(p.binary).map(Log.status.say)
        let appeared = binary == nil && p.binary != nil
        binary = p.binary
        if appeared { refreshReport() }
        await ingest(p.reading)
    }

    #if DEBUG
    /// One reading, the record and the report, outside the poller: a fixture shown once.
    func readOnce() async {
        await take(await newSource().read())
        await reportTask?.value
        await dockerTask?.value
        await hostReader.readAll()
    }
    #endif

    func ingest(_ r: StatusReading) async {
        let at = feed.clock()
        reading = r
        settle(document)
        transitions.reading(r).forEach(Log.status.say)
        let doc = document
        holdLiveSince = doc?.holds.isEmpty == false ? holdLiveSince ?? at : nil
        if visible.contains(.popover) { checkHolds() }
        let dir = feed.stateDir ?? doc.flatMap { $0.stateDir.isEmpty ? nil : URL(filePath: $0.stateDir, directoryHint: .isDirectory) }
        let snapshot = await reader.update(stateDir: dir, doc: doc, at: at)
        if snapshot.newSamples > 0 { lastSample = at }
        record = snapshot
        transitions.read(errors: snapshot.errors).forEach(Log.telemetry.say)
        let labels = (doc?.holds.map(\.label) ?? []) + (doc?.tickets.map(\.label) ?? []) + (doc?.sent.map(\.label) ?? []) + snapshot.runs.attempts.values.map(\.label)
        let live = doc.map { Set($0.holds.map(\.label) + $0.tickets.map(\.label) + $0.sent.map(\.label)) }
        labelColors.see(labels, live: live, palette: Palette.jobColors.count, at: at)
        recordState = feed.record ?? RecordState(now: at, lastSample: lastSample, holdLiveSince: holdLiveSince)
        #if DEBUG
        let summary = doc.map { "holds \($0.holds.count) tickets \($0.tickets.count) attempts \(snapshot.runs.attempts.count)" } ?? "no document"
        Present.log("reading \(icon) \(summary) record \(recordState)")
        #endif
        if !visible.isEmpty { refreshReport() }
        if visible.contains(.popover) { refreshDocker() } // the timeline draws nothing of Docker's
        #if DEBUG
        if let label = Present.askStop, let h = doc?.holds.first(where: { $0.label == label && $0.stoppable == true }) {
            Present.askStop = nil
            askToStop(h)
        }
        #endif
    }

    private func checkHolds() { unchecked = Set((document?.holds ?? []).filter { !canInspect($0, inspector: feed.inspector) }.map(\.name)) }

    /// `robosled status --json --docker`; the source keeps it to once in 30 s while the popover is visible.
    private func refreshDocker() {
        guard let binary else { return }
        let source = dockerSource ?? DockerSource(runner: runner)
        dockerSource = source
        let (generation, at) = (generation, feed.clock())
        dockerTask = Task {
            guard let r = await source.read(binary, at: at), generation == self.generation else { return }
            (docker, dockerAt) = (r, at)
            #if DEBUG
            let model = DockerModel(r)
            Present.log("docker \(model.onMac ?? model.note ?? "none") rows \(model.rows.count)")
            #endif
        }
    }

    /// `robosled report --days 1 --json`, at most once a minute: robosled does the counting.
    private func refreshReport() {
        guard let binary, reportTask == nil, reportAt.map({ !(0..<60).contains(feed.clock().timeIntervalSince($0)) }) ?? true
        else { return }
        let (runner, url, generation) = (runner, binary.url, generation)
        reportTask = Task {
            let r = await runner.run(url, ["report", "--days", "1", "--json"], environment: nil, timeout: .seconds(10))
            guard generation == self.generation else { return }
            if r.exitCode == 0, !r.timedOut, let decoded = try? JSONDecoder().decode(Report.self, from: r.stdout) {
                report = decoded
            }
            reportAt = feed.clock()
            reportTask = nil
        }
    }
}
