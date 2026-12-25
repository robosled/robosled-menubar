import Foundation

/// The CI pool as shuntman on this Mac sees it, `shuntman status --json`: who takes new jobs, and
/// in what order. Awake is what the pool sees, not what `ssh` sees.
package struct Pool: Sendable, Equatable {
    /// `available`: its pool gave a sign of life lately; false is "asleep or off", nil not known.
    package struct Machine: Sendable, Equatable { package let name: String, available: Bool? }

    /// This Mac's name.
    package let here: String
    /// Every machine of the pool, the first preferred. One of the order that shuntman does not list
    /// now, as when it could not read a repository, is not known: only a drop changes its place.
    package private(set) var machines: [Machine]
    /// The order in force; empty for none.
    package private(set) var order: [String]

    /// `^[A-Z0-9]{1,12}$`, the only text from a document that reaches shuntman's command line.
    package static func isName(_ s: String) -> Bool {
        (1...12).contains(s.utf8.count) && s.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) }
    }

    /// Nil when nothing is known of a pool: another text, a shuntman without `machines`, or one that
    /// has read none yet and has no order. A machine whose name is not one, or is there twice, is left out.
    package init?(_ json: Data) {
        struct Raw: Decodable {
            struct Order: Decodable { let machines: [String] }
            struct Machine: Decodable { let machine: String, available: Bool }
            let machine: String, order: Order?, machines: [Machine]
        }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: json) else { return nil }
        var seen: Set<String> = []
        let listed = raw.machines.filter { Self.isName($0.machine) && seen.insert($0.machine).inserted }.map { Machine(name: $0.machine, available: $0.available) }
        seen = []
        (here, order) = (raw.machine.uppercased(), raw.order?.machines.filter { Self.isName($0) && seen.insert($0).inserted } ?? [])
        machines = Self.ranked(listed, by: order)
        if machines.isEmpty { return nil }
    }

    package var awake: [String] { machines.filter { $0.available == true }.map(\.name) }

    /// What a sleeping machine's row says, with its place once awake while an order is in force. This
    /// Mac is in use, so there its pool alone is off.
    package func asleep(_ name: String) -> String? {
        guard let i = machines.firstIndex(where: { $0.name == name && $0.available == false }) else { return nil }
        return (name == here ? "no sign of its CI pool" : "asleep or off") + (order.isEmpty ? "" : " · returns to place \(i + 1)")
    }

    /// The place of a machine of the order that shuntman does not list now: awake or asleep, it does not say.
    package func unlisted(_ name: String) -> Int? {
        machines.firstIndex { $0.name == name && $0.available == nil }.map { $0 + 1 }
    }

    /// The pool with `names` as its order, before shuntman says so.
    package func showing(_ names: [String]) -> Pool {
        var p = self
        (p.order, p.machines) = (names, Self.ranked(machines, by: names))
        return p
    }

    private static func ranked(_ machines: [Machine], by order: [String]) -> [Machine] {
        order.map { n in machines.first { $0.name == n } ?? Machine(name: n, available: nil) } + machines.filter { !order.contains($0.name) }
    }

    /// The order a drop stores: the awake machine `name` put into gap `gap` of the awake ones (0 above
    /// the first), nil where it already is. This alone decides what becomes of the others: they
    /// are stored as shown, below the awake.
    package func stored(moving name: String, to gap: Int) -> [String]? {
        var names = awake
        guard let i = names.firstIndex(of: name), (0...names.count).contains(gap), gap != i, gap != i + 1 else { return nil }
        names.remove(at: i)
        names.insert(name, at: gap > i ? gap - 1 : gap)
        return names + machines.filter { $0.available != true }.map(\.name)
    }
}
