import Foundation

public enum DesktopEvent: Equatable, Sendable {
    case sessionStarted(session: UUID, receivedAt: String)
    case turnStarted(session: UUID, turn: UUID, receivedAt: String)
    case promptSubmitted(session: UUID, turn: UUID, prompt: String?, receivedAt: String)
    case toolStarted(session: UUID, turn: UUID, useID: String, action: ToolAction?, capturedAt: Double)
    case toolCompleted(session: UUID, turn: UUID, useID: String, capturedAt: Double)
    case turnCompleted(session: UUID, turn: UUID, receivedAt: String)
    case sessionEnded(session: UUID, receivedAt: String)

    public var session: UUID {
        switch self {
        case let .sessionStarted(session, _), let .turnStarted(session, _, _),
             let .promptSubmitted(session, _, _, _), let .toolStarted(session, _, _, _, _),
             let .toolCompleted(session, _, _, _), let .turnCompleted(session, _, _),
             let .sessionEnded(session, _): return session
        }
    }
}

public struct ToolAction: Equatable, Sendable {
    public let rowText: String
    public let fullText: String
    /// True for a shell command, whose row text is a shortened copy of the command (D11).
    public let isCommand: Bool
    /// The tool name and input this action was read from, so an adapter can hand the call on whole.
    public let name: String
    public let input: [String: String]

    public init?(name: String, input: [String: String]) {
        self.name = name
        self.input = input
        let lower = name.lowercased()
        if ["bash", "shell", "exec_command"].contains(lower), let command = Self.text(input["command"] ?? input["cmd"]) {
            fullText = command
            rowText = "running `\(Self.short(command, limit: 64))…`"
            isCommand = true
            return
        }
        isCommand = false
        if ["edit", "write", "multiedit"].contains(lower), let path = Self.text(input["file_path"] ?? input["path"]) {
            fullText = path
            rowText = "editing \(URL(fileURLWithPath: path).lastPathComponent)"
        } else if ["read", "readfile"].contains(lower), let path = Self.text(input["file_path"] ?? input["path"]) {
            fullText = path
            rowText = "reading \(URL(fileURLWithPath: path).lastPathComponent)"
        } else if ["glob", "grep", "search"].contains(lower) {
            fullText = [input["pattern"], input["path"]].compactMap(Self.text).joined(separator: " in ")
            guard !fullText.isEmpty else { return nil }
            rowText = "reading files"
        } else {
            return nil
        }
    }

    /// The running row's disclosure: a shell command is named as one; other tools keep "action".
    public var disclosureTitle: String { isCommand ? "Show full command" : "Show full action" }

    private static func text(_ value: String?) -> String? {
        guard let value else { return nil }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
    }

    private static func short(_ value: String, limit: Int) -> String {
        let oneLine = value.split(whereSeparator: \Character.isNewline).first.map(String.init) ?? value
        return String(oneLine.prefix(limit))
    }
}

public struct DesktopRunningTurn: Equatable, Identifiable, Sendable {
    public let session: UUID
    public let turn: UUID
    public let startedAt: String
    public fileprivate(set) var prompt: String? = nil
    public fileprivate(set) var action: ToolAction? = nil
    /// The turn's latest activity (#419): its prompt or a tool start or finish, nil until one is seen.
    public fileprivate(set) var activityAt: Double? = nil
    fileprivate var toolUseID: String? = nil
    public var id: TurnIdentity { TurnIdentity(session: session, turn: turn) }
    public var rowText: String? { action?.rowText ?? QuestionPrompt.display(prompt, limit: 160) }
    public var fullAction: String? { action?.fullText }
    public var fullPrompt: String? { prompt }
    public var promptIsTruncated: Bool {
        guard action == nil, let prompt else { return false }
        return QuestionPrompt.displayIsTruncated(prompt, limit: 160)
    }
}

