import RobosledKit
import SwiftUI

/// A run this machine sent to another one, or that looks for one to take it.
struct SentRow: Identifiable {
    var id: String { run.id?.description ?? "\(run.label) \(run.host) \(run.sinceNS)" }
    let run: StatusDocument.Sent
    let command: String
    let repo: String?
    let label: String
    let color: Int
    /// The machine's name; while no machine has taken it, "looking for a machine: air, home-pc".
    let place: String
    /// "Cancel requested", for as long as `Store.cancelling` has it.
    let state: String?
    /// Its cancel, from a robosled that can.
    let menu: [RowItem]
}

/// Its command, where it is and for how long; none of this Mac's memory figures, as it uses none here.
struct SentRowView: View {
    let row: SentRow
    let now: () -> Date
    let cancel: () -> Void
    @State private var hovering = false
    @Environment(\.revealsRowActions) private var reveal

    var body: some View {
        let asking = row.run.asking
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                // A ring, as a waiting job's, while it runs nowhere.
                Circle().strokeBorder(Palette.label(row.color), lineWidth: asking ? 1.5 : 3.5).frame(width: 7, height: 7)
                LabelText(command: row.command, repo: row.repo, label: row.label)
                Spacer(minLength: 6)
                if let state = row.state {
                    Text(state).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if let item = row.menu.first, hovering || reveal {
                    RowAction(title: item.title, symbol: "xmark.circle", action: cancel)
                }
            }
            .roomForAction(!row.menu.isEmpty)
            HStack(spacing: 6) {
                // The symbol says it is a machine, whatever its name.
                ChipView(text: row.place, tone: asking ? nil : .cyan, hover: row.place, symbol: asking ? nil : "desktopcomputer")
                    .accessibilityLabel(asking ? row.place : "on the machine \(row.place)")
                Spacer(minLength: 6)
                // Not its run time: its files travel first.
                RunClock(startNS: row.run.sinceNS, around: asking ? ("waited ", "") : ("sent ", " ago"), now: now)
            }
            .padding(.leading, 13) // under the command, as a running row's badges are
        }
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .rowMenu(row.menu) { _ in cancel() }
    }
}
