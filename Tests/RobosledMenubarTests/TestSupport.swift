import Foundation
import Synchronization
import Testing

/// Waits for `done`, with no deadline of its own: a slow runner only waits longer, and the suite's
/// time limit ends a wait that never ends; given `what`, an issue then says which.
@MainActor func waitFor(_ what: String? = nil, _ done: () -> Bool) async {
    while !done() && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
    if let what { #expect(done(), "\(what)") }
}

/// A clock the test moves by hand.
final class TestClock: Sendable {
    private let t: Mutex<Date>

    init(_ start: Date) { t = Mutex(start) }
    var now: Date { t.withLock { $0 } }
    func advance(_ s: TimeInterval) { t.withLock { $0 += s } }
}
