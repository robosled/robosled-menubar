import RobosledKit
import SwiftUI

/// The share of this Mac's memory robosled keeps free for the person, as `status` reads it.
enum CustomReserve {
    /// How to change the custom reserve, under the pointer on its legend item and its part.
    static let tip = "Kept free for you, never used by robosled. Set it in Settings › Keep free for you."
    static func tip(on host: String?) -> String { host.map { "Kept free on \(SafeText.display($0)), never used by robosled. Set it in Settings › Machines." } ?? tip }
    struct Hint: Equatable {
        /// What the outside uses and what is left to robosled, with Markdown bold.
        let facts: String
        let limit: String
        /// The reserve is more than is left: nothing new starts.
        let over: Bool
    }

    /// The popover's line: "9.6 GiB · 20 %", or "none" at 0; nil from a robosled without the reserve.
    static func line(_ mem: StatusDocument.Mem) -> String? {
        mem.reservePct.map { $0 == 0 ? "none" : "\(Formatting.gib(mem.reserveMiB ?? 0)) · \($0) %" }
    }

    /// "20 % · 9.6 GiB", with `total` then " of 48 GiB": as robosled keeps it, rounded down to the MiB.
    static func value(_ pct: Int, machineMiB: Int64?, total: Bool = false) -> String {
        guard let m = machineMiB, pct > 0 else { return "\(pct) %" }
        return "\(pct) % · \(Formatting.gib(m * Int64(pct) / 100))" + (total ? " of \(Formatting.size(m))" : "")
    }

    /// From the MiB figures, so what is left is never more than it is; nil without a reading.
    static func hint(_ mem: StatusDocument.Mem?, pct: Int, on place: String = "this Mac") -> Hint? {
        guard let m = mem?.machineMiB, m > 0, let outside = mem?.outsideMiB else { return nil }
        let left = Int(max(0, m - outside) * 100 / m)
        return Hint(facts: "Right now everything outside robosled uses **\(100 - left) %** (\(Formatting.gib(outside))), so about **\(left) %** is actually available to robosled.",
                    limit: pct > left ? " At \(pct) % nothing new starts on \(place) until that use drops."
                        : " A reserve above \(left) % means nothing starts on \(place) until that use drops.",
                    over: pct > left)
    }
}

extension Store {
    /// `robosled memory <pct>%`. Running jobs are not stopped, so nothing is asked; false when it
    /// did not take, said under the lists. The slider shows the reading's figure again.
    func setReservePercent(_ pct: Int) async -> Bool {
        var done = false
        await act(.reserve(pct: min(max(pct, 0), 100))) { done = $0 == .done }
        return done
    }

    /// Why `host` has no slider, or nil when its last reading gives the reserve.
    func reserveMissing(on host: String) -> String? {
        if let mini = miniatures.first(where: { $0.host == host })?.mini, mini.failed { return mini.line }
        guard let mem = document(on: host)?.mem else { return "Memory could not be read" }
        return mem.reservePct == nil ? "robosled there cannot set a reserve: update it" : nil
    }

    /// This Mac's slider moved.
    func askReserve(_ pct: Int) {
        reserve.ask(pct) { [self] in await setReservePercent($0) ? nil : failure?.text ?? "robosled refused" }
    }
}

/// One machine's slider, this Mac's or a host's: the value it asks for, and its writes.
@MainActor @Observable
final class ReserveWriter {
    /// What the slider asks for, shown in place of the reading's figure until the reading after
    /// its write, or until the write is refused (`failure` says why, until the next move).
    private(set) var asked: Int?
    var failure: String?
    /// A write is in flight; the value asked was written, and no reading came since.
    private(set) var writing = false
    @ObservationIgnored private(set) var taken = false
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    /// How long the slider rests before its value is written.
    @ObservationIgnored var delay: Duration = .milliseconds(400)
    @ObservationIgnored private var ended = false

    /// The slider moved: the latest value is written `delay` after the last move, one write at a
    /// time; a move during a write waits for its end, then as long again. `write` says why it did
    /// not take, or nil: a refusal gives the knob back to the reading.
    func ask(_ pct: Int, write: @escaping @MainActor (Int) async -> String?) {
        (asked, taken, failure) = (pct, false, nil)
        guard !writing else { return }
        task?.cancel()
        task = Task { [delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, !ended, let want = asked else { return }
            writing = true
            let why = await write(want)
            writing = false
            if let newer = asked, newer != want { return ask(newer, write: write) }
            if let why { (asked, failure) = (nil, why) } else { taken = true }
        }
    }

    /// A reading gave the reserve: the first after a write is the answer to it, whatever it shows.
    func settle() { if taken { (asked, taken) = (nil, false) } }

    /// Its machine is gone: nothing more is written.
    func end() { ended = true }
}

/// This Mac's slider, once a reading gives the reserve.
struct ReserveSection: View {
    let store: Store

    var body: some View {
        if let read = store.reservePct {
            let (mem, pct) = (store.document?.mem, store.reserve.asked ?? read)
            Section {
                ReserveRows(label: "Keep free for you", pct: pct, value: CustomReserve.value(pct, machineMiB: mem?.machineMiB), failure: store.reserve.failure,
                            lead: "robosled leaves this share of the Mac's memory to you and starts its commands only in the rest.",
                            hint: CustomReserve.hint(mem, pct: pct), move: store.askReserve)
            }
        }
    }
}

/// A host's slider in Settings, or why there is none; disabled while the host takes no action.
struct HostReserve: View {
    let store: Store
    let host: String

    var body: some View {
        let blocked = store.hostReader.blocked(host)
        if let why = store.reserveMissing(on: host) {
            Text(why).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if let m = store.hostReader.machines[host], let mem = m.state.document?.mem, let read = mem.reservePct {
            let (pct, off, name) = (m.reserve.asked ?? Int(read), m.reserve.writing ? nil : blocked, SafeText.display(host))
            ReserveRows(label: "Keep free", spoken: "Keep free on \(name)", pct: pct, value: CustomReserve.value(pct, machineMiB: mem.machineMiB, total: true), failure: m.reserve.failure,
                        lead: off, hint: off == nil ? CustomReserve.hint(mem, pct: pct, on: name) : nil) { store.hostReader.askReserve($0, on: host) }
                .disabled(off != nil)
        }
    }
}

/// The value, one slider, 0–100 %, why the last write did not take, and what the reserve means now.
private struct ReserveRows: View {
    let label: String
    /// The slider's name for VoiceOver, where the label does not say which machine it sets.
    var spoken: String?
    let pct: Int, value: String, failure: String?, lead: String?, hint: CustomReserve.Hint?
    let move: (Int) -> Void

    var body: some View {
        LabeledContent(label) { Text(value).monospacedDigit() }
        Slider(value: Binding(get: { Double(pct) }, set: { move(Int($0.rounded())) }), in: 0...100) { Text(spoken ?? label) }
            .labelsHidden()
            .accessibilityValue(value)
        if let failure { Label(failure, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        VStack(alignment: .leading, spacing: 8) {
            if let lead { Text(lead) }
            if let hint {
                Text("\(Text((try? AttributedString(markdown: hint.facts)) ?? AttributedString(hint.facts)))\(Text(hint.limit).foregroundStyle(hint.over ? .red : .secondary))")
            }
        }
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
