import Darwin
import Foundation
import Synchronization
import Testing
@testable import RobosledKit

@Suite struct VersionTests {
    // Mutation: do not trim the line, so its newline stays; red.
    @Test func aReleaseLineParses() throws {
        let v = try #require(Version.parse(versionLine: "robosled 1.0.0 (protocol formats: 2)\n"))
        #expect(v == Version(1, 0, 0) && !v.isDevelopment)
    }

    // The name is the new one alone. Mutation: accept the former name too (`w[0] == "coreslot" ||`);
    // the old line parses, red. Mutation: keep the former name in the check; the new line does not, red.
    @Test func theVersionLineNamesRobosledAndNothingElse() {
        #expect(Version.parse(versionLine: "robosled 1.0.0 (protocol formats: 8)") == Version(1, 0, 0))
        #expect(Version.parse(versionLine: "coreslot 0.19.0 (protocol formats: 8)") == nil)
    }

    // Mutation: drop the 0.0.0 rule in Version.init; red.
    @Test func aBuildFromACheckoutIsDevelopment() throws {
        #expect(try #require(Version.parse(versionLine: "robosled 0.0.0-dev (protocol formats: 2)")).isDevelopment)
    }

    // robosled's contract (https://github.com/robosled/robosled/blob/v0.8.0/docs/compatibility.md, "Supported"): `(protocol formats: <list>)`;
    // its own test (https://github.com/robosled/robosled/blob/v0.8.0/cmd/coreslot/commands_test.go,
    // `versionLine`) pins the list as `[0-9, ]+`. Mutation: split the whole line on spaces (drop
    // `maxSplits: 4`), so a list with spaces is more than five words; red. Mutation: require a
    // number between each two commas (the grammar before); `2,`, `2,, 3` and `2 3` do not parse, red.
    @Test(arguments: ["robosled 0.9.0 (protocol formats: 2, 3)", "robosled 0.9.0 (protocol formats: 2,3)",
                      "robosled 0.9.0 (protocol formats: 2, 3, 4)\n", "robosled 0.9.0 (protocol formats: 2,)",
                      "robosled 0.9.0 (protocol formats: 2,, 3)", "robosled 0.9.0 (protocol formats: 2 3)",
                      "robosled 0.9.0 (protocol formats:  2)"])
    func aLineListingSeveralFormatsParses(_ line: String) {
        #expect(Version.parse(versionLine: line) == Version(0, 9, 0))
    }

    // Mutation: drop the check that the list is digits, commas and spaces; the lines with `x`, `-`
    // and a full-width digit parse, red. Mutation: drop the check for a digit; `, ` parses, red.
    // Mutation: drop `w.count == 5`; the line cut after `formats:` traps on `w[4]`, red (crash).
    @Test(arguments: ["", "robosled", "robosled 1.0 (protocol formats: 2)", "robosled 1.0.0 (protocol formats:",
                      "robosled 1.0.0 (protocol formats: )", "robosled 1.0.0 (protocol formats: x)",
                      "robosled 1.0.0 (protocol formats: 2, x)", "robosled 1.0.0 (protocol formats: , )",
                      "robosled 1.0.0 (protocol formats: -2)", "robosled 1.0.0 (protocol formats: \u{FF12})",
                      "robosled 1.0.0 (protocol formats: 2, 3", "other 1.0.0 (protocol formats: 2)"])
    func anythingElseDoesNot(_ line: String) {
        #expect(Version.parse(versionLine: line) == nil)
    }

    // As numbers, field by field. Mutation: order by `description`, as text; 0.10.0 sorts before
    // 0.9.9, red. Mutation: leave the patch out of the comparison; red.
    @Test func versionsOrderByNumber() {
        #expect(Version(0, 19, 0) < .minimum && !(Version(1, 0, 0) < .minimum) && Version(0, 10, 0) > Version(0, 9, 9))
        #expect(Version(1, 10, 0) > Version(1, 9, 9) && Version(2, 0, 0) > Version(1, 99, 99))
        #expect(Version(1, 0, 1) > Version(1, 0, 0) && !(Version(1, 0, 0) > Version(1, 0, 0)))
    }
}

@Suite struct LocateTests {
    // Mutation: refuse a symlink in isExecutableFile (lstat instead of stat); red.
    @Test func aSymlinkToAnExecutableIsFoundPastANonExecutableFile() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appending(path: "first"), second = root.appending(path: "second")
        let real = root.appending(path: "real")
        for d in [first, second, real] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        try script(first.appending(path: "robosled"), mode: 0o644)
        try script(real.appending(path: "robosled-1.0.0"))
        try FileManager.default.createSymbolicLink(
            at: second.appending(path: "robosled"), withDestinationURL: real.appending(path: "robosled-1.0.0"))

