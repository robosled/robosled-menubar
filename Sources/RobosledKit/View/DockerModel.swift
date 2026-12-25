import Foundation

/// The popover's Docker block as text: what the VM takes of the Mac, the VM's own bar, a row per
/// container, the biggest first, and a note when there is no figure to show. An engine's strings go through
/// `SafeText`. Three figures stay apart: the VM's footprint on the Mac, its size, and what Docker
/// estimates is free inside it.
package struct DockerModel: Equatable, Sendable {
    package struct Row: Equatable, Sendable, Identifiable {
        package let id: String
        package let name: String
        /// "shuntman" on a CI container of its pool, the image, and the Compose project when it has one.
        package let detail: String
        package let usage: String
    }

    /// A part of the VM's bar, whose whole is the VM's size or its footprint, the larger: what its
    /// process holds on the Mac, the containers' and the VM's own, then what it may still take.
    package struct Part: Equatable, Sendable {
        package enum Kind: Equatable, Sendable { case containers, vm, mayTake }
        package let kind: Kind
        package let mib: Int64
        package let text: String
    }

    /// "On the Mac 5.5 GiB of a 12.0 GiB VM"; past the VM's size, "On the Mac 16.1 GiB, more than
    /// its 15.6 GiB VM", as no part is larger than its whole.
    package var onMac: String?
    /// Containers, the VM itself and what it may still take; the parts of size 0 but the
    /// containers' are left out. None without both the footprint and the VM's size.
    package var bar: [Part] = []
    /// Docker's own estimate, `free_est_mib`: "7.4 GiB free in the VM".
    package var freeInVM: String?
    package var rows: [Row] = []
    package var note: String?
    /// The containers of shuntman's pools together: "shuntman: 1.1 GiB in 1 container"; nil without one.
    package var shuntman: String?
    /// Each container's usage, and theirs together, for the bar's zones.
    private var sizes: [Zone] = [], sizesMiB: Int64 = 0
    /// The VM's footprint, which the bar's part may be cut from.
    private var footprintMiB: Int64?

    /// The main bar's Docker part (`vmMiB`) in its largest containers, `Zone.named` at most,
    /// largest first, as the rows; the rest is the VM itself and the other containers. None when
    /// the containers come to more than the part, which they do whenever they report more than the footprint.
    package func zones(vmMiB: Int64) -> (zones: [Zone], restMiB: Int64)? {
        Zone.top(sizes, of: vmMiB, whole: sizesMiB)
    }

    /// What the pointer reads on that plain rest: "the VM itself: about 9.7 GiB", and past the
    /// named containers "8 more containers: about 2.4 GiB". The block's own figures, so where the
    /// part is cut to the memory in use, it says that.
    package func rest(vmMiB: Int64) -> String {
        let more = sizes.filter { $0.mib > 0 }.count - Zone.named
        let whole = max(vmMiB, footprintMiB ?? 0)
        let others = more > 0 ? sizesMiB - Zone.largest(sizes).reduce(0) { $0 + $1.mib } : 0
        return "the VM itself: about \(Formatting.gib(whole - sizesMiB))"
            + (more > 0 ? ", \(Self.count(more, "more container")): about \(Formatting.gib(others))" : "")
            + (whole > vmMiB ? "\ndrawn cut to fit the bar" : "")
    }

    private static func count(_ n: Int, _ what: String) -> String { "\(n) \(what)" + (n == 1 ? "" : "s") }

    /// Nothing was asked for, the robosled does not know `--docker`, or Docker reading is `off`
    /// (turned off, or not for this machine): the block is not drawn.
    package var isEmpty: Bool { onMac == nil && bar.isEmpty && rows.isEmpty && note == nil }

    /// The block's one line, shown closed too: the figure, or the state's words when there is none.
    package var headline: String? { onMac ?? note }

    /// `backend`: what the process table says Docker's VM runs on, said only in a block drawn
    /// anyway. `vm`: the VM as that table has it, the line's figures where
    /// robosled gives none.
    package init(_ reading: DockerReading?, backend: DockerBackend? = nil, vm: OutsideList.Named? = nil) {
        defer { if onMac == nil, reading?.isOff != true, let vm { found(vm, on: backend) } }
        switch reading {
        case nil, .unsupported?: return
        case .problem(let p)?:
            note = Words.problem(p, command: "status --docker").state
        case .section(let s)?:
            guard s.state != "off" else { return }
            guard s.state == "ok" else {
                // robosled finds no VM on Docker VMM, and the table finds Docker's on another backend.
                note = (s.state == "not_running" ? Words.dockerOn(backend) : nil) ?? Words.docker(state: s.state, reason: s.reason)
                return
            }
            let g = Formatting.gib
            let footprint = s.vm.identified ? s.vm.footprintMiB : nil
            let containers = s.containers.reduce(0) { $0 + $1.usageMiB }
            footprintMiB = footprint
            (sizes, sizesMiB) = (s.containers.map { Zone(name: SafeText.display($0.name), mib: $0.usageMiB) }, containers)
            switch (footprint, s.vm.memMiB) {
            case (let f?, let mem?):
                onMac = f > mem && g(f) != g(mem) ? "On the Mac \(g(f)), more than its \(g(mem)) VM" : "On the Mac \(g(f)) of a \(g(mem)) VM"
                // The footprint whole, past the VM's size too, as the line says it. Containers
                // reported over it are drawn up to it, with no VM itself.
                let used = min(containers, f), rest = max(0, mem - f)
                bar = [Part(kind: .containers, mib: used, text: "containers \(g(used))"),
                       Part(kind: .vm, mib: f - used, text: "the VM itself \(g(f - used))"),
                       Part(kind: .mayTake, mib: rest, text: "may still take \(g(rest))")]
                    .filter { $0.kind == .containers || $0.mib > 0 }
            case (let f?, nil): onMac = "On the Mac \(g(f))"
            case (nil, let mem?): onMac = "A \(g(mem)) VM; its memory on the Mac is unknown"
            case (nil, nil): break
            }
            freeInVM = s.freeEstMiB.map { "\(g($0)) free in the VM" }
            let biggest = s.containers.sorted { ($0.usageMiB, $1.name) > ($1.usageMiB, $0.name) }
            rows = biggest.map {
                Row(id: $0.id, name: SafeText.display($0.name),
                    detail: (($0.isCI ? ["shuntman"] : []) + [$0.image] + ($0.project.isEmpty ? [] : [$0.project])).map(SafeText.display).joined(separator: " · "),
                    usage: "\(Formatting.size($0.usageMiB)) of \(Formatting.size($0.limitMiB))")
            }
            let ci = s.containers.filter(\.isCI)
            if !ci.isEmpty { shuntman = "shuntman: \(Formatting.size(ci.reduce(0) { $0 + $1.usageMiB })) in \(Self.count(ci.count, "container"))" }
            if rows.isEmpty { note = "No containers running" }
        }
    }
}

