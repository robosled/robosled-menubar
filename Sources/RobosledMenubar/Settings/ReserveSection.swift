import RobosledKit
import SwiftUI

/// The share of this Mac's memory robosled keeps free for the person, as `status` reads it.
enum CustomReserve {
    /// How to change the custom reserve, under the pointer on its legend item and its part.
    static let tip = "Kept free for you, never used by robosled. Set it in Settings › Keep free for you."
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

    /// "20 % · 9.6 GiB": the reserve as robosled keeps it, rounded down to the MiB.
    static func value(_ pct: Int, machineMiB: Int64?) -> String {
        guard let m = machineMiB, pct > 0 else { return "\(pct) %" }
        return "\(pct) % · \(Formatting.gib(m * Int64(pct) / 100))"
    }

    /// From the MiB figures, so what is left is never more than it is; nil without a reading.
    static func hint(_ mem: StatusDocument.Mem?, pct: Int) -> Hint? {
        guard let m = mem?.machineMiB, m > 0, let outside = mem?.outsideMiB else { return nil }
        let left = Int(max(0, m - outside) * 100 / m)
        return Hint(facts: "Right now everything outside robosled uses **\(100 - left) %** (\(Formatting.gib(outside))), so about **\(left) %** is actually available to robosled.",
                    limit: pct > left ? " At \(pct) % nothing new starts on this Mac until that use drops."
                        : " A reserve above \(left) % means nothing starts on this Mac until that use drops.",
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

    /// The slider moved: the latest value is written `reserveDelay` after the last move, one write
    /// at a time; a move during a write waits for its end, then as long again.
    func askReserve(_ pct: Int) {
        (reserveAsked, reserveTaken, reserveFailure) = (pct, false, nil)
        guard !reserveWriting else { return }
        reserveWrite?.cancel()
        reserveWrite = Task { [generation, reserveDelay] in
            try? await Task.sleep(for: reserveDelay)
            if !Task.isCancelled, generation == self.generation { await writeReserve() }
        }
    }

    /// Writes the value asked. A refusal gives the knob back to the reading and says why; a newer
    /// value is asked again. What ends after a new choice in Settings changes nothing.
    private func writeReserve() async {
        guard let want = reserveAsked else { return }
        let generation = generation
        reserveWriting = true
        let done = await setReservePercent(want)
        guard generation == self.generation else { return }
        reserveWriting = false
        if let newer = reserveAsked, newer != want { return askReserve(newer) }
        if done { reserveTaken = true } else { (reserveAsked, reserveFailure) = (nil, failure?.text) }
    }
}

/// One slider, 0–100 %, once a reading gives the reserve; a move is written as `askReserve` says.
struct ReserveSection: View {
    let store: Store

    var body: some View {
        if let read = store.reservePct {
            let (mem, pct) = (store.document?.mem, store.reserveAsked ?? read)
            Section {
                LabeledContent("Keep free for you") { Text(CustomReserve.value(pct, machineMiB: mem?.machineMiB)).monospacedDigit() }
                Slider(value: Binding(get: { Double(pct) }, set: { store.askReserve(Int($0.rounded())) }), in: 0...100) { Text("Keep free for you") }
                    .labelsHidden()
                    .accessibilityValue(CustomReserve.value(pct, machineMiB: mem?.machineMiB))
                if let why = store.reserveFailure { Label(why, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                VStack(alignment: .leading, spacing: 8) {
                    Text("robosled leaves this share of the Mac's memory to you and starts its commands only in the rest.")
                    if let hint = CustomReserve.hint(mem, pct: pct) {
                        Text("\(Text((try? AttributedString(markdown: hint.facts)) ?? AttributedString(hint.facts)))\(Text(hint.limit).foregroundStyle(hint.over ? .red : .secondary))")
                    }
                }
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
