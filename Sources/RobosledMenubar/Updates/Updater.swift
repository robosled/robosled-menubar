import AppKit
import Foundation
import Observation
import RobosledKit
import Synchronization

/// Checks GitHub for newer releases of robosled and this app: once a day while checks are on
/// (at launch too, when the last check is a day old; an hour after a failed one), and when asked.
/// Offers what is newer; updates with Homebrew what Homebrew installed, and shows the command for
/// the rest. The control is stated in `Updates.swift`: the API's answer is only displayed and
/// compared.
@MainActor @Observable
final class Updater {
    /// What is installed now: the `robosled` the app uses, and the app's own version.
    struct Installed {
        var robosled: RobosledBinary?
        var app: Version?
    }

    /// What Update did for one component, and the command to run or the page to open when it
    /// could not do it itself.
    struct Said: Equatable {
        let component: Component
        let text: String
        var command: String? = nil
        var link: URL? = nil
    }

    var enabled: Bool {
        didSet {
            defaults?.set(enabled, forKey: Self.enabledKey)
            Log.settings.say("daily update checks \(enabled ? "on" : "off")")
            start()
        }
    }
    private(set) var record: UpdateRecord
    /// The check under way, which Check now and the schedule share.
    private var inFlight: Task<Void, Never>?
    var checking: Bool { inFlight != nil }
    /// What an update is doing now, while it runs.
    private(set) var progress: String?
    /// What the last update did.
    private(set) var said: [Said] = []
    /// A `brew upgrade` still running after `patience`: left to finish, never stopped.
    private(set) var lingering: Component?
    /// Quitting now could stop brew partway: an update runs, or a brew it started has not ended.
    var busy: Bool { progress != nil || lingering != nil }

    /// How long Update waits for one `brew upgrade` before saying it still runs.
    nonisolated static let patience: Duration = .seconds(900)
    /// The runner's timeout for `brew upgrade`: a week, so the app does not stop it in practice.
    nonisolated static let unbounded: Duration = .seconds(7 * 24 * 60 * 60)

    @ObservationIgnored private let fetch: Fetch?
    @ObservationIgnored private let runner: Runner
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let installed: @MainActor () -> Installed
    @ObservationIgnored private let brew: () -> URL?
    @ObservationIgnored private let appPath: String
    @ObservationIgnored private let relaunch: @MainActor () -> Void
    @ObservationIgnored private var loop: Task<Void, Never>?

    private static let enabledKey = "checksForUpdates", recordKey = "updateCheck"

    /// `fetch` nil checks nothing, as in a fixture.
    init(fetch: Fetch?, runner: Runner, defaults: UserDefaults?,
         clock: @escaping @Sendable () -> Date = { Date() },
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         installed: @escaping @MainActor () -> Installed,
         brew: @escaping () -> URL? = { Brew.find() },
         appPath: String = Bundle.main.bundlePath,
         relaunch: @escaping @MainActor () -> Void = Updater.relaunchApp) {
        (self.fetch, self.runner, self.defaults, self.clock, self.sleep) = (fetch, runner, defaults, clock, sleep)
        (self.installed, self.brew, self.appPath, self.relaunch) = (installed, brew, appPath, relaunch)
        enabled = defaults?.object(forKey: Self.enabledKey) as? Bool ?? true
        record = defaults?.data(forKey: Self.recordKey).flatMap { try? JSONDecoder().decode(UpdateRecord.self, from: $0) } ?? UpdateRecord()
    }

    /// What is newer than what is installed, by the last successful check.
    var offers: [UpdateOffer] {
        let now = installed()
        var have: [Component: Version] = [:]
        (have[.robosled], have[.menubar]) = (now.robosled?.version, now.app)
        return UpdateOffer.offers(latest: record.latest, installed: have)
    }

    /// Whether there is an offer, or Update has something to say.
    var hasNews: Bool { !offers.isEmpty || progress != nil || !said.isEmpty }

    /// Runs the daily schedule while checks are on; turning them off ends it, and leaves a check
    /// under way to finish.
    func start() {
        loop?.cancel()
        guard fetch != nil else { return }
        loop = Task { [weak self] in await self?.run() }
    }

    private func run() async {
        while !Task.isCancelled {
            guard let due = UpdateSchedule.next(enabled: enabled, last: record.attempted, failed: record.error != nil, now: clock())
            else { return }
            let wait = due.timeIntervalSince(clock())
            if wait > 0 {
                do { try await sleep(.seconds(wait)) } catch { return }
            } else {
                await check()
            }
        }
    }

    /// Reads both repositories' latest releases, or waits for the read under way. A failure is
    /// said and changes nothing else: the versions found before, and so the offers, stay.
    func check() async {
        guard let fetch else { return }
        let task = inFlight ?? Task {
            var next = record
            do {
                async let core = fetch(Releases.url(.robosled))
                async let app = fetch(Releases.url(.menubar))
                let (a, b) = try await (core, app)
                next.found = [.robosled: try Releases.version(a).description, .menubar: try Releases.version(b).description]
                next.error = nil
                Log.settings.say("update check: robosled \(next.found[.robosled] ?? ""), menu bar \(next.found[.menubar] ?? "")")
            } catch {
                next.error = (error as? UpdateError)?.text ?? "GitHub could not be reached."
                Log.settings.say("update check failed: \(next.error ?? "")", failure: true)
            }
            next.attempted = clock()
            record = next
            if let data = try? JSONEncoder().encode(next) { defaults?.set(data, forKey: Self.recordKey) }
            inFlight = nil
        }
        inFlight = task
        await task.value
    }

