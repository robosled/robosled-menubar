import Foundation
import Testing
@testable import RobosledKit

/// A made-up process table and compressor: nothing here reads or touches a real process.
private struct Table: ProcessTable {
    let entries: [ProcessEntry]?
    var figures = SystemMemory()
    func list() -> [ProcessEntry]? { entries }
    func memory() -> SystemMemory { figures }
}

/// A made-up app that counts the calls it gets and quits nothing.
private final class App: RunningApp {
    let processIdentifier: pid_t
    let localizedName: String?
    let bundleIdentifier: String?
    let isRegular: Bool
    var isTerminated = false, refuses = false
    var terminated = 0, forced = 0

    init(_ pid: pid_t, _ name: String, bundle: String? = nil, regular: Bool = true) {
        (processIdentifier, localizedName, bundleIdentifier, isRegular) = (pid, name, bundle, regular)
    }

    func terminate() -> Bool { terminated += 1; return !refuses }
    func forceTerminate() -> Bool { forced += 1; return !refuses }
}

private let mine: UInt32 = 501

/// `ram`: its resident size, `cmp` its compressed memory, 0 by default.
private func p(_ pid: Int32, _ ppid: Int32, _ coalition: UInt64?, _ mib: Int64, _ name: String = "proc", uid: UInt32 = mine, ram: Int64 = 0, cmp: Int64 = 0) -> ProcessEntry {
    ProcessEntry(pid: pid, ppid: ppid, uid: uid, name: name, coalition: coalition, footprint: mib << 20, resident: ram << 20, compressed: cmp << 20)
}

/// The busy fixture: holds at pids 41001–41003, waiting tickets at 41010–41012.
private func busy(_ change: ((inout [String: Any]) -> Void)? = nil) throws -> StatusDocument {
    try StatusDocument.decode(Fixture.data("status-v2-busy.json", change))
}

private func scan(_ entries: [ProcessEntry], _ apps: [App], doc: StatusDocument? = nil, vm: Bool = false, finds: Bool = false, me: Int32 = 9999,
                  system: SystemMemory = .init()) throws -> OutsideList {
    let d = try doc ?? busy()
    return try #require(OutsideScan(table: Table(entries: entries, figures: system), apps: { apps }, uid: mine, me: me)
        .scan(holds: d.holds, tickets: d.tickets, dockerVMPresent: vm, findsDockerVM: finds))
}

private func dockerApp() -> App { App(600, "Docker Desktop", bundle: "com.docker.docker", regular: false) }
private let dockerProcesses = [
    p(600, 1, 6, 200, "Docker Desktop"), p(610, 600, 6, 300, "com.docker.backend"),
    p(620, 610, 6, 5000, "com.apple.Virtualization.VirtualMachine"),
]

@Suite struct OutsideScanTests {
    // The inner app is the outer one's child; both have a helper; the list gives them in reverse.
    // Mutation: key every app by its parent-pid tree, never by coalition; two rows, red.
    @Test func aCoalitionOfTwoAppsIsOneRowNamedAfterTheOutermost() throws {
        let apps = [App(200, "Helper App"), App(100, "Code Editor"), App(300, "Chat")]
        let list = try scan([
            p(100, 1, 7, 1000), p(101, 100, 7, 500), p(200, 100, 7, 300), p(201, 200, 7, 200),
            p(300, 1, 8, 400), p(400, 1, 9, 50, "node"),
        ], apps)
        #expect(list.rows.map(\.name) == ["Code Editor", "Chat"])
        #expect(list.rows.map(\.also) == [["Helper App"], []])
        #expect(list.rows.map(\.mib) == [2000, 400])
        #expect(list.yours == .init(name: "Your other processes", mib: 50))
    }

    // An app's helpers share pages, which each one's resident size counts and its footprint does not:
    // a process counts at most its footprint. With much compressed, shared pages still count in each. Browser's two at 900 resident are 300 and 200.
    // Mutation: sum the resident sizes, in the rows or in the person's other processes; red.
    // Mutation: the footprints alone; the third's 800, mostly compressed, count as in RAM, red.
    @Test func aProcessCountsAtMostItsFootprint() throws {
        let list = try scan([p(100, 1, 7, 300, ram: 900), p(101, 100, 7, 200, ram: 900), p(102, 100, 7, 800, ram: 100, cmp: 700),
                             p(900, 1, 12, 50, "node", ram: 90)], [App(100, "Browser")])
        #expect(list.rows.map(\.ramMiB) == [600] && list.yours.ramMiB == 50)
        #expect(list.rows[0].detail == "in RAM 0.6 · compressed or in swap 0.7")
    }

    // A window app's shell runs a waiting ticket's `robosled run` (41010); no hold's process is in it.
    // Mutation: look for the holds' processes only; Quit is offered, red.
    // Mutation: keep the jobs' trees in the row; 330, red.
    @Test func anAppRunningAWaitingTicketGetsNoQuit() throws {
        let list = try scan([p(500, 1, 5, 300), p(501, 500, 5, 10, "zsh"), p(41010, 501, 5, 20, "robosled")], [App(500, "Shell Window")])
        let row = try #require(list.rows.first)
        #expect(row.runsJobs && !row.quits && row.mib == 310)
    }

