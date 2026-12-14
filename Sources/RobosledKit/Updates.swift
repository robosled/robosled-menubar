import Foundation

// The control: the GitHub API's answer decides only what is displayed (which versions are newer).
// Nothing from it reaches a command line or a path: every command below is built from the fixed
// names in `Component` and from paths found on this Mac. What gets installed is anchored by the
// tap's formula or cask, whose sha256 Homebrew checks, and the API cannot move that anchor.

/// What the app can offer to update: the `robosled` it runs, and itself.
package enum Component: String, Sendable, CaseIterable {
    case robosled, menubar

    /// The GitHub repository whose releases are read.
    package var repository: String { self == .robosled ? "robosled/robosled" : "robosled/robosled-menubar" }
    /// How the menu and Settings name it.
    package var title: String { self == .robosled ? "robosled" : "menu bar" }
    /// Its name in the tap, and whether it is a formula or a cask there.
    package var brewName: String { self == .robosled ? "robosled" : "robosled-menubar" }
    package var brewKind: String { self == .robosled ? "--formula" : "--cask" }
    package var tapName: String { "robosled/tap/" + brewName }
}

extension Version {
    /// A release tag, `v1.2.3` or `1.2.3`; nil for anything else, a pre-release suffix included.
    package init?(tag: String) {
        let core = tag.hasPrefix("v") ? tag.dropFirst() : Substring(tag)
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let x = Int(parts[0]), let y = Int(parts[1]), let z = Int(parts[2]), x + y + z > 0
        else { return nil }
        self.init(x, y, z)
    }
}

package enum Releases {
    /// The first page of a repository's releases, newest first.
    package static func url(_ component: Component) -> URL {
        URL(string: "https://api.github.com/repos/\(component.repository)/releases?per_page=30")!
    }

    /// The newest release in a GitHub Releases API list, by version: drafts, pre-releases and tags
    /// that are not a plain version are skipped. Nil when none is left; throws on another shape.
    package static func newest(_ data: Data) throws -> Version? {
        struct Release: Decodable {
            let tag_name: String
            let draft: Bool
            let prerelease: Bool
        }
        return try JSONDecoder().decode([Release].self, from: data)
            .filter { !$0.draft && !$0.prerelease }
            .compactMap { Version(tag: $0.tag_name) }
            .max()
    }
}

/// An update to offer: a release newer than the one in use.
package struct Offer: Sendable, Equatable {
    package let component: Component
    package let installed: Version
    package let latest: Version

    package init(_ component: Component, installed: Version, latest: Version) {
        (self.component, self.installed, self.latest) = (component, installed, latest)
    }

    /// One offer per component whose latest release is newer than the one in use. Nothing is
    /// offered for a component not found or a development build: there is nothing to compare.
    package static func offers(latest: [Component: Version], installed: [Component: Version]) -> [Offer] {
        Component.allCases.compactMap { c in
            guard let have = installed[c], !have.isDevelopment, let new = latest[c], new > have else { return nil }
            return Offer(c, installed: have, latest: new)
        }
    }
}

/// What the last checks found, kept between launches: the last attempt and its error, and the
/// versions the last successful check read.
package struct UpdateRecord: Codable, Sendable, Equatable {
    package var attempted: Date?
    package var error: String?
    package var checked: Date?
    package var robosled: String?
    package var menubar: String?

    package init() {}

    package var latest: [Component: Version] {
        var found: [Component: Version] = [:]
        found[.robosled] = robosled.flatMap(Version.init(tag:))
        found[.menubar] = menubar.flatMap(Version.init(tag:))
        return found
    }
}

package enum UpdateSchedule {
    package static let interval: TimeInterval = 24 * 60 * 60

    /// When the next check is due: nil while checks are off; `now` when none was attempted, the
    /// last was a day ago or more, or the last is in the future (the clock went back); else a day
    /// after the last.
    package static func next(enabled: Bool, last: Date?, now: Date) -> Date? {
        guard enabled else { return nil }
        guard let last, last <= now, now.timeIntervalSince(last) < interval else { return now }
        return last.addingTimeInterval(interval)
    }
}

/// Reads a URL. Tests give one of their own; the app's reads GitHub without credentials.
package struct Fetch: Sendable {
    package enum Result: Sendable, Equatable {
        case ok(Data)
        case failed(String)
    }

    let body: @Sendable (URL) async -> Result

    package init(_ body: @escaping @Sendable (URL) async -> Result) { self.body = body }

    package func callAsFunction(_ url: URL) async -> Result { await body(url) }

    /// No cookies, no cache, no credentials; the body only when GitHub answers 200.
    package static let live = Fetch { url in
        let config = URLSessionConfiguration.ephemeral
        (config.httpCookieStorage, config.urlCache, config.urlCredentialStorage) = (nil, nil, nil)
        config.timeoutIntervalForRequest = 20
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("robosled-menubar", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return status == 200 ? .ok(data) : .failed("GitHub answered \(status)")
        } catch {
            return .failed("GitHub could not be reached: \(error.localizedDescription)")
        }
    }
}

package enum Brew {
    /// The places Homebrew puts `brew`, Apple silicon first.
    package static let candidates = [URL(filePath: "/opt/homebrew/bin/brew"), URL(filePath: "/usr/local/bin/brew")]

    /// The first candidate that is an executable file.
    package static func find(_ candidates: [URL] = candidates) -> URL? { candidates.first(where: Locate.isExecutableFile) }

    /// The prefix a `brew` at `<prefix>/bin/brew` installs under.
    package static func prefix(_ brew: URL) -> String { brew.deletingLastPathComponent().deletingLastPathComponent().path }

    /// `brew list --versions --formula|--cask NAME`: whether that brew has it installed.
    package static func installs(_ c: Component, brew: URL, runner: Runner) async -> Bool {
        let r = await runner.run(brew, ["list", "--versions", c.brewKind, c.brewName], environment: nil, timeout: .seconds(60))
        let first = String(decoding: r.stdout, as: UTF8.self).split(whereSeparator: \.isWhitespace).first
        return r.exitCode == 0 && !r.timedOut && first.map(String.init) == c.brewName
    }

    /// `brew upgrade --formula|--cask robosled/tap/NAME`: fixed names, nothing else.
    package static func upgrade(_ c: Component) -> [String] { ["upgrade", c.brewKind, c.tapName] }

    /// The menu bar's own upgrade, through `/bin/sh` so that it outlives the app: the cask may
    /// quit the app before replacing it. The shell exits with `brew`'s status; after a success it
    /// leaves a background step that opens the app 2 s later unless it is running again (when the
    /// app was not quit, it relaunches itself). `$0` is `brew`, `$1` the cask, `$2` the app's
    /// path; nothing is spliced into the script.
    package static let selfUpgradeScript =
        #""$0" upgrade --cask "$1" || exit $?; (sleep 2; /usr/bin/pgrep -qx robosled-menubar || /usr/bin/open "$2") >/dev/null 2>&1 & exit 0"#

    /// The command to run in Terminal for a component not installed with Homebrew: the README's
    /// `install.sh` line for a `robosled` in `~/.local/bin`, the tap's otherwise. Shown, never run.
    package static func manual(_ c: Component, robosledAt: URL?, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let local = home.appending(path: ".local/bin", directoryHint: .isDirectory).path
        if c == .robosled, let path = robosledAt?.deletingLastPathComponent().path, path == local || path + "/" == local {
            return "curl -fsSL https://raw.githubusercontent.com/robosled/robosled/main/install.sh | sh"
        }
        return c == .robosled ? "brew install robosled/tap/robosled" : "brew install --cask robosled/tap/robosled-menubar"
    }
}
