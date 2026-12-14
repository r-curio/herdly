import Foundation
import Testing
@testable import HerdlyApp
@testable import HerdlyCore

/// A disposable shell script standing in for `claude` or `brew`; no real updater ever runs.
private func script(_ body: String) throws -> (command: AgentUpdateCommand, folder: URL) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-update-runner-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("fake-updater")
    try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return (AgentUpdateCommand(executable: url.path, arguments: ["update"]), folder)
}

/// The kernel's identities of the pipes `pid` holds: for each pipe descriptor, its own end and the other.
private func pipeEnds(of pid: pid_t) -> [Int32: (own: UInt64, peer: UInt64)] {
    var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: 4096)
    let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * MemoryLayout<proc_fdinfo>.stride))
    var ends: [Int32: (own: UInt64, peer: UInt64)] = [:]
    for descriptor in descriptors.prefix(max(0, Int(size)) / MemoryLayout<proc_fdinfo>.stride)
    where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_PIPE) {
        var info = pipe_fdinfo()
        let length = Int32(MemoryLayout<pipe_fdinfo>.size)
        guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDPIPEINFO, &info, length) == length else { continue }
        ends[descriptor.proc_fd] = (info.pipeinfo.pipe_handle, info.pipeinfo.pipe_peerhandle)
    }
    return ends
}

/// Serialized so `liveReaders` counts only the run under test.
@Suite(.serialized) struct AgentUpdateRunnerTests {
    @Test func runnerKeepsStdoutAndStderrSeparatelyWithTheExitStatus() throws {
        let fake = try script("echo \"ran $1\"; echo 'Error: disk full' >&2; exit 3")
        defer { try? FileManager.default.removeItem(at: fake.folder) }
        let result = AgentUpdateRunner.run(fake.command, limit: ChildProcessTiming.patience)
        #expect(result == .finished(status: 3, output: Data("ran update\n".utf8), errors: Data("Error: disk full\n".utf8)))
        #expect(AgentUpdateFailure.reason(result, command: fake.command) == "disk full")
    }

    @Test func runnerStopsACommandPastItsLimit() throws {
        let fake = try script("sleep \(ChildProcessTiming.outlasting)")
        defer { try? FileManager.default.removeItem(at: fake.folder) }
        let started = Date()
        #expect(AgentUpdateRunner.run(fake.command, limit: 0.3) == .timedOut)
        #expect(Date().timeIntervalSince(started) < ChildProcessTiming.patience)
    }

    @Test func runnerReportsAMissingExecutableAsNotStarted() {
        let missing = AgentUpdateCommand(executable: "/nonexistent/herdly-test/brew", arguments: ["upgrade"])
        #expect(AgentUpdateRunner.run(missing, limit: 1) == .couldNotStart)
    }

    @Test func runnerGivesTheCommandEmptyStdinAndAPathWithItsOwnFolder() throws {
        let fake = try script("read answer || echo no-input; echo \"$PATH\"")
        defer { try? FileManager.default.removeItem(at: fake.folder) }
        guard case let .finished(status, output, _) = AgentUpdateRunner.run(fake.command, limit: ChildProcessTiming.patience) else {
            Issue.record("expected the script to finish")
            return
        }
        let lines = String(decoding: output, as: UTF8.self).split(separator: "\n").map(String.init)
        #expect(status == 0)
        #expect(lines.first == "no-input")
        #expect(lines.last?.hasPrefix(fake.folder.path + ":") == true)
        #expect(lines.last?.contains("/opt/homebrew/bin") == true)
    }