    // Where a coalition cannot be read, the app's tree is its row; a hold's tree in it is left out.
    // Mutation: count no tree when the coalition is unread; 0, red.
    @Test func anUnreadCoalitionFallsBackToTheTree() throws {
        let list = try scan([
            p(100, 1, nil, 700), p(101, 100, 3, 100), p(41001, 101, 3, 3000), p(41004, 41001, 3, 900), p(102, 1, 3, 40, "other"),
        ], [App(100, "Old App")])
        #expect(list.rows.map(\.mib) == [800] && list.rows[0].runsJobs && !list.rows[0].quits)
        #expect(list.yours.mib == 40)
    }

    // Docker Desktop is a row whatever its activation policy, less the VM while the bar draws it.
    // Mutation: leave the VM in Docker's row while the bar draws it; past outside, red.
    @Test func rowsOfAppsAndDockerDesktop() throws {
        let entries = dockerProcesses + [
            p(100, 1, 7, 1000), p(400, 1, 9, 100, "node"), p(401, 1, 9, 200, "node"), p(402, 1, 10, 50, "python3"),
            p(403, 1, 11, 30, "a"), p(404, 1, 12, 20, "b"), p(405, 1, 13, 10, "c"), p(406, 1, 14, 5, "d"),
            p(700, 1, nil, 999, "root-thing", uid: 0),
        ]
        let apps = [dockerApp(), App(100, "Code Editor"), App(800, "Menu Thing", regular: false)]
        let list = try scan(entries, apps, vm: true)
        #expect(list.rows.map(\.name) == ["Code Editor", "Docker Desktop"] && list.rows.map(\.mib) == [1000, 500])
        #expect(list.rows[1].isDocker && list.rows[1].quits)
        #expect(list.yoursTop == [.init(name: "node", mib: 300), .init(name: "python3", mib: 50), .init(name: "a", mib: 30),
                                  .init(name: "b", mib: 20), .init(name: "c", mib: 10)])
        // Without Docker's part on the bar, the VM is in the row.
        #expect(try scan(entries, apps).rows.first { $0.isDocker }?.mib == 5500)
    }

    // Docker's VM program in Docker's coalition names the backend; the kernel cuts QEMU's name.
    // Mutation: match the program by name alone; another app's Apple Virtualization VM (coalition 9) reads as Docker's, red.
    // Mutation: Apple Virtualization before Docker VMM; the VMM row with both reads as Apple Virtualization, red.
    @Test(arguments: [
        (["com.docker.sailor"], DockerBackend.vmm), (["com.apple.Virtualization.VirtualMachine"], .appleVirtualization),
        (["qemu-system-aarc"], .qemu), (["com.apple.Virtualization.VirtualMachine", "com.docker.sailor"], .vmm), ([String](), nil),
    ])
    func dockerBackendIsItsVMProgram(_ vms: [String], _ backend: DockerBackend?) throws {
        let entries = [p(600, 1, 6, 200, "Docker Desktop"), p(610, 600, 6, 300, "com.docker.backend"),
                       p(900, 1, 9, 900, "com.apple.Virtualization.VirtualMachine")]
            + vms.enumerated().map { p(620 + Int32($0), 1, 6, 5000, $1) }
        #expect(try scan(entries, [dockerApp(), App(900, "Other VM")]).dockerBackend == backend)
    }

    // robosled gives no figure on these engines: the table's process is Docker's VM, with what it
    // has in RAM apart from what is compressed, and leaves Docker's row, so nothing counts it twice.
    // Mutation: its footprint as its RAM; red. Mutation: leave it in the row; red.
    // Mutation: look for Apple's program alone; QEMU's is not found, red.
    @Test(arguments: ["com.apple.Virtualization.VirtualMachine", "qemu-system-aarc"])
    func theTableFindsDockersVM(_ program: String) throws {
        let entries = [p(600, 1, 6, 200, "Docker Desktop"), p(610, 600, 6, 300, "com.docker.backend"), p(620, 1, 6, 5000, program, ram: 2000, cmp: 3500)]
        let list = try scan(entries, [dockerApp()], finds: true)
        let vm = OutsideList.Named(name: "Docker's VM", mib: 5000, ramMiB: 2000, compressedMiB: 3500)
        #expect(list.dockerVM == vm && list.rows.map(\.mib) == [500] && list.rows[0].ramMiB == 0)
        // Without Docker Desktop among the apps there is no row for it to leave.
        let hidden = try scan(entries, [], finds: true)
        #expect(hidden.dockerVM == vm && hidden.yours.mib == 500)
        // Not asked for, or robosled gives the figure: none from the table.
        #expect(try scan(entries, [dockerApp()]).dockerVM == nil && scan(entries, [dockerApp()]).rows[0].mib == 5500)
        #expect(try scan(entries, [dockerApp()], vm: true, finds: true).dockerVM == nil)
    }

    // A VM's footprint can fall short of the memory it holds: Docker's and another program's keep the
    // resident size. Mutation: the smaller of the two for a VM too; red.
    @Test(arguments: ["com.apple.Virtualization.VirtualMachine", "qemu-system-aarc"])
    func aVMKeepsItsResidentSize(_ program: String) throws {
        let list = try scan([p(600, 1, 6, 200, "Docker Desktop"), p(620, 1, 6, 3000, program, ram: 4000), p(901, 1, 9, 1000, program, ram: 1500)],
                            [dockerApp()], finds: true)
        #expect(list.dockerVM?.ramMiB == 4000 && list.yours.ramMiB == 1500)
    }

    // Only what is surely Docker's: one VM in Docker's coalition, on an engine robosled does not read.
    // The rest stays where it was. Mutation: match the program by name alone; Lima's is Docker's, red.
    // Mutation: the first of two; red. Mutation: one beside Docker VMM's, which robosled reads; red.
    // Mutation: a VM in a job's tree, whose hold counts it; red. Mutation: count the VM programs of
    // every coalition; with Lima's running, Docker's goes back to outside, red.
    @Test func aVMThatIsNotSurelyDockersStaysInOutside() throws {
        let apple = "com.apple.Virtualization.VirtualMachine"
        let docker = [p(600, 1, 6, 200, "Docker Desktop"), p(610, 600, 6, 300, "com.docker.backend")]
        let lima = try scan(docker + [p(900, 1, 9, 100, "limactl"), p(901, 1, 9, 4000, apple, ram: 4000)], [dockerApp()], finds: true)
        #expect(lima.dockerVM == nil && lima.rows.map(\.mib) == [500] && lima.yours.mib == 4100)
        let both = try scan(docker + [p(620, 1, 6, 5000, apple, ram: 5000), p(901, 1, 9, 4000, apple)], [dockerApp()], finds: true)
        #expect(both.dockerVM?.ramMiB == 5000 && both.rows.map(\.mib) == [500] && both.yours.mib == 4000)
        let two = try scan(docker + [p(620, 1, 6, 5000, apple, ram: 5000), p(621, 1, 6, 1000, apple, ram: 1000)], [dockerApp()], finds: true)
        #expect(two.dockerVM == nil && two.rows.map(\.mib) == [6500])
        #expect(try scan(docker + [p(620, 1, 6, 5000, "com.docker.sailor"), p(621, 1, 6, 1000, apple, ram: 1000)], [dockerApp()], finds: true).dockerVM == nil)
        #expect(try scan(docker + [p(41001, 1, 6, 10, "robosled"), p(620, 41001, 6, 5000, "qemu-system-aarc", ram: 5000)], [dockerApp()], finds: true).dockerVM == nil)
    }

    // Mutation: an empty list when the table cannot be listed; red.
    @Test func noTableNoList() throws {
        let d = try busy()
        #expect(OutsideScan(table: Table(entries: nil), apps: { [] }, uid: mine, me: 1).scan(holds: d.holds, tickets: d.tickets, dockerVMPresent: false) == nil)
    }
}

