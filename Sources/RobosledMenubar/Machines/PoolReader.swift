import Foundation
import Observation
import RobosledKit

/// Reads shuntman on this Mac every 5 s while the popover is open, and stores the order the person
/// drags the machines into. Without a shuntman that knows a pool there is no order to drag.
@MainActor @Observable
final class PoolReader {
    private var pool: Pool?
    /// The order dropped, shown until shuntman has it: its pool takes up to 15 s to see it.
    private var asked: (names: [String], until: Date)?
    /// Why the last drop was not stored, until the next or the first read past `until`.
    private(set) var failure: (text: String, until: Date)?
    /// An order is being stored: nothing is dragged meanwhile.
    private(set) var storing = false
    @ObservationIgnored private let feed: Feed
    @ObservationIgnored private var loop: Task<Void, Never>?

    init(feed: Feed) { self.feed = feed }
    var shown: Pool? { asked.flatMap { pool?.showing($0.names) } ?? pool }

    func setOpen(_ open: Bool) {
        loop?.cancel()
        loop = !open ? nil : Task { [weak self] in
            while !Task.isCancelled, let self {
                await read()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func read() async {
        guard let exe = feed.shuntman else { return }
        // Exit 1 is a pool that is not well, and says so in the same document.
        pool = Pool(await feed.runner.run(exe, ["status", "--json"], environment: nil, timeout: .seconds(5)).stdout)
        if let f = failure, feed.clock() >= f.until { failure = nil }
        if let a = asked, pool?.order == a.names || feed.clock() >= a.until { asked = nil }
    }

    /// Shows `names` as the order at once, then `shuntman order NAME…`, once, and a fresh read. A
    /// refusal gives the rows their order back.
    @discardableResult func store(_ names: [String]) -> Task<Void, Never>? {
        guard let exe = feed.shuntman, !storing, names.allSatisfy(Pool.isName) else { return nil }
        (storing, failure, asked) = (true, nil, (names, feed.clock().addingTimeInterval(20)))
        return Task { await run(exe, names) }
    }

    private func run(_ exe: URL, _ names: [String]) async {
        let r = await feed.runner.run(exe, ["order"] + names, environment: nil, timeout: .seconds(10))
        if r.timedOut || r.exitCode != 0 {
            let line = String(decoding: r.stderr, as: UTF8.self).split(whereSeparator: \.isNewline).first.map { SafeText.display(String($0)) } ?? "shuntman did not store the order"
            (asked, failure) = (nil, (r.timedOut ? "shuntman did not answer in time; it may have stored the order" : line, feed.clock().addingTimeInterval(Store.failureShownFor)))
        }
        Log.actions.say("shuntman order \(names.joined(separator: " ")): \(failure?.text ?? "done")", failure: failure != nil)
        storing = false
        await read()
    }
}
