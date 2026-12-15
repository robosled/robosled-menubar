import Foundation

/// Something the header says about a reading.
package enum Notice: Equatable, Sendable {
    case tooOld, degraded(String), formatNotUnderstood(String), configError(String), schema(Int64)
}

/// Why there is no document to show.
package enum Problem: Equatable, Sendable {
    case notFound, stateUnreadable, failed(exitCode: Int32), malformed, timedOut
}

package enum StatusReading: Sendable, Equatable {
    case document(StatusDocument, [Notice])
    /// A document of another schema, or from a robosled too old to decode: nothing in it is read.
    case notices([Notice])
    case problem(Problem)
}

/// What one run of `robosled status --json` says. A stdout that decodes is a document whatever
/// the exit code: `status` prints its document and then exits 3 when runs fail open.
package func interpret(_ r: RunResult, binary: RobosledBinary) -> StatusReading {
    interpret(r, tooOld: !binary.version.isDevelopment && binary.version < .minimum)
}

/// As above, for a `robosled` whose version was read (`tooOld`) or, on another host, not.
func interpret(_ r: RunResult, tooOld: Bool) -> StatusReading {
    if let p = unprinted(r) { return .problem(p) }
    let old: [Notice] = tooOld ? [.tooOld] : []
    do {
        let doc = try StatusDocument.decode(r.stdout)
        return .document(doc, old + notices(doc))
    } catch let other as OtherSchema {
        return .notices(old + [.schema(other.schema)])
    } catch {
        return old.isEmpty ? .problem(.malformed) : .notices(old)
    }
}

/// One `robosled status --json`, stopped after 5 s, and what it says.
package func readStatus(_ binary: RobosledBinary, runner: Runner) async -> StatusReading {
    interpret(await runner.run(binary.url, ["status", "--json"], environment: nil, timeout: .seconds(5)), binary: binary)
}

private func notices(_ doc: StatusDocument) -> [Notice] {
    var n: [Notice] = []
    if let d = doc.degraded { n.append(.degraded(d.reason)) }
    if !doc.formatUnderstood { n.append(.formatNotUnderstood(doc.formatError)) }
    if !doc.configError.isEmpty { n.append(.configError(doc.configError)) }
    return n
}

/// Why a run left nothing to decode: it timed out, nothing ran, or stdout is blank, read by the
/// exit code (3: the state could not be read). Nil when stdout holds something to decode.
func unprinted(_ r: RunResult) -> Problem? {
    if r.timedOut { return .timedOut }
    guard let code = r.exitCode else { return .notFound }
    return r.stdout.isBlank ? (code == 3 ? .stateUnreadable : .failed(exitCode: code)) : nil
}

extension Data {
    /// Nothing but spaces, tabs and line ends.
    var isBlank: Bool { allSatisfy { [0x20, 0x0a, 0x0d, 0x09].contains($0) } }
}

/// One reading and the `robosled` it came from; no `robosled` when none was found.
package struct Polled: Sendable, Equatable {
    package let binary: RobosledBinary?
    package let reading: StatusReading
}

/// Polls `robosled status --json` for one consumer, one run at a time. A reading is taken when the
/// consumer asks for the next, so its loop is the only one, and polling ends when it stops asking.
/// Each poll looks for `robosled` again, and reads its version again when the file found is another.
package actor StatusSource {
    /// 2 s while the popover or the window is visible, 10 s otherwise.
    package static func interval(visible: Bool) -> Duration { visible ? .seconds(2) : .seconds(10) }

    private let find: @Sendable () -> URL?
    private let runner: Runner
    private var known: RobosledBinary?
    private var interval = interval(visible: false)
    private var started: ContinuousClock.Instant?
    private var sleeper: Task<Void, Never>?
    private var wanted = false

    /// `find`: where `robosled` is now, nil when nowhere.
    package init(find: @escaping @Sendable () -> URL?, runner: Runner = .process) {
        (self.find, self.runner) = (find, runner)
    }

    /// The readings, each taken when it is asked for; the first at once.
    package nonisolated func readings() -> AsyncStream<Polled> { AsyncStream(unfolding: { await self.next() }) }

    package func setInterval(_ d: Duration) {
        interval = d
        sleeper?.cancel()
    }

    /// A reading at once; while one is in flight, the next starts as soon as it ends.
    package func readNow() {
        wanted = true
        sleeper?.cancel()
    }

    /// The next reading, an interval after the last one started; nil once the consumer is cancelled.
    private func next() async -> Polled? {
        while let s = started, !wanted, !Task.isCancelled, ContinuousClock.now < s + interval {
            let nap = Task { [due = s + interval] in _ = try? await Task.sleep(until: due) }
            sleeper = nap
            await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
            sleeper = nil
        }
        if Task.isCancelled { return nil }
        (started, wanted) = (ContinuousClock.now, false)
        return await read()
    }

    /// One reading: the `robosled` found now, then its `status --json`.
    package func read() async -> Polled {
        guard let binary = await locate() else { return Polled(binary: nil, reading: .problem(.notFound)) }
        return Polled(binary: binary, reading: await readStatus(binary, runner: runner))
    }

    /// The `robosled` found now, none when it cannot be read; its version is read again only for
    /// another path, or a file there replaced or changed.
    private func locate() async -> RobosledBinary? {
        guard let url = find(), let stamp = FileStamp(url) else { known = nil; return nil }
        if let k = known, k.url == url, k.stamp == stamp { return k }
        known = await RobosledBinary.probe(url, runner: runner)
        known?.stamp = stamp
        return known
    }
}

/// A file's device, inode, modification time and size, symlinks followed: a file overwritten in
/// place keeps its `FileID`, not its stamp.
package struct FileStamp: Equatable, Sendable {
    let file: FileID
    let seconds, nanoseconds, size: Int64

    init?(_ url: URL) {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        (file, seconds, nanoseconds, size) = (FileID(st), Int64(st.st_mtimespec.tv_sec), Int64(st.st_mtimespec.tv_nsec), st.st_size)
    }
}