@Suite struct OutsideDockerRowTests {
    // The app is listed, and no process of Docker's is in the table: no row of 0 GiB offers to quit it.
    // Mutation: list Docker Desktop whatever the table has; red. Mutation: ask for the app's own
    // process, not its backend's too; the second has no row, red.
    @Test func dockerHasARowOnlyWithAProcess() throws {
        #expect(try scan([p(900, 1, 12, 700, "node")], [dockerApp()]).rows.isEmpty)
        #expect(try scan([dockerProcesses[1]], [dockerApp()]).rows.map(\.mib) == [300])
    }
}

@Suite struct OutsideShortfallTests {
    private func short(_ need: Int64, room: Int64) throws -> StatusDocument {
        try busy { raw in
            raw.set("mem", "room_mib", to: room)
            raw["tickets"] = (raw["tickets"] as! [[String: Any]]).map { t in
                var t = t
                if t["label"] as? String == "lint@web-app" { t["need_mib"] = need }
                return t
            }
        }
    }

    // Mutation: clamp `room_mib` at 0; 13.2 GiB short becomes 11.9, red.
    @Test func theNextJobsShortfall() throws {
        #expect(OutsideList.next(try short(12186, room: 2048))?.text == "Next in line, lint, needs 11.9 GiB; 2.0 GiB is free: 9.9 GiB short.")
        #expect(OutsideList.next(try short(12186, room: -1331))?.shortMiB == 13517)
        #expect(OutsideList.next(try short(12186, room: -1331))?.text == "Next in line, lint, needs 11.9 GiB; nothing is free: 13.2 GiB short.")
        #expect(OutsideList.next(try short(2048, room: 2048)) == nil)
    }

    // Mutation: total over every row, those without Quit too; the shell window is named, red.
    // Mutation: fill the bar by the shortfall over the size; red.
    @Test func theBarsAndTheCoveringTotal() throws {
        let list = try scan([
            p(100, 1, 7, 6000, ram: 6000), p(200, 1, 8, 2000, ram: 2000), p(300, 1, 9, 1500, ram: 1500), p(500, 1, 5, 9000, ram: 9000),
            p(41010, 500, 5, 20), p(600, 1, 6, 100, ram: 100),
        ], [App(100, "Browser"), App(200, "Code Editor"), App(300, "Chat"), App(500, "Shell Window"), App(600, "Notes")])
        #expect(list.rows.map(\.name) == ["Shell Window", "Browser", "Code Editor", "Chat", "Notes"])
        #expect(list.covering(shortMiB: 9000) == "Browser, Code Editor and Chat together: about 9.3 GiB")
        #expect(list.covering(shortMiB: 7000) == "Browser and Code Editor together: about 7.8 GiB")
        #expect(list.covering(shortMiB: 5000) == "Browser alone: about 5.9 GiB")
        #expect(list.bar(list.rows[1], shortMiB: 12000) == .init(fill: 0.5, enoughAlone: false))
        #expect(list.bar(list.rows[1], shortMiB: 6000) == .init(fill: 1, enoughAlone: true))
    }

    // Mutation: drop the shortfall from the closed line; red.
    @Test func theClosedLineSaysHowShort() throws {
        let nine = OutsideList.next(try short(12186, room: 2048))?.shortMiB
        #expect(OutsideList.figure(outsideMiB: 40243, shortMiB: nine) == "39.3 GiB · 9.9 GiB short")
        #expect(OutsideList.figure(outsideMiB: 40243, shortMiB: OutsideList.next(try short(2048, room: 2048))?.shortMiB) == "39.3 GiB")
    }
}

