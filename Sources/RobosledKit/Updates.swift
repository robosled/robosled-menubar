import Foundation

// The control: the GitHub API's answer decides only what is displayed (which versions are newer).
// Nothing from it reaches a command line or a path: every command below is built from the fixed
// names in `Component` and from paths found on this Mac. What gets installed is anchored by the
// tap's formula or cask, whose sha256 Homebrew checks, and the API cannot move that anchor.

/// What the app can offer to update: the `robosled` it runs, and itself.
package enum Component: String, Sendable, CaseIterable, Codable {
    case robosled, menubar

    /// The GitHub repository whose releases are read.
    package var repository: String { self == .robosled ? "robosled/robosled" : "robosled/robosled-menubar" }
    /// How the menu and Settings name it.
    package var title: String { self == .robosled ? "robosled" : "menu bar" }
    /// Its name in the tap, and whether it is a formula or a cask there.
    package var brewName: String { self == .robosled ? "robosled" : "robosled-menubar" }
    package var brewKind: String { self == .robosled ? "--formula" : "--cask" }
    package var tapName: String { "robosled/tap/" + brewName }
    /// Its latest release. A fixed page: nothing from the API's answer is in it.
    package var releasePage: URL { URL(string: "https://github.com/\(repository)/releases/latest")! }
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
    /// A repository's latest release: GitHub leaves out drafts and pre-releases.
    package static func url(_ component: Component) -> URL {
        URL(string: "https://api.github.com/repos/\(component.repository)/releases/latest")!
    }

    /// The latest release's version; throws when the answer is no release or its tag no plain version.
    package static func version(_ data: Data) throws -> Version {
        struct Release: Decodable { let tag_name: String }
        guard let release = try? JSONDecoder().decode(Release.self, from: data), let version = Version(tag: release.tag_name)
        else { throw UpdateError("GitHub's answer could not be read.") }
        return version
    }
}

/// An update to offer: a release newer than the one in use.
package struct UpdateOffer: Sendable, Equatable {
    package let component: Component
    package let latest: Version

    package init(_ component: Component, latest: Version) { (self.component, self.latest) = (component, latest) }

    /// One offer per component whose latest release is newer than the one in use. Nothing is
    /// offered for a component not found or a development build: there is nothing to compare.
    package static func offers(latest: [Component: Version], installed: [Component: Version]) -> [UpdateOffer] {
        Component.allCases.compactMap { c in
            guard let have = installed[c], !have.isDevelopment, let new = latest[c], new > have else { return nil }
            return UpdateOffer(c, latest: new)
        }
    }
}

/// What the last check did, kept between launches: when it ran and why it failed, and the latest
/// versions the last check that succeeded found.
package struct UpdateRecord: Codable, Sendable, Equatable {
    package var attempted: Date?
    package var error: String?
    package var found: [Component: String] = [:]

    package init() {}

    package var latest: [Component: Version] { found.compactMapValues { Version(tag: $0) } }
}

package enum UpdateSchedule {
    package static let interval: TimeInterval = 24 * 60 * 60, retry: TimeInterval = 60 * 60

    /// When the next check is due: nil while checks are off; `now` when none was attempted, the
    /// last is in the future (the clock went back) or its wait is over; else a day after the last
    /// check, or an hour after a failed one.
    package static func next(enabled: Bool, last: Date?, failed: Bool, now: Date) -> Date? {
        guard enabled else { return nil }
        let wait = failed ? retry : interval
        guard let last, last <= now, now.timeIntervalSince(last) < wait else { return now }
        return last.addingTimeInterval(wait)
    }
}

/// Why a check or an update failed, as the app shows it.
package struct UpdateError: Error, Equatable {
    package let text: String
    package init(_ text: String) { self.text = text }
}

