import AppKit
import RobosledKit
import SwiftUI

extension Store {
    /// This Mac first, then each host of Settings; none while that list is empty. Drawn whatever
    /// this Mac's reading is: not found, a problem or notices alone give This Mac's failure line.
    var miniatures: [(host: String?, mini: Miniature)] {
        guard !hostNames.isEmpty else { return [] }
        let failure: String? = switch reading {
        case .problem(let p)?: Words.problem(p).state
        case .notices(let n)?: n.first.map { Words.notice($0).header }
        case .document?, nil: nil
        }
        let here = Miniature(name: "This Mac", document: document, failure: failure, readAt: nil, triedAt: nil, now: now)
        return [(nil, here)] + hostReader.hosts.compactMap { h in
            hostReader.machines[h].map { m in
                (h, Miniature(name: h, document: m.state.document, failure: m.state.failure, readAt: m.state.readAt, triedAt: m.state.triedAt, now: now))
            }
        }
    }
}

/// A machine of the popover's list: this Mac, a host of Settings, or one the CI pool alone knows.
struct MachineRow: Identifiable {
    let id: String
    let host: String?
    /// One the pool alone knows has no detail to open.
    var opens = true
    let mini: Miniature
    /// Its name in the pool, once known.
    let name: String?
    /// Asleep: why it is grey, in place of its figures.
    var asleep: String?, tag: String?
    /// The host that has its place in the pool, said in place of its figures: a tag has no room for a name.
    var twin: String?
    var line: String { asleep ?? twin.map { "same CI name as \($0), which has the place" } ?? mini.line }
}

/// A machine's row lifted out of the awake ones, with the list as it was then: a reading that comes
/// meanwhile moves nothing, and the drop is where the person sees it.
struct RowDrag {
    let rows: (awake: [MachineRow], rest: [MachineRow])
    let pool: Pool
    let from: Int
    let height: CGFloat
    /// How far the pointer went.
    var y: CGFloat = 0
    @MainActor static var motion: Animation? { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .snappy(duration: 0.2) }

    /// The row's own way, held inside the awake rows, and the place it is over.
    private var way: CGFloat { min(max(y, -CGFloat(from) * height), CGFloat(rows.awake.count - 1 - from) * height) }
    private var to: Int { from + Int((way / height).rounded()) }

    /// How far row `i` is drawn from its place: the lifted one with the pointer, those passed a row aside.
    func shift(_ i: Int) -> CGFloat {
        if i == from { return way }
        return i > from && i <= to ? -height : i < from && i >= to ? height : 0
    }

    /// The order to store; nil when nothing changed.
    var order: [String]? { pool.stored(moving: pool.awake[from], to: to > from ? to + 1 : to) }
}

extension Store {
    /// While the popover is open Esc ends a drag, and is nobody else's then. A press of either button
    /// ends one too: the left one's release was lost. Opened or closed, the popover has no drag.
    func watchDrags(_ on: Bool) {
        machineDrag = nil
        dragMonitor.map(NSEvent.removeMonitor)
        dragMonitor = !on ? nil : NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] e in
            guard let self, machineDrag != nil, e.type != .keyDown || e.keyCode == 53 else { return e }
            withAnimation(RowDrag.motion) { machineDrag = nil }
            return e.type == .keyDown ? nil : e
        }
    }

    /// The row of the awake machine `name` is lifted; not while an order is being stored.
    func liftMachine(_ name: String, height: CGFloat) {
        guard !poolReader.storing, let pool = poolReader.shown, let i = pool.awake.firstIndex(of: name) else { return }
        machineDrag = RowDrag(rows: machineRows, pool: pool, from: i, height: height)
    }

    /// Let go: the order is stored if it changed, and shown at once.
    @discardableResult func endMachineDrag() -> Task<Void, Never>? {
        defer { machineDrag = nil }
        return machineDrag?.order.flatMap { poolReader.store($0) }
    }

    /// The awake machines in the pool's order, then the others: the sleeping ones, and those with no
    /// pool. Without a pool, every one in Settings' order.
    var machineRows: (awake: [MachineRow], rest: [MachineRow]) {
        if let d = machineDrag { return d.rows }
        let pool = poolReader.shown
        var rows = miniatures.map { MachineRow(id: $0.host ?? "This Mac", host: $0.host, mini: $0.mini, name: $0.host.map { hostReader.names[$0] } ?? pool?.here) }
        guard let pool, !rows.isEmpty else { return (rows, []) }
        // A machine no host is known to be may be one that has not said its name.
        let nameless = rows.filter { $0.name == nil }.map(\.mini.name)
        let stranger = nameless.isEmpty ? "not in Settings" : "may be " + (nameless.count == 1 ? nameless[0] : "a host below")
        let listed = pool.machines.contains { $0.available != nil }
        let ranked = pool.machines.map { m in
            var row = rows.firstIndex { $0.name == m.name }.map { rows.remove(at: $0) }
                ?? MachineRow(id: "pool " + m.name, host: nil, opens: false, mini: Miniature(name: m.name, document: nil, failure: stranger, readAt: nil, triedAt: nil, now: now), name: m.name)
            row.asleep = pool.asleep(m.name)
            row.tag = pool.unlisted(m.name).map { listed ? "CI unknown" : "CI place \($0)" }
            return row
        }
        for i in rows.indices {
            let name = rows[i].name
            rows[i].twin = name.flatMap { n in ranked.first { $0.name == n }?.mini.name }
            // One that answers without a name has an older robosled. With no machine listed, no pool is known.
            rows[i].tag = name == nil ? (rows[i].mini.failed ? "no CI name yet" : "update robosled")
                : rows[i].twin == nil && listed ? "no CI pool here" : nil
        }
        let awake = Set(pool.awake), up = { (r: MachineRow) in r.name.map(awake.contains) == true }
        return (ranked.filter(up), ranked.filter { !up($0) } + rows)
    }
}

