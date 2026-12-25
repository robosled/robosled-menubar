import AppKit
import RobosledKit

/// Where readings come from: the `robosled` found on this machine, or, in a debug build, a fixture.
struct Feed: Sendable {
    /// Where the `robosled` to use is now: the one chosen in Settings, when given, alone; else the one found.
    let find: @Sendable (_ chosen: URL?) -> URL?
    let runner: Runner
    #if DEBUG
    /// Fixtures only: the record read here instead of at the document's `state_dir`, the
    /// fixture's clock, and the record's state as the variant names it.
    var stateDir: URL? = nil
    var clock: @Sendable () -> Date = { Date() }
    var record: RecordState? = nil
    #else
    let stateDir: URL? = nil, record: RecordState? = nil
    func clock() -> Date { Date() }
    #endif
    var inspector: any ProcessInspector = DarwinProcessInspector()
    /// Sends a signal; 0 or the errno.
    var signal: @Sendable (pid_t, Int32) -> Int32 = { kill($0, $1) == 0 ? 0 : errno }
    /// The choices made in Settings are kept in the app's defaults; a fixture keeps none.
    var keepsChoices = false
    var defaults: UserDefaults? { keepsChoices ? suite.map { UserDefaults(suiteName: $0)! } ?? .standard : nil }
    /// Another place for them than the app's own, for a test.
    var suite: String? = nil
    /// What the outside list is built from: the process table, and the session's apps. Only
    /// `live` reads the real ones; by default nothing is listed, so no test can reach them. Both
    /// are read off the main actor.
    var processTable: any ProcessTable = NoProcesses()
    var apps: @Sendable () -> [any RunningApp] = { [] }
    /// The `ssh` that reads and acts on other machines.
    var ssh = URL(filePath: "/usr/bin/ssh")
    /// shuntman, which knows the CI pool; none in a fixture or a test that gives none.
    var shuntman: URL? = nil
    /// What reads GitHub's releases for the update check; none reads nothing, as in a fixture.
    var fetch: Fetch? = nil

    static let live = Feed(
        find: { chosen in
            chosen.map { Locate.find(override: $0, directories: [], path: nil) }
                ?? Locate.find(override: nil, directories: Locate.standardDirectories, path: ProcessInfo.processInfo.environment["PATH"])
        },
        runner: .process, keepsChoices: true, processTable: DarwinProcessTable(), apps: { NSWorkspace.shared.runningApplications },
        shuntman: .applicationSupportDirectory.appending(path: "shuntman/bin/shuntman"), fetch: .live)
}

private struct NoProcesses: ProcessTable {
    func list() -> [ProcessEntry]? { [] }
}
