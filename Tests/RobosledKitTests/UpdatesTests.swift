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

    // Drafts, pre-releases and tags that are no version are passed over; the newest by version
    // wins, whatever the order. Mutation: keep pre-releases; red.
    @Test func theNewestReleaseSkipsDraftsAndPrereleases() throws {
        let list = Data("""
        [{"tag_name":"v2.0.0","draft":true,"prerelease":false},
         {"tag_name":"v1.10.0-rc1","draft":false,"prerelease":true},
         {"tag_name":"v1.9.0","draft":false,"prerelease":false},
         {"tag_name":"nightly","draft":false,"prerelease":false},
         {"tag_name":"v1.10.0","draft":false,"prerelease":true},
         {"tag_name":"v1.8.2","draft":false,"prerelease":false}]
        """.utf8)
        #expect(try Releases.newest(list) == Version(1, 9, 0))
        #expect(try Releases.newest(Data("[]".utf8)) == nil)
        #expect(throws: (any Error).self) { try Releases.newest(Data(#"{"message":"Not Found"}"#.utf8)) }
    }

    // Offered only when newer than what is in use; never for a development build or for what
    // is not installed. Mutation: offer on equal versions; red.
    @Test func offersAreWhatIsNewer() {
        let latest: [Component: Version] = [.robosled: Version(1, 1, 0), .menubar: Version(0, 4, 0)]
        #expect(Offer.offers(latest: latest, installed: [.robosled: Version(1, 0, 0), .menubar: Version(0, 4, 0)])
            == [Offer(.robosled, installed: Version(1, 0, 0), latest: Version(1, 1, 0))])
        #expect(Offer.offers(latest: latest, installed: [.robosled: Version(1, 1, 0), .menubar: Version(0, 5, 0)]).isEmpty)
        #expect(Offer.offers(latest: latest, installed: [.menubar: .development]).isEmpty)
        #expect(Offer.offers(latest: [:], installed: [.robosled: Version(1, 0, 0)]).isEmpty)
    }
}

@Suite struct UpdateScheduleTests {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    // Once a day: due now when never checked, a day old, or in the future; a day after the last
    // otherwise; never while off. Mutation: an hour instead of a day; red. Mutation: ignore the
    // toggle; red.
    @Test func dailyWhileOn() {
        #expect(UpdateSchedule.next(enabled: true, last: nil, now: now) == now)
        #expect(UpdateSchedule.next(enabled: true, last: now.addingTimeInterval(-25 * 3600), now: now) == now)
        #expect(UpdateSchedule.next(enabled: true, last: now.addingTimeInterval(-24 * 3600), now: now) == now)
        #expect(UpdateSchedule.next(enabled: true, last: now.addingTimeInterval(-3600), now: now) == now.addingTimeInterval(23 * 3600))
        #expect(UpdateSchedule.next(enabled: true, last: now.addingTimeInterval(3600), now: now) == now)
        #expect(UpdateSchedule.next(enabled: false, last: nil, now: now) == nil)
        #expect(UpdateSchedule.next(enabled: false, last: now.addingTimeInterval(-30 * 3600), now: now) == nil)
    }
}

@Suite struct BrewCommandTests {
    // Fixed names only. Mutation: upgrade by the short name; red.
    @Test func upgradesNameTheTap() {
        #expect(Brew.upgrade(.robosled) == ["upgrade", "--formula", "robosled/tap/robosled"])
        #expect(Brew.upgrade(.menubar) == ["upgrade", "--cask", "robosled/tap/robosled-menubar"])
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
