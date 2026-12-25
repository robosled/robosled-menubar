import AppKit
import Foundation
import Observation
import RobosledKit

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
    /// The `brew upgrade` running now, until it ends or is being stopped.
    private var upgrading: (component: Component, run: Task<RunResult, Never>)?
    var canStop: Bool { upgrading != nil }
    /// Stopped, and not updated since: brew may have left them so that Update cannot finish them.
    private var halfDone: Set<Component> = []

    @ObservationIgnored private let fetch: Fetch?
    @ObservationIgnored private let runner: Runner
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let installed: @MainActor () -> Installed
    @ObservationIgnored private let brew: () -> URL?
    @ObservationIgnored private let appPath: String
    @ObservationIgnored private let log: URL
    @ObservationIgnored private let relaunch: @MainActor () async -> Bool
    @ObservationIgnored private let ask: @MainActor (AlertText.Alert) -> Bool
    @ObservationIgnored private(set) var loop: Task<Void, Never>?

    private static let enabledKey = "checksForUpdates", recordKey = "updateCheck"

    /// `fetch` nil checks nothing, as in a fixture.
    init(fetch: Fetch?, runner: Runner, defaults: UserDefaults?,
         clock: @escaping @Sendable () -> Date = { Date() },
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         installed: @escaping @MainActor () -> Installed,
         brew: @escaping () -> URL? = { Brew.find() },
         appPath: String = Bundle.main.bundlePath,
         log: URL = Updater.logFile,
         relaunch: @escaping @MainActor () async -> Bool = Updater.relaunchApp,
         ask: @escaping @MainActor (AlertText.Alert) -> Bool = Confirm.ask) {
        (self.fetch, self.runner, self.defaults, self.clock, self.sleep) = (fetch, runner, defaults, clock, sleep)
        (self.installed, self.brew, self.appPath, self.log, self.relaunch, self.ask) = (installed, brew, appPath, log, relaunch, ask)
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

    /// What the last update said, for what is still offered: a line goes with its offer, as with
    /// no offer there is no Update to press again.
    var shown: [Said] { said.filter { s in offers.contains { $0.component == s.component } } }

    /// Whether there is an offer, or an update under way: what Update said is shown only with
    /// its offer.
    var hasNews: Bool { !offers.isEmpty || progress != nil }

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
    /// this Mac's `brew` installed the copy in use, else by showing the command to run or the
    /// release page. Said to be updated only when the version Homebrew has installed
    /// changed: `brew upgrade` also succeeds when its tap does not have the release yet. Each
    /// brew is waited for up to a week or until `stop`, the next after it; its output goes to `log`, so quitting
    /// the app does not stop it.
    func update() async {
        let offers = self.offers
        guard !offers.isEmpty, progress == nil else { return }
        said = []
        defer { progress = nil }
        let (robosledAt, brew) = (installed().robosled?.url, self.brew())
        for c in offers.map(\.component) {
            progress = "Looking for \(c.title) in Homebrew…"
            let command = "brew upgrade \(c.brewKind) \(c.tapName)"
            // Whatever this Update says of it but that it is updated, the command stays at hand.
            defer {
                if halfDone.contains(c), !said.contains(where: { $0.command == command }) {
                    said.append(Said(component: c, text: "The update stopped before may be half done. If Update does not help, run in Terminal:", command: command))
                }
            }
            guard let brew, inUse(c, brew: brew, robosledAt: robosledAt) else {
                said.append(byHand(c, robosledAt: robosledAt))
                continue
            }
            guard let before = await Brew.installed(c, brew: brew, runner: runner) else {
                said.append(Said(component: c, text: "Homebrew did not say which \(c.title) it has installed. To update it, run in Terminal:", command: command))
                continue
            }
            guard !before.isEmpty else {
                said.append(byHand(c, robosledAt: robosledAt))
                continue
            }
            progress = "Updating \(c.title) with Homebrew…"
            Log.actions.say("brew upgrade \(c.tapName)")
            try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
            // A brew an earlier app left running keeps the old file; this one gets its own.
            try? FileManager.default.removeItem(at: log)
            let (sh, args) = Brew.logged(brew, Brew.upgrade(c), log: log)
            let run = Task { [runner] in
                await Runner.$stoppable.withValue(true) { await runner.run(sh, args, environment: nil, timeout: .seconds(7 * 24 * 60 * 60)) }
            }
            upgrading = (c, run)
            let r = await run.value
            upgrading = nil
            let after = await Brew.installed(c, brew: brew, runner: runner)
            // Also after Stop: brew may take the interrupt between two steps and finish all the same.
            if r.exitCode == 0, let after, !after.isEmpty, after != before || c == .menubar && waitsToReopen {
                Log.actions.say("brew upgrade \(c.tapName): \(before) to \(after)")
                halfDone.remove(c)
                let reopened = c == .menubar ? await relaunch() : true
                said.append(Said(component: c, text: "Updated \(c.title) to \(after)." + (reopened ? "" : " It did not reopen by itself: quit Robosled and open it again to use it.")))
            } else if r.exitCode == 0, !r.timedOut {
                said.append(Said(component: c, text: "Homebrew has no newer \(c.title) than \(before) yet. It reads its taps about once a day; to read them now, run this in Terminal, then press Update again:", command: "brew update"))
                Log.actions.say("brew upgrade \(c.tapName): still \(before)", failure: true)
            } else if run.isCancelled {
                halfDone.insert(c)
                said.append(Said(component: c, text: "Stopped brew upgrade \(c.brewName). It may be half done: press Update to run it again. If that does not help, run in Terminal:", command: command))
                Log.actions.say("brew upgrade \(c.tapName) stopped, as asked")
            } else {
                // brew's own words are in the log; on stderr is only why `sh` could not open it.
                let words = r.stderr.isEmpty ? (try? Data(contentsOf: log)) ?? Data() : r.stderr
                let last = String(decoding: words, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
                let why = r.timedOut ? "it ran for a week" : "exit \(r.exitCode.map(String.init) ?? "none")"
                said.append(Said(component: c, text: "brew upgrade \(c.brewName) failed (\(why))\(last.isEmpty ? "" : ": " + SafeText.display(last))"))
                Log.actions.say("brew upgrade \(c.tapName) failed (\(why))", failure: true)
            }
            if run.isCancelled { // the app's own update, which comes after robosled's, is dropped too
                if c == .robosled, offers.contains(where: { $0.component == .menubar }) {
                    said.append(Said(component: .menubar, text: "The menu bar was not updated: press Update for it."))
                }
                return
            }
        }
    }

    /// Stops the `brew upgrade` under way, and the components after it, once the person confirms.
    func stop() {
        guard let (c, run) = upgrading, ask(AlertText.stopUpdate(c)), upgrading?.run == run else { return }
        (upgrading, progress) = (nil, "Stopping brew…")
        run.cancel()
    }

    /// Where `brew upgrade` writes, one run at a time: the app's caches.
    nonisolated static var logFile: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: Bundle.main.bundleIdentifier ?? "robosled-menubar").appending(path: "brew-upgrade.log")
    }

    /// Whether the copy `brew` would update is the one in use: robosled from under brew's prefix,
    /// the app at the link Homebrew leaves under its Caskroom to the one it installed.
    private func inUse(_ c: Component, brew: URL, robosledAt: URL?) -> Bool {
        switch c {
        case .robosled: robosledAt.map { $0.resolvingSymlinksInPath().path.hasPrefix(Brew.prefix(brew) + "/") || $0.path.hasPrefix(Brew.prefix(brew) + "/") } ?? false
        case .menubar: Brew.app(brew) == URL(filePath: appPath).resolvingSymlinksInPath().path
        }
    }

    /// The app on disk is newer than this one, which only waits to be reopened. By the app on disk,
    /// not brew's record: an older one put over it by hand would only come back.
    private var waitsToReopen: Bool {
        let info = NSDictionary(contentsOf: URL(filePath: appPath).appending(path: "Contents/Info.plist"))
        guard let disk = (info?["CFBundleShortVersionString"] as? String).flatMap({ Version(tag: $0) }), let app = installed().app else { return false }
        return disk > app
    }

    /// What to do by hand for a copy Homebrew did not install.
    private func byHand(_ c: Component, robosledAt: URL?) -> Said {
        guard c == .robosled else {
            return Said(component: c, text: "To update the menu bar, download the zip from its release page and put the Robosled.app in it in place of this one:", link: c.releasePage)
        }
        if let command = robosledAt.flatMap({ Brew.installScript(for: $0) }) { return Said(component: c, text: "To update robosled, run in Terminal:", command: command) }
        return Said(component: c, text: "Homebrew did not install the robosled in use, \(SafeText.display(robosledAt?.path ?? "")). Put the new release in its place:", link: c.releasePage)
    }

    /// Opens a new copy of the app, from the bundle the cask replaced, then quits this one; false,
    /// and this one stays, when the new copy did not open.
    static func relaunchApp() async -> Bool {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        do { _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) } catch {
            Log.actions.say("reopening the app failed: \(error.localizedDescription)", failure: true)
            return false
        }
        NSApp.terminate(nil)
        return true
    }
}

