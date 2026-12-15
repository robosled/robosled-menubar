#if DEBUG
import AppKit
import RobosledKit
import SwiftUI

/// Every state of the menu bar icon, at its size and enlarged.
struct IconBoard: View {
    private let states: [(String, IconState)] = [
        ("idle", .idle), ("3 running", .running(3)), ("3 running, 1 waiting", .waiting(running: 3, waiting: 1)),
        ("12 running, 2 waiting", .waiting(running: 12, waiting: 2)), ("99 running", .running(99)),
        ("12 running, 4 waiting", .waiting(running: 12, waiting: 4)), ("nothing running, 3 waiting", .waiting(running: 0, waiting: 3)),
        ("pressure", .pressure), ("unavailable", .unavailable),
    ]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(states, id: \.0) { name, state in
                GridRow {
                    Text(name).font(.caption).foregroundStyle(.secondary)
                    Image(nsImage: MenuBarIcon.image(for: state))
                    Image(nsImage: MenuBarIcon.image(for: state)).resizable().interpolation(.high).frame(width: 72, height: 72)
                }
            }
        }
        .padding(20)
    }
}

/// Every waiting row's chip as the queue builds it: each reason the app knows, the quiet window's
/// from a quiet hold, and a code it does not know.
struct ChipBoard: View {
    private let chips: [(String, (text: String, tone: ReasonTone?)?)] = [
        ("room_short", .init(reason: "room_short", roomMiB: 2048)), ("behind_head", .init(reason: "behind_head")),
        ("behind_head too_long", .init(reason: "behind_head", noPass: "too_long")), ("behind_ticket", .init(reason: "behind_ticket")),
        ("section_busy", .init(reason: "section_busy")), ("watch_level", .init(reason: "watch_level")),
        ("watch_spacing", .init(reason: "watch_spacing")), ("restart_calm", .init(reason: "restart_calm")),
        ("quiet, no quiet hold", .init(reason: "quiet")), ("idle_growing", .init(reason: "idle_growing")),
        ("unknown", .init(reason: "vm_room_short")),
    ].map { (name: String, w: EventLine.Waiting) in (name, WaitingRow.chip(w, needMiB: 12186, realMemory: false, ageS: 0, quiet: nil)) }
        + [("quiet hold", WaitingRow.chip(nil, needMiB: 0, realMemory: false, ageS: 0, quiet: "Waits for check to end (quiet window)"))]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(chips, id: \.0) { name, chip in
                GridRow {
                    Text(name).font(.caption).foregroundStyle(.secondary)
                    if let chip { ChipView(text: chip.text, tone: chip.tone, hover: nil) }
                }
            }
        }
        .padding(20)
    }
}
#endif