/// At the bottom of the popover: one miniature per machine; a click shows that machine, and a drag
/// puts the awake ones in the order CI jobs go to them.
struct MachinesSection: View {
    /// "Can run it": a job tied to an architecture goes to the first machine of that one. "Let them":
    /// a label with `where` in robosled's `needs.toml`, or `--where auto`.
    static let note = "A new CI job goes to the first machine that is awake, has room and can run it. Other runs stay where they start, unless you let them go elsewhere."
    let store: Store

    var body: some View {
        let (awake, rest) = store.machineRows, pool = store.poolReader.shown
        if !awake.isEmpty || !rest.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text("Machines").font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.bottom, 3)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(awake.enumerated()), id: \.element.id) { i, row in
                        if let pool, awake.count > 1 { ordered(row, i, awake.compactMap(\.name), pool) } else { MiniatureView(row: row, open: open) }
                    }
                }
                .overlay { if pool != nil, awake.count > 1 { Grab(store: store, rows: awake, click: open).accessibilityHidden(true) } }
                .zIndex(1)
                if !awake.isEmpty && !rest.isEmpty { Divider().padding(.horizontal, 14).padding(.vertical, 3) }
                ForEach(rest) { MiniatureView(row: $0, inset: pool != nil && awake.count > 1 ? 28 : 14, open: open).opacity($0.asleep == nil ? 1 : 0.7) }
                Group {
                    if let failure = store.poolReader.failure { Label(failure.text, systemImage: "exclamationmark.triangle").lineLimit(1) }
                    if pool != nil { Text(Self.note) }
                }
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.top, 5)
            }
            .padding(.vertical, 8)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in withAnimation(RowDrag.motion) { store.machineDrag = nil } }
        }
    }

    private func open(_ row: MachineRow) { if row.opens { store.shownHost = row.host } }

    /// The awake row `i` of `names`: dragged up and down among them, or moved from its menu.
    private func ordered(_ row: MachineRow, _ i: Int, _ names: [String], _ pool: Pool) -> some View {
        let drag = store.machineDrag, lifted = drag?.from == i, shift = drag?.shift(i) ?? 0
        return MiniatureView(row: row, movable: true, inset: 28, open: open)
            .background {
                if lifted {
                    let card = RoundedRectangle(cornerRadius: 6)
                    card.fill(Color(nsColor: .windowBackgroundColor)).overlay { card.fill(.primary.opacity(0.08)).strokeBorder(.separator) }
                        .shadow(color: .black.opacity(0.3), radius: 4, y: 1).padding(.horizontal, 4)
                }
            }
            .offset(y: shift)
            .animation(lifted ? nil : RowDrag.motion, value: shift)
            .zIndex(lifted ? 1 : 0)
            .pointerStyle(lifted ? .grabActive : nil)
            .rowMenu(store.poolReader.storing ? [] : (i > 0 ? [.moveUp] : []) + (i < names.count - 1 ? [.moveDown] : [])) { item in
                guard let order = item.gap(i, of: names.count).flatMap({ pool.stored(moving: names[i], to: $0) }) else { return }
                withAnimation(RowDrag.motion) { _ = store.poolReader.store(order) }
            }
    }
}

