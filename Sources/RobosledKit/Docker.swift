import Foundation

/// The `docker` object of `robosled status --json --docker`, as
/// https://github.com/robosled/robosled/blob/v1.0.0/docs/status-json.md lists it.
/// Every key of the object is always present but a container's `pool`; the sizes are clamped.
package struct DockerStatus: Decodable, Sendable, Equatable {
    package struct VM: Decodable, Sendable, Equatable {
        package let memMiB: Int64?
        package let identified: Bool
        /// The VM process's footprint; nil unless `identified`.
        package let footprintMiB: Int64?

        enum CodingKeys: String, CodingKey {
            case memMiB = "mem_mib", identified, footprintMiB = "footprint_mib"
        }

        package init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            (memMiB, footprintMiB) = (try c.decodeIfPresent(.memMiB, in: Clamp.amount), try c.decodeIfPresent(.footprintMiB, in: Clamp.amount))
            identified = try c.decode(Bool.self, forKey: .identified)
        }
    }

    package struct Container: Decodable, Sendable, Equatable {
        package let id: String
        package let name: String
        package let image: String
        /// Its Compose project; empty when it has none.
        package let project: String
        /// Its `io.github.shuntman` label, the shuntman pool whose CI job it runs; empty without
        /// one, nil from an older robosled.
        package let pool: String?
        package var isCI: Bool { pool?.isEmpty == false }
        package let usageMiB: Int64
        package let limitMiB: Int64

        enum CodingKeys: String, CodingKey {
            case id, name, image, project, pool, usageMiB = "usage_mib", limitMiB = "limit_mib"
        }

        package init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            (id, name) = (try c.decode(String.self, forKey: .id), try c.decode(String.self, forKey: .name))
            (image, project) = (try c.decode(String.self, forKey: .image), try c.decode(String.self, forKey: .project))
            pool = try c.decodeIfPresent(String.self, forKey: .pool)
            (usageMiB, limitMiB) = (try c.decode(.usageMiB, in: Clamp.amount), try c.decode(.limitMiB, in: Clamp.amount))
        }
    }

    /// `ok`, `off`, `not_running`, `other_engine` or `no_reading`; another word is a newer robosled's.
    package let state: String
    package let reason: String
    package let vm: VM
    package let freeEstMiB: Int64?
    package let containers: [Container]

    enum CodingKeys: String, CodingKey { case state, reason, vm, freeEstMiB = "free_est_mib", containers }

    package init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        (state, reason) = (try c.decode(String.self, forKey: .state), try c.decode(String.self, forKey: .reason))
        (vm, containers) = (try c.decode(VM.self, forKey: .vm), try c.decode([Container].self, forKey: .containers))
        freeEstMiB = try c.decodeIfPresent(.freeEstMiB, in: Clamp.amount)
    }
}

/// What one run of `robosled status --json --docker` says.
package enum DockerReading: Sendable, Equatable {
    case section(DockerStatus)
    /// A robosled that does not know `--docker`: its usage error, exit 64 with nothing on stdout
    /// (the usage goes to stderr, which the app does not keep; the app passes no other argument
    /// `status` could refuse), or a document without a `docker` object. The section is not drawn.
    case unsupported
    case problem(Problem)

    /// Docker reading is turned off, or not for this machine: nothing of Docker's is drawn.
    package var isOff: Bool { if case .section(let s) = self { s.state == "off" } else { false } }
}

private struct DockerDocument: Decodable {
    var docker: DockerStatus?

    enum CodingKeys: String, CodingKey { case schema, docker }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.checkSchema(.schema)
        docker = try c.decodeIfPresent(DockerStatus.self, forKey: .docker)
    }
}

/// A stdout that decodes is a reading whatever the exit code, as `interpret` takes a document.
package func interpretDocker(_ r: RunResult) -> DockerReading {
    if !r.timedOut, r.exitCode == 64, r.stdout.isBlank { return .unsupported }
    if let p = unprinted(r) { return .problem(p) }
    do {
        return try JSONDecoder().decode(DockerDocument.self, from: r.stdout).docker.map { .section($0) } ?? .unsupported
    } catch {
        return .problem(.malformed)
    }
}

/// Reads `robosled status --json --docker` for the popover, at most once in 30 s. The app runs `robosled` alone: it needs no `docker` on its `PATH`, and the
/// socket is robosled's to read.
package actor DockerSource {
    package static let every: TimeInterval = 30
    /// The oldest reading drawn. While a surface stays open one is taken every 30 s, and a run
    /// gives up after 10 s, so only a reading from before the surface was last closed is older.
    package static let shownFor: TimeInterval = 60

    /// The reading taken at `taken`, or nil once it is older than `shownFor`, or taken later than
    /// `now`, as after the Mac's clock was set back: its figures may no
    /// longer hold, and the next reading replaces it within seconds.
    package static func shown(_ reading: DockerReading?, taken: Date?, now: Date) -> DockerReading? {
        guard let taken, (0...shownFor).contains(now.timeIntervalSince(taken)) else { return nil }
        return reading
    }

    private let runner: Runner
    private var last: Date?
    /// The file of a `robosled` that refused `--docker`: not asked again while it is the same file.
    private var refused: (url: URL, stamp: FileStamp)?

    package init(runner: Runner = .process) { self.runner = runner }

    /// The reading, or nil when not asked for now: one taken less than 30 s ago, or one in flight.
    /// The caller asks only while a surface is visible (`Store.ingest`). The time is noted before the run, so a slow run is not asked twice.
    package func read(_ binary: RobosledBinary, at now: Date) async -> DockerReading? {
        let stamp = FileStamp(binary.url)
        if let r = refused, r.url == binary.url, r.stamp == stamp { return nil }
        guard last.map({ !(0..<Self.every).contains(now.timeIntervalSince($0)) }) ?? true else { return nil }
        last = now
        let reading = interpretDocker(await runner.run(binary.url, ["status", "--json", "--docker"], environment: nil, timeout: .seconds(10)))
        refused = reading == .unsupported ? stamp.map { (binary.url, $0) } : nil
        return reading
    }
}
