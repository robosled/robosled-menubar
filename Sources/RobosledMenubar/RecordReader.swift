import Foundation
import RobosledKit

/// What the record held at one reading.
struct RecordSnapshot: Sendable {
    var stateDir: URL?
    var runs = Runs()
    var tracks = HoldTracks()
    /// Memory over time from the samples, one series per range.
    var series = Dictionary(uniqueKeysWithValues: Series.Range.allCases.map { ($0, Series(range: $0)) })
    /// The run log's last 24 hours, oldest first.
    var finished: [RunLogLine] = []
    /// How many sample lines the last update read.
    var newSamples = 0
    /// Why a log could not be read in the last update.
    var errors: [String] = []
}

/// Tails the telemetry and the run log of the state directory `status` names, off the main actor.
/// It only reads: nothing under the state directory is ever written.
actor RecordReader {
    static let keepS: Int64 = 24 * 60 * 60
    private static let chunk = 1 << 20
    /// At most this many chunks of each log per update: a backlog is read over several updates.
    private static let chunksPerUpdate = 16

    private var snapshot = RecordSnapshot()
    private var samples: JSONLTail?
    private var events: JSONLTail?
    private var runLog: JSONLTail?

    func update(stateDir: URL?, doc: StatusDocument?, at: Date) -> RecordSnapshot {
        if let stateDir, stateDir != snapshot.stateDir {
            snapshot = RecordSnapshot(stateDir: stateDir)
            samples = JSONLTail(stateDir: stateDir, log: .samples)
            events = JSONLTail(stateDir: stateDir, log: .events)
            runLog = JSONLTail(stateDir: stateDir, log: .runs)
        }
        let cut = at.addingTimeInterval(-Double(Self.keepS))
        let cutNS = cut.nanosecondsSince1970
        (snapshot.newSamples, snapshot.errors) = (0, [])
        drain(&samples) { line in
            guard let s = SampleLine(line: line), s.timeNS >= cutNS else { return }
            snapshot.newSamples += 1
            snapshot.tracks.add(s, now: at)
            for r in Series.Range.allCases { snapshot.series[r]?.add(s, now: at) }
        }
        drain(&events) { line in
            if let e = EventLine(line: line), e.timeNS >= cutNS { snapshot.runs.apply(e) }
        }
        drain(&runLog) { line in
            if let r = RunLogLine(line: line), r.timeNS >= cutNS { snapshot.finished.append(r) }
        }
        snapshot.finished.removeAll { $0.timeNS < cutNS }
        snapshot.runs.prune(endedBefore: cut, live: doc)
        if let doc {
            snapshot.tracks.add(doc, at: at)
            snapshot.tracks.keep(only: Set(doc.holds.map(\.name)))
        }
        return snapshot
    }

    /// The complete lines there now, a chunk at a time, up to `chunksPerUpdate` chunks; the rest
    /// comes with the next update. A read can give no lines before the end, so the tail's own
    /// `atEnd` ends the loop. A log that cannot be read gives none until it can.
    private func drain(_ tail: inout JSONLTail?, _ each: (Data) -> Void) {
        guard var t = tail else { return }
        for _ in 0..<Self.chunksPerUpdate {
            let lines: [Data], stream = t.current.deletingPathExtension().lastPathComponent // an error may be either generation's
            do { lines = try t.read(maxBytes: Self.chunk) } catch { snapshot.errors.append("\(stream): errno \((error as? POSIXError)?.code.rawValue ?? -1)"); break }
            lines.forEach(each)
            if t.atEnd { break }
        }
        tail = t
    }
}
