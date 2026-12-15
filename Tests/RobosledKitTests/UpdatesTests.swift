import Foundation
import Testing
@testable import RobosledKit

@Suite struct UpdateVersionTests {
    // Only a plain version is a release. Mutation: accept a pre-release suffix; red.
    @Test func tagsAreReleaseVersionsAlone() {
        #expect(Version(tag: "v1.2.3") == Version(1, 2, 3) && Version(tag: "1.2.3") == Version(1, 2, 3))
        for tag in ["v1.2.3-rc1", "v1.2", "1.2.3.4", "va.b.c", "v1..3", "v0.0.0", "", "latest", "v1.2.3 ", "v١.2.3"] {
            #expect(Version(tag: tag) == nil, "\(tag)")
        }
    }

    // As numbers, field by field. Mutation: leave the patch out of the comparison; red.
    @Test func versionsCompareAsSemver() {
        #expect(Version(1, 10, 0) > Version(1, 9, 9))
        #expect(Version(2, 0, 0) > Version(1, 99, 99))
        #expect(Version(1, 0, 1) > Version(1, 0, 0))
        #expect(!(Version(1, 0, 0) > Version(1, 0, 0)))
    }

    // GitHub's latest release, which leaves out drafts and pre-releases; a tag that is no plain
    // version, or an answer that is no release, is an error.
    @Test func theLatestReleaseIsItsTag() throws {
        #expect(Releases.url(.robosled).absoluteString == "https://api.github.com/repos/robosled/robosled/releases/latest")
        #expect(Releases.url(.menubar).absoluteString == "https://api.github.com/repos/robosled/robosled-menubar/releases/latest")
        #expect(try Releases.version(Data(#"{"tag_name":"v1.9.0","draft":false,"prerelease":false}"#.utf8)) == Version(1, 9, 0))
        for answer in [#"{"tag_name":"v1.10.0-rc1"}"#, #"{"message":"Not Found"}"#, "[]", "not json"] {
            #expect(throws: UpdateError("GitHub's answer could not be read.")) { try Releases.version(Data(answer.utf8)) }
        }
    }

    // Offered only when newer than what is in use; never for a development build or for what
    // is not installed. Mutation: offer on equal versions; red.
    @Test func offersAreWhatIsNewer() {
        let latest: [Component: Version] = [.robosled: Version(1, 1, 0), .menubar: Version(0, 4, 0)]
        #expect(Offer.offers(latest: latest, installed: [.robosled: Version(1, 0, 0), .menubar: Version(0, 4, 0)])
            == [Offer(.robosled, latest: Version(1, 1, 0))])
        #expect(Offer.offers(latest: latest, installed: [.robosled: Version(1, 1, 0), .menubar: Version(0, 5, 0)]).isEmpty)
        #expect(Offer.offers(latest: latest, installed: [.menubar: .development]).isEmpty)
        #expect(Offer.offers(latest: [:], installed: [.robosled: Version(1, 0, 0)]).isEmpty)
    }

    // The record keeps what the last good check found, between launches.
    @Test func theRecordRoundTrips() throws {
        var record = UpdateRecord()
        (record.attempted, record.error, record.found) = (Date(timeIntervalSince1970: 1_797_000_000), "GitHub answered 403", [.robosled: "1.1.0", .menubar: "0.5.0"])
        let back = try JSONDecoder().decode(UpdateRecord.self, from: JSONEncoder().encode(record))
        #expect(back == record && back.latest == [.robosled: Version(1, 1, 0), .menubar: Version(0, 5, 0)])
    }
}

@Suite struct UpdateScheduleTests {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    // Once a day: due now when never checked, a day old, or in the future; a day after the last
    // otherwise, an hour after a failed one; never while off. Mutation: an hour instead of a day;
    // red. Mutation: ignore the toggle; red. Mutation: retry a failure after a day; red.
    @Test func dailyWhileOn() {
        let next = { (last: TimeInterval?, failed: Bool) in
            UpdateSchedule.next(enabled: true, last: last.map(now.addingTimeInterval), failed: failed, now: now)
        }
        #expect(next(nil, false) == now)
        #expect(next(-25 * 3600, false) == now)
        #expect(next(-24 * 3600, false) == now)
        #expect(next(-3600, false) == now.addingTimeInterval(23 * 3600))
        #expect(next(3600, false) == now)
        #expect(next(-600, true) == now.addingTimeInterval(50 * 60))
        #expect(next(-3600, true) == now)
        #expect(UpdateSchedule.next(enabled: false, last: nil, failed: false, now: now) == nil)
        #expect(UpdateSchedule.next(enabled: false, last: now.addingTimeInterval(-30 * 3600), failed: true, now: now) == nil)
    }
}

@Suite struct BrewCommandTests {
    // Fixed names only, asking nothing, and the app left running. Mutation: upgrade by the
    // short name; red. Mutation: drop --no-quit; red.
    @Test func upgradesNameTheTap() {
        #expect(Brew.upgrade(.robosled) == ["upgrade", "--formula", "--no-ask", "robosled/tap/robosled"])
        #expect(Brew.upgrade(.menubar) == ["upgrade", "--cask", "--no-ask", "--no-quit", "robosled/tap/robosled-menubar"])
    }

    // install.sh for ~/.local/bin, the tap elsewhere and for the app.
    @Test func manualCommands() {
        let home = URL(filePath: "/Users/someone", directoryHint: .isDirectory)
        let local = URL(filePath: "/Users/someone/.local/bin/robosled")
        #expect(Brew.manual(.robosled, robosledAt: local, home: home)
            == "curl -fsSL https://raw.githubusercontent.com/robosled/robosled/main/install.sh | sh")
        #expect(Brew.manual(.robosled, robosledAt: URL(filePath: "/usr/local/bin/robosled"), home: home) == "brew install robosled/tap/robosled")
        #expect(Brew.manual(.menubar, robosledAt: local, home: home) == "brew install --cask robosled/tap/robosled-menubar")
    }

    @Test func thePrefixIsTwoUp() {
        #expect(Brew.prefix(URL(filePath: "/opt/homebrew/bin/brew")) == "/opt/homebrew")
        #expect(Brew.prefix(URL(filePath: "/usr/local/bin/brew")) == "/usr/local")
    }
}
