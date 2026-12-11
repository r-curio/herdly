import Darwin
import Foundation
import HerdlyCore

/// The running sign-in as the model controls it: send the pasted code, or stop.
final class UsageSignInControl: @unchecked Sendable {
    // `@unchecked Sendable`: every property is used only under `lock`.
    private let lock = NSLock()
    private var input: FileHandle?
    private var process: Process?
    private var stopped = false

    var isCancelled: Bool { lock.withLock { stopped } }

    /// Stops the program at once, so one that is waiting for the browser can't outlive Herdly.
    func cancel() {
        lock.withLock {
            stopped = true
            process?.terminate()
        }
    }

    func send(_ line: String) {
        lock.withLock { _ = try? input?.write(contentsOf: Data((line + "\n").utf8)) }
    }

    fileprivate func attach(_ handle: FileHandle, _ running: Process) {
        lock.withLock {
            input = handle
            process = running
            if stopped { running.terminate() }
        }
    }

    fileprivate func closeInput() {
        lock.withLock {
            try? input?.close()
            input = nil
        }
    }
}

/// Runs one of the agents' own programs, reading its output a line at a time until it finishes, the user
/// cancels, or time runs out.
enum UsageSignInProcess {
    struct Command: Sendable {
        let executable: URL
        let arguments: [String]
        let environment: [String: String]
        var input = Data()
        var timeout = UsageSignInRules.timeout
    }

    enum Outcome: Equatable, Sendable { case succeeded, failed, cancelled, timedOut }

    /// `event` reads each line; `.finished` ends the run, and otherwise the exit status decides.
    /// Runs on a thread of its own: it can wait many minutes for the user.
    static func run(_ command: Command, control: UsageSignInControl = UsageSignInControl(),
                    event: @escaping @Sendable (Data) -> UsageSignInEvent? = { _ in nil },
                    link: @escaping @Sendable (URL) -> Void = { _ in }) async -> Outcome {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(returning: runBlocking(command, control: control, event: event, link: link))
            }
        }
    }

    private static func runBlocking(_ command: Command, control: UsageSignInControl,
                                    event: (Data) -> UsageSignInEvent?, link: (URL) -> Void) -> Outcome {
        let process = Process(), input = Pipe().closingOnExec(), output = Pipe().closingOnExec()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.environment = command.environment
        // Away from any project, whose own settings would apply.
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return .failed }
        // A program that has already exited must not end Herdly with SIGPIPE.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        control.attach(input.fileHandleForWriting, process)
        try? input.fileHandleForWriting.write(contentsOf: command.input)

        let deadline = Date().addingTimeInterval(command.timeout)
        let descriptor = output.fileHandleForReading.fileDescriptor
        var pending = Data(), finished: Bool?, ended = false
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while finished == nil, !ended, !control.isCancelled, Date() < deadline {
            // Read before the wait below, so an exit seen here has left all its output in the pipe.
            let exited = ChildExit.status(of: process) != nil
            var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, exited ? 0 : 100)
            if ready <= 0 {
                ended = exited
                continue
            }
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            // Output closed while it runs on: keep waiting for the exit.
            guard count > 0 else {
                Thread.sleep(forTimeInterval: 0.05)
                ended = exited
                continue
            }
            pending.append(contentsOf: buffer[0..<count])
            while finished == nil, let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                switch event(Data(pending[pending.startIndex..<end])) {
                case .link(let url)?: link(url)
                case .finished(let success)?: finished = success
                case nil: break
                }
                pending = Data(pending[pending.index(after: end)...])
            }
            if pending.count > UsageSignInRules.maximumLineBytes { pending = Data() }
        }
        control.closeInput()
        if !control.isCancelled, finished != nil || ended {
            let status = stop(process, grace: 10)
            return finished ?? (status == 0) ? .succeeded : .failed
        }
        _ = stop(process, grace: 0)
        return control.isCancelled ? .cancelled : .timedOut
    }

    /// Waits `grace` seconds for the program to exit by itself, then stops it. Nil when it had to be stopped.
    private static func stop(_ process: Process, grace: TimeInterval) -> Int32? {
        func exit(within seconds: TimeInterval) -> Int32? {
            let deadline = Date().addingTimeInterval(seconds)
            while true {
                if let status = ChildExit.status(of: process) { return status }
                guard Date() < deadline else { return nil }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        if let status = exit(within: grace) { return status }
        process.terminate()
        if exit(within: 2) == nil { kill(process.processIdentifier, SIGKILL) }
        return nil
    }
}