public struct DesktopCompletion: Equatable, Identifiable, Sendable {
    public let session: UUID
    public let turn: UUID
    public let receivedAt: String
    public var id: TurnIdentity { TurnIdentity(session: session, turn: turn) }
}

/// Codex's own background jobs, which are not the user's work. Each runs as a session of its own
/// with the user's hooks, reporting SessionStart, UserPromptSubmit and tool events like any session,
/// but writes no rollout, so its row would show the bare session id. Codex submits the prompt
/// itself, and each heading is a constant in the Codex builds checked. If Codex changes one, the
/// job shows as the user's work again rather than hiding a user's session.
///
/// - Memory consolidation (CLI 0.154.0, 0.160.1 and 0.161.0, and the desktop app's bundled CLI)
///   was seen shutting down without Stop or SessionEnd, so its row would stay working.
/// - The desktop app's next-message suggestion (bundled CLI 0.163.0-alpha.11) runs after each
///   finished turn to fill the empty composer, and its Stop would queue a completion to check.
public enum CodexBackgroundJob {
    static let memoryConsolidationHeading = "## Memory Writing Agent: Phase 2 (Consolidation)"
    static let composerSuggestionHeading = "This is an app-generated request for a suggested next user message."

    public static func isBackgroundJob(prompt: String?) -> Bool {
        guard let prompt else { return false }
        return prompt.hasPrefix(memoryConsolidationHeading) || prompt.hasPrefix(composerSuggestionHeading)
    }
}

public struct DesktopState: Sendable {
    public private(set) var running: [DesktopRunningTurn] = []
    public private(set) var completed: [DesktopCompletion] = []
    /// Sessions identified as Codex's background jobs; their later events add nothing.
    private var backgroundJobs: Set<UUID> = []

    public init() {}

    public mutating func apply(_ event: DesktopEvent) {
        guard !backgroundJobs.contains(event.session) else { return }
        switch event {
        case let .sessionStarted(session, _):
            running.removeAll { $0.session == session }
        case let .turnStarted(session, turn, receivedAt):
            running.removeAll { $0.session == session }
            running.append(DesktopRunningTurn(session: session, turn: turn, startedAt: receivedAt))
        case let .promptSubmitted(session, turn, prompt, receivedAt):
            running.removeAll { $0.session == session }
            if CodexBackgroundJob.isBackgroundJob(prompt: prompt) {
                backgroundJobs.insert(session)
                return
            }
            running.append(DesktopRunningTurn(session: session, turn: turn, startedAt: receivedAt, prompt: prompt,
                                              activityAt: RolloutTimestamp.parse(receivedAt)))
        case let .toolStarted(session, turn, useID, action, capturedAt):
            guard let index = runningIndex(session, turn) else { return }
            running[index].toolUseID = useID
            running[index].action = action
            noteActivity(at: capturedAt, index: index)
        case let .toolCompleted(session, turn, useID, capturedAt):
            guard let index = runningIndex(session, turn) else { return }
            noteActivity(at: capturedAt, index: index)
            guard running[index].toolUseID == useID else { return }
            running[index].toolUseID = nil
            running[index].action = nil
        case let .turnCompleted(session, turn, receivedAt):
            running.removeAll { $0.id == TurnIdentity(session: session, turn: turn) }
            guard !completed.contains(where: { $0.id == TurnIdentity(session: session, turn: turn) }) else { return }
            completed.append(DesktopCompletion(session: session, turn: turn, receivedAt: receivedAt))
        case let .sessionEnded(session, _):
            running.removeAll { $0.session == session }
        }
    }

    /// A tool event captured before `toolEventsSince` restores no action (actions are not restored
    /// across a restart), but it still happened, so it still counts as the turn's activity (#419).
    public static func replay(_ events: [DesktopEvent], toolEventsSince: Double = -.infinity) -> DesktopState {
        var state = DesktopState()
        events.forEach { event in
            switch event {
            case let .toolStarted(session, turn, _, _, capturedAt), let .toolCompleted(session, turn, _, capturedAt):
                if capturedAt >= toolEventsSince {
                    state.apply(event)
                } else if let index = state.runningIndex(session, turn) {
                    state.noteActivity(at: capturedAt, index: index)
                }
            default: state.apply(event)
            }
        }
        return state
    }

