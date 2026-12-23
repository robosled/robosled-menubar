import Darwin
import Foundation

/// Quitting an app of the outside list is the person's own action on their own Mac, as from the
/// Dock: `terminate()` on the instance the list was built from, after a confirmation every time;
/// `forceTerminate()` only when it is still running 10 s later, after a second confirmation. The
/// app never signals a process of this list itself, and asks for no administrator rights.
///
/// The confirmation stands against the person's own misclick: its anchor is the alert's wording,
/// built from the instance the person picked. The exclusions (`OutsideList.Row.quits`: only a
/// `.regular` app or Docker Desktop, never Finder, this app, or an app whose group holds a process
/// of a live hold or ticket) are conveniences; the job check is read again when the person
/// answers. Against quitting the wrong process, the anchor is the running-application instance
/// and its `isTerminated`, read before each call.
package struct Quitting {
    package enum Offer: Sendable, Equatable { case quit, quitting, forceQuit }

    package static let forceAfter: TimeInterval = 10

    /// The app last asked at each pid, when, and whether it refused.
    private var asked: [pid_t: (app: any RunningApp, at: Date, refused: Bool)] = [:]

    package init() {}

    /// What was asked of this app; nothing when the one asked has ended and its pid went to this one.
    /// A scan may bring another instance of a running app, so the instance alone does not tell.
    private func ask(of app: any RunningApp) -> (app: any RunningApp, at: Date, refused: Bool)? {
        asked[app.processIdentifier].flatMap { $0.app === app || !$0.app.isTerminated ? $0 : nil }
    }

    /// "Quit…", also once it refused; "Quitting…" once asked; "Force Quit…" when it has not quit 10 s later.
    package func offer(_ app: any RunningApp, now: Date) -> Offer {
        guard let a = ask(of: app) else { return .quit }
        if !app.isTerminated && now.timeIntervalSince(a.at) >= Self.forceAfter { return .forceQuit }
        return a.refused ? .quit : .quitting
    }

    /// It did not take the last request, a quit or a force quit.
    package func refused(_ app: any RunningApp) -> Bool { ask(of: app)?.refused == true }

    /// Asks with `alert`, then calls `terminate()` unless the app has ended meanwhile. True when
    /// called; the 10 s count from the answer, `now` read again then.
    package mutating func quit(_ app: any RunningApp, alert: AlertText.Alert, now: @autoclosure () -> Date, ask: (AlertText.Alert) -> Bool) -> Bool {
        guard offer(app, now: now()) == .quit, ask(alert), !app.isTerminated else { return false }
        let at = now()
        asked[app.processIdentifier] = (app, at, !app.terminate())
        return true
    }

    /// Only while Force Quit is offered: asks again, then calls `forceTerminate()` unless the app
    /// has ended meanwhile. True when called.
    package mutating func forceQuit(_ app: any RunningApp, alert: AlertText.Alert, now: Date, ask: (AlertText.Alert) -> Bool) -> Bool {
        guard offer(app, now: now) == .forceQuit, ask(alert), !app.isTerminated else { return false }
        asked[app.processIdentifier]?.refused = !app.forceTerminate()
        return true
    }

    /// Forgets the apps the list no longer shows, so a pid used again starts afresh.
    package mutating func keep(_ pids: Set<pid_t>) { asked = asked.filter { pids.contains($0.key) } }
}

extension OutsideList.Row {
    /// What the row offers now with `offer`: Quit or Force Quit, on hover and as its keyboard and
    /// accessibility action; nil for a row that is never quit, as one that runs jobs, one quitting, or
    /// another machine's (`here` false).
    package func action(_ offer: Quitting.Offer, here: Bool) -> Quitting.Offer? {
        guard here, quits, offer != .quitting else { return nil }
        return offer
    }
}

extension OutsideList {
    /// Apps a robosled job may be using, by bundle id; a convenience, and incomplete.
    static let mayServeJobs: Set = [
        "com.apple.iphonesimulator", "com.apple.dt.Xcode", "com.google.android.studio", "com.postgresapp.Postgres2", "com.postgresapp.Postgres",
    ]

    /// "Quit Browser? It uses about 2.2 GiB together with Web Helper, which runs in its group.
    /// Only Browser is asked to quit, so what Web Helper uses may stay in use. Browser may ask you to
    /// save open work first." Docker Desktop's says what quitting it stops: robosled's container jobs
    /// among `holds`, any other of which may use Docker unmarked, and `containers` running. `vmMiB`: the VM's
    /// footprint while the bar draws it apart from Docker's row.
    package static func quitAlert(_ row: Row, holds: [StatusDocument.Hold], containers: Int, vmMiB: Int64?) -> AlertText.Alert {
        let others = row.also.isEmpty ? "" : " together with \(Formatting.list(row.also)), which run\(row.also.count == 1 ? "s" : "") in its group"
        let stays = row.also.isEmpty ? "" : " Only \(row.name) is asked to quit, so what \(Formatting.list(row.also)) use\(row.also.count == 1 ? "s" : "") may stay in use."
        var says = [
            row.isDocker && vmMiB != nil ? "With its VM it uses about \(Formatting.gib(row.mib + (vmMiB ?? 0))).\(stays)" : "It uses about \(Formatting.gib(row.mib))\(others).\(stays)",
            "\(row.name) may ask you to save open work first.",
        ]
        if row.isDocker {
            let jobs = holds.filter { $0.container == true }.count
            if jobs > 0 { says.append(jobs == 1 ? "1 robosled job uses Docker; quitting it stops that job's containers." : "\(jobs) robosled jobs use Docker; quitting it stops their containers.") }
            if holds.count > jobs { says.append(jobs > 0 ? "Another robosled job may be using it too." : "A robosled job may be using it.") }
            if containers > 0 { says.append(containers == 1 ? "1 container is running." : "\(containers) containers are running.") }
        }
        let serves = row.app.bundleIdentifier.map(mayServeJobs.contains) == true || row.app.localizedName?.hasPrefix("qemu-system") == true
        if serves, !holds.isEmpty { says.append("A robosled job may be using it.") }
        return AlertText.Alert(title: "Quit \(row.name)?", message: says.joined(separator: " "), confirm: "Quit")
    }

    package static func forceQuitAlert(_ row: Row) -> AlertText.Alert {
        AlertText.Alert(title: "Force quit \(row.name)?", message: "Anything not saved in it is lost.", confirm: "Force Quit")
    }
}
