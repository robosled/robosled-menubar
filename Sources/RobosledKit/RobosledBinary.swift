import Darwin
import Foundation

/// A robosled release, `X.Y.Z`, or `.development` for a `0.0.0-…` build from a checkout.
package struct Version: Comparable, Sendable, CustomStringConvertible {
    package let major: Int
    package let minor: Int
    package let patch: Int
    package let isDevelopment: Bool

    package init(_ major: Int, _ minor: Int, _ patch: Int) {
        self.init(major, minor, patch, isDevelopment: false)
    }

    private init(_ major: Int, _ minor: Int, _ patch: Int, isDevelopment: Bool) {
        (self.major, self.minor, self.patch, self.isDevelopment) = (major, minor, patch, isDevelopment)
    }

    package static let development = Version(0, 0, 0, isDevelopment: true)

    /// The oldest supported: robosled's first release. What `status --json` gained since is optional.
    package static let minimum = Version(1, 0, 0)

    /// `1.0.0`; a suffix after `-` or `+` is ignored, except that any `0.0.0` is a development build.
    package init?(_ text: String) {
        let core = text.prefix { $0 != "-" && $0 != "+" }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let x = Int(parts[0]), let y = Int(parts[1]), let z = Int(parts[2]),
              x >= 0, y >= 0, z >= 0
        else { return nil }
        self = x == 0 && y == 0 && z == 0 ? .development : Version(x, y, z)
    }

    /// Parses the line `robosled version` prints, `robosled <v> (protocol formats: <list>)`, the list
    /// digits, commas and spaces with a digit at least, as robosled's own test pins it (the app never
    /// reads it); nil for any other.
    static func parse(versionLine line: String) -> Version? {
        let w = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 4, omittingEmptySubsequences: false)
        guard w.count == 5, w[0] == "robosled", w[2] == "(protocol", w[3] == "formats:", w[4].hasSuffix(")"),
              case let list = w[4].dropLast(), list.allSatisfy({ ", 0123456789".contains($0) }), list.contains(where: \.isWholeNumber)
        else { return nil }
        return Version(String(w[1]))
    }

    package static func < (a: Version, b: Version) -> Bool {
        (a.major, a.minor, a.patch, a.isDevelopment ? 0 : 1) < (b.major, b.minor, b.patch, b.isDevelopment ? 0 : 1)
    }

    package var description: String { isDevelopment ? "development build" : "\(major).\(minor).\(patch)" }
}

/// A `robosled` executable and the release it says it is.
package struct RobosledBinary: Sendable, Equatable {
    package let url: URL
    package let version: Version
    /// The file's stamp when it was read: the same file overwritten in place is another binary.
    package var stamp: FileStamp?

    /// Runs `robosled version` at `url`; nil when it does not answer with a version line.
    package static func probe(_ url: URL, runner: Runner = .process) async -> RobosledBinary? {
        let r = await runner.run(url, ["version"], environment: nil, timeout: .seconds(5))
        guard r.exitCode == 0, !r.timedOut,
              let version = Version.parse(versionLine: String(decoding: r.stdout, as: UTF8.self))
        else { return nil }
        return RobosledBinary(url: url, version: version)
    }
}

package enum Locate {
    /// The first `robosled` that is an executable regular file, symlinks followed: `override`
    /// itself, then `directories`, then each absolute entry of `path` (the app's own `PATH`).
    package static func find(override: URL?, directories: [URL], path: String?) -> URL? {
        let fromPath = (path ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
            .map { URL(filePath: $0, directoryHint: .isDirectory) }
        let candidates = [override].compactMap { $0 }
            + (directories + fromPath).map { $0.appending(path: "robosled", directoryHint: .notDirectory) }
        return candidates.first(where: isExecutableFile)
    }

    /// `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`.
    package static var standardDirectories: [URL] {
        [
            localBin(),
            URL(filePath: "/opt/homebrew/bin", directoryHint: .isDirectory),
            URL(filePath: "/usr/local/bin", directoryHint: .isDirectory),
        ]
    }

    /// `~/.local/bin`, where robosled's `install.sh` puts it.
    static func localBin(_ home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appending(path: ".local/bin", directoryHint: .isDirectory)
    }

    /// The configuration file of a `robosled` run with `environment`, by robosled's rule: `config.toml`
    /// in a non-empty `ROBOSLED_STATE_DIR`, else `.config/robosled/config.toml` in the home the
    /// password database gives, never `$HOME`.
    package static func configFile(environment: [String: String]) -> String {
        if let dir = environment["ROBOSLED_STATE_DIR"], !dir.isEmpty { return (dir as NSString).appendingPathComponent("config.toml") }
        return (getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? "~") + "/.config/robosled/config.toml"
    }

    static func isExecutableFile(_ url: URL) -> Bool {
        var st = stat()
        // stat follows symlinks; a directory named robosled is executable too, and is not one.
        guard stat(url.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { return false }
        return FileManager.default.isExecutableFile(atPath: url.path)
    }
}