    /// Updates each offer, robosled first, as the app restarts after its own: with Homebrew when
    /// this Mac's `brew` installed the copy in use, else by showing the command to run or, for the
    /// app, its release page. Said to be updated only when the version Homebrew has installed
    /// changed: `brew upgrade` also succeeds when its tap does not have the release yet. A brew
    /// still running after `patience` is said so and left to finish; the next one waits for it.
    func update() async {
        let offers = self.offers
        guard !offers.isEmpty, !busy else { return }
        said = []
        defer { progress = nil }
        let (robosledAt, brew) = (installed().robosled?.url, self.brew())
        for c in offers.map(\.component) {
            progress = "Looking for \(c.title) in Homebrew…"
            guard let brew, inUse(c, brew: brew, robosledAt: robosledAt),
                  let before = await Brew.installed(c, brew: brew, runner: runner)
            else {
                said.append(c == .robosled
                    ? Said(component: c, text: "To update robosled, run in Terminal:", command: Brew.manual(robosledAt: robosledAt))
                    : Said(component: c, text: "To update the menu bar, download the zip from its release page and put the Robosled.app in it in place of this one:", link: Brew.releasePage))
                continue
            }
            progress = "Updating \(c.title) with Homebrew…"
            Log.actions.say("brew upgrade \(c.tapName)")
            let run = Task { [runner] in await runner.run(brew, Brew.upgrade(c), environment: nil, timeout: Self.unbounded) }
            guard let r = await Self.result(of: run, within: Self.patience, sleep: sleep) else {
                lingering = c
                said.append(Said(component: c, text: "brew upgrade \(c.brewName) is still running after 15 minutes. It goes on in the background; the app says here when it ends."))
                Log.actions.say("brew upgrade \(c.tapName) still running after 15 minutes", failure: true)
                Task {
                    let r = await run.value
                    said.removeAll { $0.component == c }
                    await conclude(c, r, before: before, brew: brew)
                    lingering = nil
                }
                return
            }
            await conclude(c, r, before: before, brew: brew)
        }
    }

    /// Says what one `brew upgrade` did, and relaunches the app after its own.
    private func conclude(_ c: Component, _ r: RunResult, before: String, brew: URL) async {
        let after = await Brew.installed(c, brew: brew, runner: runner)
        if r.exitCode == 0, !r.timedOut, let after, after != before {
            said.append(Said(component: c, text: "Updated \(c.title) to \(after)."))
            Log.actions.say("brew upgrade \(c.tapName): \(before) to \(after)")
            if c == .menubar { relaunch() }
        } else if r.exitCode == 0, !r.timedOut {
            said.append(Said(component: c, text: "Homebrew has no newer \(c.title) than \(before) yet. It reads its taps about once a day; to read them now, run this in Terminal, then press Update again:", command: "brew update"))
            Log.actions.say("brew upgrade \(c.tapName): still \(before)", failure: true)
        } else {
            let last = String(decoding: r.stderr, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
            let why = r.timedOut ? "it ran for a week" : "exit \(r.exitCode.map(String.init) ?? "none")"
            said.append(Said(component: c, text: "brew upgrade \(c.brewName) failed (\(why))\(last.isEmpty ? "" : ": " + SafeText.display(last))"))
            Log.actions.say("brew upgrade \(c.tapName) failed (\(why))", failure: true)
        }
    }

    /// The run's result, or nil when it is still running after `limit`: it is left to run.
    private static func result(of run: Task<RunResult, Never>, within limit: Duration,
                               sleep: @escaping @Sendable (Duration) async throws -> Void) async -> RunResult? {
        await withCheckedContinuation { (k: CheckedContinuation<RunResult?, Never>) in
            let once = Once(k)
            let timer = Task {
                do { try await sleep(limit) } catch { return }
                once.resume(nil)
            }
            Task {
                once.resume(await run.value)
                timer.cancel()
            }
        }
    }

    /// Whether the copy `brew` would update is the one in use: robosled from under brew's prefix,
    /// the app from an Applications folder.
    private func inUse(_ c: Component, brew: URL, robosledAt: URL?) -> Bool {
        switch c {
        case .robosled: robosledAt.map { $0.resolvingSymlinksInPath().path.hasPrefix(Brew.prefix(brew) + "/") || $0.path.hasPrefix(Brew.prefix(brew) + "/") } ?? false
        case .menubar: (appPath as NSString).deletingLastPathComponent.hasSuffix("/Applications")
        }
    }

    /// Opens a new copy of the app, from the bundle the cask replaced, then quits this one.
    static func relaunchApp() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}

/// A continuation resumed by the first of two racers.
private final class Once: Sendable {
    private let k: Mutex<CheckedContinuation<RunResult?, Never>?>

    init(_ k: CheckedContinuation<RunResult?, Never>) { self.k = Mutex(k) }

    func resume(_ r: RunResult?) { k.withLock { $0.take() }?.resume(returning: r) }
}
