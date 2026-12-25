#if DEBUG
import AppKit
import RobosledKit
import SwiftUI

extension Present {
    struct Variant: Sendable {
        let name: String
        var fixture = "queue"
        var version = Version.minimum
        var record: RecordState?
        var change: (@Sendable (inout [String: Any]) -> Void)?
        var result: (@Sendable (Data) -> RunResult)?
        /// What `status --json --docker` answers: `docker-ok.json` with this change; without it, a
        /// robosled that does not know the flag (exit 64).
        var docker: (@Sendable (inout [String: Any]) -> Void)?
        /// False: the app cannot read any hold's process.
        var readable = true
        /// Two hours of made-up record before the queue's moment, for the timeline's look.
        var night = false
        /// What the app was doing when the popover is shown: actions pending, a field open.
        var seed: (@MainActor @Sendable (Store) -> Void)?
        /// The bar split by job, the first job's parts outlined.
        var byJob = false
        /// The outside block open.
        var outside = false
        /// The outside block's Other open.
        var otherOpen = false
        /// The pointer on the bar part at this place; the legend item of this kind held down.
        var pointsAt: Int?
        var presses: MemoryModel.Kind?
        /// The Docker block open.
        var dockerOpen = false
        /// Machines in Settings: over `ssh`, test-host is unreachable, lab-host asks for a key,
        /// old-host answers with the fixture's own,
        /// which has no reserve percent, shop-host has jobs of a repository this Mac does not know, any other with this variant's document.
        var hosts: [String] = []
        /// The CI pool shuntman tells of, ranked, `-` before a machine asleep; nil for no shuntman.
        var pool: String?
        /// The visible height of the screen the popover is capped by; the window's own screen's by default.
        var screenHeight: CGFloat?
        /// The made-up process table of a Mac that compresses and swaps heavily.
        var compressed = false
        /// The made-up process table's Docker VM runs on Apple Virtualization, not Docker VMM.
        var appleVM = false

        /// The 0.7.0 document is the queue fixture with keys removed; its record is the queue's.
        var telemetry: String { fixture == "0.7.0" ? "queue" : fixture }
    }

