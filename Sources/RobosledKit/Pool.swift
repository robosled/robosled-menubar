import Foundation

/// The CI pool as shuntman on this Mac sees it, `shuntman status --json`: who takes new jobs, and
/// in what order. Awake is what the pool sees, not what `ssh` sees.
package struct Pool: Sendable, Equatable {
    /// `available`: its pool gave a sign of life lately; false is "asleep or off".
    package struct Machine: Sendable, Equatable { package let name: String, available: Bool }

    /// This Mac's name.
    package let here: String
    /// Every machine of the pool, the first preferred.
    package private(set) var machines: [Machine]
    /// The order in force; empty for none.
    package private(set) var order: [String]

    /// `^[A-Z0-9]{1,12}$`, the only text from a document that reaches shuntman's command line.
    package static func isName(_ s: String) -> Bool {
        (1...12).contains(s.utf8.count) && s.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) }
    }

    /// Nil when nothing is known of a pool: another text, a shuntman without `machines`, or one that
    /// has read none yet. A machine whose name is not one, or is there twice, is left out.
    package init?(_ json: Data) {
        struct Raw: Decodable {
            struct Order: Decodable { let machines: [String] }
            struct Machine: Decodable { let machine: String, available: Bool }
            let machine: String, order: Order?, machines: [Machine]
        }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: json), !raw.machines.isEmpty else { return nil }
        var seen: Set<String> = []
        machines = raw.machines.filter { Self.isName($0.machine) && seen.insert($0.machine).inserted }.map { Machine(name: $0.machine, available: $0.available) }
        (here, order) = (raw.machine.uppercased(), raw.order?.machines.filter(Self.isName) ?? [])
    }

    package var awake: [String] { machines.filter(\.available).map(\.name) }

    /// What a sleeping machine's row says, with its place once awake while an order is in force.
    package func asleep(_ name: String) -> String? {
        guard let i = machines.firstIndex(where: { $0.name == name && !$0.available }) else { return nil }
        return "asleep or off" + (order.isEmpty ? "" : " · returns to place \(i + 1)")
    }

    /// The pool with `names` as its order, before shuntman says so.
    package func showing(_ names: [String]) -> Pool {
        var p = self
        (p.order, p.machines) = (names, names.compactMap { n in machines.first { $0.name == n } } + machines.filter { !names.contains($0.name) })
        return p
    }

    /// The order a drop stores: the awake machine `name` put into gap `gap` of the awake ones (0 above
    /// the first), nil where it already is. This alone decides what becomes of the sleeping ones: they
    /// are stored as shown, below the awake.
    package func stored(moving name: String, to gap: Int) -> [String]? {
        var names = awake
        guard let i = names.firstIndex(of: name), (0...names.count).contains(gap), gap != i, gap != i + 1 else { return nil }
        names.remove(at: i)
        names.insert(name, at: gap > i ? gap - 1 : gap)
        return names + machines.filter { !$0.available }.map(\.name)
    }
}
