import Foundation

/// The editable reserve of a running hold, from the reading shown: `robosled trim <id> --to SIZE`.
///
/// A convenience. robosled's one bound on a target, `1...` the need asked, is the holder's own,
/// applied before it writes its reservation; the floor and the upper limit here are hints in front
/// of it, and refuse nothing robosled would not.
package struct ReserveField: Sendable, Equatable {
    package static let stepMiB: Int64 = 256

    /// The footprint shown, rounded up to the step, and at least one step.
    package let floorMiB: Int64
    /// Exactly the need asked; the last step up lands on it.
    package let upperMiB: Int64
    /// Not container work, reserving something, a body that parsed, and room above the floor; never
    /// while `blocked`, as another machine's actions can be.
    package let offered: Bool
    /// "check uses all it asked for", where that alone keeps the field from being offered.
    package let usesAll: String?
    private let command: String

    package init(_ h: StatusDocument.Hold, blocked: Bool = false) {
        let step = Self.stepMiB
        floorMiB = max(step, (h.footprintMiB + step - 1) / step * step)
        upperMiB = h.askedMiB
        command = LabelSplit.named(h.label)
        let eligible = h.container != true && h.needMiB > 0 && !h.label.isEmpty
        offered = eligible && floorMiB < upperMiB && !blocked
        usesAll = eligible && floorMiB >= upperMiB ? "\(command) uses all it asked for" : nil
    }

    /// A typed value brought into the range, and the reason under the field when it was moved.
    package func clamp(_ mib: Int64) -> (mib: Int64, message: String?) {
        if mib < floorMiB { return (floorMiB, "At least \(Formatting.gib(floorMiB)): \(command) uses that now") }
        if mib > upperMiB { return (upperMiB, "At most \(Formatting.gib(upperMiB)): what \(command) asked for") }
        return (mib, nil)
    }

    /// The stepper's next value from `mib`: the next multiple of the step up or down, held to the range.
    package func step(_ mib: Int64, up: Bool) -> Int64 {
        let s = Self.stepMiB
        let next = up ? (mib / s + 1) * s : (mib - 1) / s * s
        return min(max(next, floorMiB), upperMiB)
    }

    /// The figure while a value is sent and no reading shows it yet.
    package static func pending(_ mib: Int64) -> String { "→ " + Formatting.gib(mib) }
    /// After `trim --to` exits 0 without its run's answer.
    package static let notTakenYet = "sent, not taken yet"

    /// A robosled on this Mac that does not know `--to` (exit 64); another machine's has its own words.
    package static let tooOld = "robosled on this Mac is too old to set a reserve: update it"
}