    @Test func runnerStopsTheWholeProcessGroupPastItsLimit() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-update-group-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pidFile = folder.appendingPathComponent("grandchild.pid")
        // The grandchild inherits the pipes, as a real updater's helper would. The limit passes once its
        // pid is recorded.
        let fake = try script("sleep \(ChildProcessTiming.outlasting) &\necho $! > '\(pidFile.path)'\nwait")
        defer { try? FileManager.default.removeItem(at: fake.folder) }
        let started = Date()
        #expect(AgentUpdateRunner.run(fake.command, limit: ChildProcessTiming.patience,
                                      now: ChildProcessTiming.clock(passingLimitsOnce: pidFile)) == .timedOut)
        #expect(Date().timeIntervalSince(started) < ChildProcessTiming.patience)
        let text = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let grandchild = try #require(pid_t(text))
        // Once killed it is reparented and reaped; until then a zombie still answers signal 0.
        let deadline = Date().addingTimeInterval(ChildProcessTiming.patience)
        while kill(grandchild, 0) == 0, Date() < deadline { usleep(20_000) }
        #expect(kill(grandchild, 0) == -1 && errno == ESRCH)
    }

    /// A descendant that leaves the command's group (as `setsid` or a daemon does) survives the group
    /// kill and keeps the pipes open; the run must still end without leaving its readers behind.
    @Test func runnerStopsItsReadersWhenADescendantEscapesTheGroup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-update-escape-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pidFile = folder.appendingPathComponent("escaped.pid")
        let escape = "/usr/bin/perl -e 'use POSIX; POSIX::setsid(); open(my $f, \">\", $ARGV[0]) or die; print $f $$; close $f; sleep \(ChildProcessTiming.outlasting)' '\(pidFile.path)' &\nwait"
        let fake = try script(escape)
        defer { try? FileManager.default.removeItem(at: fake.folder) }
        defer {
            if let text = try? String(contentsOf: pidFile, encoding: .utf8), let pid = pid_t(text) { kill(pid, SIGKILL) }
        }
        #expect(AgentUpdateRunner.run(fake.command, limit: ChildProcessTiming.patience,
                                      now: ChildProcessTiming.clock(passingLimitsOnce: pidFile)) == .timedOut)
        let escaped = try #require(pid_t(try String(contentsOf: pidFile, encoding: .utf8)))
        #expect(kill(escaped, 0) == 0)   // It really is still holding the pipes.
        #expect(AgentUpdateRunner.liveReaders == 0)
    }

    @Test func bothEndsOfAnUpdatePipeCloseOnExec() throws {
        let ends = try #require(AgentUpdateRunner.pipeClosingOnExec())
        defer { ends.forEach { close($0) } }
        #expect(ends.map { fcntl($0, F_GETFD) & FD_CLOEXEC } == [FD_CLOEXEC, FD_CLOEXEC])
    }

    /// A process started elsewhere in Herdly during an update must not hold the update's pipes (#434).
    @Test func aProcessStartedDuringAnUpdateDoesNotInheritItsPipes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-update-inherit-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // The update reports its pid on one FIFO and runs until a line arrives on the other. Opened for
        // reading and writing, neither blocks the test if the update never starts.
        let fifos = try ["started", "release"].map { name -> (path: String, descriptor: Int32) in
            let path = folder.appendingPathComponent(name).path
            try #require(mkfifo(path, 0o600) == 0)
            let descriptor = open(path, O_RDWR | O_CLOEXEC)
            try #require(descriptor >= 0)
            return (path, descriptor)
        }
        defer { fifos.forEach { close($0.descriptor) } }
        let fake = try script("echo $$ > '\(fifos[0].path)'\nread line < '\(fifos[1].path)'\necho done")
        defer { try? FileManager.default.removeItem(at: fake.folder) }

        // `nonisolated(unsafe)`: written before `ended` is signalled, read after waiting for it.
        nonisolated(unsafe) var result: AgentUpdateRunResult?
        let ended = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            result = AgentUpdateRunner.run(fake.command, limit: ChildProcessTiming.patience)
            ended.signal()
        }
        func finishUpdate() {
            _ = write(fifos[1].descriptor, "\n", 1)
            ended.wait()
        }
        var started = pollfd(fd: fifos[0].descriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&started, 1, Int32(ChildProcessTiming.patience * 1000)) == 1 else {
            finishUpdate()
            Issue.record("the update did not start")
            return
        }
        var line = [UInt8](repeating: 0, count: 32)
        let count = read(fifos[0].descriptor, &line, line.count)
        let update = pid_t(String(decoding: line.prefix(max(0, count)), as: UTF8.self).trimmingCharacters(in: .newlines)) ?? -1
        // Both ends of stdout's and stderr's pipes. One kernel listing can come back short on a busy
        // runner (seen once on CI: 2 of the 4), so read again until it is whole, within the patience.
        func readUpdatePipes() -> Set<UInt64> {
            Set(pipeEnds(of: update).filter { $0.key == 1 || $0.key == 2 }.values.flatMap { [$0.own, $0.peer] })
                .subtracting([0])
        }
        var updatePipes = readUpdatePipes()
        let listed = Date().addingTimeInterval(ChildProcessTiming.patience)
        while updatePipes.count < 4, Date() < listed {
            usleep(20_000)
            updatePipes = readUpdatePipes()
        }

        // Inherits every descriptor not marked close-on-exec, as a `Process` child does. It stays
        // suspended, so it runs nothing and holds other tests' descriptors only for this check.
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_START_SUSPENDED))
        let argv = [strdup("/usr/bin/true"), nil]
        defer { argv.forEach { free($0) } }
        var bystander: pid_t = 0
        let spawned = posix_spawn(&bystander, "/usr/bin/true", nil, &attributes, argv, nil)
        var inherited: [UInt64] = []
        if spawned == 0 {
            inherited = pipeEnds(of: bystander).values.flatMap { [$0.own, $0.peer] }
            kill(bystander, SIGKILL)
            var status: Int32 = 0
            while waitpid(bystander, &status, 0) == -1 && errno == EINTR {}
        }
        finishUpdate()

        #expect(spawned == 0)
        #expect(updatePipes.count == 4)
        #expect(Set(inherited).isDisjoint(with: updatePipes))
        #expect(result == .finished(status: 0, output: Data("done\n".utf8), errors: Data()))
    }
}
