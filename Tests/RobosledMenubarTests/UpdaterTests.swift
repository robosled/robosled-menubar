import Foundation
import RobosledKit
import Synchronization
import Testing
@testable import RobosledMenubar

/// GitHub stubbed at the fetch, `brew` a real executable the real runner starts: a script in a
/// directory of its own that answers `list` as told and records every call.
private final class UpdateRig: Sendable {
    let dir: URL
    let fetches = Mutex<[URL]>([])
    let answer: Mutex<[String: Fetch.Result]>
    let sleeps = Mutex<[Duration]>([])
    let clock = Mutex(Date(timeIntervalSince1970: 1_797_000_000))
    let relaunched = Mutex(0)

    init(robosled: String = "v1.1.0", menubar: String = "v0.5.0", brewHas: [String] = [], upgradeExit: Int = 0) throws {
        dir = FileManager.default.temporaryDirectory.appending(path: "updater-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir.appending(path: "bin"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appending(path: "Applications/Robosled.app"), withIntermediateDirectories: true)
        let list = { (tag: String) in Data(#"[{"tag_name":"\#(tag)","draft":false,"prerelease":false}]"#.utf8) }
        answer = Mutex([
            "robosled/robosled": .ok(list(robosled)),
            "robosled/robosled-menubar": .ok(list(menubar)),
        ])
        let has = brewHas.map { #""\#($0)") echo "\#($0) 1.0.0"; exit 0 ;;"# }.joined(separator: "\n        ")
        try """
        #!/bin/sh
        echo "$*" >>"$(dirname "$0")/calls"
        if [ "$1" = list ]; then
            case "$4" in
                \(has)
                *) echo "Error: No such keg" >&2; exit 1 ;;
            esac
        fi
        if [ "$1" = upgrade ]; then echo "upgrade failed here" >&2; exit \(upgradeExit); fi
        exit 2
        """.write(to: brew, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
    }

    deinit { try? FileManager.default.removeItem(at: dir) }

    var brew: URL { dir.appending(path: "bin/brew") }
    var appPath: String { dir.appending(path: "Applications/Robosled.app").path }
    /// What `brew` was asked, one line per run.
    var calls: [String] {
        ((try? String(contentsOf: dir.appending(path: "bin/calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    var fetch: Fetch {
        Fetch { url in
            self.fetches.withLock { $0.append(url) }
            let repo = url.path.replacingOccurrences(of: "/repos/", with: "").replacingOccurrences(of: "/releases", with: "")
            return self.answer.withLock { $0[repo] } ?? .failed("unexpected \(url)")
        }
    }

    @MainActor func updater(robosledAt: URL? = nil, app: Version? = Version(0, 4, 0), defaults: UserDefaults? = nil, brewFound: Bool = true) async -> Updater {
        let answers = Runner { _, _, _, _ in RunResult(exitCode: 0, stdout: Data("robosled 1.0.0 (protocol formats: 8)".utf8)) }
        let binary = await RobosledBinary.probe(robosledAt ?? dir.appending(path: "bin/robosled"), runner: answers)
        return Updater(
            fetch: fetch, runner: .process, defaults: defaults,
            clock: { self.clock.withLock { $0 } },
            sleep: { d in
                self.sleeps.withLock { $0.append(d) }
                try await Task.sleep(for: .seconds(3600))
            },
            installed: { Updater.Installed(robosled: binary, app: app) },
            brew: { brewFound ? self.brew : nil }, appPath: appPath,
            relaunch: { self.relaunched.withLock { $0 += 1 } })
    }
}

/// Waits up to 5 s for `condition`.
@MainActor private func eventually(_ condition: () -> Bool) async {
    for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor @Suite struct UpdaterTests {
    // A check reads both repositories and offers what is newer. Mutation: compare the menu bar
    // against robosled's release; red.
    @Test func aCheckOffersWhatIsNewer() async throws {
        let rig = try UpdateRig()
        let updater = await rig.updater()
        await updater.check()
        #expect(Set(rig.fetches.withLock { $0.map(\.absoluteString) }) == [
            "https://api.github.com/repos/robosled/robosled/releases?per_page=30",
            "https://api.github.com/repos/robosled/robosled-menubar/releases?per_page=30",
        ])
        #expect(updater.offers == [Offer(.robosled, installed: Version(1, 0, 0), latest: Version(1, 1, 0)),
                                   Offer(.menubar, installed: Version(0, 4, 0), latest: Version(0, 5, 0))])
        #expect(UpdateWords.offers(updater.offers) == "robosled 1.1.0, menu bar 0.5.0")
        #expect(updater.record.error == nil && updater.record.checked == rig.clock.withLock { $0 })
    }

    // At launch a check is due when the last is a day old; then the loop sleeps a day. Turning
    // checks off ends the loop with no further check; turning them on checks once the day is
    // up. Mutation: start the loop whatever the toggle; red.
    @Test func theDailyScheduleFollowsTheToggle() async throws {
        let rig = try UpdateRig()
        let suite = "updater-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let updater = await rig.updater(defaults: defaults)
        #expect(updater.enabled)
        updater.start()
        await eventually { rig.sleeps.withLock { !$0.isEmpty } }
        #expect(rig.fetches.withLock { $0.count } == 2)
        #expect(rig.sleeps.withLock { $0 } == [.seconds(24 * 60 * 60)])

        updater.enabled = false
        #expect(defaults.object(forKey: "checksForUpdates") as? Bool == false)
        rig.clock.withLock { $0 += 2 * 24 * 60 * 60 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.fetches.withLock { $0.count } == 2)

        // A new launch with the same defaults: off, so nothing is read.
        let again = await rig.updater(defaults: defaults)
        #expect(!again.enabled)
        again.start()
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.fetches.withLock { $0.count } == 2)
        #expect(again.record.checked != nil)

        again.enabled = true
        await eventually { rig.fetches.withLock { $0.count } == 4 }
        #expect(rig.fetches.withLock { $0.count } == 4)
    }

    // Within the day, a launch does not check. Mutation: check at every launch; red.
    @Test func aRecentCheckIsNotRepeatedAtLaunch() async throws {
        let rig = try UpdateRig()
        let suite = "updater-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        await rig.updater(defaults: defaults).check()
        rig.clock.withLock { $0 += 3600 }
        let next = await rig.updater(defaults: defaults)
        next.start()
        await eventually { rig.sleeps.withLock { !$0.isEmpty } }
        #expect(rig.fetches.withLock { $0.count } == 2)
        #expect(rig.sleeps.withLock { $0 } == [.seconds(23 * 60 * 60)])
        #expect(next.offers.count == 2)
    }

    // A failed check says why and changes nothing else: the versions found before and the
    // offers stay, and no brew runs. Mutation: clear the versions on failure; red.
    @Test func aFailedCheckShowsTheErrorAndChangesNothing() async throws {
        let rig = try UpdateRig()
        let updater = await rig.updater()
        await updater.check()
        let before = (updater.record.robosled, updater.record.menubar, updater.record.checked, updater.offers)

        rig.answer.withLock { $0["robosled/robosled-menubar"] = .failed("GitHub answered 403") }
        rig.clock.withLock { $0 += 60 }
        await updater.check()
        #expect(updater.record.error == "GitHub answered 403")
        #expect(updater.record.attempted == rig.clock.withLock { $0 })
        #expect((updater.record.robosled, updater.record.menubar, updater.record.checked, updater.offers) == before)
        #expect(UpdateWords.result(updater.record, offers: updater.offers).hasSuffix("failed: GitHub answered 403"))

        rig.answer.withLock { $0["robosled/robosled-menubar"] = .ok(Data("not json".utf8)) }
        await updater.check()
        #expect(updater.record.error == "GitHub's answer could not be read.")
        #expect(updater.offers == before.3)
        #expect(rig.calls.isEmpty)
    }

    // Installed with Homebrew: Update runs brew upgrade for just those names, robosled first,
    // and the app relaunches after its own cask. Mutation: upgrade without asking brew list;
    // red in the next test.
    @Test func homebrewInstallsAreUpgradedWithBrew() async throws {
        let rig = try UpdateRig(brewHas: ["robosled", "robosled-menubar"])
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        #expect(rig.calls == [
            "list --versions --formula robosled", "list --versions --cask robosled-menubar",
            "upgrade --formula robosled/tap/robosled", "upgrade --cask robosled/tap/robosled-menubar",
        ])
        #expect(updater.outcome == ["robosled is updated.", "The menu bar is updated."])
        #expect(updater.manual.isEmpty && updater.progress == nil)
        #expect(rig.relaunched.withLock { $0 } == 1)
    }

    // Not installed with Homebrew: nothing is upgraded, and the command to run is shown.
    // Mutation: treat a failed brew list as installed; red.
    @Test func otherInstallsShowTheCommand() async throws {
        let rig = try UpdateRig(brewHas: [])
        let home = FileManager.default.homeDirectoryForCurrentUser
        let updater = await rig.updater(robosledAt: home.appending(path: ".local/bin/robosled"))
        await updater.check()
        await updater.update()
        #expect(rig.calls == ["list --versions --cask robosled-menubar"])
        #expect(updater.manual == [
            Updater.Manual(component: .robosled, command: "curl -fsSL https://raw.githubusercontent.com/robosled/robosled/main/install.sh | sh"),
            Updater.Manual(component: .menubar, command: "brew install --cask robosled/tap/robosled-menubar"),
        ])
        #expect(updater.outcome.isEmpty && rig.relaunched.withLock { $0 } == 0)
    }

    // Homebrew has robosled, but the one in use is another copy: brew would not update it.
    // Mutation: drop the in-use check; red.
    @Test func aBrewRobosledThatIsNotTheOneInUseIsNotUpgraded() async throws {
        let rig = try UpdateRig(menubar: "v0.4.0", brewHas: ["robosled"])
        let updater = await rig.updater(robosledAt: URL(filePath: "/somewhere/else/robosled"))
        await updater.check()
        await updater.update()
        #expect(rig.calls.isEmpty)
        #expect(updater.manual == [Updater.Manual(component: .robosled, command: "brew install robosled/tap/robosled")])
    }

    // No brew at all: commands only, nothing run.
    @Test func withoutBrewNothingRuns() async throws {
        let rig = try UpdateRig(brewHas: ["robosled", "robosled-menubar"])
        let updater = await rig.updater(brewFound: false)
        await updater.check()
        await updater.update()
        #expect(rig.calls.isEmpty && updater.manual.count == 2 && updater.outcome.isEmpty)
    }

    // A failed upgrade is said, with brew's last line, and the app does not relaunch.
    @Test func aFailedUpgradeIsSaid() async throws {
        let rig = try UpdateRig(brewHas: ["robosled", "robosled-menubar"], upgradeExit: 1)
        let updater = await rig.updater()
        await updater.check()
        await updater.update()
        #expect(updater.outcome == ["brew upgrade robosled failed (exit 1): upgrade failed here",
                                    "brew upgrade robosled-menubar failed (exit 1): upgrade failed here"])
        #expect(rig.relaunched.withLock { $0 } == 0)
    }

    // A development build of the app is offered nothing.
    @Test func aDevelopmentBuildIsNotOffered() async throws {
        let rig = try UpdateRig()
        let updater = await rig.updater(app: .development)
        await updater.check()
        #expect(updater.offers.map(\.component) == [.robosled])
    }
}
