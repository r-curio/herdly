import Darwin
import Foundation

// One start's private folder (#518). Terminal.app and the Herdr app are only ever given a path Herdly named
// itself; the user's folder, the program and the prompt travel as JSON values from here into `chdir` and
// `execve`, so no shell parses them. The launcher is Herdly's own helper, because a Mac without the Command
// Line Tools has no python3.

/// What the launcher becomes.
public struct SessionStartRequest: Codable, Equatable, Sendable {
    public let folder: String
    public let arguments: [String]

    public init(folder: String, arguments: [String]) {
        self.folder = folder
        self.arguments = arguments
    }

    var isValid: Bool {
        folder.hasPrefix("/") && arguments.first?.hasPrefix("/") == true && arguments.count <= 8
            && !([folder] + arguments).contains { $0.utf8.contains(0) }
    }
}

/// What the launcher noted just before it became the agent: the process keeps its pid and start time.
public struct SessionStartLaunch: Codable, Equatable, Sendable {
    public let pid: Int32
    /// Seconds since 1970, from the kernel.
    public let processStart: Double
    /// `/dev/ttysNNN`.
    public let tty: String?

    public init(pid: Int32, processStart: Double, tty: String?) {
        self.pid = pid
        self.processStart = processStart
        self.tty = tty
    }
}

public struct SessionStartFiles: Equatable, Sendable {
    /// Argument that makes `HerdlyHook` the launcher; the start's folder follows it.
    public static let launcherArgument = "--start-session"
    static let maximumSize = 64 * 1024

    /// Fixed text: it names only what lies beside it.
    static let script = """
    #!/bin/sh
    here=${0%/*}
    exec "$here/launch" \(launcherArgument) "$here"

    """

    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// The file Terminal.app opens.
    public var command: URL { folder.appendingPathComponent("start.command") }
    /// A link to the bundled helper, so no other path is ever shell text.
    var launcher: URL { folder.appendingPathComponent("launch") }
    var request: URL { folder.appendingPathComponent("request.json") }
    var launchRecord: URL { folder.appendingPathComponent("launched.json") }

    /// The command a terminal that takes an argument list runs.
    public var launcherArguments: [String] { [launcher.path, Self.launcherArgument, folder.path] }

    /// Every start's parent, in Herdly's support folder.
    public static func parent(in support: URL) -> URL {
        support.appendingPathComponent("session-starts", isDirectory: true)
    }

    /// Writes one start's folder, owner-only; nil when any part fails, with nothing left behind.
    public static func prepare(_ request: SessionStartRequest, id: UUID, helper: URL, support: URL) -> SessionStartFiles? {
        let parent = parent(in: support)
        let files = SessionStartFiles(folder: parent.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true))
        let manager = FileManager.default, owner: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        guard request.isValid, let data = try? JSONEncoder().encode(request), data.count <= maximumSize,
              (try? manager.createDirectory(at: parent, withIntermediateDirectories: true, attributes: owner)) != nil,
              isPrivateFolder(parent),
              (try? manager.createDirectory(at: files.folder, withIntermediateDirectories: false, attributes: owner)) != nil
        else { return nil }
        guard write(data, to: files.request, mode: 0o600), write(Data(script.utf8), to: files.command, mode: 0o700),
              (try? manager.createSymbolicLink(at: files.launcher, withDestinationURL: helper)) != nil else {
            files.remove()
            return nil
        }
        return files
    }

    /// The launcher's side: the request, usable once. Its files are gone before the agent runs.
    public func take() -> SessionStartRequest? {
        guard Self.isPrivateFolder(folder), let data = SafeFile.read(request, limit: Self.maximumSize),
              // Only one launcher can remove it.
              unlink(request.path) == 0,
              let value = try? JSONDecoder().decode(SessionStartRequest.self, from: data), value.isValid else { return nil }
        unlink(command.path)
        unlink(launcher.path)
        return value
    }

    /// The launcher's last note before it becomes the agent.
    @discardableResult
    public func record(_ launch: SessionStartLaunch) -> Bool {
        let partial = folder.appendingPathComponent("launched.partial")
        guard let data = try? JSONEncoder().encode(launch), Self.write(data, to: partial, mode: 0o600) else { return false }
        return rename(partial.path, launchRecord.path) == 0
    }

    /// Nil until the launcher has run.
    public func launch() -> SessionStartLaunch? {
        SafeFile.read(launchRecord, limit: Self.maximumSize).flatMap { try? JSONDecoder().decode(SessionStartLaunch.self, from: $0) }
    }

    public func remove() { try? FileManager.default.removeItem(at: folder) }

    /// Clears what earlier runs of Herdly left, such as a start its terminal never ran.
    public static func removeAll(in support: URL) { try? FileManager.default.removeItem(at: parent(in: support)) }

    private static func write(_ data: Data, to url: URL, mode: mode_t) -> Bool {
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard descriptor >= 0 else { return false }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        return (try? file.write(contentsOf: data)) != nil && fchmod(descriptor, mode) == 0
    }

    private static func isPrivateFolder(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid()
            && info.st_mode & 0o077 == 0
    }
}