    private func runningIndex(_ session: UUID, _ turn: UUID) -> Int? {
        running.firstIndex { $0.session == session && $0.turn == turn }
    }

    /// Moves a running turn's activity time forward. A missing or unreadable capture time (the reader
    /// gives 0) adds nothing.
    private mutating func noteActivity(at time: Double, index: Int) {
        guard time.isFinite, time > 0 else { return }
        running[index].activityAt = max(running[index].activityAt ?? time, time)
    }
}

/// Each hook record as a reader last decoded it, with the bytes it was decoded from: the bytes of an
/// unchanged file are already kept (`HookFileCache`), and decoding them again every scan was most of
/// the cost of reading them. A record is reused only for exactly the same bytes, so whatever a
/// caller's cache holds or lacks, it gets what decoding its own bytes would give.
///
/// A reader brackets each scan of a directory with `begin` and `end`: what that scan did not read
/// (a pruned record, one that left the window) is dropped at its end, so no more is held than one
/// scan reads. The bytes held are the buffers `HookFileCache` holds for the same files, shared, not
/// copies. As a backstop a directory past `maximumEntries` records starts over, and so does
/// everything past `maximumDirectories` directories.
final class DecodedHookRecords<Record: Sendable>: @unchecked Sendable {
    private struct Entry {
        let bytes: Data
        let record: Record?
        /// The last scan that read it.
        var scan: UInt64
    }

    private let maximumEntries: Int
    private let maximumDirectories: Int

    // Invariant for `@unchecked Sendable`: every property below is only touched while holding `lock`.
    private let lock = NSLock()
    private var directories: [String: [String: Entry]] = [:]
    private var decodes: [String: Int] = [:]
    private var scans: UInt64 = 0

    init(maximumEntries: Int, maximumDirectories: Int = 16) {
        self.maximumEntries = maximumEntries
        self.maximumDirectories = maximumDirectories
    }

    /// Starts a scan; pass the result to `record` and `end`.
    func begin() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        scans += 1
        return scans
    }

    /// The record of the file at `path`, directly in `directory`, whose contents are `bytes`.
    func record(_ path: String, in directory: URL, scan: UInt64, bytes: Data, decode: () -> Record?) -> Record? {
        let key = directory.path
        lock.lock()
        if let kept = directories[key]?[path], kept.bytes == bytes {
            if kept.scan != scan { directories[key]?[path]?.scan = scan }
            lock.unlock()
            return kept.record
        }
        lock.unlock()
        let record = decode()
        lock.lock(); defer { lock.unlock() }
        if directories[key] == nil, directories.count >= maximumDirectories {
            directories.removeAll()
            decodes.removeAll()
        }
        if directories[key]?[path] == nil, (directories[key]?.count ?? 0) >= maximumEntries { directories[key] = [:] }
        directories[key, default: [:]][path] = Entry(bytes: bytes, record: record, scan: scan)
        decodes[key, default: 0] += 1
        return record
    }

    /// Ends `scan` of `directory`: drops every record of it that the scan did not read.
    func end(_ scan: UInt64, in directory: URL) {
        let key = directory.path
        lock.lock(); defer { lock.unlock() }
        guard let entries = directories[key], entries.contains(where: { $0.value.scan != scan }) else { return }
        directories[key] = entries.filter { $0.value.scan == scan }
    }

    /// Drops every record of `directory`, for one that can no longer be read.
    func forget(_ directory: URL) {
        lock.lock(); defer { lock.unlock() }
        directories[directory.path] = nil
    }

    /// How many records of `directory` are held, for tests.
    func count(in directory: URL) -> Int {
        lock.lock(); defer { lock.unlock() }
        return directories[directory.path]?.count ?? 0
    }

    /// How many records in `directory` were decoded rather than reused, for tests.
    func decodes(in directory: URL) -> Int {
        lock.lock(); defer { lock.unlock() }
        return decodes[directory.path] ?? 0
    }
}

