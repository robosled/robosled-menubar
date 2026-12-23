import Foundation
import Synchronization
import Testing
@testable import RobosledKit

private let release = RobosledBinary(url: URL(filePath: "/bin/sh"), version: Version(0, 9, 0))

private func reading(_ change: ((inout [String: Any]) -> Void)? = nil) throws -> DockerReading {
    interpretDocker(RunResult(exitCode: 0, stdout: try Fixture.data("docker-ok.json", change)))
}

/// Changes the `docker` object of the fixture.
private func docker(_ change: @escaping (inout [String: Any]) -> Void) -> (inout [String: Any]) -> Void {
    { raw in
        var d = raw["docker"] as! [String: Any]
        change(&d)
        raw["docker"] = d
    }
}

@Suite struct DockerModelTests {
    // The VM's process has touched more than the VM's size here: the bar is the footprint, as the
    // line says, and nothing is left to take.
    // Mutation: cut the VM itself to the VM's size (`min(f, mem)`); the bar is 15.6 GiB, red.
    // Mutation: "may still take" from `free_est_mib`; a part appears, red.
    @Test func theBlocksLinesAndOneRowPerContainer() throws {
        let m = DockerModel(try reading())
        #expect(m.onMac == "On the Mac 16.1 GiB, more than its 15.6 GiB VM")
        #expect(m.bar == [.init(kind: .containers, mib: 1301, text: "containers 1.3 GiB"), .init(kind: .vm, mib: 15193, text: "the VM itself 14.8 GiB")])
        #expect(m.bar.reduce(0) { $0 + $1.mib } == 16494)
        #expect(m.freeInVM == "14.4 GiB free in the VM")
        #expect(m.rows.map(\.name) == ["ci-job-1", "shop-web-1", "shop-redis-1"])
        #expect(m.rows.map(\.detail) == ["ci/app:abc123", "shop-web · shop", "redis:7.4-alpine · shop"])
        #expect(m.rows[0].usage == "1.1 GiB of 4 GiB")
        #expect(m.rows[2].usage == "12 MiB of 15.6 GiB")
        #expect(m.note == nil)
    }

    // Mutation: "may still take" as the VM's size less the containers; the parts pass the VM, red.
    @Test func thePartsAreWhatTheVMHoldsOnTheMacThenWhatItMayStillTake() throws {
        let m = DockerModel(try reading(docker { d in
            d["vm"] = ["mem_mib": 32768, "identified": true, "footprint_mib": 2253]
        }))
        #expect(m.bar.map(\.text) == ["containers 1.3 GiB", "the VM itself 0.9 GiB", "may still take 29.8 GiB"])
        #expect(m.bar.reduce(0) { $0 + $1.mib } == 32768)
    }

    // Mutation: leave the containers' part uncut; the parts pass the VM, red.
    @Test func whatTheVMMayStillTakeOfTheMac() throws {
        let m = DockerModel(try reading(docker { d in
            d["vm"] = ["mem_mib": 12288, "identified": true, "footprint_mib": 5632]
            d["containers"] = [[ "id": String(repeating: "a", count: 64), "name": "big", "image": "img", "project": "", "usage_mib": 20000, "limit_mib": 12288] as [String: Any]]
        }))
        #expect(m.onMac == "On the Mac 5.5 GiB of a 12.0 GiB VM")
        // Containers about 19.5 GiB of a 5.5 GiB footprint: drawn up to it, and no VM itself.
        // Mutation: draw the VM itself anyway (keep the parts of size 0); red.
        #expect(m.bar.map(\.kind) == [.containers, .mayTake] && m.bar.map(\.mib) == [5632, 6656])
        // The bar's Docker part stays one tone. Mutation: clamp the containers to the part; red.
        #expect(m.zones(vmMiB: 5632) == nil)
    }

    // The line never names a part larger than its whole: past the VM's size it says "more than".
    // Mutation: "of a" whatever the sizes; the first reading reads 16.1 GiB of a 15.6 GiB VM, red.
    // Mutation: "more than" on the MiB alone; 12.0 GiB "more than" a 12.0 GiB VM, red.
    @Test func aFootprintPastTheVMsSizeIsNotPartOfIt() throws {
        let over = DockerModel(try reading(docker { d in d["vm"] = ["mem_mib": 8192, "identified": true, "footprint_mib": 9421] }))
        #expect(over.onMac == "On the Mac 9.2 GiB, more than its 8.0 GiB VM")
        let level = DockerModel(try reading(docker { d in d["vm"] = ["mem_mib": 12288, "identified": true, "footprint_mib": 12300] }))
        #expect(level.onMac == "On the Mac 12.0 GiB of a 12.0 GiB VM")
    }