@Suite struct OutsideZoneTests {
    /// Five apps and the person's other processes (700), all in RAM; Notes and Music, past the four largest, are Other's.
    private func list() throws -> OutsideList {
        try scan([p(100, 1, 7, 3000, ram: 3000), p(200, 1, 8, 1100, ram: 1100), p(300, 1, 9, 500, ram: 500), p(400, 1, 10, 300, ram: 300),
                  p(500, 1, 11, 200, ram: 200), p(900, 1, 12, 700, "node", ram: 700)],
                 [App(100, "Browser"), App(200, "Code Editor"), App(300, "Chat"), App(400, "Notes"), App(500, "Music")])
    }

    /// The reference Mac: outside 39.4 GiB; the compressor occupies 21.5 GiB of RAM holding
    /// 48.6 GiB; 20.1 GiB in swap. Safari 22.5 GiB with 4.1 in RAM and 18.4 compressed in two
    /// processes, Chrome 21.0 with 8.7 and 12.3; the four largest in RAM (17 607 MiB) and the
    /// compressor come to 39 623, 723 less than the part. In a 39 000 MiB part they come to more.
    private let segment: Int64 = 40346
    private let reference = SystemMemory(compressor: .init(occupiedMiB: 22016, storedMiB: 49766), swapMiB: 20582)
    private func compressed(_ system: SystemMemory? = nil) throws -> OutsideList {
        try scan([p(100, 1, 7, 23040, ram: 4198, cmp: 15000), p(101, 100, 7, 0, cmp: 3842), p(200, 1, 8, 21504, ram: 8909, cmp: 12595),
                  p(300, 1, 9, 3600, ram: 3000, cmp: 600), p(400, 1, 10, 1500, ram: 1100), p(500, 1, 11, 900, ram: 700),
                  p(900, 1, 12, 2000, "node", ram: 1500, cmp: 300), p(901, 1, 13, 0, "node", cmp: 200)],
                 [App(100, "Safari"), App(200, "Chrome"), App(300, "Code Editor"), App(400, "Chat"), App(500, "Mail")], system: system ?? reference)
    }

    // Mutation: zones in the scan's order, the person's other processes last; red.
    // Mutation: the leftover as a plain rest, not Other; red.
    // Mutation: five named zones again (`Zone.named = 5`); Notes is named, red.
    @Test func theFourLargestFirstThenOtherFillThePart() throws {
        let z = try list().zones(outsideMiB: 7000)
        #expect(z.zones.map(\.name) == ["Browser", "Code Editor", "Your other processes", "Chat", "Other"])
        #expect(z.zones.map(\.mib) == [3000, 1100, 700, 500, 1700] && z.zones.map(\.pid) == [100, 200, nil, 300, nil])
        #expect(z.zones.map(\.other) == [false, false, false, false, true] && z.restMiB == 0 && z.zones[0].hover == "Browser: 2.9 GiB in RAM")
        // No compressor was read: the 1.2 GiB past the apps holds its RAM, and Other says so.
        #expect(z.zones.last?.hover == "Other: about 1.7 GiB in RAM: 2 more apps and system, other users and the compressor")
    }

    // Chat and Mail are fifth and sixth by RAM: they are Other's, with system and other users once the compressor is read.
    // Mutation: Other from the rows past four by footprint; Chat stays among them, red.
    // Mutation: leave system and other users out of Other; red at 50000.
    // Mutation: put the person's other processes in Other whether or not they are among the four; red.
    // Mutation: leave the system's part out of Other while the compressor is unread (the 0.2.1 review's P2); red.
    // Mutation: call it "System and other users" while it holds the compressor's RAM; red.
    @Test func otherHoldsWhatIsPastTheFour() throws {
        let c = try compressed()
        #expect(c.inTop(nil) && c.inTop(300) && !c.inTop(400))
        let small = try #require(c.other(outsideMiB: segment))
        #expect(small.rows.map(\.name) == ["Chat", "Mail"] && !small.yours && small.systemMiB == 0 && small.systemName == "System and other users")
        // Mutation: say it of a drawn zone, or never; red.
        #expect(try #require(c.other(outsideMiB: 39000)).detail == "in RAM 1.8 · not drawn in the bar")
        #expect(small.mib == 2400 && small.ramMiB == 1800 && small.detail == "in RAM 1.8")
        let wide = try #require(c.other(outsideMiB: 50000))
        #expect(wide.systemMiB == 8577 && wide.mib == 2400 + 8577 && wide.ramMiB == 1800 + 8577)
        #expect(wide.parts == "2 more apps and system and other users")
        // Four apps above the person's other processes: they are Other's, with their compressed memory.
        let past = try scan([p(100, 1, 7, 900, ram: 900), p(200, 1, 8, 800, ram: 800), p(300, 1, 9, 700, ram: 700), p(400, 1, 10, 600, ram: 600),
                             p(900, 1, 12, 300, "node", ram: 200, cmp: 100)],
                            [App(100, "A"), App(200, "B"), App(300, "C"), App(400, "D")])
        let other = try #require(past.other(outsideMiB: 3500))
        #expect(other.rows.isEmpty && other.yours && other.systemMiB == 300 && other.compressedMiB == 100)
        #expect(other.parts == "your other processes and system, other users and the compressor")
        // No compressor reading (`SystemMemory()`): the system's part is counted with its RAM in it, and named so.
        let unread = try #require(try list().other(outsideMiB: 7000))
        #expect(unread.systemMiB == 1200 && unread.ramMiB == 1700 && unread.mib == 1700 && unread.systemName == "System, other users and the compressor")
    }