    static let variants: [Variant] = [
        .init(name: "idle", fixture: "idle"),
        .init(name: "queue"),
        .init(name: "cancelled", fixture: "cancelled"),
        .init(name: "dead", fixture: "dead"),
        .init(name: "stopped", fixture: "stopped"),
        .init(name: "no-typical", fixture: "no-typical"),
        .init(name: "0.7.0", fixture: "0.7.0", version: Version(0, 7, 0)),
        .init(name: "normal", change: { edit(&$0, "watch") { $0["learning"] = 0 } }),
        .init(name: "yellow", change: level("yellow")),
        .init(name: "red", change: level("red")),
        .init(name: "floor", change: level("floor")),
        .init(name: "degraded", change: {
            $0["degraded"] = ["reason": "the queue could not be read", "first_ns": 1_794_508_090_000_000_000, "count": 3, "malformed": false]
        }, result: exit3),
        .init(name: "format", change: { $0["format"] = 3; $0["format_understood"] = false }, result: exit3),
        .init(name: "config-error", change: {
            $0["config_error"] = "config.toml: line 4: unknown key \"reserv\""
            $0["mem"] = NSNull()
            edit(&$0, "tickets") { $0["expected_wait_s"] = NSNull() }
        }, result: exit3),
        .init(name: "schema-2", result: { _ in RunResult(exitCode: 0, stdout: Data(#"{"schema": 2}"#.utf8)) }),
        .init(name: "not-found"),
        .init(name: "state-unreadable", result: { _ in RunResult(exitCode: 3) }),
        .init(name: "exit-64", result: { _ in RunResult(exitCode: 64) }),
        .init(name: "exit-70", result: { _ in RunResult(exitCode: 70) }),
        .init(name: "malformed", result: { _ in RunResult(exitCode: 0, stdout: Data(#"{"schema": 1, "holds": ["#.utf8)) }),
        .init(name: "timeout", result: { _ in RunResult(exitCode: 143, timedOut: true) }),
        .init(name: "record-off", record: .looksOff),
        .init(name: "shortfall", change: {
            edit(&$0, "mem") { $0["reserved_mib"] = 5864; $0["room_mib"] = -2950; $0["free_mib"] = 0 }
            edit(&$0, "holds") { h in
                let long = h["label"] as? String == "demo:long"
                h["footprint_mib"] = long ? 900 : 300
                if long { h["need_mib"] = 5800 }
            }
        }),
        .init(name: "untrusted", change: {
            $0["degraded"] = ["reason": "lock\u{202E}txt.exe\nnext", "first_ns": 1_794_508_090_000_000_000, "count": 1, "malformed": false]
            var holds = $0["holds"] as! [[String: Any]]
            holds[0]["label"] = "build\u{0007}\\x \u{202E}gpj.exe"
            holds[1]["container"] = true
            $0["holds"] = holds
            var tickets = $0["tickets"] as! [[String: Any]]
            tickets[1]["label"] = "zero\u{200B}width\u{E0041}tag"
            $0["tickets"] = tickets
        }, result: exit3),
        .init(name: "many", change: { many(&$0) }),
        // 40 waiting and 6 running jobs with every block open, under a 13-inch MacBook Air's
        // visible height: 956 points less the 37-point menu bar beside the notch, the Dock hidden.
        .init(name: "crowded", change: { many(&$0, tickets: 40) }, docker: twelve, byJob: true, outside: true, dockerOpen: true, screenHeight: 919),
        .init(name: "unchecked", readable: false),
        // One job here and one run on another machine; one that looks for a machine, behind a
        // waiting job; two on other machines, one of them being cancelled, and nothing here.
        .init(name: "sent", fixture: "v2-busy", change: { away(&$0, 0...0) }),
        .init(name: "sent-asking", fixture: "v2-busy", change: { away(&$0, 2...2) }),
        .init(name: "sent-only", fixture: "idle", change: { away(&$0, 0...1); edit(&$0, "watch") { $0["level"] = "" } }, seed: { s in s.document?.sent.last?.id.map { s.cancelling[$0] = s.now } }),
        // A container job and a plain one beside Docker's VM: the main bar's Docker part and the
        // block, closed, then open.
        .init(name: "docker", fixture: "v2-docker", docker: { _ in }),
        .init(name: "docker-open", fixture: "v2-docker", change: custom, docker: { _ in }, dockerOpen: true),
        .init(name: "docker-many", docker: twelve, dockerOpen: true),
        .init(name: "docker-other-engine", docker: { edit(&$0, "docker") { $0["state"] = "other_engine" } }, dockerOpen: true),
        .init(name: "docker-not-running", docker: { edit(&$0, "docker") { d in
            d["state"] = "not_running"
            d["free_est_mib"] = NSNull()
            d["containers"] = [Any]()
            d["vm"] = ["mem_mib": NSNull(), "identified": false, "footprint_mib": NSNull()]
        } }, dockerOpen: true),
        // Docker Desktop on Apple Virtualization, which robosled does not read.
        .init(name: "docker-apple-vm", fixture: "v2-docker", docker: { edit(&$0, "docker") { d in
            d["state"] = "not_running"
            d["free_est_mib"] = NSNull()
            d["containers"] = [Any]()
            d["vm"] = ["mem_mib": NSNull(), "identified": false, "footprint_mib": NSNull()]
        } }, dockerOpen: true, appleVM: true),
        // A state other than ok, closed: its words stay on the line.
        .init(name: "docker-no-answer", docker: { edit(&$0, "docker") { d in
            d["state"] = "no_reading"
            d["reason"] = "deadline"
            d["free_est_mib"] = NSNull()
            d["containers"] = [Any]()
            d["vm"] = ["mem_mib": NSNull(), "identified": false, "footprint_mib": NSNull()]
        } }),
        .init(name: "night", night: true),
        .init(name: "record-off-night", record: .looksOff, night: true),
        .init(name: "busy", fixture: "v2-busy"),
        .init(name: "reserve-states", fixture: "v2-busy", seed: { s in
            guard let holds = s.document?.holds, holds.count == 3 else { return }
            let clamped = ReserveField(holds[1]).clamp(256)
            s.editing = ReserveEdit(name: holds[1].name, mib: clamped.mib, text: Formatting.gibNumber(clamped.mib), message: clamped.message)
            s.reserves = [holds[0].name: ReserveAsk(mib: 4096, phase: .notTaken), holds[2].name: ReserveAsk(mib: 5632, phase: .sending)]
            s.failure = (ReserveField.tooOld, s.now.addingTimeInterval(3600))
        }),
        // No quiet job, so each ticket's own reason shows; web@app dragged over the gap above api:build.
        .init(name: "queue-v2", fixture: "v2-busy", change: { edit(&$0, "holds") { $0["quiet"] = false } }, seed: { s in
            guard let t = s.document?.tickets, t.count == 3 else { return }
            s.drag = (t[2].id, 1, false)
        }),
        .init(name: "quiet", fixture: "v2-busy", change: { edit(&$0, "holds") { $0["quiet"] = $0["label"] as? String != "check@web-app" } }),
        .init(name: "machines", fixture: "v2-busy", change: { $0["cpus"] = 12 }, hosts: ["build-host", "test-host", "lab-host"]),
        // build-host's detail: a cancel in flight there, and a start that got no answer.
        .init(name: "remote-detail", fixture: "v2-busy", seed: { s in
            guard let t = s.document(on: "build-host")?.tickets, let a = RobosledID(t[0].id), let b = RobosledID(t[1].id) else { return }
            s.shownHost = "build-host"
            s.hostReader.machines["build-host"]?.acting = (.cancel(a), "\(RobosledAction.cancel(a).word) on build-host…")
            s.hostReader.machines["build-host"]?.note = (Words.remote(.noAnswer, host: "build-host", action: .start(b))!, s.now.addingTimeInterval(3600))
        }, hosts: ["build-host"]),
        .init(name: "remote-jobs", fixture: "v2-busy", seed: { $0.shownHost = "shop-host" }, byJob: true, hosts: ["shop-host"]),
        .init(name: "remote-stale", fixture: "v2-busy", seed: { s in
            s.shownHost = "build-host"
            s.hostReader.machines["build-host"]?.state.readAt = s.now.addingTimeInterval(-75)
        }, hosts: ["build-host"]),
        // Outside, Docker's VM, robosled split by job with check's parts outlined, free, the reserve.
        .init(name: "bar-byjob", fixture: "v2-busy", docker: { _ in }, byJob: true),
        outside("outside", open: false),
        outside("outside-open", open: true),
        // Other open: the apps past the largest, with Quit, and system and other users.
        outside("outside-other", open: true, otherOpen: true),
        // The pointer on the bar's second part, its text under the bar; the free part's item held down.
        { var v = outside("bar-hover", open: false); v.pointsAt = 1; return v }(),
        .init(name: "bar-pressed", fixture: "v2-busy", presses: .room),
        // Lint short while the largest come to more than the outside part: they are scaled to fit.
        outside("outside-short", open: false, headroomMiB: 20000),
        // A 48 GiB Mac, the holds at three quarters, outside 27.4 GiB; two browsers mostly
        // compressed or in swap, the compressor holding 35.2 GiB in 14 GiB of RAM, 15 GiB in swap.
        compressed("compressed", free: 3584, ["check@web-app": (2400, 3200, 8192), "api:test": (900, 1536, 1536), "e2e@web-app": (3750, 4608, 4608)]),
        // The same Mac, its jobs compressing: outside is 10 GiB, less than the compressor's 14.
        compressed("compressed-cut", free: 2048, ["check@web-app": (8000, 9216, 9216), "api:test": (5000, 6144, 6144), "e2e@web-app": (11842, 13312, 13312)]),
        // Three jobs, the outside and Docker blocks open: every colour of the bar.
        { var v = outside("palette", open: true); v.dockerOpen = true; return v }(),
        // 1.3 GiB short: the reserved part cut to free memory beside the reserve, in the warning tint.
        .init(name: "bar-shortfall", fixture: "v2-busy", change: {
            edit(&$0, "mem") { $0.merge(["headroom_mib": 10000, "room_mib": -1310, "free_mib": 0, "reserved_mib": 12492]) { $1 } }
        }),
        .init(name: "watch-observe", fixture: "v2-busy", change: {
            edit(&$0, "watch") { $0.merge(["mode": "observe", "level": "red", "protecting": false, "reason": "observe mode logs what it would stop and stops nothing"]) { $1 } }
        }),
        .init(name: "watch-nobody", fixture: "v2-busy", change: {
            edit(&$0, "holds") { $0["no_stop"] = true }
            edit(&$0, "watch") { w in
                w.merge(["level": "red", "protecting": false, "next_victim": "",
                         "reason": "a round can stop no running command: each is the oldest, still learning, never stopped or marked do-not-stop"]) { $1 }
            }
        }),
        // Idle, with this Mac's 48 GiB and 38.6 GiB outside robosled: the reserve at 0, 25 and 60 %.
        reserve(0), reserve(25), reserve(60),
        // The CI order: all awake, one asleep, the last being dragged above the second, no shuntman.
        order("order", "PCHOST AIRHOST MACBOOK"), order("order-asleep", "-PCHOST AIRHOST MACBOOK"),
        order("order-drag", "PCHOST AIRHOST MACBOOK", drag: true), order("order-none", nil),
        .init(name: "reserve-hosts", fixture: "idle", change: reserve(25).change, hosts: ["build-host", "old-host", "test-host"]),
    ]

    /// Each job's footprint, need and what it asked for, and what is free beside them.
    private static func compressed(_ name: String, free: Int, _ jobs: [String: (footprint: Int, need: Int, asked: Int)]) -> Variant {
        .init(name: name, fixture: "v2-busy", change: {
            edit(&$0, "mem") { $0.merge(["headroom_mib": 14070, "room_mib": free, "free_mib": free, "reserved_mib": jobs.values.map(\.need).reduce(0, +)]) { $1 } }
            edit(&$0, "holds") { h in
                guard let j = jobs[h["label"] as? String ?? ""] else { return }
                h.merge(["footprint_mib": j.footprint, "need_mib": j.need, "asked_mib": j.asked]) { $1 }
                if h["target_mib"] != nil { h["target_mib"] = 2304 }
            }
        }, outside: true, compressed: true)
    }

    private static func order(_ name: String, _ pool: String?, drag: Bool = false) -> Variant {
        .init(name: name, fixture: "idle", change: { $0["cpus"] = 12 }, seed: { s in
            s.hostReader.names = ["air-host": "AIRHOST", "pc-host": "PCHOST"]
            if drag { s.liftMachine("MACBOOK", height: 37); s.machineDrag?.y = -52 }
        }, hosts: ["air-host", "pc-host"], pool: pool)
    }

    /// A 48 GiB Mac with nothing running, as one read: 38.6 GiB used outside robosled, the reserve at `pct`.
    private static func reserve(_ pct: Int64) -> Variant {
        let (machine, headroom, kept) = (Int64(49152), Int64(9619), 49152 * pct / 100)
        return .init(name: "reserve-\(pct)", fixture: "idle", change: { $0["cpus"] = 12; $0["mem"] = [
            "reserved_mib": 0, "free_mib": max(0, headroom - kept), "machine_mib": machine, "reserve_mib": kept, "reserve_pct": pct,
            "headroom_mib": headroom, "room_mib": headroom - kept, "outside_mib": machine - headroom, "outside_pct": (machine - headroom) * 100 / machine,
        ] }, seed: { if pct == 60 { $0.reserve.failure = "robosled did not answer in time; it may have acted" } })
    }

    /// The confirmations and a refusal, over the queue fixture. An alert draws only while it runs
    /// modally, so one may be named per launch, and it is shown after every other window.
    static let alerts = ["alert-stop", "alert-cancel", "alert-refused", "alert-start", "alert-quit", "alert-force-quit"]

    /// Settings over the queue; nil is launch at login as this copy finds it.
    static let settings: [String: LoginItem.State?] = [
        "settings": nil, "settings-on": .enabled, "settings-approval": .requiresApproval, "settings-off": .notRegistered,
    ]

    private static let exit3: @Sendable (Data) -> RunResult = { RunResult(exitCode: 3, stdout: $0) }

    /// These of three runs sent to made-up machines, by the document's own clock, beside at most one job and one waiting.
    private nonisolated static func away(_ raw: inout [String: Any], _ picked: ClosedRange<Int>) {
        let newest = (raw["holds"] as! [[String: Any]]).map { ($0["start_ns"] as! NSNumber).int64Value }.max()
        let at = newest ?? (raw["reconciled_ns"] as! NSNumber).int64Value
        for key in ["holds", "tickets"] { raw[key] = Array((raw[key] as! [[String: Any]]).prefix(1)) }
        let runs: [(String, String, Int64, Bool)] = [("web-app:test", "air", 190, false), ("api:build", "home-pc", 65, false), ("web-app:e2e", "air, home-pc", 12, true)]
        raw["sent"] = picked.map { i in
            let r = runs[i]
            return ["id": "01794508102851040000-0000041020-00000\(i)", "label": r.0, "host": r.1, "since_ns": at - r.2 * 1_000_000_000].merging(r.3 ? ["asking": true] : [:]) { $1 } as [String: Any]
        }
    }

    /// Twelve containers in Docker's answer.
    private static let twelve: @Sendable (inout [String: Any]) -> Void = { raw in
        edit(&raw, "docker") { d in
            d["containers"] = (1...12).map { ["id": String(format: "%064x", $0), "name": "service-\($0)-1", "image": "registry/service-\($0):1.\($0)", "project": "shop", "usage_mib": $0 * 90, "limit_mib": 16009] as [String: Any] }
        }
    }

    private static func level(_ level: String) -> @Sendable (inout [String: Any]) -> Void {
        { edit(&$0, "watch") { $0["level"] = level; $0["learning"] = 0 } }
    }

    /// The outside block, closed or open, over a made-up process table, against lint's 3.2 GiB
    /// short, with `headroomMiB`; one app asked to quit 3 s ago and one 12 s ago, so "Quitting…" and
    /// "Force Quit…" show.
    private static func outside(_ name: String, open: Bool, otherOpen: Bool = false, headroomMiB: Int? = nil) -> Variant {
        .init(name: name, fixture: "v2-busy", change: { raw in
            custom(&raw)
            edit(&raw, "tickets") { if $0["label"] as? String == "lint@web-app" { $0["need_mib"] = 8000 } }
            if let headroomMiB { edit(&raw, "mem") { $0["headroom_mib"] = headroomMiB } }
        }, docker: { _ in }, seed: { s in
            for (name, ago) in [("Team Chat", 3.0), ("Code Studio", 12.0)] {
                guard let row = s.outside?.rows.first(where: { $0.name == name }) else { continue }
                _ = s.quitting.quit(row.app, alert: OutsideList.quitAlert(row, holds: [], containers: 0, vmMiB: nil), now: s.now.addingTimeInterval(-ago)) { _ in true }
            }
        }, outside: open, otherOpen: otherOpen)
    }

    /// A 0.17 reading's reserve, 16 % of the machine, from an older fixture's: what it no longer
    /// keeps is free, so robosled's reserved part stays as it was.
    private nonisolated static func custom(_ raw: inout [String: Any]) {
        edit(&raw, "mem") { m in
            guard let machine = m["machine_mib"] as? Int, let old = m["reserve_mib"] as? Int, let room = m["room_mib"] as? Int, let free = m["free_mib"] as? Int else { return }
            let kept = machine * 16 / 100
            (m["reserve_pct"], m["reserve_mib"], m["room_mib"], m["free_mib"]) = (16, kept, room + old - kept, free + old - kept)
        }
    }

    /// Edits the object at `key`, or each object of the array at `key`.
    private nonisolated static func edit(_ raw: inout [String: Any], _ key: String, _ change: (inout [String: Any]) -> Void) {
        if var o = raw[key] as? [String: Any] {
            change(&o)
            raw[key] = o
        } else if var a = raw[key] as? [[String: Any]] {
            for i in a.indices { change(&a[i]) }
            raw[key] = a
        }
    }

    /// Six running and `tickets` waiting rows, more than the popover shows without scrolling.
    private nonisolated static func many(_ raw: inout [String: Any], tickets count: Int = 7) {
        let holds = raw["holds"] as! [[String: Any]], tickets = raw["tickets"] as! [[String: Any]]
        let base = holds[1]
        raw["holds"] = (0..<6).map { i -> [String: Any] in
            var h = base
            h["name"] = "0179450810285104000\(i)-0000092760-000004-demo_job\(i)"
            h["label"] = "demo:job\(i)"
            h["footprint_mib"] = 200 + i * 150
            h["need_mib"] = 400 + i * 150
            h["typical_s"] = 60 * (i + 1)
            h["left_s"] = i == 2 ? 0 : 30 * (i + 1)
            h["held_for_s"] = 30.0 * Double(i + 1)
            h["stoppable"] = i % 2 == 0
            return h
        }
        raw["tickets"] = (0..<count).map { i -> [String: Any] in
            var t = tickets[0]
            let id = String(format: "017945081028584340%02d-0000092767-000001", i)
            t["name"] = "\(id)-demo_next\(i)"
            t["id"] = id
            t["label"] = "demo:next\(i)"
            t["position"] = i + 1
            t["waited_s"] = Double(max(0, 90 - i * 10))
            t["expected_wait_s"] = i == 0 ? 120 : NSNull()
            return t
        }
        edit(&raw, "mem") { $0["reserved_mib"] = 4650; $0["room_mib"] = 0; $0["free_mib"] = 0 }
    }
}
#endif