    // Mutation: drop the rest (the VM itself); the sum misses the part, red.
    // Mutation: zones against the footprint, not the part the bar draws (cut to what outside has); red.
    @Test func theBarsDockerPartInZonesOfItsContainers() throws {
        let m = DockerModel(try reading())
        let z = try #require(m.zones(vmMiB: 16494))
        #expect(z.zones.map(\.name) == m.rows.map(\.name) && z.zones.map(\.mib) == [1128, 161, 12])
        #expect(z.zones.reduce(0) { $0 + $1.mib } + z.restMiB == 16494 && z.restMiB == 16494 - 1301)
        #expect(m.zones(vmMiB: 1300) == nil && m.zones(vmMiB: 1301)?.restMiB == 0)
    }

    // Five containers: the four largest are zones, the fifth is in the rest with the VM itself.
    // Mutation: five named zones again (`Zone.named = 5`); "e" is a zone, red.
    @Test func aFifthContainerIsInTheRest() throws {
        let m = DockerModel(try reading(docker { d in
            d["containers"] = zip(["a", "b", "c", "d", "e"], [500, 400, 300, 200, 100]).map { name, mib in
                ["id": String(repeating: name, count: 64), "name": name, "image": "img", "project": "", "usage_mib": mib, "limit_mib": 4096] as [String: Any]
            }
        }))
        let z = try #require(m.zones(vmMiB: 16494))
        #expect(z.zones.map(\.name) == ["a", "b", "c", "d"] && z.restMiB == 16494 - 1400)
    }

    // Mutation: show the footprint when `identified` is false; red.
    @Test func anUnidentifiedVMHasNoFootprint() throws {
        let m = DockerModel(try reading(docker { d in
            d["vm"] = ["mem_mib": 16009, "identified": false, "footprint_mib": 16494]
        }))
        // robosled finds none, or two it cannot tell apart. Mutation: say none was found; red.
        #expect(m.onMac == "A 15.6 GiB VM; its memory on the Mac is unknown")
        // Mutation: the parts from the raw `footprint_mib`; red.
        #expect(m.bar.isEmpty)
    }

    // Mutation: say the reason of every state as the one of `no_reading`; red. `off` is in the
    // next test: nothing is drawn for it.
    // Mutation: the closed line carries the figure only, without the state's words; red.
    @Test(arguments: [
        ("not_running", "", "No Docker Desktop VM on the Apple hypervisor is running. OrbStack and Colima are not read"),
        ("other_engine", "", "Another Docker engine is running: there is no Docker Desktop VM to show"),
        ("no_reading", "deadline", "Docker did not answer in time"),
        ("no_reading", "parse", "Docker's answer could not be read"),
        ("no_reading", "weird\u{7}", "Docker could not be read (weird\\u{0007})"),
        ("brand_new", "", "Docker state brand_new"),
    ])
    func otherStatesShowTheReason(_ state: String, _ reason: String, _ text: String) throws {
        let m = DockerModel(try reading(docker { d in
            d["state"] = state
            d["reason"] = reason
            d["vm"] = ["mem_mib": NSNull(), "identified": false, "footprint_mib": NSNull()]
            d["free_est_mib"] = NSNull()
            d["containers"] = [Any]()
        }))
        #expect(m.onMac == nil && m.bar.isEmpty && m.rows.isEmpty)
        #expect(m.note == text && m.headline == text)
    }

    // Docker Desktop on Apple Virtualization, where robosled finds no VM: the line says so and the block recommends Docker VMM.
    // Mutation: keep `not_running`'s words with a backend found; red.
    // Mutation: recommend on Docker VMM too; the `.vmm` reading gets a recommendation, red.
    @Test func anotherBackendRecommendsDockerVMM() throws {
        let notRunning = try reading(docker { d in
            d["state"] = "not_running"
            d["vm"] = ["mem_mib": NSNull(), "identified": false, "footprint_mib": NSNull()]
            d["free_est_mib"] = NSNull()
            d["containers"] = [Any]()
        })
        let m = DockerModel(notRunning, backend: .appleVirtualization)
        #expect(m.headline == "Docker's VM runs on Apple Virtualization framework, not Docker VMM")
        #expect(m.recommendation?.hasPrefix("Switch to Docker VMM: Apple Virtualization keeps") == true)
        #expect(m.recommendation?.hasSuffix("Settings → General → Virtual Machine Manager → Docker VMM, then Apply & restart.") == true)
        #expect(DockerModel(notRunning, backend: .qemu).recommendation?.hasPrefix("Switch to Docker VMM: Docker VMM gives") == true)
        #expect(DockerModel(notRunning, backend: .vmm).recommendation == nil)
        #expect(DockerModel(notRunning).note == "No Docker Desktop VM on the Apple hypervisor is running. OrbStack and Colima are not read")
    }

