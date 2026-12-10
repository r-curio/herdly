import Foundation

/// A version or build number, the only text diagnostics take from outside Herdly. Anything that
/// doesn't look like one reads "unknown", so no path, name or sentence can pass through it.
public struct DiagnosticVersion: Equatable, Sendable, Codable {
    public let text: String

    public init(_ text: String?) {
        let allowed = text.map { value in
            (1...32).contains(value.utf8.count) && value.utf8.first.map { (48...57).contains($0) } == true
                && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                    || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "+") }
        } ?? false
        self.text = allowed ? text! : "unknown"
    }

    public init(from decoder: Decoder) throws { self.init(try decoder.singleValueContainer().decode(String.self)) }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

/// An agent's connection without the reason beside it, which can hold a path.
public enum DiagnosticConnection: String, Codable, Sendable {
    case connected
    case notConfigured = "not set up"
    case awaitingRestart = "waiting for a new session"
    case permissionRequired = "needs permission"
    case repairRequired = "needs repair"
    case unsupported = "unsupported version"
    case unavailable
    case malformed = "settings can't be read"
    case conflict
    case blocked = "blocked by policy"
    case shadowed = "overridden by other settings"

    public init(_ status: CodexConnectionStatus) {
        self = switch status {
        case .unavailable: .unavailable
        case .unsupported: .unsupported
        case .notConfigured: .notConfigured
        case .repairRequired: .repairRequired
        case .connected: .connected
        case .permissionRequired: .permissionRequired
        case .configuredAwaitingRestart: .awaitingRestart
        case .malformed: .malformed
        case .conflict: .conflict
        }
    }

    public init(_ status: ClaudeConnectionStatus) {
        self = switch status {
        case .unavailable: .unavailable
        case .unsupported: .unsupported
        case .notConfigured: .notConfigured
        case .configuredAwaitingRestart: .awaitingRestart
        case .connected: .connected
        case .repairRequired: .repairRequired
        case .blockedByPolicy: .blocked
        case .shadowed: .shadowed
        case .malformed: .malformed
        case .conflict: .conflict
        }
    }
}

extension TerminalHost: Codable {}

/// Everything diagnostics can say. There is no free-text case: prompts, commands, paths, session
/// names and error descriptions have nowhere to go.
public enum DiagnosticEvent: Equatable, Sendable, Codable {
    case launched(version: DiagnosticVersion, build: DiagnosticVersion)
    /// The launch before this one ended without quitting, such as a crash, a force quit or a power loss.
    case previousLaunchEndedUnexpectedly
    case quit
    case codex(DiagnosticConnection)
    /// Claude folders are numbered in the order Settings lists them; 1 is the default folder.
    case claude(folder: Int, DiagnosticConnection)
    case terminal(TerminalHost, on: Bool)
    case updateFound(DiagnosticVersion)
    case noUpdate
    /// Sparkle's own error number, or 0 for an error that isn't Sparkle's.
    case updateFailed(code: Int)
    case installingUpdate(DiagnosticVersion)

    public var text: String {
        switch self {
        case .launched(let version, let build): "Opened Herdly \(version.text) (\(build.text))"
        case .previousLaunchEndedUnexpectedly: "Herdly didn't quit normally last time"
        case .quit: "Quit"
        case .codex(let state): "Codex: \(state.rawValue)"
        case .claude(let folder, let state): "Claude Code folder \(folder): \(state.rawValue)"
        case .terminal(let host, let on): "\(host.displayName): \(on ? "on" : "off")"
        case .updateFound(let version): "Update found: \(version.text)"
        case .noUpdate: "No update found"
        case .updateFailed(let code): "Update failed: error \(code)"
        case .installingUpdate(let version): "Installing update \(version.text)"
        }
    }
}

/// Herdly's recent events, newest last, kept on this Mac. They leave it only when the user turns on
/// "Include diagnostics" in Send Feedback and presses Send.
public struct DiagnosticLog: Equatable, Sendable, Codable {
    public struct Entry: Equatable, Sendable, Codable {
        public let at: Double
        public let event: DiagnosticEvent
    }

    /// The relay refuses more lines than this (`MAX_DIAGNOSTIC_LINES` in relay/feedback/app.py).
    public static let maximumEntries = 200
    public static let maximumAge: Double = 7 * 24 * 60 * 60

    public private(set) var entries: [Entry] = []

    public init() {}

    public mutating func record(_ event: DiagnosticEvent, at now: Double) {
        guard now.isFinite else { return }
        entries.append(Entry(at: now, event: event))
        prune(now: now)
    }

    /// A launch, after a line for a last one that has no quit.
    public mutating func recordLaunch(version: String?, build: String?, at now: Double) {
        if let last = entries.last, last.event != .quit { record(.previousLaunchEndedUnexpectedly, at: now) }
        record(.launched(version: DiagnosticVersion(version), build: DiagnosticVersion(build)), at: now)
    }

    private mutating func prune(now: Double) {
        entries.removeAll { now - $0.at > Self.maximumAge }
        if entries.count > Self.maximumEntries { entries.removeFirst(entries.count - Self.maximumEntries) }
    }

    /// Exactly what Send Feedback shows and sends.
    public func lines(timeZone: TimeZone = .current) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "MM-dd HH:mm"
        return entries.map { "\(formatter.string(from: Date(timeIntervalSince1970: $0.at)))  \($0.event.text)" }
    }
}

public enum DiagnosticLogStore {
    static let limit = 256 * 1024

    /// A missing, oversized or malformed file is an empty log; nothing depends on it.
    public static func load(from file: URL) -> DiagnosticLog {
        guard let bytes = SafeFile.read(file, limit: limit),
              let log = try? JSONDecoder().decode(DiagnosticLog.self, from: bytes),
              log.entries.count <= DiagnosticLog.maximumEntries,
              log.entries.allSatisfy({ $0.at.isFinite && abs($0.at) < 1e11 }) else { return DiagnosticLog() }
        return log
    }

    /// Replaces the file atomically, readable only by the user. A directory or symlink there is left alone.
    @discardableResult
    public static func save(_ log: DiagnosticLog, to file: URL) -> Bool {
        let manager = FileManager.default
        let directory = file.deletingLastPathComponent()
        if let type = try? manager.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType, type != .typeRegular { return false }
        guard let data = try? JSONEncoder().encode(log),
              (try? manager.createDirectory(at: directory, withIntermediateDirectories: true)) != nil else { return false }
        let temporary = directory.appendingPathComponent("." + file.lastPathComponent + ".herdly-" + UUID().uuidString)
        guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(temporary.path, file.path) == 0 else {
            try? manager.removeItem(at: temporary)
            return false
        }
        return true
    }
}