extension DockerModel {
    /// The table's VM on the line; under it, unless robosled failed at reading Docker, why nothing else is known.
    private mutating func found(_ vm: OutsideList.Named, on backend: DockerBackend?) {
        let compressed = Formatting.gib(vm.compressedMiB)
        onMac = "\(Formatting.gib(vm.ramMiB)) in RAM" + (vm.compressedMiB > 0 && compressed != "0.0 GiB" ? ", \(compressed) compressed or in swap" : "")
        note = note ?? Words.dockerOn(backend)
    }
}

extension Words {
    /// What a `docker.state` other than `ok` says, with its `reason` where it has one.
    package static func docker(state: String, reason: String) -> String {
        switch (state, reason) {
        case ("not_running", _): "No Docker Desktop VM on the Apple hypervisor is running. OrbStack and Colima are not read"
        case ("other_engine", _): "Another Docker engine is running: there is no Docker Desktop VM to show"
        case ("no_reading", "deadline"): "Docker did not answer in time"
        case ("no_reading", "parse"): "Docker's answer could not be read"
        case ("no_reading", let r): "Docker could not be read" + (r.isEmpty ? "" : " (\(SafeText.display(r)))")
        case (let s, _): "Docker state " + SafeText.display(s)
        }
    }

    /// The line while Docker Desktop's VM runs on another backend than Docker VMM.
    package static func dockerOn(_ backend: DockerBackend?) -> String? {
        backend.flatMap { $0 == .vmm ? nil : "Docker's VM runs on \($0.name); robosled reads containers only on Docker VMM" }
    }
}