    // The VM the process table found, where robosled gives none: its figure on the line, no VM size
    // and no containers, and why. A reading with a figure is robosled's, whatever the table found.
    // Mutation: keep "not Docker VMM" for the line; red. Mutation: the table's figure first; red.
    // Mutation: draw a block for `off`; red.
    @Test func theTablesVMIsTheFigureWhereRobosledGivesNone() throws {
        let none = try reading(docker { d in
            d["state"] = "not_running"
            d["vm"] = ["mem_mib": NSNull(), "identified": false, "footprint_mib": NSNull()]
            d["free_est_mib"] = NSNull()
            d["containers"] = [Any]()
        })
        let vm = { (ram: Int64, compressed: Int64) in OutsideList.Named(name: "Docker's VM", mib: 17602, ramMiB: ram, compressedMiB: compressed) }
        let m = DockerModel(none, backend: .appleVirtualization, vm: vm(8827, 19456))
        #expect(m.headline == "8.6 GiB in RAM, 19.0 GiB compressed or in swap" && m.note == "robosled cannot read the containers on this engine")
        #expect(m.bar.isEmpty && m.rows.isEmpty && m.freeInVM == nil && m.recommendation != nil)
        #expect(DockerModel(nil, backend: .qemu, vm: vm(1024, 0)).headline == "1.0 GiB in RAM")
        #expect(DockerModel(.problem(.timedOut), backend: .qemu, vm: vm(1024, 0)).note == "robosled status --docker did not answer in time")
        #expect(DockerModel(try reading(), backend: .appleVirtualization, vm: vm(1, 0)).onMac == "On the Mac 16.1 GiB, more than its 15.6 GiB VM")
        #expect(DockerModel(try reading(docker { $0["state"] = "off" }), backend: .appleVirtualization, vm: vm(1024, 0)).isEmpty)
    }

    // robosled 0.15 and later read Docker's VM on Docker VMM only; an older one read Apple Virtualization's.
    // Mutation: always say robosled reads Docker's VM only on Docker VMM; the reading with figures, red.
    // Mutation: no recommendation beside a problem; red.
    @Test(arguments: [("ok", false), ("not_running", true), ("no_reading", true), ("problem", true)])
    func theReadingClauseOnlyWithoutFigures(_ state: String, _ clause: Bool) throws {
        let r: DockerReading = state == "problem" ? .problem(.timedOut) : try reading(docker { d in
            guard state != "ok" else { return }
            d["state"] = state
            d["vm"] = ["mem_mib": NSNull(), "identified": false, "footprint_mib": NSNull()]
            d["free_est_mib"] = NSNull()
            d["containers"] = [Any]()
        })
        let text = try #require(DockerModel(r, backend: .appleVirtualization).recommendation)
        #expect(text.contains("robosled reads Docker's VM only there") == clause)
        #expect(text.hasSuffix("Settings → General → Virtual Machine Manager → Docker VMM, then Apply & restart."))
    }

    // Mutation: recommend before the `off` check; a block of the recommendation alone, red.
    // Mutation: recommend without a reading; red.
    @Test func noBlockNoRecommendation() throws {
        let off = try reading(docker { $0["state"] = "off"; $0["reason"] = "config" })
        #expect(DockerModel(off, backend: .appleVirtualization).isEmpty)
        #expect(DockerModel(nil, backend: .appleVirtualization).isEmpty)
        #expect(DockerModel(.unsupported, backend: .appleVirtualization).isEmpty)
    }

    // Mutation: draw a note for `off`; a machine with Docker reading turned off then carries a Docker line, red.
    @Test(arguments: [("off", "config"), ("off", "remote-host")])
    func noDockerShowsNothing(_ state: String, _ reason: String) throws {
        let m = DockerModel(try reading(docker { d in
            d["state"] = state
            d["reason"] = reason
            d["vm"] = ["mem_mib": NSNull(), "identified": false, "footprint_mib": NSNull()]
            d["free_est_mib"] = NSNull()
            d["containers"] = [Any]()
        }))
        #expect(m.isEmpty)
    }

