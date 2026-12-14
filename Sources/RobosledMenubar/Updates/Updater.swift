import AppKit
import Foundation
import Observation
import RobosledKit

/// Checks GitHub for newer releases of robosled and this app: once a day while checks are on
/// (at launch too, when the last check is a day old), and when asked. Offers what is newer;
/// updates with Homebrew what Homebrew installed, and shows the command for the rest.
/// The control is stated in `Updates.swift`: the API's answer is only displayed and compared.
@MainActor @Observable
final class Updater {
    /// What is installed now: the `robosled` the app uses, and the app's own version.
    struct Installed {
        var robosled: RobosledBinary?
        var app: Version?
    }

    /// One command to run in Terminal, for a component Homebrew did not install.
    struct Manual: Equatable {
        let component: Component
        let command: String
    }

    var enabled: Bool {
        didSet {
            defaults?.set(enabled, forKey: Self.enabledKey)
            Log.settings.say("daily update checks \(enabled ? "on" : "off")")
            start()
        }
    }
    private(set) var record: UpdateRecord
    private(set) var checking = false
    /// What an update is doing now, while it runs.
    private(set) var progress: String?
    /// What the last update did.
    private(set) var outcome: [String] = []
    /// The commands to run by hand, after Update found components Homebrew did not install.
    private(set) var manual: [Manual] = []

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
    var offers: [Offer] {
        let now = installed()
        var have: [Component: Version] = [:]
        have[.robosled] = now.robosled?.version
        have[.menubar] = now.app
        return Offer.offers(latest: record.latest, installed: have)
    }

    /// Runs the daily schedule while checks are on; turning them off ends it.
    func start() {
        loop?.cancel()
        guard fetch != nil else { return }
        loop = Task { [weak self] in await self?.run() }
    }

    private func run() async {
        while !Task.isCancelled {
            guard let due = UpdateSchedule.next(enabled: enabled, last: record.attempted, now: clock()) else { return }
            let wait = due.timeIntervalSince(clock())
            if wait > 0 {
                do { try await sleep(.seconds(wait)) } catch { return }
                continue
            }
            await check()
        }
    }

    /// Reads both repositories' releases. A failure is said and changes nothing else: the
    /// versions found before, and so the offers, stay as they were.
    func check() async {
        guard let fetch, !checking else { return }
        checking = true
        defer { checking = false }
        async let core = fetch(Releases.url(.robosled))
        async let app = fetch(Releases.url(.menubar))
        let (a, b) = await (core, app)
        var next = record
        next.attempted = clock()
        do {
            guard case .ok(let coreData) = a else { throw Failure(a) }
            guard case .ok(let appData) = b else { throw Failure(b) }
            let (newCore, newApp) = (try Releases.newest(coreData), try Releases.newest(appData))
            (next.error, next.checked) = (nil, next.attempted)
            (next.robosled, next.menubar) = (newCore?.description, newApp?.description)
            Log.settings.say("update check: robosled \(next.robosled ?? "none"), menu bar \(next.menubar ?? "none")")
        } catch {
            next.error = (error as? Failure)?.text ?? "GitHub's answer could not be read."
            Log.settings.say("update check failed: \(next.error ?? "")", failure: true)
        }
        record = next
        if let data = try? JSONEncoder().encode(next) { defaults?.set(data, forKey: Self.recordKey) }
    }

    private struct Failure: Error {
        let text: String
        init(_ result: Fetch.Result) { text = if case .failed(let t) = result { t } else { "" } }
    }

    /// Updates each offer: with Homebrew when this Mac's `brew` installed it (and, for robosled,
    /// installed the one in use), else by showing the command to run. The menu bar comes last,
    /// as the app restarts after it.
    func update() async {
        let offers = self.offers
        guard !offers.isEmpty, progress == nil else { return }
        (outcome, manual) = ([], [])
        let robosledAt = installed().robosled?.url
        var viaBrew: [Component] = []
        for offer in offers {
            progress = "Looking for \(offer.component.title) in Homebrew…"
            if let brew = brew(), await managed(offer.component, brew: brew, robosledAt: robosledAt) {
                viaBrew.append(offer.component)
            } else {
                manual.append(Manual(component: offer.component, command: Brew.manual(offer.component, robosledAt: robosledAt)))
            }
        }
        defer { progress = nil }
        guard let brew = brew() else { return }
        for c in viaBrew {
            progress = c == .menubar ? "Updating the menu bar with Homebrew; it restarts when done…" : "Updating robosled with Homebrew…"
            Log.actions.say("brew upgrade \(c.tapName)")
            let r = c == .menubar
                ? await runner.run(URL(filePath: "/bin/sh"), ["-c", Brew.selfUpgradeScript, brew.path, c.tapName, appPath], environment: nil, timeout: .seconds(900))
                : await runner.run(brew, Brew.upgrade(c), environment: nil, timeout: .seconds(900))
            if r.exitCode == 0 && !r.timedOut {
                outcome.append("\(c == .robosled ? "robosled" : "The menu bar") is updated.")
                Log.actions.say("brew upgrade \(c.tapName): done")
                if c == .menubar { relaunch() }
            } else {
                let last = String(decoding: r.stderr, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
                let why = r.timedOut ? "it took longer than 15 minutes" : "exit \(r.exitCode.map(String.init) ?? "none")"
                outcome.append("brew upgrade \(c.brewName) failed (\(why))\(last.isEmpty ? "" : ": " + SafeText.display(last))")
                Log.actions.say("brew upgrade \(c.tapName) failed (\(why))", failure: true)
            }
        }
    }

    /// Whether `brew` installed this component, and the copy that would be updated is the one
    /// in use: robosled from under brew's prefix, the app from an Applications folder.
    private func managed(_ c: Component, brew: URL, robosledAt: URL?) async -> Bool {
        let inUse: Bool = switch c {
        case .robosled: robosledAt.map { $0.resolvingSymlinksInPath().path.hasPrefix(Brew.prefix(brew) + "/") || $0.path.hasPrefix(Brew.prefix(brew) + "/") } ?? false
        case .menubar: (appPath as NSString).deletingLastPathComponent.hasSuffix("/Applications")
        }
        return inUse ? await Brew.installs(c, brew: brew, runner: runner) : false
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
