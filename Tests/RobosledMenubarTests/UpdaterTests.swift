import Foundation
import RobosledKit
import Synchronization
import Testing
@testable import RobosledMenubar

/// GitHub stubbed at the fetch, `brew` a real executable the real runner starts: a script in a
/// directory of its own that records every call, answers `list` with the version in `has-NAME`,
/// and on `upgrade` says so on stdout, exits with `upgrade-exit` and, after a success, or before it
/// hangs with `early`, writes `upgrade-to` there.
private final class UpdateRig: Sendable {
    let dir: URL
    let fetches = Mutex<[URL]>([])
    let answer: Mutex<[String: Result<Data, UpdateError>]>
    /// While set, a fetch waits for it to clear.
    let held = Mutex(false)
    let sleeps = Mutex<[Duration]>([])
    let clock = TestClock(Date(timeIntervalSince1970: 1_797_000_000))
    let relaunched = Mutex(0)
    /// Whether the new copy opens; how often the clock was read; how long brew's upgrades may run.
    let opens = Mutex(true), clockReads = Mutex(0), patience = Mutex<[Duration]>([])

    init(robosled: String = "v1.1.0", menubar: String = "v0.5.0", brewHas: [String: String] = [:],
         upgradeExit: Int = 0, upgradeTo: String? = "2.0.0") throws {
        dir = FileManager.default.temporaryDirectory.appending(path: "updater-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir.appending(path: "bin"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appending(path: "Applications/Robosled.app"), withIntermediateDirectories: true)
        let release = { (tag: String) in Result<Data, UpdateError>.success(Data(#"{"tag_name":"\#(tag)"}"#.utf8)) }
        answer = Mutex(["robosled/robosled": release(robosled), "robosled/robosled-menubar": release(menubar)])
        for (name, version) in brewHas { try version.write(to: dir.appending(path: "bin/has-\(name)"), atomically: true, encoding: .utf8) }
        try "\(upgradeExit)".write(to: dir.appending(path: "bin/upgrade-exit"), atomically: true, encoding: .utf8)
        if let upgradeTo { try upgradeTo.write(to: dir.appending(path: "bin/upgrade-to"), atomically: true, encoding: .utf8) }
        try """
        #!/bin/sh
        d="$(dirname "$0")"
        echo "$*" >>"$d/calls"
        for last; do :; done
        name="${last##*/}"
        case "$1" in
            list)
                [ -f "$d/list-fails" ] && { echo "Error: brew is broken" >&2; exit 1; }
                [ -f "$d/has-$name" ] || exit 1 # as brew does, without a word
                echo "$name $(cat "$d/has-$name")"; exit 0 ;;
            upgrade)
                echo "==> Upgrading $name"
                [ -f "$d/early" ] && cp "$d/upgrade-to" "$d/has-$name"
                [ -s "$d/hangs" ] && trap : INT # goes on once its child has ended
                [ -f "$d/hangs" ] && sh -c 'echo downloading; exec sleep 100'
                code=$(cat "$d/upgrade-exit")
                [ "$code" = 0 ] || { echo "upgrade failed here" >&2; exit "$code"; }
                [ -f "$d/upgrade-to" ] && cp "$d/upgrade-to" "$d/has-$name"
                exit 0 ;;
        esac
        exit 2
        """.write(to: brew, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
        try installCask(at: appPath)
        try putApp("0.4.0")
    }

    /// The app of this version at its place on disk.
    func putApp(_ version: String) throws {
        let contents = URL(filePath: appPath).appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version], format: .xml, options: 0).write(to: contents.appending(path: "Info.plist"))
    }

    /// Homebrew leaves a link to the app it installed under its Caskroom.
    func installCask(at app: String) throws {
        let room = dir.appending(path: "Caskroom/robosled-menubar")
        try? FileManager.default.removeItem(at: room)
        try FileManager.default.createDirectory(at: room.appending(path: "0.4.0"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: room.appending(path: "0.4.0/Robosled.app").path, withDestinationPath: app)
    }

    var runner: Runner {
        Runner { exe, args, env, timeout in
            if exe.path == "/bin/sh" { self.patience.withLock { $0.append(timeout) } }
            return await Runner.process.run(exe, args, environment: env, timeout: timeout)
        }
    }

    deinit { try? FileManager.default.removeItem(at: dir) }

    var brew: URL { dir.appending(path: "bin/brew") }
    var appPath: String { dir.appending(path: "Applications/Robosled.app").path }
    /// What `brew` was asked, one line per run.
    var calls: [String] {
        ((try? String(contentsOf: dir.appending(path: "bin/calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
    var fetched: Int { fetches.withLock { $0.count } }
    /// Where Update has brew write.
    var log: URL { dir.appending(path: "Caches/brew-upgrade.log") }

    var fetch: Fetch {
        Fetch { url in
            self.fetches.withLock { $0.append(url) }
            while self.held.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            let repo = url.path.replacingOccurrences(of: "/repos/", with: "").replacingOccurrences(of: "/releases/latest", with: "")
            return try (self.answer.withLock { $0[repo] } ?? .failure(UpdateError("unexpected \(url)"))).get()
        }
    }

    @MainActor func updater(robosledAt: URL? = nil, app: Version? = Version(0, 4, 0), defaults: UserDefaults? = nil, brewFound: Bool = true,
                            ask: @escaping @MainActor (AlertText.Alert) -> Bool = { _ in Issue.record("nothing asks here"); return false }) async -> Updater {
        let answers = Runner { _, _, _, _ in RunResult(exitCode: 0, stdout: Data("robosled 1.0.0 (protocol formats: 8)".utf8)) }
        let binary = await RobosledBinary.probe(robosledAt ?? dir.appending(path: "bin/robosled"), runner: answers)
        return Updater(
            fetch: fetch, runner: runner, defaults: defaults,
            clock: { self.clockReads.withLock { $0 += 1 }; return self.clock.now },
            sleep: { d in
                self.sleeps.withLock { $0.append(d) }
                try await Task.sleep(for: .seconds(3600))
            },
            installed: { Updater.Installed(robosled: binary, app: app) },
            brew: { brewFound ? self.brew : nil }, appPath: appPath, log: log,
            relaunch: { self.relaunched.withLock { $0 += 1 }; return self.opens.withLock { $0 } }, ask: ask)
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct UpdaterTests {
    // A check reads both repositories' latest releases and offers what is newer. Mutation:
    // compare the menu bar against robosled's release; red.
    @Test func aCheckOffersWhatIsNewer() async throws {
        let rig = try UpdateRig()
        let updater = await rig.updater()
        await updater.check()
        #expect(Set(rig.fetches.withLock { $0.map(\.absoluteString) }) == [
            "https://api.github.com/repos/robosled/robosled/releases/latest",
            "https://api.github.com/repos/robosled/robosled-menubar/releases/latest",
        ])
        #expect(updater.offers == [UpdateOffer(.robosled, latest: Version(1, 1, 0)), UpdateOffer(.menubar, latest: Version(0, 5, 0))])
        #expect(UpdateWords.offers(updater.offers) == "robosled 1.1.0, menu bar 0.5.0")
        #expect(updater.record.error == nil && updater.record.attempted == rig.clock.now)
    }

    /// The schedule has ended by itself.
    private func scheduleEnds(_ updater: Updater) async {
        var ended = false
        Task { await updater.loop?.value; ended = true }
        await waitFor("the schedule's end") { ended }
    }

    // At launch a check is due when the last is a day old; then the loop sleeps a day. Turning
    // checks off ends the loop with no further check; turning them on checks once the day is
    // up. Mutation: start the loop whatever the toggle; it sleeps on, red at the time limit.
    @Test func theDailyScheduleFollowsTheToggle() async throws {
        let rig = try UpdateRig()
        let suite = "updater-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let updater = await rig.updater(defaults: defaults)
        #expect(updater.enabled)
        updater.start()
        await waitFor { rig.sleeps.withLock { !$0.isEmpty } }
        #expect(rig.fetched == 2)
        #expect(rig.sleeps.withLock { $0 } == [.seconds(24 * 60 * 60)])

        updater.enabled = false
        #expect(defaults.object(forKey: "checksForUpdates") as? Bool == false)
        rig.clock.advance(2 * 24 * 60 * 60)
        await scheduleEnds(updater)
        #expect(rig.fetched == 2)

        // A new launch with the same defaults: off, so nothing is read.
        let again = await rig.updater(defaults: defaults)
        #expect(!again.enabled)
        again.start()
        await scheduleEnds(again)
        #expect(rig.fetched == 2)
        #expect(again.record.attempted != nil)

        again.enabled = true
        await waitFor { rig.fetched == 4 }
        #expect(rig.fetched == 4)
    }

    // Within the day, a launch does not check. Mutation: check at every launch; red.
    @Test func aRecentCheckIsNotRepeatedAtLaunch() async throws {
        let rig = try UpdateRig()
        let suite = "updater-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        await rig.updater(defaults: defaults).check()
        rig.clock.advance(3600)
        let next = await rig.updater(defaults: defaults)
        next.start()
        await waitFor { rig.sleeps.withLock { !$0.isEmpty } }
        #expect(rig.fetched == 2)
        #expect(rig.sleeps.withLock { $0 } == [.seconds(23 * 60 * 60)])
        #expect(next.offers.count == 2)
    }

    // Check now while the schedule's check is under way, or the schedule while Check now's is:
    // one read, which both wait for, and the main actor free meanwhile. Mutation: a check that
    // returns while another is under way (the loop then spins on the main actor). That mutant
    // hangs rather than fails: the time limit cannot interrupt a main actor that never yields, so
    // what ends the run is the CI test step's 10-minute timeout.
    @Test func checksUnderWayAreShared() async throws {
        let rig = try UpdateRig()
        rig.held.withLock { $0 = true }
        let updater = await rig.updater()
        let now = Task { await updater.check() }
        await waitFor { rig.fetched == 2 }
        let reads = rig.clockReads.withLock { $0 }
        updater.start()
        // The schedule reads the clock and joins the check in one go on the main actor.
        await waitFor("the schedule") { rig.clockReads.withLock { $0 } > reads }
        #expect(updater.checking && rig.fetched == 2)
        rig.held.withLock { $0 = false }
        await now.value
        await waitFor { rig.sleeps.withLock { !$0.isEmpty } }
        #expect(!updater.checking && rig.fetched == 2)
        #expect(rig.sleeps.withLock { $0 } == [.seconds(24 * 60 * 60)])
    }

    // Turning checks off while one is under way lets it finish: no "cancelled" error.
    @Test func turningChecksOffLetsACheckFinish() async throws {
        let rig = try UpdateRig()
        rig.held.withLock { $0 = true }
        let updater = await rig.updater()
        updater.start()
        await waitFor { rig.fetched == 2 }
        updater.enabled = false
        rig.held.withLock { $0 = false }
        await waitFor { !updater.checking }
        #expect(updater.record.error == nil && updater.offers.count == 2)
    }

    // A failed check says why and changes nothing else: the versions found before and the
    // offers stay, and no brew runs. The schedule tries again an hour later. Mutation: clear the
    // versions on failure; red.
    @Test func aFailedCheckShowsTheErrorAndChangesNothing() async throws {
        let rig = try UpdateRig()
        let updater = await rig.updater()
        await updater.check()
        let before = (updater.record.found, updater.offers)

        rig.answer.withLock { $0["robosled/robosled-menubar"] = .failure(UpdateError("GitHub answered 403")) }
        rig.clock.advance(25 * 60 * 60)
        updater.start()
        await waitFor { rig.sleeps.withLock { !$0.isEmpty } }
        #expect(updater.record.error == "GitHub answered 403")
        #expect(updater.record.attempted == rig.clock.now)
        #expect((updater.record.found, updater.offers) == before)
        #expect(UpdateWords.result(updater.record, offers: updater.offers).hasSuffix("failed: GitHub answered 403"))
        #expect(rig.sleeps.withLock { $0 } == [.seconds(60 * 60)])

        rig.answer.withLock { $0["robosled/robosled-menubar"] = .success(Data("not json".utf8)) }
        await updater.check()
        #expect(updater.record.error == "GitHub's answer could not be read.")
        #expect(updater.offers == before.1)
        #expect(rig.calls.isEmpty)
    }

    // Installed with Homebrew: Update runs brew upgrade for just those names, robosled first,
    // and says each is updated once the version brew has installed changed; the app relaunches
    // after its own. Mutation: upgrade without asking brew list; red in the next tests.
    @Test func homebrewInstallsAreUpgradedWithBrew() async throws {
        let rig = try UpdateRig(brewHas: ["robosled": "1.0.0", "robosled-menubar": "0.4.0"])
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        #expect(rig.calls == [
            "list --versions --formula robosled", "upgrade --formula --no-ask robosled/tap/robosled", "list --versions --formula robosled",
            "list --versions --cask robosled-menubar", "upgrade --cask --no-ask --no-quit robosled/tap/robosled-menubar",
            "list --versions --cask robosled-menubar",
        ])
        #expect(updater.said.map(\.text) == ["Updated robosled to 2.0.0.", "Updated menu bar to 2.0.0."])
        #expect(updater.progress == nil && rig.relaunched.withLock { $0 } == 1)
        // Mutation: stop brew after 15 minutes again; red.
        #expect(rig.patience.withLock { $0.count == 2 && $0.allSatisfy { $0 >= .seconds(24 * 60 * 60) } })
    }

    // The new copy does not open: this one stays, and says what to do.
    // Mutation: ignore whether it opened; the words end at "2.0.0.", red.
    @Test func aRelaunchThatFailsIsSaid() async throws {
        let rig = try UpdateRig(robosled: "v1.0.0", brewHas: ["robosled-menubar": "0.4.0"])
        rig.opens.withLock { $0 = false }
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        let words = ["Updated menu bar to 2.0.0. It did not reopen by itself: quit Robosled and open it again to use it."]
        #expect(updater.shown.map(\.text) == words)
        try rig.putApp("2.0.0")
        // Update again: brew has nothing newer, and reopening is still what is left.
        // Mutation: take only a changed version as updated; it says brew has nothing newer, red.
        await updater.update()
        #expect(updater.shown.map(\.text) == words && rig.relaunched.withLock { $0 } == 2)
    }

    // The cask's app is in /Applications, the one running in another folder of that name: brew
    // would update the other copy. Mutation: take any Applications folder as the cask's; red.
    @Test func anAppThatIsNotTheCasksIsNotUpgraded() async throws {
        let rig = try UpdateRig(robosled: "v1.0.0", brewHas: ["robosled-menubar": "0.4.0"])
        let other = rig.dir.appending(path: "other/Applications/Robosled.app")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try rig.installCask(at: other.path)
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        #expect(rig.calls.isEmpty && updater.said.map(\.link) == [Component.menubar.releasePage])
    }

    // brew never ran, as sh could not open its log: what sh says, not the last run's line.
    // Mutation: read the log alone; the words end at "(exit 1)", red.
    @Test func aLogThatCannotBeOpenedIsSaid() async throws {
        let rig = try UpdateRig(menubar: "v0.4.0", brewHas: ["robosled": "1.0.0"])
        try Data().write(to: rig.log.deletingLastPathComponent()) // a file where the log's folder goes
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        #expect(rig.calls.allSatisfy { $0.hasPrefix("list") })
        #expect(updater.said.first?.text.hasPrefix("brew upgrade robosled failed (exit 1): ") == true)
        #expect(updater.said.first?.text.contains("brew-upgrade.log") == true)
    }

    // A brew left by an earlier app still writes to its log: the next run has a file of its own.
    // Mutation: leave the old file in place (no `removeItem`); its writer's line lands in the new
    // run's log, red.
    @Test func aRunDoesNotShareItsLogWithAnOlderOne() async throws {
        let rig = try UpdateRig(menubar: "v0.4.0", brewHas: ["robosled": "1.0.0"])
        try FileManager.default.createDirectory(at: rig.log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("old\n".utf8).write(to: rig.log)
        let older = try FileHandle(forWritingTo: rig.log)
        try older.seekToEnd()
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        try older.write(contentsOf: Data("older brew\n".utf8))
        #expect(try String(contentsOf: rig.log, encoding: .utf8) == "==> Upgrading robosled\n")
    }

    // A tap that does not have the release yet: brew upgrade succeeds and changes nothing, which
    // is said as such, and the app does not relaunch. Mutation: take exit 0 as updated; red.
    @Test func aStaleTapIsNoUpdate() async throws {
        let rig = try UpdateRig(brewHas: ["robosled": "1.0.0", "robosled-menubar": "0.4.0"], upgradeTo: nil)
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        // Homebrew reads its taps about once a day: brew update reads them now.
        // Mutation: drop the command; red.
        let words = "It reads its taps about once a day; to read them now, run this in Terminal, then press Update again:"
        #expect(updater.said == [Updater.Said(component: .robosled, text: "Homebrew has no newer robosled than 1.0.0 yet. " + words, command: "brew update"),
                                 Updater.Said(component: .menubar, text: "Homebrew has no newer menu bar than 0.4.0 yet. " + words, command: "brew update")])
        #expect(rig.relaunched.withLock { $0 } == 0)
    }

    // Not installed with Homebrew: nothing is upgraded, and the command to run is shown; for the
    // app, installed from the zip, its release page, as `brew install --cask` refuses an app it
    // did not install.
    @Test func otherInstallsShowTheCommand() async throws {
        let rig = try UpdateRig()
        try rig.installCask(at: "/Applications/Another.app")
        let home = FileManager.default.homeDirectoryForCurrentUser
        let updater = await rig.updater(robosledAt: home.appending(path: ".local/bin/robosled"))
        await updater.check()
        await updater.update()
        #expect(rig.calls.isEmpty)
        #expect(updater.said == [
            Updater.Said(component: .robosled, text: "To update robosled, run in Terminal:",
                         command: "curl -fsSL https://raw.githubusercontent.com/robosled/robosled/main/install.sh | sh"),
            Updater.Said(component: .menubar, text: "To update the menu bar, download the zip from its release page and put the Robosled.app in it in place of this one:",
                         link: Component.menubar.releasePage),
        ])
        #expect(rig.relaunched.withLock { $0 } == 0)
    }

    // The copies in use are Homebrew's, but `brew list` fails: nothing is upgraded, and nothing is
    // said of who installed them. Mutation: treat a failed brew list as installed; red.
    // Mutation: say what is said of a copy from elsewhere; red.
    @Test func aBrewThatDoesNotAnswerIsNotTakenForAnotherInstall() async throws {
        let rig = try UpdateRig()
        try Data().write(to: rig.dir.appending(path: "bin/list-fails"))
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        #expect(rig.calls == ["list --versions --formula robosled", "list --versions --cask robosled-menubar"])
        #expect(updater.said == [
            Updater.Said(component: .robosled, text: "Homebrew did not say which robosled it has installed. To update it, run in Terminal:", command: "brew upgrade --formula robosled/tap/robosled"),
            Updater.Said(component: .menubar, text: "Homebrew did not say which menu bar it has installed. To update it, run in Terminal:", command: "brew upgrade --cask robosled/tap/robosled-menubar"),
        ])
    }

    // A robosled put by hand under brew's prefix: brew answers that it has none, and `brew upgrade`
    // would refuse. Mutation: take that for no answer; it offers the upgrade, red.
    @Test func aRobosledPutUnderBrewsPrefixByHandGetsItsReleasePage() async throws {
        let rig = try UpdateRig(menubar: "v0.4.0")
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        #expect(rig.calls == ["list --versions --formula robosled"])
        #expect(updater.said.map(\.link) == [Component.robosled.releasePage] && updater.said.first?.command == nil)
    }

    // An older app put over Homebrew's by hand: brew's record is newer, the app on disk is not, so
    // it is not reopened. Mutation: compare brew's record with the running app; it relaunches, red.
    @Test func anOlderAppOnDiskIsNotReopened() async throws {
        let rig = try UpdateRig(robosled: "v1.0.0", brewHas: ["robosled-menubar": "0.5.0"], upgradeTo: nil)
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        #expect(rig.relaunched.withLock { $0 } == 0 && updater.said.first?.text.hasPrefix("Updated") == false)
    }

    // Once the person has done what Update said, by hand, the line goes with the offer: with no
    // offer there is no Update to press again. Mutation: show `said` whatever is offered; red.
    @Test func whatUpdateSaidGoesWithTheOffer() async throws {
        let rig = try UpdateRig(robosled: "v1.0.1", menubar: "v0.4.0")
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/robosled")
        let says = { (v: String) in Runner { _, _, _, _ in RunResult(exitCode: 0, stdout: Data("robosled \(v) (protocol formats: 8)".utf8)) } }
        let (old, new) = (await RobosledBinary.probe(url, runner: says("1.0.0")), await RobosledBinary.probe(url, runner: says("1.0.1")))
        let read = Mutex(old)
        let updater = Updater(fetch: rig.fetch, runner: .process, defaults: nil,
                              installed: { Updater.Installed(robosled: read.withLock { $0 }, app: Version(0, 4, 0)) }, brew: { nil })
        await updater.check()
        await updater.update()
        #expect(updater.shown.map(\.component) == [.robosled] && updater.hasNews)
        read.withLock { $0 = new }
        #expect(updater.offers.isEmpty && updater.shown.isEmpty && !updater.hasNews)
    }

    // Homebrew has robosled, but the one in use is another copy: brew would not update it.
    // Mutation: drop the in-use check; red.
    @Test func aBrewRobosledThatIsNotTheOneInUseIsNotUpgraded() async throws {
        let rig = try UpdateRig(menubar: "v0.4.0", brewHas: ["robosled": "1.0.0"])
        let updater = await rig.updater(robosledAt: URL(filePath: "/somewhere/else/robosled"))
        await updater.check()
        await updater.update()
        #expect(rig.calls.isEmpty)
        // Another copy from the tap would leave this one in use: no command.
        // Mutation: offer `brew install` for it; red.
        #expect(updater.said == [Updater.Said(component: .robosled, text: "Homebrew did not install the robosled in use, /somewhere/else/robosled. Put the new release in its place:",
                                              link: Component.robosled.releasePage)])
    }

    // No brew at all: commands only, nothing run.
    @Test func withoutBrewNothingRuns() async throws {
        let rig = try UpdateRig(brewHas: ["robosled": "1.0.0", "robosled-menubar": "0.4.0"])
        let updater = await rig.updater(brewFound: false)
        await updater.check()
        await updater.update()
        #expect(rig.calls.isEmpty && updater.said.allSatisfy { $0.command != nil || $0.link != nil } && updater.said.count == 2)
    }

    // A failed upgrade is said, with brew's last line, and the app does not relaunch.
    @Test func aFailedUpgradeIsSaid() async throws {
        let rig = try UpdateRig(brewHas: ["robosled": "1.0.0", "robosled-menubar": "0.4.0"], upgradeExit: 1)
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        #expect(updater.said.map(\.text) == ["brew upgrade robosled failed (exit 1): upgrade failed here",
                                            "brew upgrade robosled-menubar failed (exit 1): upgrade failed here"])
        #expect(rig.relaunched.withLock { $0 } == 0)
    }

    // † A brew that hangs in a child of its own, as in a download. Stop asks first; refused, brew runs
    // on. Then it gets what Ctrl-C sends, the next component is left alone, and Update can run again.
    // Mutation: signal brew alone, not its group; its shell waits for the child, red at the time limit.
    // Mutation: stop without asking; red. Mutation: go on to the next component; red.
    @Test func aHungBrewIsStoppedOnlyWhenAsked() async throws {
        let rig = try UpdateRig(brewHas: ["robosled": "1.0.0", "robosled-menubar": "0.4.0"])
        let hangs = rig.dir.appending(path: "bin/hangs"), said = "==> Upgrading robosled\ndownloading\n"
        try Data().write(to: hangs)
        let asked = Mutex<[String]>([]), answer = Mutex(false)
        let updater = await rig.updater { a in asked.withLock { $0.append(a.title) }; return answer.withLock { $0 } }
        await updater.check()
        updater.stop()
        #expect(!updater.canStop && asked.withLock { $0.isEmpty })
        let update = Task { await updater.update() }
        await waitFor("brew's child") { (try? String(contentsOf: rig.log, encoding: .utf8)) == said }
        updater.stop()
        #expect(asked.withLock { $0 } == ["Stop updating robosled?"] && updater.canStop && updater.progress == "Updating robosled with Homebrew…")
        answer.withLock { $0 = true }
        updater.stop()
        #expect(!updater.canStop && updater.progress == "Stopping brew…")
        await update.value
        #expect(updater.said.map(\.text) == ["Stopped brew upgrade robosled. It may be half done: press Update to run it again. If that does not help, run in Terminal:",
                                              "The menu bar was not updated: press Update for it."])
        #expect(updater.said.map(\.command) == ["brew upgrade --formula robosled/tap/robosled", nil])
        #expect(updater.progress == nil && rig.calls.filter { $0.hasPrefix("upgrade") }.count == 1)
        // Update again does not help: its answer comes with the command, until an update goes through.
        // Mutation: forget the stop at the next Update; no command, red. Mutation: never forget it;
        // the command stays after the update, red.
        try FileManager.default.removeItem(at: hangs)
        let exit = rig.dir.appending(path: "bin/upgrade-exit")
        try "1".write(to: exit, atomically: true, encoding: .utf8)
        await updater.update()
        #expect(updater.said.prefix(2).map(\.text) == ["brew upgrade robosled failed (exit 1): upgrade failed here",
                                                       "The update stopped before may be half done. If Update does not help, run in Terminal:"])
        #expect(updater.said.map(\.command) == [nil, "brew upgrade --formula robosled/tap/robosled", nil])
        try "0".write(to: exit, atomically: true, encoding: .utf8)
        await updater.update()
        #expect(updater.said.first?.text == "Updated robosled to 2.0.0." && updater.said.allSatisfy { $0.command == nil })
    }

    // † A brew that Stop ends with the new version listed already may have left it half done: it is
    // no update. The menu bar is up to date here, so nothing is said of it.
    // Mutation: take the version alone for an update (drop `r.exitCode == 0`); red.
    // Mutation: say the menu bar was not updated whatever was offered; red.
    @Test func aStoppedUpgradeIsNoUpdateWhateverBrewLists() async throws {
        let rig = try UpdateRig(menubar: "v0.4.0", brewHas: ["robosled": "1.0.0"])
        for flag in ["early", "hangs"] { try Data().write(to: rig.dir.appending(path: "bin/\(flag)")) }
        let updater = await rig.updater { _ in true }
        await updater.check()
        let update = Task { await updater.update() }
        await waitFor("brew's child") { (try? String(contentsOf: rig.log, encoding: .utf8))?.hasSuffix("downloading\n") == true }
        updater.stop()
        await update.value
        #expect(updater.said.count == 1 && updater.said[0].text.hasPrefix("Stopped brew upgrade robosled."))
    }

    // † A brew that takes the interrupt and still finishes its upgrade, as it may between two steps.
    // Mutation: say "Stopped" of any run that was stopped; red, and the app does not reopen, red.
    @Test(arguments: [("v1.1.0", ["Updated robosled to 2.0.0.", "The menu bar was not updated: press Update for it."], 0),
                      ("v1.0.0", ["Updated menu bar to 2.0.0."], 1)])
    func anUpgradeThatEndsAfterStopIsAnUpdate(_ robosled: String, _ said: [String], _ relaunched: Int) async throws {
        let rig = try UpdateRig(robosled: robosled, brewHas: ["robosled": "1.0.0", "robosled-menubar": "0.4.0"])
        try "goes on".write(to: rig.dir.appending(path: "bin/hangs"), atomically: true, encoding: .utf8)
        let updater = await rig.updater { _ in true }
        await updater.check()
        let update = Task { await updater.update() }
        await waitFor("brew's child") { (try? String(contentsOf: rig.log, encoding: .utf8))?.hasSuffix("downloading\n") == true }
        updater.stop()
        await update.value
        #expect(updater.said.map(\.text) == said && rig.relaunched.withLock { $0 } == relaunched)
    }

    // brew writes to a file in the app's caches, not to the app's pipes, so a quit does not end it
    // at its next write; one file, which the next run overwrites. Mutation: run brew directly; no
    // file, and the failure's last line (above) is lost, red.
    @Test func brewWritesToItsLog() async throws {
        let rig = try UpdateRig(brewHas: ["robosled": "1.0.0", "robosled-menubar": "0.4.0"])
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        #expect(try String(contentsOf: rig.log, encoding: .utf8) == "==> Upgrading robosled-menubar\n")
        #expect(Brew.logged(rig.brew, ["upgrade", "x"], log: rig.log).1.suffix(4) == [rig.log.path, rig.brew.path, "upgrade", "x"])
    }

    // A development build of the app is offered nothing.
    @Test func aDevelopmentBuildIsNotOffered() async throws {
        let rig = try UpdateRig()
        let updater = await rig.updater(app: .development)
        await updater.check()
        #expect(updater.offers.map(\.component) == [.robosled])
    }
}