    // Mutation: the engine's order; red. Mutation: the first eight alone; red.
    // Mutation: a row's id from its image; the list draws one row twelve times, red.
    @Test func everyContainerBiggestFirst() throws {
        let m = DockerModel(try reading(docker { d in
            d["containers"] = (0..<12).map { i in
                ["id": String(format: "%064d", i), "name": "c\(i)", "image": "img", "project": "", "usage_mib": i * 10, "limit_mib": 100] as [String: Any]
            }
        }))
        #expect(m.rows.map(\.name) == (0...11).reversed().map { "c\($0)" })
        #expect(Set(m.rows.map(\.id)).count == 12)
    }

    // Mutation: print an engine's strings unescaped; red.
    @Test func anEnginesStringsAreEscaped() throws {
        let m = DockerModel(try reading(docker { d in
            var c = (d["containers"] as! [[String: Any]])[0]
            c["name"] = "a\u{1b}[31mb"
            d["containers"] = [c]
        }))
        #expect(m.rows[0].name == "a\\u{001B}[31mb")
    }

    // Mutation: drop the note; an empty section draws a bare VM line, red.
    // Mutation: put the note before the figure on the block's line; red.
    @Test func noContainersSaysSo() throws {
        let m = DockerModel(try reading(docker { $0["containers"] = [Any]() }))
        #expect(m.rows.isEmpty && m.note == "No containers running")
        #expect(m.headline == "On the Mac 16.1 GiB, more than its 15.6 GiB VM")
    }

    // Mutation: ignore config_warnings; red.
    @Test func configWarningsAreSaid() throws {
        let m = DockerModel(try reading { $0["config_warnings"] = ["[docker] enabled: not a boolean"] })
        #expect(m.warnings == ["[docker] enabled: not a boolean"])
    }

    // Mutation: draw a section for a reading never taken; red.
    @Test func nothingAskedShowsNothing() {
        #expect(DockerModel(nil).isEmpty)
    }

    // Mutation: name another command in the words; red.
    @Test func aProblemIsSaidInWords() {
        #expect(DockerModel(.problem(.timedOut)).note == "robosled status --docker did not answer in time")
    }
}

@Suite struct DockerInterpretTests {
    // Mutation: branch on the exit code before decoding; exit 3 is then a state error, red.
    @Test func exit3WithADocumentIsStillAReading() throws {
        let data = try Fixture.data("docker-ok.json")
        guard case .section(let s) = interpretDocker(RunResult(exitCode: 3, stdout: data)) else {
            Issue.record("not a section")
            return
        }
        #expect(s.state == "ok" && s.containers.count == 3)
    }

    // Mutation: treat a document without `docker` as malformed; red.
    @Test func aDocumentWithoutTheKeyIsUnsupported() throws {
        let data = try Fixture.data("status-queue.json")
        #expect(interpretDocker(RunResult(exitCode: 0, stdout: data)) == .unsupported)
    }

    // Mutation: map a timeout to a failed exit, or a missing file to a timeout; red.
    @Test func failuresAreProblems() {
        #expect(interpretDocker(RunResult(exitCode: nil)) == .problem(.notFound))
        #expect(interpretDocker(RunResult(exitCode: 0, timedOut: true)) == .problem(.timedOut))
        #expect(interpretDocker(RunResult(exitCode: 70)) == .problem(.failed(exitCode: 70)))
        #expect(interpretDocker(RunResult(exitCode: 0, stdout: Data("{".utf8))) == .problem(.malformed))
    }
}