        let found = Locate.find(override: nil, directories: [first], path: "relative/bin::\(second.path)")
        #expect(found?.path == second.appending(path: "robosled").path)
    }

    // Mutation: drop the regular-file check; a directory named robosled is returned, red.
    @Test func theOverrideComesFirstAndADirectoryIsNoBinary() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appending(path: "bin"), other = root.appending(path: "other")
        try FileManager.default.createDirectory(at: dir.appending(path: "robosled"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try script(other.appending(path: "robosled"))
        let pick = root.appending(path: "mine")
        try script(pick)

        #expect(Locate.find(override: pick, directories: [dir, other], path: nil)?.path == pick.path)
        #expect(Locate.find(override: nil, directories: [dir, other], path: nil)?.path
            == other.appending(path: "robosled").path)
        #expect(Locate.find(override: nil, directories: [dir], path: nil) == nil)
    }

    // Mutation: look for "coreslot" in the search; the binary under the former name is found, red.
    @Test func theSearchLooksForRobosledInTheStandardPlacesAndIgnoresTheFormerName() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try script(root.appending(path: "coreslot"))
        #expect(Locate.find(override: nil, directories: [root], path: root.path) == nil)
        try script(root.appending(path: "robosled"))
        #expect(Locate.find(override: nil, directories: [root], path: nil)?.lastPathComponent == "robosled")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(Locate.standardDirectories.map(\.path) == [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"])
    }

    // Mutation: take the home from `$HOME`; it is not `/elsewhere`, red. Mutation: take an empty
    // override as one; `config.toml` in no directory, red.
    @Test func theConfigurationFileFollowsRobosledsRule() throws {
        let home = String(cString: try #require(getpwuid(getuid())).pointee.pw_dir) + "/.config/robosled/config.toml"
        #expect(Locate.configFile(environment: ["ROBOSLED_STATE_DIR": "/s/", "HOME": "/elsewhere"]) == "/s/config.toml")
        #expect(Locate.configFile(environment: ["HOME": "/elsewhere"]) == home && Locate.configFile(environment: ["ROBOSLED_STATE_DIR": ""]) == home)
    }
}

@Suite(.timeLimit(.minutes(1))) struct ProbeTests {
    // Mutation: parse as before this fix, the slice from the prefix to " (protocol formats: "; the
    // line with no version builds a reversed range and traps, red (crash).
    @Test(arguments: [
        ("robosled 1.0.1 (protocol formats: 2)", Version(1, 0, 1)), ("robosled (protocol formats: 2)", nil), ("", nil),
    ] as [(String, Version?)])
    func aBinaryIsWhatItsVersionLineSays(_ line: String, _ want: Version?) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let exe = root.appending(path: "robosled")
        try script(exe, "#!/bin/sh\n" + (line.isEmpty ? "" : "echo '\(line)'\n")) // "": prints nothing
        #expect(await RobosledBinary.probe(exe)?.version == want)
    }
}