/// The left button on the awake rows: a click opens one, a drag lifts it. One view over them all: one
/// for each would lie under its lifted neighbour, and slide after a drop. AppKit gives a press, its
/// moves and its release to the view pressed, so a press is a new one by itself. SwiftUI's own gesture
/// ends only when its view is next updated, and a press that came sooner was lost, or moved the last
/// row again.
struct Grab: NSViewRepresentable {
    let store: Store, rows: [MachineRow], click: (MachineRow) -> Void

    func makeNSView(context: Context) -> Hold { Hold() }
    func updateNSView(_ view: Hold, context: Context) { view.grab = self }

    final class Hold: NSView {
        var grab: Grab? {
            didSet { if oldValue?.rows.map(\.id) != grab?.rows.map(\.id) { changed = ProcessInfo.processInfo.systemUptime } }
        }
        /// When other rows were last drawn, by the events' clock.
        private var changed: TimeInterval = 0
        private var pressed = CGPoint.zero, taken: MachineRow?, lifted = false
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        /// The pointer's look, the menu, by a Control-click too, and the wheel are the row's.
        static func takes(_ e: NSEvent?) -> Bool { e.map { $0.type == .leftMouseDown && !$0.modifierFlags.contains(.control) } ?? true }
        override func hitTest(_ point: NSPoint) -> NSView? { Self.takes(NSApp.currentEvent) ? super.hitTest(point) : nil }
        private func at(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
        private var height: CGFloat { bounds.height / CGFloat(max(grab?.rows.count ?? 1, 1)) }
        /// The row drawn in that place, or sliding there: the store's list may have moved on.
        private func row(at p: CGPoint) -> MachineRow? {
            guard bounds.contains(p), let rows = grab?.rows, !rows.isEmpty else { return nil }
            return rows[min(Int(p.y / height), rows.count - 1)]
        }

        override func mouseDown(with e: NSEvent) {
            // One that waited while other rows were drawn was meant for those before: it takes none.
            // One without a time, as a program may send, is made now.
            (pressed, taken, lifted) = (at(e), e.timestamp > 0 && e.timestamp < changed ? nil : row(at: at(e)), false)
        }

        override func mouseDragged(with e: NSEvent) {
            let p = at(e)
            if !lifted, hypot(p.x - pressed.x, p.y - pressed.y) >= 4 {
                lifted = true // once a press, whatever ends the drag
                taken?.name.map { grab?.store.liftMachine($0, height: height) }
            }
            if lifted { grab?.store.machineDrag?.y = p.y - pressed.y }
        }

        override func mouseUp(with e: NSEvent) {
            if lifted { withAnimation(RowDrag.motion) { _ = grab?.store.endMachineDrag() } } else if let taken, row(at: at(e))?.id == taken.id { grab?.click(taken) }
            lifted = false
        }

        /// Gone while it holds a row, whatever took it away: no release will come.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil, lifted { grab?.store.machineDrag = nil }
        }
    }
}

private struct MiniatureView: View {
    let row: MachineRow
    var movable = false
    /// Room at the left for the grip, in every row of a list with one.
    var inset: CGFloat = 14
    let open: (MachineRow) -> Void

    var body: some View {
        let mini = row.mini
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let level = mini.level {
                    Circle().fill(HeaderView.dot(Store.tone(mini.levelCode ?? ""))).frame(width: 7, height: 7)
                    Text(level).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(mini.name).lineLimit(1).truncationMode(.middle)
                if let tag = row.tag { Text(tag).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 6)
                if !mini.bar.isEmpty {
                    MemoryBarView(segments: MemoryModel.segments(mini.bar, machineMiB: mini.machineMiB, short: false, colors: []), hovered: nil)
                        .frame(width: 110, height: 6)
                }
            }
            Text(row.line).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .padding(.leading, inset).padding(.trailing, 14).padding(.vertical, 3)
        .overlay(alignment: .leading) {
            if movable { Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.secondary).padding(.leading, 11).frame(width: inset, alignment: .leading).frame(maxHeight: .infinity).contentShape(Rectangle()).pointerStyle(.grabIdle).accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
        // A Button, which would take the press a drag begins with, but for its pressed look.
        .onTapGesture { open(row) }
        .focusable(row.opens, interactions: .activate)
        .onKeyPress(.space) { open(row); return .handled }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(row.opens ? .isButton : [])
        .accessibilityAction { open(row) }
    }
}