    // Mutation: draw the four unscaled; they and the compressor run 623 MiB past a 39 000 MiB part, red.
    // Mutation: no zones when they come to more than the part (the plain grey of before); red.
    // Mutation: the drawn figure in a scaled zone's hover; 8.5 for Chrome's 8.7, red.
    @Test func theZonesFitThePartByScalingTheFour() throws {
        let z = try compressed().zones(outsideMiB: 39000)
        #expect(z.zones.map(\.name) == ["Chrome", "Safari", "Code Editor", "Your other processes", "compressed memory"])
        #expect(z.zones.map(\.mib) == [8593, 4049, 2893, 1446, 22016] && z.restMiB == 3)
        #expect(z.zones.reduce(0) { $0 + $1.mib } + z.restMiB == 39000)
        #expect(z.zones.first?.hover == "Chrome: 8.7 GiB in RAM\ndrawn scaled to fit the bar")
        // Unscaled where they fit, and not "about".
        let wide = try compressed().zones(outsideMiB: 50000)
        #expect(wide.zones.prefix(4).map(\.mib) == [8909, 4198, 3000, 1500] && wide.zones[1].hover == "Safari: 4.1 GiB in RAM")
        // The compressor alone past the part: it fills it, and no app zone is drawn.
        #expect(try compressed().zones(outsideMiB: 20000).zones.map(\.mib) == [20000])
    }

    // Mutation: the compressor's zone as what it holds (48.6 GiB), not the RAM it occupies; red.
    @Test func theCompressorZoneIsTheRAMItOccupies() throws {
        let zone = try #require(try compressed().zones(outsideMiB: segment).zones.last)
        #expect(zone.compressed && zone.mib == 22016 && zone.pid == nil)
        #expect(zone.hover == "compressed memory: about 21.5 GiB of RAM, holding 48.6 GiB")
        // Not read: no compressor zone.
        #expect(try list().zones(outsideMiB: 7000).zones.contains { $0.compressed } == false)
    }