public enum DesktopEventReader {
    /// A hook input is capped at 64 KiB; normalized metadata and JSON escaping can make its record larger.
    public static let maximumRecordSize = 128 * 1024

    private struct Record: Decodable, Sendable {
        let hook_event_name: String
        let session_id: UUID
        let turn_id: UUID?
        let received_at: String
        let captured_at: Double?
        let prompt: String?
        let tool_name: String?
        let tool_use_id: String?
        let tool_input: [String: String]?
    }

    private static let decoded = DecodedHookRecords<Record>(maximumEntries: 2 * HookEventListing.maximumRecords)

    /// Replays only the newest `HookEventListing.maximumRecords` records; an overgrown or
    /// unreadable directory yields no events.
    public static func read(from directory: URL) -> [DesktopEvent] {
        read(from: directory, cache: HookFileCache()).events
    }

    /// `read(from:)`, reusing record bytes from `cache` (usually the same scan's
    /// `ReminderScan.hookCache`) while their files are unchanged.
    public static func read(from directory: URL, cache: HookFileCache) -> (events: [DesktopEvent], cache: HookFileCache) {
        var next = HookFileCache()
        guard let listing = HookEventListing.listing(in: directory) else {
            decoded.forget(directory)
            return ([], next)
        }
        let scan = decoded.begin()
        defer { decoded.end(scan, in: directory) }
        let events: [DesktopEvent] = listing.records
            .compactMap { url -> (Record, String)? in
                guard let data = cache.bytes(url, limit: maximumRecordSize, next: &next),
                      let record = decoded.record(url.path, in: directory, scan: scan, bytes: data, decode: {
                          try? JSONDecoder().decode(Record.self, from: data)
                      }) else { return nil }
                return (record, url.lastPathComponent)
            }
            .sorted {
                let left = $0.0.captured_at ?? RolloutTimestamp.parse($0.0.received_at)
                let right = $1.0.captured_at ?? RolloutTimestamp.parse($1.0.received_at)
                if let left, let right, left != right { return left < right }
                return $0.0.received_at == $1.0.received_at ? $0.1 < $1.1 : $0.0.received_at < $1.0.received_at
            }
            .compactMap { source in
                let record = source.0
                switch record.hook_event_name {
                case "SessionStart": return .sessionStarted(session: record.session_id, receivedAt: record.received_at)
                case "UserPromptSubmit":
                    guard let turn = record.turn_id else { return nil }
                    return .promptSubmitted(session: record.session_id, turn: turn, prompt: record.prompt, receivedAt: record.received_at)
                case "PreToolUse":
                    guard let turn = record.turn_id, let name = record.tool_name, let useID = record.tool_use_id else { return nil }
                    return .toolStarted(session: record.session_id, turn: turn, useID: useID,
                                        action: ToolAction(name: name, input: record.tool_input ?? [:]),
                                        capturedAt: record.captured_at ?? RolloutTimestamp.parse(record.received_at) ?? 0)
                case "PostToolUse":
                    guard let turn = record.turn_id, let useID = record.tool_use_id else { return nil }
                    return .toolCompleted(session: record.session_id, turn: turn, useID: useID,
                                          capturedAt: record.captured_at ?? RolloutTimestamp.parse(record.received_at) ?? 0)
                case "Stop":
                    guard let turn = record.turn_id else { return nil }
                    return .turnCompleted(session: record.session_id, turn: turn, receivedAt: record.received_at)
                case "SessionEnd": return .sessionEnded(session: record.session_id, receivedAt: record.received_at)
                default: return nil
                }
            }
        return (events, next)
    }
}
