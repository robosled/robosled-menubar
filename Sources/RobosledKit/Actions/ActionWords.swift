import Foundation

extension RobosledAction {
    /// The ids it carries, each of which must be in the last document of the host it goes to.
    package var ids: [RobosledID] { argv.compactMap(RobosledID.init) }

    /// While it runs: "Cancelling", "Stopping".
    package var word: String {
        switch self {
        case .cancel: "Cancelling"
        case .move: "Moving"
        case .start: "Starting"
        case .watch: "Switching the watchdog"
        case .mark: "Marking"
        case .trim, .trimTo: "Setting the reserve"
        case .stop: "Stopping"
        case .reserve: "Setting the memory kept free for you"
        }
    }

    var noun: String {
        switch self {
        case .cancel: "the cancel"
        case .move: "the move"
        case .start: "the start"
        case .watch: "the switch"
        case .mark: "the mark"
        case .trim, .trimTo: "the reserve"
        case .stop: "the stop"
        case .reserve: "the memory kept free for you"
        }
    }
}

extension Words {
    /// An action kept back after its confirmation: "The cancel on test-host was not sent: <why>".
    package static func notSent(_ action: RobosledAction, host: String, why: String) -> String {
        "The" + action.noun.dropFirst(3) + " on \(SafeText.display(host)) was not sent: \(why)"
    }

    /// How an action on `host` ended, or with `action` nil a read; nil when it was done. Every
    /// line from `ssh` or robosled is escaped.
    package static func remote(_ o: ActionOutcome, host: String, action: RobosledAction?) -> String? {
        let h = SafeText.display(host)
        switch o {
        case .done: return nil
        case .unreachable(let line): return action == nil ? "unreachable" : "Could not reach \(h): \(SafeText.display(line))"
        case .authNeeded: return "\(h) asks for a password or an unknown host key: log in once with ssh \(h) in Terminal"
        case .notFound: return "robosled is not found on \(h) (PATH)"
        case .refused(let line): return "\(h): \(line.isEmpty ? "robosled refused" : SafeText.display(line))"
        case .tooOld(let line):
            let end = if case .stop = action { "stop it on \(h)" } else { "update it" }
            return "robosled on \(h) does not know this action: \(end)" + (line.isEmpty ? "" : " (\(SafeText.display(line)))")
        case .noAnswer: return action.map { "No answer from \(h): \($0.noun) may have happened. Checking…" } ?? "no answer"
        }
    }
}
