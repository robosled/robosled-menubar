import AppKit
import RobosledKit
import SwiftUI
import Synchronization
import Testing
@testable import RobosledMenubar

/// A shuntman and three hosts, all made up: `pc-host` is PC, `air-host` AIR; This Mac is PRO.
private final class FakePool: Sendable {
    let calls = Mutex<[[String]]>([])
    /// The machines as shuntman lists them, `-` before one not available; nil for no shuntman.
    let machines = Mutex<String?>("PC AIR PRO")
    let order = Mutex<String?>(nil)
    let refusal = Mutex<RunResult?>(nil)
    let clock = TestClock(Date(timeIntervalSince1970: 1_798_156_377))

    @MainActor func store(defaults: UserDefaults? = nil) async -> Store {
        let runner = Runner { exe, args, _, _ in
            if exe.lastPathComponent == "shuntman" {
                self.calls.withLock { $0.append(args) }
                if args[0] == "order" { return self.refusal.withLock { $0 } ?? RunResult(exitCode: 0) }
                guard let m = self.machines.withLock({ $0 })?.split(separator: " ") else { return RunResult(exitCode: nil) }
                let names = m.map { "\"\($0.drop { $0 == "-" })\"" }
                let order = self.order.withLock { $0 }.map { $0.split(separator: " ").map { "\"\($0)\"" } } ?? names
                let list = zip(m, names).map { #"{"machine":\#($1),"available":\#(!$0.hasPrefix("-"))}"# }.joined(separator: ",")
                return RunResult(exitCode: 1, stdout: Data(#"{"machine":"pro","order":{"set_ms":1,"machines":[\#(order.joined(separator: ","))]},"machines":[\#(list)]}"#.utf8))
            }
            let host = args.dropLast().last ?? "", name = host.prefix { $0 != "-" }.uppercased()
            if host == "old-host" || self.machines.withLock({ $0 })?.contains("-" + name) == true { return RunResult(exitCode: 255, stderr: Data("Connection refused".utf8)) }
            var raw = try! JSONSerialization.jsonObject(with: Data(contentsOf: FakeRobosled.fixtures.appending(path: "status-idle.json"))) as! [String: Any]
            raw["machine"] = name == "LATE" ? nil : name // an older robosled gives none
            return RunResult(exitCode: 0, stdout: try! JSONSerialization.data(withJSONObject: raw))
        }
        var feed = Feed(find: { _ in nil }, runner: runner, clock: { self.clock.now })
        (feed.shuntman, feed.defaults) = (URL(filePath: "/fake/shuntman"), defaults)
        let store = Store(feed: feed)
        store.hostNames = ["old-host", "air-host", "pc-host"]
        await store.hostReader.readAll()
        await store.poolReader.read()
        return store
    }
}

/// The real section in a window off every screen, gone while a machine's page is shown, as in the
/// popover, and events sent to the app.
@MainActor private struct Hand {
    struct Page: View {
        let store: Store
        var body: some View { if store.shownHost == nil { MachinesSection(store: store) } }
    }
    let window = NSWindow(contentRect: CGRect(x: -9000, y: -9000, width: 400, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
    /// The awake rows are drawn: nobody presses one that is not.
    func drawn() async {
        func rows(_ v: NSView) -> Int { v is Grab.Hold && !v.bounds.isEmpty ? 1 : v.subviews.map(rows).reduce(0, +) }
        await waitFor("the rows") { rows(window.contentView!) == 1 }
    }
    /// The window as it is on the screen now.
    func draw() { window.contentView!.layoutSubtreeIfNeeded() }
    init(_ store: Store) {
        store.setVisible(.popover, true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Page(store: store).frame(width: 400, height: 300, alignment: .top))
        window.orderFrontRegardless()
    }
    /// The pointer `type` over the awake row `row`, counted from 0, halves between two; or Esc, all in
    /// one turn of the main thread, as after a stall.
    func send(at now: TimeInterval = ProcessInfo.processInfo.systemUptime, _ steps: (type: NSEvent.EventType, row: Double)...) {
        for (type, row) in steps {
            let (at, n) = (CGPoint(x: 200, y: 253 - 37 * row), window.windowNumber)
            NSApplication.shared.sendEvent(type == .keyDown ? .keyEvent(with: type, location: at, modifierFlags: [], timestamp: now, windowNumber: n, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53)!
                : .mouseEvent(with: type, location: at, modifierFlags: [], timestamp: now, windowNumber: n, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct OrderTests {
    // The PC sleeps after its name was read: it is found by the name remembered.
    // Mutation: forget the name with a failed read; the PC is a second row, red. Mutation: judge by `ssh`; red. Mutation: no row for LAB, which no host is known to be; red.
    @Test func awakeFirstThenTheRest() async throws {
        let fake = FakePool(), store = await fake.store()
        #expect(store.machineRows.awake.map(\.id) == ["pc-host", "air-host", "This Mac"] && store.machineRows.rest.map(\.id) == ["old-host"])
        fake.machines.withLock { $0 = "-PC LAB AIR" }
        await store.hostReader.readAll()
        await store.poolReader.read()
        let rows = store.machineRows
        #expect(rows.awake.map(\.id) == ["pool LAB", "air-host"] && rows.rest.map(\.id) == ["pc-host", "This Mac", "old-host"])
        #expect(rows.rest.map(\.line).first == "asleep or off · returns to place 1" && rows.awake[0].line == "may be old-host")
        #expect(rows.rest.map(\.tag) == [nil, "no CI pool here", "no CI name yet"])
    }

    // `old-host` never gave its name, so LAB may be it; `late-host` answers, from a robosled that gives
    // none. Mutation: call LAB "not in Settings" all the same; red. Mutation: never call one so; red.
    // Mutation: name one of two; red. Mutation: "yet" for the robosled that will never say; red.
    @Test func aHostWithoutANameMayBeAnyMachine() async {
        let fake = FakePool(), store = await fake.store()
        fake.machines.withLock { $0 = "LAB PC AIR PRO" }
        await store.poolReader.read()
        #expect(store.machineRows.awake.map(\.line).first == "may be old-host")
        store.hostNames = ["old-host", "late-host", "air-host", "pc-host"]
        await store.hostReader.readAll()
        #expect(store.machineRows.awake.map(\.line).first == "may be a host below")
        #expect(store.machineRows.rest.map(\.tag) == ["no CI name yet", "update robosled"])
        store.hostNames = ["air-host", "pc-host"]
        #expect(store.machineRows.awake.map(\.line).first == "not in Settings")
    }

    // Shuntman could not read GitHub: it keeps the order and forgets the machines, which answer the
    // app. Mutation: call them asleep; the figures go, red. Mutation: no place, or "no CI pool here"
    // for what is not known; red. Mutation: "CI place 1" below a machine listed above it; red.
    @Test func whatShuntmanDoesNotKnowIsNotAsleep() async {
        let fake = FakePool(), store = await fake.store()
        fake.order.withLock { $0 = "PC PRO" }
        fake.machines.withLock { $0 = "" }
        await store.poolReader.read()
        let rows = store.machineRows
        #expect(rows.awake.isEmpty && rows.rest.map(\.id) == ["pc-host", "This Mac", "old-host", "air-host"])
        #expect(rows.rest[0].asleep == nil && rows.rest[0].line == rows.rest[0].mini.line && !rows.rest[0].mini.failed)
        #expect(rows.rest.map(\.tag) == ["CI place 1", "CI place 2", "no CI name yet", nil])
        fake.machines.withLock { $0 = "PRO" }
        await store.poolReader.read()
        #expect(store.machineRows.awake.map(\.id) == ["This Mac"] && store.machineRows.rest.first?.tag == "CI unknown")
    }

    // The app starts again while the PC sleeps: its name was kept. Mutation: do not write the names, or
    // do not read them; the PC is a second row, red.
    @Test func theNamesAreKept() async throws {
        let suite = "robosled-menubar-tests-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite)), fake = FakePool()
        defer { defaults.removePersistentDomain(forName: suite) }
        _ = await fake.store(defaults: defaults)
        fake.machines.withLock { $0 = "-PC AIR PRO" }
        #expect(await fake.store(defaults: defaults).machineRows.rest.map(\.id) == ["pc-host", "old-host"])
    }

    // Two aliases of the PC. Mutation: no reason on the second, or the first's own name; red.
    @Test func aSecondHostOfOneNameSaysWhoHasThePlace() async {
        let store = await FakePool().store()
        store.hostNames = ["pc-host", "air-host", "pc-alias"]
        await store.hostReader.readAll()
        let rows = store.machineRows
        #expect(rows.awake.map(\.id) == ["pc-host", "air-host", "This Mac"] && rows.rest.map(\.id) == ["pc-alias"])
        #expect(rows.rest.map(\.line) == ["same CI name as pc-host, which has the place"] && rows.rest[0].tag == nil)
    }

    // Mutation: keep the last pool when shuntman stops answering; the rows can still be dragged, red.
    @Test func withoutShuntmanTheListIsAsToday() async {
        let fake = FakePool(), store = await fake.store()
        fake.machines.withLock { $0 = nil }
        await store.poolReader.read()
        #expect(store.machineRows.awake.map(\.id) == ["This Mac", "old-host", "air-host", "pc-host"] && store.poolReader.shown == nil)
    }

    // One `order` a drop, then a fresh read. The pool takes up to 15 s to see it: the rows stay as
    // dropped until it does, 20 s at most. Mutation: show the read after the drop as it is; the row
    // jumps back, red. Mutation: never give up; red. Mutation: no read after it; red.
    @Test func aDropIsOneCallAndStays() async throws {
        let fake = FakePool(), store = await fake.store()
        fake.calls.withLock { $0 = [] }
        await store.poolReader.store(["PRO", "PC", "AIR"])?.value
        #expect(fake.calls.withLock { $0 } == [["order", "PRO", "PC", "AIR"], ["status", "--json"]])
        #expect(store.machineRows.awake.map(\.id) == ["This Mac", "pc-host", "air-host"])
        fake.clock.advance(21)
        await store.poolReader.read()
        #expect(store.machineRows.awake.map(\.id) == ["pc-host", "air-host", "This Mac"])
    }

    // Mutation: keep the rows as dropped after a refusal; red. Mutation: say nothing; red. Mutation:
    // keep the line until the next drop; it is there after 11 s, red.
    @Test(arguments: [(RunResult(exitCode: 1, stderr: Data("shuntman: cannot write order.json\n".utf8)), "shuntman: cannot write order.json"),
                      (RunResult(exitCode: 143, timedOut: true), "shuntman did not answer in time; it may have stored the order")])
    func aRefusedDropGoesBack(end: RunResult, why: String) async {
        let fake = FakePool(), store = await fake.store()
        fake.refusal.withLock { $0 = end }
        await store.poolReader.store(["PRO", "PC", "AIR"])?.value
        #expect(store.machineRows.awake.map(\.id) == ["pc-host", "air-host", "This Mac"] && store.poolReader.failure?.text == why)
        fake.clock.advance(11)
        await store.poolReader.read()
        #expect(store.poolReader.failure == nil)
    }

    // The Pro is lifted over the Air, then over the PC too, and past the top: the row follows the
    // pointer inside the awake rows, the others make place, and one order is stored, once.
    // Mutation: let it follow past the line; red. Mutation: move no other row; red. Mutation: store
    // at a drop where it was; a second order, red.
    @Test func aRowIsLiftedAndTheOthersMakePlace() async throws {
        let fake = FakePool(), store = await fake.store()
        fake.calls.withLock { $0 = [] }
        let shifts = { (y: CGFloat) in
            store.machineDrag?.y = y
            return (0..<3).map { store.machineDrag?.shift($0) }
        }
        store.liftMachine("PRO", height: 37)
        #expect(shifts(-10) == [0, 0, -10] && shifts(-30) == [0, 37, -30] && shifts(200) == [0, 0, 0])
        #expect(store.endMachineDrag() == nil && store.machineDrag == nil)
        #expect(fake.calls.withLock { $0 }.isEmpty)
        store.liftMachine("PRO", height: 37)
        #expect(shifts(-70) == [37, 37, -70] && shifts(-500) == [37, 37, -74])
        await store.endMachineDrag()?.value
        #expect(fake.calls.withLock { $0 } == [["order", "PRO", "PC", "AIR"], ["status", "--json"]])
    }

    // † A reading in the middle of a drag moves nothing: the drop is where the person saw it, with the
    // machine that fell asleep meanwhile. Mutation: draw, or store from, the new reading; red.
    @Test func aReadingDuringADragMovesNothing() async throws {
        let fake = FakePool(), store = await fake.store()
        store.liftMachine("PRO", height: 37)
        store.machineDrag?.y = -37
        fake.machines.withLock { $0 = "-PC AIR PRO" }
        await store.poolReader.read()
        #expect(store.machineRows.awake.map(\.name) == ["PC", "AIR", "PRO"])
        await store.endMachineDrag()?.value
        #expect(fake.calls.withLock { $0 }.contains(["order", "PC", "PRO", "AIR"]))
        #expect(store.machineRows.awake.map(\.name) == ["PRO", "AIR"] && store.machineRows.rest.first?.line == "asleep or off · returns to place 1")
    }
}

/// One at a time: each sends the app its events.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct OrderGestureTests {
    // † Esc, the other button, a machine's page, the popover closed, the app left, or shuntman gone while a row is
    // held: the drag is over, the rest of its press does nothing, and the next one moves the row it
    // takes. Mutation: no monitor; red. Mutation: keep the drag with the page, the popover, the app or
    // the row gone; red. Mutation: lift again in one press; red. Mutation: no store at the release; red.
    @Test(arguments: ["Esc", "button", "page", "popover", "app", "shuntman"]) func aDragEndsWithWhatItIsSeenIn(way: String) async {
        let fake = FakePool(), store = await fake.store(), hand = Hand(store), orders = { fake.calls.withLock { $0.filter { $0[0] == "order" } } }
        await hand.drawn()
        hand.send((.leftMouseDown, 0), (.leftMouseDragged, 0.5), (.leftMouseDragged, 1))
        #expect(store.machineDrag?.from == 0)
        switch way {
        case "Esc": hand.send((.keyDown, 0))
        case "button": hand.send((.rightMouseDown, 5))
        case "page": store.shownHost = "air-host"
        case "popover": store.setVisible(.popover, false)
        case "app": NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
        default:
            fake.machines.withLock { $0 = nil }
            await store.poolReader.read()
        }
        await waitFor("the drag's end") { store.machineDrag == nil }
        #expect((store.dragMonitor == nil) == (way == "popover"))
        hand.send((.leftMouseDragged, 1.5), (.leftMouseUp, 1.5))
        fake.machines.withLock { $0 = "PC AIR PRO" }
        await store.poolReader.read()
        if way == "page" { store.shownHost = nil } else { store.setVisible(.popover, true) }
        #expect(store.machineDrag == nil && !store.poolReader.storing && orders().isEmpty)
        await hand.drawn()
        hand.send((.leftMouseDown, 1), (.leftMouseDragged, 1.5), (.leftMouseDragged, 2), (.leftMouseUp, 2))
        await waitFor("the order stored") { !store.poolReader.storing }
        #expect(store.machineDrag == nil && orders() == [["order", "PC", "PRO", "AIR"]])
    }

    // Mutation: take a Control-click; the machine opens in place of its menu, red. Mutation: take the other button; red.
    @Test func theMenuIsTheRows() {
        let takes = { (type: NSEvent.EventType, flags: NSEvent.ModifierFlags) in
            Grab.Hold.takes(.mouseEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        #expect(takes(.leftMouseDown, []) && !takes(.leftMouseDown, .control) && !takes(.rightMouseDown, []) && !takes(.mouseMoved, []))
    }

    // † The app is busy while a row is let go where it was, or its release is lost, and another is
    // dragged: the second drag is that row's. Mutation: tell a press by SwiftUI's gesture; it is lost,
    // or the first row moves, red. Mutation: let a press leave what the last one held; red.
    @Test(arguments: [NSEvent.EventType.leftMouseUp, .leftMouseDragged]) func aPressInAStallIsANewOne(last: NSEvent.EventType) async {
        let fake = FakePool(), store = await fake.store(), hand = Hand(store)
        await hand.drawn()
        hand.send((.leftMouseDown, 0), (.leftMouseDragged, 0.3), (last, 0), (.leftMouseDown, 1), (.leftMouseDragged, 1.5), (.leftMouseDragged, 2), (.leftMouseUp, 2))
        await waitFor("the order stored") { !store.poolReader.storing }
        #expect(store.machineDrag == nil && fake.calls.withLock { $0.filter { $0[0] == "order" } } == [["order", "PC", "PRO", "AIR"]])
        hand.send((.leftMouseDown, 0), (.leftMouseDragged, 0.5), (.leftMouseDown, 0), (.leftMouseUp, 0))
        #expect(store.shownHost == "pc-host" && store.machineDrag == nil)
    }

    // † In a stall a row let go a little aside, where it covers its neighbour, does not take the
    // neighbour's press. Mutation: a view for each row, under the lifted one; nothing is stored, red.
    @Test func aCoveredNeighbourIsPressed() async {
        let fake = FakePool(), store = await fake.store(), hand = Hand(store)
        await hand.drawn()
        hand.send((.leftMouseDown, 0), (.leftMouseDragged, 0.4))
        hand.draw()
        hand.send((.leftMouseUp, 0.4), (.leftMouseDown, 0.7), (.leftMouseDragged, 1.7), (.leftMouseUp, 1.7))
        await waitFor("the order stored") { !store.poolReader.storing }
        #expect(fake.calls.withLock { $0.filter { $0[0] == "order" } } == [["order", "PC", "PRO", "AIR"]])
    }

    // † Right after a drop, while the rows slide, a press takes the machine now in that place.
    // Mutation: a view for each row, which slides with it; the PC is lifted, red.
    @Test func aPressRightAfterADropTakesTheRowThere() async {
        let fake = FakePool(), store = await fake.store(), hand = Hand(store)
        await hand.drawn()
        hand.send((.leftMouseDown, 0), (.leftMouseDragged, 1))
        hand.draw()
        hand.send((.leftMouseUp, 1))
        while store.poolReader.storing { await Task.yield() }
        hand.draw()
        hand.send((.leftMouseDown, 0), (.leftMouseDragged, 1))
        #expect(store.machineDrag.map { $0.pool.awake[$0.from] } == "AIR")
    }

    // † The PC falls asleep, and a press comes before the rows are drawn again: it takes the machine
    // the person sees there. Mutation: look it up in the newest list, or by its rows' height; another is lifted, red.
    @Test(arguments: [(1.3, "AIR"), (2, "PRO")]) func aPressTakesTheMachineDrawnThere(row: Double, name: String) async {
        let fake = FakePool(), store = await fake.store(), hand = Hand(store)
        await hand.drawn()
        fake.machines.withLock { $0 = "-PC AIR PRO" }
        await store.poolReader.read()
        #expect(store.machineRows.awake.map(\.name) == ["AIR", "PRO"])
        hand.send((.leftMouseDown, row), (.leftMouseDragged, row - 0.5))
        #expect(store.machineDrag.map { $0.pool.awake[$0.from] } == name)
    }

    // † The same press, taken out of the queue only after the rows were drawn again: it was meant for
    // what stood there before, and does nothing. Mutation: do not look at its time; the Pro is lifted, red.
    // One without a time, as a program may send, is made now. Mutation: take 0 for a time; red.
    @Test func aPressOlderThanTheRowsDoesNothing() async {
        let fake = FakePool(), store = await fake.store(), hand = Hand(store)
        await hand.drawn()
        fake.machines.withLock { $0 = "-AIR PC PRO" }
        let pressed = ProcessInfo.processInfo.systemUptime
        await store.poolReader.read()
        hand.draw()
        hand.send(at: pressed, (.leftMouseDown, 0), (.leftMouseUp, 0))
        hand.send(at: pressed, (.leftMouseDown, 1), (.leftMouseDragged, 0.5))
        #expect(store.machineDrag == nil && store.shownHost == nil)
        for time in [ProcessInfo.processInfo.systemUptime, 0] {
            hand.send(at: time, (.leftMouseDown, 1), (.leftMouseDragged, 0.5))
            #expect(store.machineDrag.map { $0.pool.awake[$0.from] } == "PRO")
            store.machineDrag = nil
        }
    }

    // A release that never came: a press anywhere puts the row back. Mutation: only a press on a row does; red.
    @Test func aPressElsewhereEndsALostDrag() async {
        let store = await FakePool().store(), hand = Hand(store)
        await hand.drawn()
        hand.send((.leftMouseDown, 0), (.leftMouseDragged, 1))
        #expect(store.machineDrag != nil)
        hand.send((.leftMouseDown, 5))
        #expect(store.machineDrag == nil)
    }

    // The note below the machines is two lines in the popover, 400 wide with 14 on each side.
    // Mutation: a longer sentence, "unless you let their command go elsewhere"; three lines, red.
    @Test func theNoteBelowTheMachinesIsTwoLines() {
        let height = { (s: String) in NSHostingView(rootView: Text(s).font(.caption).fixedSize(horizontal: false, vertical: true).frame(width: 372)).fittingSize.height }
        #expect(height(MachinesSection.note) == height("one\ntwo"))
    }
}
