import Darwin
import Foundation
import HerdlyCore

/// Asks Codex for one folder's account and limits by running its app server for a moment. Codex uses
/// its own login; rules and parsing are HerdlyCore's (`CodexAccountUsage`).
enum CodexAccountUsageClient {
    static func read(folder: String, executable: URL?) async -> UsageFolderRead<CodexUsageReading> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: run(folder: folder, executable: executable))
            }
        }
    }

    static func run(folder: String, executable: URL?,
                    timeout: Double = CodexAccountUsage.timeout) -> UsageFolderRead<CodexUsageReading> {
        let home = URL(fileURLWithPath: folder, isDirectory: true)
        guard CodexAccountUsage.folderMarkers.contains(where: {
            FileManager.default.fileExists(atPath: home.appendingPathComponent($0).path)
        }) else { return .failed(.signedOut) }
        guard let executable else { return .failed(CodexAccountUsage.notInstalled) }

        let process = Process(), input = Pipe().closingOnExec(), output = Pipe().closingOnExec()
        process.executableURL = executable
        process.arguments = CodexAccountUsage.arguments
        var environment = ProcessInfo.processInfo.environment
        environment["CODEX_HOME"] = folder
        // An npm or Homebrew `codex` starts `node` from its own folder, which an app's PATH leaves out.
        environment["PATH"] = executable.deletingLastPathComponent().path + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
        process.environment = environment
        // Away from any project, whose own Codex settings would apply.
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return .failed(CodexAccountUsage.noAnswer) }
        let deadline = Date().addingTimeInterval(timeout)

        // A Codex that has already exited must not end Herdly with SIGPIPE.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        try? input.fileHandleForWriting.write(contentsOf: CodexAccountUsage.requests(version: version))
        let replies = collect(output.fileHandleForReading.fileDescriptor, until: deadline)
        // Closing stdin lets Codex exit by itself; stop it only if it doesn't.
        try? input.fileHandleForWriting.close()
        stop(process)
        return replies.read()
    }

    private static func collect(_ descriptor: Int32, until deadline: Date) -> CodexAccountUsage.Replies {
        var replies = CodexAccountUsage.Replies()
        var pending = Data(), total = 0
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while !replies.complete, total <= CodexAccountUsage.maximumReplyBytes {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { break }
            var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, Int32(left * 1000) + 1)
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else { break }
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            total += count
            pending.append(contentsOf: buffer[0..<count])
            while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                replies.add(line: Data(pending[pending.startIndex..<end]))
                pending = Data(pending[pending.index(after: end)...])
            }
        }
        return replies
    }

    private static func stop(_ process: Process) {
        func exits(within seconds: Double) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while ChildExit.status(of: process) == nil {
                guard Date() < deadline else { return false }
                Thread.sleep(forTimeInterval: 0.02)
            }
            return true
        }
        if exits(within: 10) { return }
        process.terminate()
        if !exits(within: 2) { kill(process.processIdentifier, SIGKILL) }
    }
}