    // Jobs compress heavily: the compressor's 21.5 GiB of RAM is more than the outside part
    // (19.5), so its zone is cut to the part and no word says all of it is outside.
    // Mutation: "of it" whatever the part; red. Mutation: no word on the cut in the hover or the line; red.
    @Test func aCompressorLargerThanOutsideIsNotCalledPartOfIt() throws {
        let list = try compressed()
        #expect(list.zones(outsideMiB: 20000).zones.map(\.mib) == [20000])
        #expect(list.compressedLegend(outsideMiB: 20000) == "compressed 21.5 GiB, holding 48.6 GiB, not all of it outside")
        #expect(list.compressorLine(outsideMiB: 20000)! == ("Compressed memory, holding 48.6 GiB, not all of it outside", 22016))
        #expect(list.zones(outsideMiB: 20000).zones.last?.hover
            == "compressed memory: about 21.5 GiB of RAM, holding 48.6 GiB\nnot all of it outside: drawn cut to the part")
        #expect(list.compressorLine(outsideMiB: 0) == nil && list.compressedLegend(outsideMiB: 0) == nil)
    }

    // Mutation: count only each group's first process's compressed memory; Safari's 14.6, red.
    // Mutation: leave the person's other processes' compressed memory at 0; red.
    // Mutation: the footprint less RAM again; the editor's helper with graphics memory shows 0.3, red.
    // Mutation: the note says the sizes "add up to more than outside" whatever is compressed; red.
    @Test func aRowsCompressedMemoryIsItsProcessesSummed() throws {
        let list = try compressed()
        let safari = try #require(list.rows.first { $0.name == "Safari" })
        #expect(safari.mib == 23040 && safari.ramMiB == 4198 && safari.compressedMiB == 18842)
        #expect(safari.detail == "in RAM 4.1 · compressed or in swap 18.4")
        #expect(list.yours.compressedMiB == 500 && list.yours.ramMiB == 1500 && list.yours.detail == "in RAM 1.5 · compressed or in swap 0.5")
        #expect(OutsideList.footprintNote.contains("so the sizes can add up to more than outside;"))
        let editor = try #require(try scan([p(100, 1, 7, 400, ram: 300), p(101, 100, 7, 500, ram: 300)], [App(100, "Code Editor")]).rows.first)
        #expect(editor.compressedMiB == 0 && editor.detail == "in RAM 0.6")
    }

    // Safari's 4.1 in RAM and 18.4 compressed is the largest: the full width.
    // Mutation: each row against its own total; Chrome fills its bar, red.
    // Mutation: the scale from the app rows only; the person's other processes, larger here, overflow, red.
    // Mutation: leave Other out of the scale; Safari fills its bar at 80000, red.
    // Mutation: drop the max(1, …); a list of zeros gives NaN, red.
    @Test func everyRowsBarSharesTheLargestRowsScale() throws {
        let list = try compressed()
        #expect(list.twoTone(ramMiB: 4198, compressedMiB: 18842, outsideMiB: segment) == .init(ram: 4198.0 / 23040, compressed: 18842.0 / 23040))
        #expect(list.twoTone(ramMiB: 8909, compressedMiB: 12595, outsideMiB: segment) == .init(ram: 8909.0 / 23040, compressed: 12595.0 / 23040))
        #expect(list.twoTone(ramMiB: 0, compressedMiB: 0, outsideMiB: segment) == .init(ram: 0, compressed: 0))
        let yoursLargest = try scan([p(100, 1, 7, 1000, ram: 1000), p(900, 1, 12, 2000, "node", ram: 1500, cmp: 500)], [App(100, "Browser")])
        #expect(yoursLargest.twoTone(ramMiB: 1000, compressedMiB: 0, outsideMiB: 2500) == .init(ram: 0.5, compressed: 0))
        #expect(try scan([], []).twoTone(ramMiB: 0, compressedMiB: 0, outsideMiB: 0) == .init(ram: 0, compressed: 0))
        // Other, with 37.7 GiB of system and other users and Chat and Mail, is the largest at 80000.
        #expect(list.twoTone(ramMiB: 4198, compressedMiB: 18842, outsideMiB: 80000) == .init(ram: 4198.0 / 40377, compressed: 18842.0 / 40377))
    }

    // Mutation: the item whether or not the bar draws the compressor; red without one.
    // Mutation: the item's size as what it holds; red.
    @Test func theCompressorHasALegendItem() throws {
        #expect(try compressed().compressedLegend(outsideMiB: segment) == "of it compressed 21.5 GiB, holding 48.6 GiB")
        #expect(try compressed().compressorLine(outsideMiB: segment)! == ("Compressed memory, holding 48.6 GiB", 22016))
        #expect(try list().compressedLegend(outsideMiB: 7000) == nil)
        #expect(try compressed(.init(swapMiB: 20582)).compressedLegend(outsideMiB: segment) == nil)
        #expect(try compressed(.init(compressor: .init(occupiedMiB: 0, storedMiB: 0))).compressedLegend(outsideMiB: segment) == nil)
    }

    // "System and other users" as the bar counts: outside less the rows' and the person's other
    // processes' memory in RAM and the compressor's RAM; the rows' footprints come to more.
    // Mutation: the rest from the footprints (0 here); red.
    @Test func theRestIsCountedInRAMAsTheBarIs() throws {
        let list = try compressed()
        #expect(list.remainder(outsideMiB: 50000) == Int64(50000 - 19407 - 22016))
        #expect(list.remainder(outsideMiB: segment) == 0)
    }

    // Mutation: the line whatever swap holds; red at 0.
    @Test func theSwapLineShowsOnlyWhenSwapIsUsed() throws {
        #expect(try compressed().swapLine == "Swap: 20.1 GiB on disk, compressed memory that did not fit in RAM")
        #expect(try compressed(.init(compressor: reference.compressor, swapMiB: 0)).swapLine == nil)
        #expect(try list().swapLine == nil)
    }

    // Each read fails on its own. Mutation: draw the compressor only when swap was read too; red.
    // Mutation: count an unread compressor as 0 in "System and other users"; a figure, red.
    @Test func theSwapAndTheCompressorFailApart() throws {
        let noSwap = try compressed(.init(compressor: reference.compressor))
        #expect(noSwap.swapLine == nil && noSwap.zones(outsideMiB: segment).zones.last?.mib == 22016)
        let noCompressor = try compressed(.init(swapMiB: 20582))
        #expect(!noCompressor.zones(outsideMiB: segment).zones.contains { $0.compressed } && noCompressor.remainder(outsideMiB: segment) == nil)
        #expect(noCompressor.swapLine == "Swap: 20.1 GiB on disk, compressed memory that did not fit in RAM")
    }

    // What quitting frees is about what is in RAM: at 7.8 GiB short, Safari's footprint (22.5 GiB)
    // covers it, its 4.1 in RAM does not; Chrome's 8.7 does.
    // Mutation: the footprint in `bar` and `covering`; Safari is enough alone, red.
    // Mutation: `covering` in the rows' order, by footprint; Safari is named first, red.
    @Test func freedMemoryIsAboutWhatIsInRAM() throws {
        let list = try compressed()
        let row = { (name: String) in list.rows.first { $0.name == name }! }
        #expect(list.bar(row("Safari"), shortMiB: 8000) == .init(fill: 4198.0 / 8000, enoughAlone: false))
        #expect(list.bar(row("Chrome"), shortMiB: 8000)?.enoughAlone == true)
        #expect(list.covering(shortMiB: 8000) == "Chrome alone: about 8.7 GiB")
        #expect(list.covering(shortMiB: 10000) == "Chrome and Safari together: about 12.8 GiB")
    }

    // The live table on this Mac: with swap in use, some own process has compressed memory, or
    // the check is skipped.
    // Mutation: return 0 from `DarwinProcessTable.compressed`; red where swap is used.
    // Mutation: read another field for the parent or the user, or no size; red.
    @Test func theLiveTableReadsOwnCompressedMemory() throws {
        let table = DarwinProcessTable()
        let procs = try #require(table.list())
        let me = try #require(procs.first { $0.pid == getpid() })
        #expect(me.ppid == getppid() && me.uid == getuid() && me.coalition != nil)
        let machine = Int64(ProcessInfo.processInfo.physicalMemory)
        #expect((1...machine).contains(me.footprint) && (1...machine).contains(me.resident))
        if (table.memory().swapMiB ?? 0) > 0 { #expect(procs.contains { $0.uid == getuid() && $0.compressed > 0 }) }
    }

    // Two processes of one app at Int64.max bytes each, six apps, outside at 2^40 MiB: the sums
    // saturate, every figure is within 2^40 MiB, the five are scaled in Double, and every text the
    // popover reads is built without a trap.
    // Mutation: `+=` for `plus` in the scan; it traps, red. Mutation: scale in Int64 (`z.mib * room / sum`); it traps, red.
    // Mutation: no clamp in `mib`; the row is 2^43 MiB, red.
    @Test func noFigureOverflowsWhateverTheTableSays() throws {
        let top: Int64 = 1 << 40
        var entries: [ProcessEntry] = []
        var apps: [App] = []
        for i in 0..<7 {
            let pid = Int32(100 + 10 * i), c = UInt64(i + 1)
            for extra: Int32 in [0, 1] {
                entries.append(ProcessEntry(pid: pid + extra, ppid: 1, uid: mine, name: "proc", coalition: c, footprint: .max, resident: .max, compressed: .max))
            }
            if i < 6 { apps.append(App(pid, "App \(i)")) }
        }
        let system = SystemMemory(compressor: .init(occupiedMiB: 1 << 20, storedMiB: top), swapMiB: top)
        let list = try scan(entries, apps, system: system)
        let biggest: Bool = list.rows.allSatisfy { r in r.mib == top && r.ramMiB == top && r.compressedMiB == top }
        #expect(biggest && list.yours.mib == top)
        let outsides: [Int64] = [0, 1 << 30, top]
        for outside in outsides {
            let z = list.zones(outsideMiB: outside)
            let inside: Bool = z.zones.allSatisfy { zone in zone.mib >= 0 && zone.mib <= outside && zone.hover != nil }
            #expect(inside && z.restMiB >= 0 && z.restMiB <= outside)
            let other = list.other(outsideMiB: outside)
            let texts: [String?] = [other?.detail, other?.parts, list.compressedLegend(outsideMiB: outside), list.compressorLine(outsideMiB: outside)?.text,
                                    list.swapLine, list.yours.detail, list.covering(shortMiB: outside)]
            #expect(texts.count == 7 && list.rows.map { r in r.detail }.count == 6 && list.remainder(outsideMiB: outside) != nil)
            #expect(list.twoTone(ramMiB: top, compressedMiB: top, outsideMiB: outside).ram <= 1)
        }
    }

    // Mutation: keep zones of 0 MiB; an empty scan gives the person's other processes at 0, red.
    @Test func anEmptyScanIsAllOther() throws {
        let z = try scan([], []).zones(outsideMiB: 7000)
        #expect(z.zones.map(\.mib) == [7000] && z.zones[0].other && z.restMiB == 0)
        #expect(z.zones[0].hover == "Other: about 6.8 GiB in RAM: system, other users and the compressor")
    }
}