/// Reads a URL. Tests give one of their own; the app's reads GitHub without credentials.
package struct Fetch: Sendable {
    let body: @Sendable (URL) async throws -> Data

    package init(_ body: @escaping @Sendable (URL) async throws -> Data) { self.body = body }

    package func callAsFunction(_ url: URL) async throws -> Data { try await body(url) }

    /// An ephemeral session; the body only when GitHub answers 200.
    package static let live = Fetch { url in
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("robosled-menubar", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: request) } catch {
            throw UpdateError("GitHub could not be reached: \(error.localizedDescription)")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw UpdateError("GitHub answered \(status)") }
        return data
    }
}

package enum Brew {
    /// The places Homebrew puts `brew`, Apple silicon first.
    private static let candidates = [URL(filePath: "/opt/homebrew/bin/brew"), URL(filePath: "/usr/local/bin/brew")]

    /// The first candidate that is an executable file.
    package static func find() -> URL? { candidates.first(where: Locate.isExecutableFile) }

    /// The prefix a `brew` at `<prefix>/bin/brew` installs under.
    package static func prefix(_ brew: URL) -> String { brew.deletingLastPathComponent().deletingLastPathComponent().path }

    /// What `brew list --versions --formula|--cask NAME` says that brew has installed, as "1.0.0";
    /// empty when it has none, which it says by exit 1 and not a word; nil when it did not answer.
    package static func installed(_ c: Component, brew: URL, runner: Runner) async -> String? {
        let r = await runner.run(brew, ["list", "--versions", c.brewKind, c.brewName], environment: nil, timeout: .seconds(60))
        let words = String(decoding: r.stdout, as: UTF8.self).split(whereSeparator: \.isWhitespace).map(String.init)
        if r.exitCode == 1, !r.timedOut, r.stdout.isBlank, r.stderr.isBlank { return "" }
        guard r.exitCode == 0, !r.timedOut, words.first == c.brewName, words.count > 1 else { return nil }
        return words.dropFirst().joined(separator: " ")
    }

    /// `brew upgrade` of fixed names and nothing else, asking nothing, and leaving the running
    /// app running (the cask's `uninstall quit:` would quit it while brew still writes to it):
    /// the app relaunches itself once the version changed.
    package static func upgrade(_ c: Component) -> [String] {
        ["upgrade", c.brewKind, "--no-ask"] + (c == .menubar ? ["--no-quit"] : []) + [c.tapName]
    }

    /// `brew` with `args` through `sh`, its stdout and stderr in `log` (overwritten) rather than the
    /// app's pipes: brew writes as it works, and a write to a pipe nobody reads, once the app has
    /// quit, would end it partway. The paths and arguments are `sh`'s arguments, never script text.
    package static func logged(_ brew: URL, _ args: [String], log: URL) -> (URL, [String]) {
        (URL(filePath: "/bin/sh"), ["-c", #"log=$1; shift; exec "$@" >"$log" 2>&1"#, "sh", log.path, brew.path] + args)
    }

    /// The app the cask installed, by the link Homebrew leaves to it under its Caskroom; nil without one.
    package static func app(_ brew: URL) -> String? {
        let room = URL(filePath: prefix(brew)).appending(path: "Caskroom/" + Component.menubar.brewName)
        return ((try? FileManager.default.contentsOfDirectory(at: room, includingPropertiesForKeys: nil)) ?? [])
            .map { $0.appending(path: "Robosled.app") }.first { FileManager.default.fileExists(atPath: $0.path) }?.resolvingSymlinksInPath().path
    }

    /// Installs robosled where there is none. Shown, never run.
    package static let install = "brew install " + Component.robosled.tapName

    /// The README's `install.sh` line, for a `robosled` in `~/.local/bin`; nil for one elsewhere,
    /// which it would leave in use. Shown, never run.
    package static func installScript(for robosled: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        let (path, local) = (robosled.deletingLastPathComponent().path, Locate.localBin(home).path)
        return path == local || path + "/" == local ? "curl -fsSL https://raw.githubusercontent.com/robosled/robosled/main/install.sh | sh" : nil
    }
}