@Suite(.timeLimit(.minutes(1))) struct RunnerTests {
    // The run's clock is the test's: the timeout comes once the child says it is ready (a timed-out
    // case) or never (one that ends by itself); the second before SIGKILL is a real one. Nothing is
    // timed: a leftover the child started must still be running when the result comes back.
    // Mutation: send no SIGTERM; sleep then dies of SIGKILL, so the exit code is 137, not 143, red.
    // Mutation: send no SIGKILL; the case that ignores SIGTERM runs until the time limit, red.
    // Mutation: once the child has exited, read on until the pipes' end (drop `polled == 0 && done`
    // in `drain`); the leftover holds them until the time limit kills it, red.
    @Test(arguments: [
        ("", "exec /bin/sleep 3600", true, Int32?.some(143)),
        ("trap '' TERM", "exec /bin/sleep 3600", true, Int32?.some(137)),
        ("/bin/sleep 3600 &", "exec /bin/sleep 3600", true, Int32?.none),
        ("/bin/sleep 3600 &", "exit 0", false, Int32?.none),
    ])
    func aTimeoutEndsTheRunAndReapsTheChild(_ setup: String, _ end: String, timedOut: Bool, exitCode: Int32?) async throws {
        let root = try temporaryDirectory()
        let (ready, run) = (root.appending(path: "ready"), RunWatch())
        defer {
            run.finished.withLock { $0 = true }
            try? FileManager.default.removeItem(at: root)
        }
        // The leftover's pid, written once the child is ready; nil when it started none.
        let leftover: @Sendable () -> pid_t? = { pid_t((try? String(contentsOf: ready, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") }
        let wait: @Sendable (Duration) async -> Void = { d in
            if run.waits.withLock({ $0 += 1; return $0 }) > 1 { try? await Task.sleep(for: d); return }
            // The test's end ends this wait too: a script that fails before `ready` leaves no poll behind.
            await eventually { run.finished.withLock { $0 } || timedOut && FileManager.default.fileExists(atPath: ready.path) }
        }
        let script = "\(setup)\necho $! > \"$READY.new\" && mv \"$READY.new\" \"$READY\"\n\(end)"
        let r = await withTaskCancellationHandler {
            await Runner.spawn(URL(filePath: "/bin/sh"), ["-c", script], ["READY": ready.path], .seconds(1), wait: wait) { p in
                run.child.withLock { $0 = p }
            }
        } onCancel: { // the time limit: end what the run waits for, so the test ends
            kill(run.child.withLock { $0 }, SIGKILL)
            if let p = leftover() { kill(p, SIGKILL) }
        }
        if let p = leftover() {
            #expect(kill(p, 0) == 0, "the leftover held the result")
            kill(p, SIGKILL)
        }
        #expect(r.timedOut == timedOut)
        if let exitCode { #expect(r.exitCode == exitCode) }
        let pid = run.child.withLock { $0 }
        #expect(pid > 0)
        // No process left at that pid, not even a zombie: kill(2) finds a zombie.
        // Mutation: drop the waitpid loop; the zombie stays, red.
        errno = 0
        #expect(kill(pid, 0) == -1 && errno == ESRCH)
    }

    // A child that takes the first interrupt and ends at the second. Mutation: send it once; the child
    // ends by itself, with 5, red. Mutation: send SIGTERM; it ends with 4, red.
    @Test func aStoppedRunIsInterruptedUntilItEnds() async throws {
        let ready = try temporaryDirectory().appending(path: "ready")
        defer { try? FileManager.default.removeItem(at: ready.deletingLastPathComponent()) }
        let script = "trap 'n=$((n+1)); [ $n = 2 ] && exit 3' INT; trap 'exit 4' TERM; : >\"$READY\"; i=0; while [ $((i+=1)) -lt 1000 ]; do sleep 0.01; done; exit 5"
        let run = Task {
            await Runner.$stoppable.withValue(true) {
                await Runner.spawn(URL(filePath: "/bin/sh"), ["-c", script], ["READY": ready.path], .seconds(3600),
                                   wait: { d in try? await Task.sleep(for: d == .seconds(10) ? .milliseconds(20) : d) })
            }
        }
        await eventually { FileManager.default.fileExists(atPath: ready.path) }
        run.cancel()
        #expect(await run.value.exitCode == 3)
    }

    /// What the test's clock and its cancellation share with a run.
    private final class RunWatch: Sendable {
        let child = Mutex<pid_t>(0), waits = Mutex(0), finished = Mutex(false)
    }

    // Mutation: drop the 16 MiB bound; red.
    // Mutation: dup2 the stdout pipe onto stderr too; stdout starts with "err", red.
    @Test func stdoutIsBoundedAndStderrIsKeptApart() async {
        let script = "echo err >&2; /usr/bin/head -c 20000000 /dev/zero; exit 3"
        let r = await Runner.process.run(URL(filePath: "/bin/sh"), ["-c", script], environment: nil, timeout: .seconds(20))
        #expect(!r.timedOut)
        #expect(r.exitCode == 3)
        #expect(r.stdout.count == 16 << 20 && r.stdout.first == 0)
        #expect(r.stderr == Data("err\n".utf8))
    }

    // A child gone with 256 KiB, more than a pipe holds, still unread, and a descendant holding the
    // write end: every byte, and no wait for more. A socket stands in for the pipe so the bytes fit
    // before the read starts, which makes the drain's late wake-up certain rather than a race. The
    // drain gives up when asked a 17th time; four reads of 64 KiB take it.
    // Mutation: stop at the exit without draining what is buffered (`if done { break }` before the
    // poll); nothing is read, red. Mutation: read to EOF after the exit (drop `polled == 0 && done`);
    // it reads on until it is told to give up, red.
    @Test func afterTheExitWhatIsBufferedIsAllReadAndNoMore() throws {
        var fds: [Int32] = [-1, -1], size: Int32 = 1 << 20
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { close(fds[1]) }
        for (fd, opt) in [(fds[1], SO_SNDBUF), (fds[0], SO_RCVBUF)] { setsockopt(fd, SOL_SOCKET, opt, &size, socklen_t(MemoryLayout<Int32>.size)) }
        _ = fcntl(fds[1], F_SETFL, O_NONBLOCK) // a short write fails the test instead of hanging it
        let bulk = [UInt8](repeating: 7, count: 256 << 10)
        try #require(bulk.withUnsafeBytes { write(fds[1], $0.baseAddress, $0.count) } == bulk.count)
        var asked = 0
        let got = Runner.drain(fds[0], exited: { true }, gaveUp: { asked += 1; return asked > 16 }, limit: 1 << 20)
        #expect(got.count == bulk.count && asked <= 16, "asked \(asked) times")
    }

    // Given up with more to read, as when a descendant keeps writing: what was read by then, and no
    // more. The child "exits" at the 20th pass, so a drain without its bound ends too.
    // Mutation: `while true` for `while !gaveUp()`; it reads all of it, red.
    @Test func pastGivingUpNothingMoreIsRead() throws {
        var fds: [Int32] = [-1, -1], size: Int32 = 1 << 20, passes = 0
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { close(fds[1]) }
        for (fd, opt) in [(fds[1], SO_SNDBUF), (fds[0], SO_RCVBUF)] { setsockopt(fd, SOL_SOCKET, opt, &size, socklen_t(MemoryLayout<Int32>.size)) }
        _ = fcntl(fds[1], F_SETFL, O_NONBLOCK)
        let bulk = [UInt8](repeating: 7, count: 256 << 10)
        try #require(bulk.withUnsafeBytes { write(fds[1], $0.baseAddress, $0.count) } == bulk.count)
        let got = Runner.drain(fds[0], exited: { passes += 1; return passes >= 20 }, gaveUp: { true }, limit: 1 << 20)
        #expect(passes == 1 && !got.isEmpty && got.count < bulk.count, "\(passes) passes")
    }

    // Mutation: ignore `environment` (pass the app's own alone); red.
    @Test func theEnvironmentIsLaidOverTheAppsOwn() async {
        let r = await Runner.process.run(
            URL(filePath: "/bin/sh"), ["-c", "printf '%s|%s' \"$ROBOSLED_STATE_DIR\" \"${PATH:+set}\""],
            environment: ["ROBOSLED_STATE_DIR": "/tmp/x"], timeout: .seconds(5))
        #expect(String(decoding: r.stdout, as: UTF8.self) == "/tmp/x|set")
        #expect(r.exitCode == 0)
    }

    // Mutation: return `si_status` alone for a signal, not 128 + it; red.
    @Test func aSignalIs128PlusItsNumber() async {
        let r = await Runner.process.run(URL(filePath: "/bin/sh"), ["-c", "kill -TERM $$"], environment: nil, timeout: .seconds(5))
        #expect(r.exitCode == 128 + SIGTERM && !r.timedOut)
    }

    // Mutation: report a failed posix_spawn as exit 127; red.
    @Test func aMissingExecutableHasNoExitCode() async {
        let r = await Runner.process.run(URL(filePath: "/nonexistent/robosled"), [], environment: nil, timeout: .seconds(5))
        #expect(r.exitCode == nil && !r.timedOut)
    }

    // Mutation: map every failure to start to nil; the argument list too long reads as not found, red.
    @Test func onlyANonExecutableIsNotFoundAndAnotherFailureFails() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let (plain, garbage) = (root.appending(path: "plain"), root.appending(path: "garbage"))
        try Data("#!/bin/sh\n".utf8).write(to: plain) // 0644: EACCES
        try script(garbage, "not a program") // ENOEXEC
        for url in [plain, garbage] {
            #expect(await Runner.process.run(url, [], environment: nil, timeout: .seconds(5)).exitCode == nil, "\(url.lastPathComponent)")
        }
        let long = await Runner.process.run(URL(filePath: "/bin/echo"), [String(repeating: "x", count: 2 << 20)], environment: nil, timeout: .seconds(5))
        #expect(long.exitCode == -E2BIG)
        #expect(interpret(long, binary: RobosledBinary(url: plain, version: .minimum)) == .problem(.failed(exitCode: -E2BIG)))
    }

    // Mutation: keep stderr to `outputLimit`; all 10 000 bytes stay, red. Mutation: dup2 stderr onto
    // stdout; stdout carries the e's, red.
    @Test func stderrKeepsItsFirst4KiB() async {
        let script = "/usr/bin/head -c 10000 /dev/zero | /usr/bin/tr '\\0' e >&2; echo out"
        let r = await Runner.process.run(URL(filePath: "/bin/sh"), ["-c", script], environment: nil, timeout: .seconds(10))
        #expect(r.exitCode == 0 && !r.timedOut)
        #expect(r.stderr.count == 4096 && r.stderr.allSatisfy { $0 == UInt8(ascii: "e") })
        #expect(r.stdout == Data("out\n".utf8))
    }
}