@Suite(.timeLimit(.minutes(1))) struct DockerSourceTests {
    private func recorder() -> Recorder { Recorder(RunResult(exitCode: 0, stdout: try! Fixture.data("docker-ok.json"))) }

    private func at(_ s: Double) -> Date { Date(timeIntervalSince1970: 1_000_000 + s) }

    // Mutation: drop the age check in `shown`, or compare with `every`; the reading at 61 s is
    // drawn, or the one at 45 s is not, red.
    @Test func aReadingOlderThanAMinuteIsNotDrawn() throws {
        let r = try reading()
        #expect(DockerSource.shown(r, taken: at(0), now: at(45)) == r)
        #expect(DockerSource.shown(r, taken: at(0), now: at(60)) == r)
        #expect(DockerSource.shown(r, taken: at(0), now: at(61)) == nil)
        #expect(DockerSource.shown(r, taken: nil, now: at(0)) == nil)
    }

    // The Mac's clock was set back an hour: the old reading is not drawn for that hour, and a new
    // one is taken at once. Mutation: take a time ahead of the clock as fresh, in either; red.
    @Test func aClockSetBackDoesNotKeepAnOldReading() async throws {
        #expect(DockerSource.shown(try reading(), taken: at(3600), now: at(0)) == nil)
        let source = DockerSource(runner: recorder().runner)
        #expect(await source.read(release, at: at(3600)) != nil)
        #expect(await source.read(release, at: at(0)) != nil)
        #expect(await source.read(release, at: at(10)) == nil)
    }

    // Mutation: drop the 30 s check; the read at 10 s runs too, red.
    @Test func atMostOneReadPer30Seconds() async {
        let calls = recorder(), source = DockerSource(runner: calls.runner)
        #expect(await source.read(release, at: at(0)) != nil)
        #expect(await source.read(release, at: at(10)) == nil)
        #expect(await source.read(release, at: at(29.9)) == nil)
        #expect(await source.read(release, at: at(30)) != nil)
        #expect(calls.count == 2)
    }

    // Mutation: leave out `--docker`; red. The app runs robosled alone: it needs no `docker` on its PATH.
    @Test func itRunsRobosledWithTheFlagAndNothingElse() async {
        let calls = recorder(), source = DockerSource(runner: calls.runner)
        _ = await source.read(release, at: at(0))
        let (exe, args, _) = calls.calls.withLock { $0[0] }
        #expect(exe == release.url && args == ["status", "--json", "--docker"])
    }

    // Mutation: note the start after the run instead of before; two overlapping asks both run, red.
    @Test func aSlowReadIsNotRunTwice() async {
        let calls = recorder(), inner = calls.runner, go = Mutex(false)
        // The first run lasts until the second ask has its answer.
        let source = DockerSource(runner: Runner { exe, args, env, t in
            let r = await inner.run(exe, args, environment: env, timeout: t)
            if calls.count == 1 { await eventually { go.withLock { $0 } } }
            return r
        })
        async let first = source.read(release, at: at(0))
        await eventually { calls.count == 1 }
        let second = await source.read(release, at: at(1))
        go.withLock { $0 = true }
        #expect(await first != nil && second == nil && calls.count == 1)
    }
}

/// A robosled that does not know `--docker` prints its usage on stderr, which the app does not
/// keep, and exits 64 with nothing on stdout. The app passes no argument that could earn a usage
/// error but that one.
@Suite(.timeLimit(.minutes(1))) struct DockerUnsupportedTests {
    private let usageError = RunResult(exitCode: 64)

    // Mutation: leave 64 to `.failed`; the section then shows a note, red.
    @Test func aUsageErrorIsUnsupportedAndShowsNothing() {
        #expect(interpretDocker(usageError) == .unsupported)
        #expect(DockerModel(.unsupported).isEmpty)
    }

    // Mutation: call every exit 64 unsupported even with a document on stdout; red.
    @Test func otherFailuresKeepTheirNote() throws {
        #expect(interpretDocker(RunResult(exitCode: 70)) == .problem(.failed(exitCode: 70)))
        #expect(interpretDocker(RunResult(exitCode: 0, timedOut: true)) == .problem(.timedOut))
        let data = try Fixture.data("docker-ok.json")
        guard case .section = interpretDocker(RunResult(exitCode: 64, stdout: data)) else {
            Issue.record("a document is a reading")
            return
        }
    }

    private func binary() throws -> (RobosledBinary, URL) {
        let url = FileManager.default.temporaryDirectory.appending(path: "robosled-docker-\(UUID().uuidString)")
        try Data("x".utf8).write(to: url)
        return (RobosledBinary(url: url, version: Version(0, 8, 0)), url)
    }

    // Mutation: forget the refusal after one read; the next ask runs again, red.
    // Mutation: key the refusal on the path alone; a replaced file is never asked, red.
    @Test func itStopsAskingUntilTheBinaryChanges() async throws {
        let count = Mutex(0)
        let source = DockerSource(runner: Runner { _, _, _, _ in
            count.withLock { $0 += 1 }
            return RunResult(exitCode: 64)
        })
        let (bin, url) = try binary()
        defer { try? FileManager.default.removeItem(at: url) }
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(await source.read(bin, at: t) == .unsupported)
        #expect(await source.read(bin, at: t + 31) == nil)
        #expect(await source.read(bin, at: t + 300) == nil)
        #expect(count.withLock { $0 } == 1)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 5)], ofItemAtPath: url.path)
        #expect(await source.read(bin, at: t + 400) == .unsupported)
        #expect(count.withLock { $0 } == 2)
    }
}
