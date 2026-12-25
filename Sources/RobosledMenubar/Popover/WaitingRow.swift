import AppKit
import RobosledKit
import SwiftUI

struct WaitingRowView: View {
    let row: WaitingRow
    let index: Int
    let ids: [String]
    let store: Store
    /// Closes the popover: a confirmation is a standard alert outside it.
    let dismiss: () -> Void
    @State private var hovering = false
    @Environment(\.revealsRowActions) private var reveal

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("\(row.position)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Circle().strokeBorder(Palette.label(row.color), lineWidth: 1.5).frame(width: 7, height: 7)
                LabelText(command: row.command, repo: row.repo, label: row.label)
                ForEach(row.marks, id: \.text) { ChipView(text: $0.text, tone: $0.tone, hover: nil).fixedSize() }
                Spacer(minLength: 6)
                if let state = row.state {
                    Text(state).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if (hovering || reveal) && row.menu.contains(.cancel) {
                    RowAction(title: "Cancel request", symbol: "xmark.circle") { perform(.cancel) }
                }
                if let trailing = row.trailing { Text(trailing).font(.callout).monospacedDigit().lineLimit(1).layoutPriority(1) }
            }
            .roomForAction(row.menu.contains(.cancel))
            HStack(spacing: 6) {
                if row.movable && (hovering || reveal) {
                    Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                if let chip = row.chip { ChipView(text: chip.text, tone: chip.tone, hover: chip.text) }
                Spacer(minLength: 6)
                Text(row.waited).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            if let note = row.note {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .modifier(Reorders(store: store, drag: \.drag, index: index, ids: ids, movable: row.movable) { from, gap in
            guard let place = Store.place(gap: gap, moving: from, in: ids),
                  let t = store.document(on: row.host)?.tickets.first(where: { $0.id == ids[from] }) else { return false }
            Task { await store.move(t, to: place, host: row.host) }
            return true
        })
        .rowMenu(row.menu, perform)
    }

    private func perform(_ item: RowItem) {
        switch item {
        case .startNow: Task { await store.startNow(row.ticket, host: row.host, beforeAsking: dismiss) }
        case .cancel: dismiss(); store.askToCancel(row.ticket, host: row.host)
        case .quiet(let on): Task { await store.mark(quiet: true, id: row.ticket.id, on: !on, host: row.host) }
        case .noStop(let on): Task { await store.mark(quiet: false, id: row.ticket.id, on: !on, host: row.host) }
        default:
            guard let gap = item.gap(index, of: ids.count), let place = Store.place(gap: gap, moving: index, in: ids) else { return }
            Task { await store.move(row.ticket, to: place, host: row.host) }
        }
    }
}

/// While a waiting row is dragged: drop it here to start it now.
struct StartZone: View {
    let row: WaitingRow
    let store: Store
    let dismiss: () -> Void

    var body: some View {
        let on = store.overStart
        Text(on ? "Start now: \(row.label)" : "Start now").font(.callout).lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Color.accentColor : .secondary, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .padding(.horizontal, 14).padding(.top, 8)
            .onDrop(of: [.text], delegate: StartDrop(ticket: row.ticket, host: row.host, store: store, dismiss: dismiss))
    }
}

private struct InsertionLine: View {
    var body: some View { Capsule().fill(Color.accentColor).frame(height: 2).padding(.horizontal, 10).offset(y: -1) }
}

/// The row being dragged, and the gap of its list under the pointer.
typealias RowDrag = (id: String, gap: Int?)

extension Store {
    /// One drag at a time over both lists. Let go outside, it says nothing: the button's release ends it.
    func beginDrag(_ list: ReferenceWritableKeyPath<Store, RowDrag?>, _ id: String) {
        (drag, machineDrag) = (nil, nil)
        self[keyPath: list] = (id, nil)
        dragEnd?.cancel()
        dragEnd = Task {
            while mousePressed(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            try? await Task.sleep(for: dragGrace)
            if !Task.isCancelled { (drag, machineDrag, overStart) = (nil, nil, false) }
        }
    }
}

/// A row of a list that dragging puts in another order: the insertion line in the gap under the
/// pointer, and `drop` with the row dragged and the gap it was let go in.
struct Reorders: ViewModifier {
    let store: Store
    let drag: ReferenceWritableKeyPath<Store, RowDrag?>
    let index: Int
    let ids: [String]
    let movable: Bool
    let drop: (Int, Int) -> Bool
    @State private var height: CGFloat = 44

    func body(content: Content) -> some View {
        let gap = store[keyPath: drag]?.gap
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .overlay(alignment: .top) { if gap == index { InsertionLine() } }
            .overlay(alignment: .bottom) { if gap == ids.count && index == ids.count - 1 { InsertionLine() } }
            .draggable(if: movable) {
                store.beginDrag(drag, ids[index])
                return NSItemProvider(object: ids[index] as NSString)
            }
            .onDrop(of: [.text], delegate: RowDrop(row: self, height: height))
    }
}

/// A drop on a row: above its middle, the gap above it; below, the gap below it.
private struct RowDrop: DropDelegate {
    let row: Reorders
    let height: CGFloat

    func validateDrop(info: DropInfo) -> Bool { row.store[keyPath: row.drag] != nil }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        row.store[keyPath: row.drag]?.gap = gap(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if let g = row.store[keyPath: row.drag]?.gap, g == row.index || g == row.index + 1 { row.store[keyPath: row.drag]?.gap = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let drag = row.store[keyPath: row.drag], let from = row.ids.firstIndex(of: drag.id) else { return false }
        row.store[keyPath: row.drag] = nil
        return row.drop(from, gap(info))
    }

    private func gap(_ info: DropInfo) -> Int { info.location.y < height / 2 ? row.index : row.index + 1 }
}

private struct StartDrop: DropDelegate {
    let ticket: StatusDocument.Ticket
    let host: String?
    let store: Store
    let dismiss: () -> Void

    func validateDrop(info: DropInfo) -> Bool { store.drag != nil }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        store.overStart = true
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { store.overStart = false }

    func performDrop(info: DropInfo) -> Bool {
        (store.drag, store.overStart) = (nil, false)
        Task { await store.startNow(ticket, host: host, beforeAsking: dismiss) }
        return true
    }
}

extension View {
    /// Draggable only `if`.
    @ViewBuilder fileprivate func draggable(if on: Bool, _ provider: @escaping () -> NSItemProvider) -> some View {
        if on { onDrag(provider) } else { self }
    }
}
