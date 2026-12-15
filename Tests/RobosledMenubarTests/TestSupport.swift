import Foundation
import Synchronization
import Testing

/// Waits up to 10 s for `done`; given `what`, records an issue if it never holds.
@MainActor func waitFor(_ what: String? = nil, _ done: () -> Bool) async {
    for _ in 0..<1000 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
    if let what { #expect(done(), "\(what)") }
}

/// A clock the test moves by hand.
final class TestClock: Sendable {
    private let t: Mutex<Date>

    init(_ start: Date) { t = Mutex(start) }
    var now: Date { t.withLock { $0 } }
    func advance(_ s: TimeInterval) { t.withLock { $0 += s } }
}