@Suite struct QuittingTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let quit = AlertText.Alert(title: "Quit Browser?", message: "", confirm: "Quit")
    private let force = AlertText.Alert(title: "Force quit Browser?", message: "", confirm: "Force Quit")

    // Mutation: call terminate() without reading isTerminated after the alert; red.
    @Test func noCallWhenTheAppHasEnded() {
        let app = App(100, "Browser")
        var q = Quitting()
        let called = q.quit(app, alert: quit, now: t0) { _ in app.isTerminated = true; return true }
        #expect(!called && app.terminated == 0 && app.forced == 0)
    }

    // Mutation: force quit on the first alert's yes; red.
    // Mutation: offer Force Quit as soon as Quit was asked; red at 9.9 s.
    // Mutation: force quit without the second alert; the declined one quits, red.
    @Test func forceQuitOnlyAfterTheSecondConfirmationAnd10s() {
        let app = App(100, "Browser")
        var (q, titles) = (Quitting(), [String]())
        let yes = { (a: AlertText.Alert) in titles.append(a.title); return true }
        #expect(q.offer(app, now: t0) == .quit)
        let quitted = q.quit(app, alert: quit, now: t0, ask: yes)
        #expect(quitted && app.terminated == 1 && app.forced == 0 && q.offer(app, now: t0 + 9.9) == .quitting)
        let early = q.forceQuit(app, alert: force, now: t0 + 9.9, ask: yes)
        #expect(!early && app.forced == 0 && q.offer(app, now: t0 + 10) == .forceQuit)
        let declined = q.forceQuit(app, alert: force, now: t0 + 10) { _ in false }
        #expect(!declined && app.forced == 0)
        let forced = q.forceQuit(app, alert: force, now: t0 + 10, ask: yes)
        #expect(forced && app.forced == 1 && titles == ["Quit Browser?", "Force quit Browser?"])
        // Ended while the alert is up: nothing is called. Mutation: do not read isTerminated after it; red.
        let ended = q.forceQuit(app, alert: force, now: t0 + 10) { _ in app.isTerminated = true; return true }
        #expect(!ended && app.forced == 1)
        let late = q.forceQuit(app, alert: force, now: t0 + 20, ask: yes)
        #expect(!late && q.offer(app, now: t0 + 20) == .quitting && app.forced == 1)
    }

    // The person takes 8 s to answer. Mutation: count the 10 s from before the alert; red at 17 s.
    @Test func theTenSecondsCountFromTheAnswer() {
        let app = App(100, "Browser")
        var (q, clock) = (Quitting(), t0)
        let called = q.quit(app, alert: quit, now: clock) { _ in clock += 8; return true }
        #expect(called && q.offer(app, now: t0 + 17) == .quitting && q.offer(app, now: t0 + 18) == .forceQuit)
    }

    // An app that does not take the request is said to have refused, and can be asked again; Force
    // Quit still waits its 10 s, and is said to be refused as well.
    // Mutation: drop terminate()'s answer; the row reads "Quitting…", red.
    // Mutation: drop forceTerminate()'s; red. Mutation: keep the refusal once a later ask is taken; red.
    @Test func aRefusalIsSaidAndTheAppCanBeAskedAgain() {
        let app = App(100, "Browser")
        app.refuses = true
        var q = Quitting()
        let yes = { (_: AlertText.Alert) in true }
        #expect(!q.refused(app))
        let asked = q.quit(app, alert: quit, now: t0, ask: yes)
        #expect(asked && q.refused(app) && q.offer(app, now: t0 + 9.9) == .quit && q.offer(app, now: t0 + 10) == .forceQuit)
        app.refuses = false
        let again = q.quit(app, alert: quit, now: t0 + 5, ask: yes)
        #expect(again && app.terminated == 2 && !q.refused(app) && q.offer(app, now: t0 + 14.9) == .quitting)
        app.refuses = true
        let forced = q.forceQuit(app, alert: force, now: t0 + 15, ask: yes)
        #expect(forced && app.forced == 1 && q.refused(app) && q.offer(app, now: t0 + 15) == .forceQuit)
    }

    // The app quit and another took its pid before the next scan; a new instance of an app still
    // running, as a scan may bring, keeps what was asked.
    // Mutation: look the ask up by pid alone; the new app reads "Quitting…", red.
    // Mutation: match the instance alone; the running app's new instance loses its ask, red.
    @Test func aNewAppWithTheSamePidStartsAfresh() {
        let (old, new) = (App(100, "Browser"), App(100, "Notes"))
        var q = Quitting()
        _ = q.quit(old, alert: quit, now: t0) { _ in true }
        #expect(q.offer(new, now: t0 + 10) == .forceQuit)
        old.isTerminated = true
        #expect(q.offer(new, now: t0 + 1) == .quit && q.offer(new, now: t0 + 10) == .quit && !q.refused(new))
        #expect(q.offer(old, now: t0 + 1) == .quitting)
    }

    // Mutation: offer Quit to every app the list shows; Finder and this app get it, red.
    // Mutation: list every app whatever its activation policy; the menu bar helper gets a row, red.
    @Test func finderThisAppAndAccessoryAppsAreNeverOffered() throws {
        let apps = [App(100, "Finder", bundle: "com.apple.finder"), App(200, "This App"), App(300, "Menu Helper", regular: false), App(400, "Browser")]
        let list = try scan([p(100, 1, 1, 400), p(200, 1, 2, 300), p(300, 1, 3, 200), p(400, 1, 4, 100)], apps, me: 200)
        #expect(list.rows.map(\.name) == ["Finder", "This App", "Browser"] && list.rows.map(\.quits) == [false, false, true])
        #expect(list.yours.mib == 200)
    }

    // Mutation: count every live hold as a Docker job, not only container work; red.
    // Mutation: leave out the coalition's other apps; red.
    // Mutation: say "may be using it" with no hold live; red.
    // Mutation: say another job may use Docker when every one is container work; red.
    // Mutation: do not say that the group's other apps are not asked to quit; red.
    @Test func theAlertsWords() throws {
        let entries = dockerProcesses + [p(100, 1, 7, 2000), p(110, 100, 7, 300), p(200, 1, 8, 1000)]
        let apps = [dockerApp(), App(100, "Browser"), App(110, "Web Helper"), App(200, "Xcode", bundle: "com.apple.dt.Xcode")]
        let list = try scan(entries, apps, vm: true)
        let row = { (name: String) in list.rows.first { $0.name == name }! }
        let container = try StatusDocument.decode(Fixture.data("status-v2-docker.json")).holds
        #expect(OutsideList.quitAlert(row("Browser"), holds: [], containers: 0, vmMiB: nil) == .init(
            title: "Quit Browser?", message: "It uses about 2.2 GiB together with Web Helper, which runs in its group. Only Browser is asked to quit, so what Web Helper uses may stay in use. Browser may ask you to save open work first.",
            confirm: "Quit"))
        #expect(OutsideList.quitAlert(row("Docker Desktop"), holds: container, containers: 3, vmMiB: 5632).message
            == "With its VM it uses about 6.0 GiB. Docker Desktop may ask you to save open work first. 1 robosled job uses Docker; quitting it stops that job's containers. Another robosled job may be using it too. 3 containers are running.")
        // Without a job known to use it, a running one still may; with none running, nothing is said.
        #expect(OutsideList.quitAlert(row("Docker Desktop"), holds: try busy().holds, containers: 0, vmMiB: nil).message.hasSuffix("first. A robosled job may be using it."))
        #expect(OutsideList.quitAlert(row("Docker Desktop"), holds: container.filter { $0.container == true }, containers: 0, vmMiB: nil).message.hasSuffix("stops that job's containers."))
        #expect(OutsideList.quitAlert(row("Xcode"), holds: try busy().holds, containers: 0, vmMiB: nil).message
            == "It uses about 1.0 GiB. Xcode may ask you to save open work first. A robosled job may be using it.")
        #expect(OutsideList.quitAlert(row("Xcode"), holds: [], containers: 0, vmMiB: nil).message == "It uses about 1.0 GiB. Xcode may ask you to save open work first.")
        #expect(OutsideList.forceQuitAlert(row("Browser")) == .init(title: "Force quit Browser?", message: "Anything not saved in it is lost.", confirm: "Force Quit"))
    }
}
