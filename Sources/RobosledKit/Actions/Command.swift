import Foundation

/// A ticket's or a hold's id as robosled names it, `^[0-9]{20}-[0-9]{10}-[0-9]{6}$`: the only
/// text from a status document an action may carry.
package struct RobosledID: Sendable, Hashable, CustomStringConvertible {
    package let description: String

    package init?(_ s: String) {
        let b = Array(s.utf8)
        guard b.count == 38, b.indices.allSatisfy({ [20, 31].contains($0) ? b[$0] == UInt8(ascii: "-") : (48...57).contains(b[$0]) })
        else { return nil }
        description = s
    }
}

/// Where `robosled move` puts a ticket.
package enum Place: Sendable { case first, last, before(RobosledID), after(RobosledID) }

/// A robosled command the app runs, here or on another machine. Its arguments are fixed words,
/// ids and sizes the kit formats; nothing else can be written into one.
package enum RobosledAction: Sendable {
    case cancel(RobosledID), move(RobosledID, Place), start(RobosledID), watch(enforce: Bool)
    /// `robosled quiet` when `quiet`, else `robosled no-stop`; `--off` when not `on`.
    case mark(quiet: Bool, RobosledID, on: Bool)
    case trim(RobosledID), trimTo(RobosledID, mib: Int64), stop(RobosledID)
    /// `robosled memory <pct>%`: the share of this machine's memory kept free for the person.
    case reserve(pct: Int)

    /// The arguments after `robosled`.
    package var argv: [String] {
        switch self {
        case .cancel(let id): ["cancel", "\(id)"]
        case .move(let id, .first): ["move", "\(id)", "--first"]
        case .move(let id, .last): ["move", "\(id)", "--last"]
        case .move(let id, .before(let other)): ["move", "\(id)", "--before", "\(other)"]
        case .move(let id, .after(let other)): ["move", "\(id)", "--after", "\(other)"]
        case .start(let id): ["start", "\(id)"]
        case .watch(let enforce): ["watch", enforce ? "enforce" : "observe"]
        case .mark(let quiet, let id, let on): [quiet ? "quiet" : "no-stop", "\(id)"] + (on ? [] : ["--off"])
        case .trim(let id): ["trim", "\(id)"]
        case .trimTo(let id, let mib): ["trim", "\(id)", "--to", "\(mib)M"]
        case .stop(let id): ["stop", "\(id)"]
        case .reserve(let pct): ["memory", "\(pct)%"]
        }
    }
}
