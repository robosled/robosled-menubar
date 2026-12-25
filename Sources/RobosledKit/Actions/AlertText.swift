import Foundation

/// The words of the confirmations and of what follows them. Every string from robosled or from a
/// process goes through `SafeText`.
package enum AlertText {
    package struct Alert: Sendable, Equatable {
        package let title: String
        package let message: String
        /// The button that acts; "Cancel" is the other one, and the default.
        package let confirm: String

        package init(title: String, message: String, confirm: String) { (self.title, self.message, self.confirm) = (title, message, confirm) }
    }

    /// How much of a command line the stop confirmation shows.
    static let commandLimit = 512

    /// The process's own arguments, each escaped, joined with spaces, cut at `commandLimit`. One
    /// that is empty or holds whitespace or a quote is quoted, so where each ends stays visible.
    static func commandLine(_ arguments: [String]) -> String {
        let line = arguments.map(SafeText.display).map { a in
            a.isEmpty || a.contains { $0.isWhitespace || $0 == "\"" || $0 == "'" }
                ? "\"" + a.replacingOccurrences(of: "\"", with: #"\""#) + "\"" : a
        }.joined(separator: " ")
        return line.count > commandLimit ? String(line.prefix(commandLimit)) + "…" : line
    }

    package static func stop(_ hold: StatusDocument.Hold, pid: pid_t, facts: ProcessFacts) -> Alert {
        Alert(
            title: "Stop this command?",
            message: """
                \(commandLine(facts.arguments))

                robosled reports it as \(SafeText.display(hold.label)), at pid \(pid). \
                It has run for \(Formatting.duration(hold.heldForS)). It is not restarted: \
                it ends as failed, and whoever started it decides what next. \
                Commands waiting behind it start as memory frees.
                """,
            confirm: "Stop")
    }

    package static func stopUpdate(_ c: Component) -> Alert {
        Alert(title: "Stop updating \(c.title)?",
              message: "Homebrew is interrupted as by Ctrl-C in Terminal, and may leave the update half done. A large download can take many minutes.",
              confirm: "Stop")
    }

    /// `host`: another machine's, named in the title.
    package static func cancel(_ ticket: StatusDocument.Ticket, host: String? = nil) -> Alert {
        Alert(
            title: "Withdraw the request for \(SafeText.display(ticket.label))\(on(host))?",
            message: """
                It has waited \(Formatting.duration(ticket.waitedS)). \
                Its command does not start: robosled run gives up with a refusal. \
                If it is admitted first, withdrawing has no effect.
                """,
            confirm: "Withdraw request")
    }

    /// A run sent to another machine, or one that still asks them.
    package static func cancel(_ run: StatusDocument.Sent, now: Date) -> Alert {
        let (label, host) = (SafeText.display(run.label), SafeText.display(run.host))
        let ago = Formatting.duration(Double(max(0, now.nanosecondsSince1970 - run.sinceNS)) / 1e9)
        return run.asking
            ? Alert(title: "Withdraw the request for \(label)?",
                    message: "It has looked for a machine for \(ago): \(host). Its command does not start: robosled run gives up with a refusal. "
                        + "If a machine takes it first, it is ended there.",
                    confirm: "Withdraw request")
            : Alert(title: "End \(label) on the machine \(host)?",
                    message: "It was sent \(ago) ago. Its command is ended there, and robosled run gives up with a refusal. "
                        + "If \(host) does not confirm within 10 s, it may still be running there.",
                    confirm: "End run")
    }

    /// A stop on another machine: its robosled checks the process there before it signals it.
    package static func stop(_ hold: StatusDocument.Hold, host: String) -> Alert {
        Alert(
            title: "Stop \(LabelSplit.named(hold.label))\(on(host))?",
            message: """
                robosled on \(SafeText.display(host)) stops it only if its process is still the job's. \
                It has run for \(Formatting.duration(hold.heldForS)). It is not restarted: \
                it ends as failed, and whoever started it decides what next.
                """,
            confirm: "Stop")
    }

    /// Whether "Start now" (`robosled start <id>`) asks first: only when the ticket does not fit
    /// the room, or the watchdog's level is not green, an empty level (no recent reading)
    /// included. Keys of one reading, no rule of robosled's.
    package static func startNowAsks(_ t: StatusDocument.Ticket, mem: StatusDocument.Mem?, watch: StatusDocument.Watch) -> Bool {
        guard let mem else { return true }
        return t.needMiB > (mem.roomMiB ?? mem.freeMiB) || watch.level != "green"
    }

    /// The start now confirmation, with the quiet window's sentence while a quiet job runs.
    /// `host`: another machine's, named in the title.
    package static func startNow(_ t: StatusDocument.Ticket, mem: StatusDocument.Mem?, holds: [StatusDocument.Hold], host: String? = nil) -> Alert {
        let command = LabelSplit.named(t.label)
        let figures = "It needs \(Formatting.gib(t.needMiB))" + (mem.map { " and \(Formatting.gib($0.freeMiB)) is free" } ?? "") + ". "
        let quiet = holds.filter(\.quiet).first.map { " A quiet window of \(LabelSplit.named($0.label)) is open: this job starts beside it." } ?? ""
        return Alert(
            title: "Start \(command)\(on(host)) now?",
            message: figures + "It starts whatever the room, reserves its full need, and other jobs wait until memory frees; "
                + "the watchdog may stop it like any job." + quiet,
            confirm: "Start now")
    }

    /// " on test-host", or nothing for this Mac.
    package static func on(_ host: String?) -> String { host.map { " on " + SafeText.display($0) } ?? "" }

    private static let changed = "This command changed since it was shown; nothing was sent."

    /// Why nothing was sent, in the log's words and the person's, and whether the log marks it a
    /// failure: a hold that ended or changed is not one. Nil for `.ready`.
    package static func refusal(_ c: StopCheck) -> (log: String, alert: String, failure: Bool)? {
        switch c {
        case .ready: nil
        case .gone: ("the hold is gone", "This command has already ended; nothing was sent.", false)
        case .changed: ("the hold is no longer stoppable", changed, false)
        case .differs: ("the process differs from the one confirmed", changed, true)
        case .refused(let r, _, _): (r, "This process could not be confirmed as the command robosled reports; nothing was sent.", true)
        }
    }

    /// What became of the signal, in the log's words, and the person's when it was not sent.
    package static func stopOutcome(_ o: StopOutcome) -> (log: String, alert: String?) {
        switch o {
        case .sent: ("sent", nil)
        case .changed: ("not sent, the process changed", changed)
        case .failed(let e): ("failed, errno \(e)", "The stop signal could not be sent (system error \(e)).")
        }
    }

    /// After a refused cancel, what `status` now says of the ticket, in neutral words.
    package static func cancelRefused(ticketID: String, now: StatusReading) -> String {
        guard case .document(let doc, _) = now else {
            return "robosled did not withdraw the request, and its status cannot be read now."
        }
        return doc.tickets.contains { $0.id == ticketID && $0.live }
            ? "robosled did not withdraw the request; it is still waiting."
            : "The request is no longer waiting, so there was nothing to withdraw."
    }

    /// `cancel` fails as not found, timed out or failed; the state is `Words.problem`'s.
    package static func cancelFailed(_ p: Problem) -> String {
        Words.problem(p, command: "cancel").state + (p == .timedOut ? "; the request may still be waiting." : "; nothing was withdrawn.")
    }
}
