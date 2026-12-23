#if DEBUG
import AppKit
import RobosledKit
import SwiftUI

/// The outside list's apps over `FixtureProcesses`, with made-up names: asking one to quit only says so, and Code Studio refuses.
let fixtureApps = [
    FixtureApp(2100, "Example Browser"), FixtureApp(2200, "Code Studio"), FixtureApp(2210, "Preview Helper"), FixtureApp(2300, "Team Chat"),
    FixtureApp(2400, "Shell Window"), FixtureApp(2500, "Docker Desktop", bundle: OutsideScan.dockerBundle, regular: false),
    FixtureApp(2600, "Finder", bundle: "com.apple.finder"), FixtureApp(2700, "Menu Helper", regular: false), FixtureApp(2900, "Other Browser"),
]

final class FixtureApp: RunningApp, Sendable {
    let processIdentifier: pid_t
    let localizedName: String?
    let bundleIdentifier: String?
    let isRegular: Bool
    let isTerminated = false

    init(_ pid: pid_t, _ name: String, bundle: String? = nil, regular: Bool = true) {
        (processIdentifier, localizedName, bundleIdentifier, isRegular) = (pid, name, bundle, regular)
    }

    func terminate() -> Bool { said("quit") }
    func forceTerminate() -> Bool { said("force quit") }

    private func said(_ what: String) -> Bool {
        FileHandle.standardError.write(Data("fixture app \(localizedName ?? "") asked to \(what); nothing quits\n".utf8))
        return localizedName != "Code Studio"
    }
}

/// What `ps` answers on build-host: made-up apps, their helpers, the busy fixture's jobs under a
/// shell, the person's command-line tools and the system's. No real process is read.
let remotePS = """
501
    1     0     0  12000 /sbin/launchd
  300     1     0 180000 /usr/libexec/kernel_service
  310     1   501  60000 /System/Library/CoreServices/WindowManager.app/Contents/MacOS/WindowManager
 1000     1   501 900000 /Applications/Example Browser.app/Contents/MacOS/Example Browser
 1001  1000   501 1400000 /Applications/Example Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper
 1002  1000   501 700000 /Applications/Example Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper
 1100     1   501 1100000 /Applications/Code Studio.app/Contents/MacOS/Code Studio
 1101  1100   501 500000 /Applications/Code Studio.app/Contents/Frameworks/Code Studio Helper.app/Contents/MacOS/Code Studio Helper
 1200     1   501 650000 /Applications/Team Chat.app/Contents/MacOS/Team Chat
 1300     1   501 300000 /System/Applications/Notes.app/Contents/MacOS/Notes
 1400     1   501 220000 /System/Applications/Calendar.app/Contents/MacOS/Calendar
 1500     1   501 150000 /Applications/Utilities/Terminal.app/Contents/MacOS/Terminal
 1501  1500   501  20000 /bin/zsh
41001  1501   501 3200000 /opt/homebrew/bin/robosled
41002  1501   501 1200000 /opt/homebrew/bin/robosled
41003  1501   501 5000000 /opt/homebrew/bin/robosled
 1600     1   501 400000 /opt/homebrew/bin/node
 1601     1   501 250000 /usr/bin/python3
"""

/// A made-up process table: the busy fixture's jobs under the shell window's coalition, Docker
/// Desktop with its VM on `vm`, Docker VMM's program by default, and the person's other processes, all in RAM. `compressed`: the
/// `compressed` variant's Mac instead, each process's footprint less its RAM compressed. No real process or figure is read.
struct FixtureProcesses: ProcessTable {
    var compressed = false
    var vm = "com.docker.sailor"

    func list() -> [ProcessEntry]? {
        let me = getuid()
        let q = { (pid: Int32, ppid: Int32, coalition: UInt64?, mib: Int64, name: String, ram: Int64?) in
            ProcessEntry(pid: pid, ppid: ppid, uid: me, name: name, coalition: coalition, footprint: mib << 20, resident: (ram ?? mib) << 20,
                         compressed: (mib - (ram ?? mib)) << 20)
        }
        if compressed {
            return [
                q(2100, 1, 21, 17000, "Example Browser", 3000), q(2900, 1, 29, 16000, "Other Browser", 6000), q(2200, 1, 22, 2700, "Code Studio", 2200),
                q(2300, 1, 23, 1100, "Team Chat", 800), q(2600, 1, 26, 250, "Finder", 200), q(2801, 1, 28, 1500, "node", 1000),
            ]
        }
        let p = { (pid: Int32, ppid: Int32, coalition: UInt64?, mib: Int64, name: String) in q(pid, ppid, coalition, mib, name, nil) }
        return [
            p(2100, 1, 21, 1200, "Example Browser"), p(2101, 2100, 21, 800, "Helper"), p(2102, 2100, 21, 600, "Helper"), p(2103, 2100, 21, 400, "Helper"),
            p(2200, 1, 22, 900, "Code Studio"), p(2210, 2200, 22, 200, "Preview Helper"), p(2300, 1, 23, 700, "Team Chat"),
            p(2400, 1, 24, 120, "Shell Window"), p(2401, 2400, 24, 30, "zsh"),
            p(41001, 2401, 24, 3174, "robosled"), p(41002, 2401, 24, 1200, "robosled"), p(41003, 2401, 24, 5000, "robosled"),
            p(41010, 2401, 24, 15, "robosled"), p(41011, 2401, 24, 15, "robosled"), p(41012, 2401, 24, 15, "robosled"),
            p(2500, 1, 25, 200, "Docker Desktop"), p(2510, 2500, 25, 300, "com.docker.backend"),
            // On an engine that keeps its peak, a part of the VM is compressed.
            q(2520, 2510, 25, 16494, vm, vm == "com.docker.sailor" ? nil : 9000),
            p(2600, 1, 26, 120, "Finder"), p(2700, 1, 27, 40, "Menu Helper"),
            p(2801, 1, 28, 300, "node"), p(2802, 1, 29, 200, "node"), p(2803, 1, 30, 150, "node"), p(2804, 1, 31, 400, "language-server"),
            p(2805, 1, 32, 250, "python3"), p(2806, 1, 33, 20, "git"), p(2807, 1, 34, 10, "ssh-agent"),
            ProcessEntry(pid: 1, ppid: 0, uid: 0, name: "launchd", coalition: nil, footprint: 0),
        ]
    }

    func memory() -> SystemMemory {
        SystemMemory(compressor: .init(occupiedMiB: compressed ? 14336 : 0, storedMiB: compressed ? 36045 : 0), swapMiB: compressed ? 15360 : 0)
    }
}

struct FixtureScreen: ScreenFrames {
    let frame: CGRect
    let visibleFrame: CGRect
}

/// A fixture's pids are not this machine's: every hold reads as a process running the root
/// directory, which no check accepts, so nothing is ever signalled; or, unreadable, as none.
struct FixtureInspector: ProcessInspector {
    static let root = FileID(URL(filePath: "/"))!
    let readable: Bool

    func facts(_ pid: pid_t) -> ProcessFacts? {
        readable ? ProcessFacts(executable: Self.root, startSeconds: 0, arguments: ["robosled"]) : nil
    }
}
#endif
