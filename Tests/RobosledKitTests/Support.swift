import Foundation
import Synchronization
import Testing
@testable import RobosledKit

/// The recorded states of `Fixtures/`, written by scripts/make-fixtures.sh.
enum Fixture {
    static let directory = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!

    static var statusNames: [String] { names { $0.hasPrefix("status-") && $0.hasSuffix(".json") } }
    static var telemetryNames: [String] { names { $0.hasPrefix("telemetry-") } }

    private static func names(_ keep: (String) -> Bool) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter(keep).sorted()
    }

    static func object(_ name: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data(name)) as? [String: Any])
    }

    /// The fixture's bytes; with `change`, its JSON changed and encoded again.
    static func data(_ name: String, _ change: ((inout [String: Any]) -> Void)? = nil) throws -> Data {
        let bytes = try Data(contentsOf: directory.appending(path: name))
        guard let change else { return bytes }
        var raw = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        change(&raw)
        return try JSONSerialization.data(withJSONObject: raw)
    }
}

extension Dictionary<String, Any> {
    /// Sets one key of an object of a fixture's JSON: `raw.set("watch", "level", to: "red")`.
    mutating func set(_ object: String, _ key: String, to value: Any) {
        var o = self[object] as! [String: Any]
        o[key] = value
        self[object] = o
    }
}

/// Answers each run from `answer`, by its arguments, and keeps every call it was given.
final class Recorder: Sendable {
    let calls = Mutex<[(exe: URL, args: [String], timeout: Duration)]>([])
    private let answer: @Sendable ([String]) -> RunResult

    init(_ answer: @escaping @Sendable ([String]) -> RunResult) { self.answer = answer }
    convenience init(_ result: RunResult) { self.init { _ in result } }

    var runner: Runner {
        Runner { exe, args, _, timeout in
            self.calls.withLock { $0.append((exe, args, timeout)) }
            return self.answer(args)
        }
    }

    /// Each call's arguments, in order.
    var args: [[String]] { calls.withLock { $0.map(\.args) } }
    var count: Int { calls.withLock { $0.count } }
}

/// A new empty directory of the test's own.
func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "robosled-menubar-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A shell script at `url`, executable unless `mode` says otherwise.
func script(_ url: URL, _ text: String = "#!/bin/sh\n", mode: Int = 0o755) throws {
    try Data(text.utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
}

/// Waits until `done` holds, with no deadline of its own: a slow runner only waits longer, and the
/// suite's time limit ends a wait that never ends.
func eventually(_ done: () -> Bool) async {
    while !done() && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
}
