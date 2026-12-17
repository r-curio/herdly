import Foundation
import SQLite3

// T3 Code sessions (docs/evidence/t3-code-sessions.md, ADR 0030). T3 Code runs Claude Code and Codex
// itself, with the user's hooks, so its sessions reach Herdly like any other but with no terminal. Its
// own state names, for each agent session, the T3 Code thread that shows it, when the user last viewed
// that thread, and when its latest run completed. Herdly reads only those fields, to open the exact
// thread through T3 Code's link and to clear a result T3 Code itself counts as read. The state and the
// link are T3 Code internals, not a documented interface, so every reading fails closed: anything
// unexpected leaves the session without an exact target and acknowledges nothing.

/// The T3 Code thread that shows one agent session.
public struct T3CodeThread: Equatable, Sendable {
    public let threadID: String
    /// T3 Code's read marker. It advances only while the thread is shown in a visible, focused T3 Code
    /// window, or when the user marks the thread read. Marking it unread moves it back.
    public let lastVisitedAt: Double?
    /// When the thread's latest run completed, nil while it has not, or when there is none.
    public let completedAt: Double?
    /// When the user last opened the thread.
    public let openedAt: Double?

    public init(threadID: String, lastVisitedAt: Double? = nil, completedAt: Double? = nil, openedAt: Double? = nil) {
        self.openedAt = openedAt
        self.threadID = threadID
        self.lastVisitedAt = lastVisitedAt
        self.completedAt = completedAt
    }
}

/// Where T3 Code keeps its state and how its sessions are recognised.
public enum T3Code {
    public static let bundleIdentifier = "com.t3tools.t3code"
    public static let displayName = "T3 Code"
    /// `entrypoint` in Claude's session registry for a session T3 Code runs.
    public static let claudeEntrypoint = "t3-code"
    /// `originator` in a Codex rollout's header for a session T3 Code runs. Its `source` reads `vscode`,
    /// as the Codex desktop app's does, so only the originator tells the two apart.
    public static let codexOriginator = "T3 Code"

    /// T3 Code's state folder for the current user. A `T3CODE_HOME` set for T3 Code is not followed.
    public static var defaultStateDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata", isDirectory: true)
    }

    /// T3 Code's link to one thread in the environment this Mac runs, nil for ids it could not name
    /// exactly. Thread ids can hold ":" and "%", so each id is escaped as one path component.
    public static func threadURL(environmentID: String, threadID: String) -> URL? {
        guard isEnvironmentID(environmentID), (1...1024).contains(threadID.utf8.count), threadID != ".", threadID != "..",
              let thread = threadID.addingPercentEncoding(withAllowedCharacters: component) else { return nil }
        return URL(string: "t3code://threads/\(environmentID)/\(thread)")
    }

    static func isEnvironmentID(_ value: String) -> Bool {
        (1...64).contains(value.utf8.count)
            && value.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "-" }
    }

    /// What JavaScript's `encodeURIComponent` leaves as it is, less the marks no thread id uses.
    private static let component = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
}

/// Read-only access to the few fields Herdly uses from T3 Code's state. Call it off the main actor and
/// only while T3 Code runs: T3 Code owns the database, and opening it then creates no file.
public struct T3CodeStore: Sendable {
    public static let databaseName = "statev2.sqlite"
    public static let environmentFileName = "environment-id"
    /// Sessions looked up in one read.
    public static let maximumSessions = 500
    /// How long a read waits for T3 Code's own writes before it gives up.
    static let busyMilliseconds: Int32 = 100

    let directory: URL

    public init(directory: URL = T3Code.defaultStateDirectory) {
        self.directory = directory
    }

    /// The id of the environment this Mac's T3 Code runs, nil when unreadable or not an id.
    public func environmentID() -> String? {
        guard let data = SafeFile.read(directory.appendingPathComponent(Self.environmentFileName), limit: 256),
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              T3Code.isEnvironmentID(text) else { return nil }
        return text
    }

    /// The thread of each of `sessions` (agent session ids, compared case-insensitively), by lowercased
    /// id. A session no thread names, or that two threads name, is left out. Nil when the state could
    /// not be read, which says nothing about any session.
    public func threads(for sessions: Set<String>) -> [String: T3CodeThread]? {
        let wanted = Set(sessions.map { $0.lowercased() }).sorted()
        guard !wanted.isEmpty else { return [:] }
        guard wanted.count <= Self.maximumSessions else { return nil }
        // Each CASE keeps a malformed row from failing the whole read.
        let sql = """
            SELECT lower(CASE WHEN json_valid(p.payload_json)
                         THEN json_extract(p.payload_json, '$.nativeThreadRef.nativeId') END) AS native,
                   t.thread_id,
                   CASE WHEN json_valid(t.payload_json) THEN json_extract(t.payload_json, '$.lastVisitedAt') END,
                   (SELECT r.completed_at FROM orchestration_v2_projection_runs r WHERE r.thread_id = t.thread_id
                    ORDER BY r.ordinal DESC LIMIT 1),
                   CASE WHEN json_valid(t.payload_json) THEN json_extract(t.payload_json, '$.opens.openedAt') END
            FROM orchestration_v2_projection_provider_threads p
            JOIN orchestration_v2_projection_threads t ON t.thread_id = p.thread_id
            WHERE t.deleted_at IS NULL AND native IN (\(wanted.map { _ in "?" }.joined(separator: ",")))
            """
        guard let rows = query(sql, wanted) else { return nil }
        var found: [String: T3CodeThread] = [:]
        var ambiguous: Set<String> = []
        for row in rows {
            guard let native = row[0], let thread = row[1] else { continue }
            if let known = found[native], known.threadID != thread { ambiguous.insert(native) }
            found[native] = T3CodeThread(threadID: thread, lastVisitedAt: row[2].flatMap(RolloutTimestamp.parse),
                                         completedAt: row[3].flatMap(RolloutTimestamp.parse), openedAt: seconds(row[4]))
        }
        return found.filter { !ambiguous.contains($0.key) }
    }

    /// The thread T3 Code opened last, nil when unreadable or when two share the latest time.
    public func lastOpenedThread() -> String? {
        let opened = "CASE WHEN json_valid(payload_json) THEN json_extract(payload_json, '$.opens.openedAt') END"
        guard let rows = query("SELECT thread_id, \(opened) AS opened FROM orchestration_v2_projection_threads "
                               + "WHERE opened IS NOT NULL ORDER BY opened DESC LIMIT 2", []),
              let first = rows.first, rows.count == 1 || rows[1][1] != first[1] else { return nil }
        return first[0]
    }

    /// When T3 Code last opened `threadID`, in seconds, nil when it never did or could not be read.
    public func openedAt(threadID: String) -> Double? {
        let rows = query("SELECT CASE WHEN json_valid(payload_json) THEN json_extract(payload_json, '$.opens.openedAt') END "
                         + "FROM orchestration_v2_projection_threads WHERE thread_id = ?", [threadID])
        return seconds(rows?.first?[0])
    }

    private func seconds(_ milliseconds: String?) -> Double? {
        guard let value = milliseconds.flatMap(Double.init), value.isFinite, value > 0 else { return nil }
        return value / 1000
    }

    /// Every row of `sql` as text, nil on any error: a partial result is never returned.
    private func query(_ sql: String, _ values: [String]) -> [[String?]]? {
        let url = directory.appendingPathComponent(Self.databaseName)
        guard let kind = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              kind.isRegularFile == true, kind.isSymbolicLink != true else { return nil }
        var database: OpaquePointer?
        defer { sqlite3_close_v2(database) }
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(database, Self.busyMilliseconds)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        // SQLITE_TRANSIENT: SQLite copies each bound string.
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, copied) == SQLITE_OK else { return nil }
        }
        var rows: [[String?]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                rows.append((0..<sqlite3_column_count(statement)).map { column in
                    sqlite3_column_text(statement, column).map { String(cString: $0) }
                })
            case SQLITE_DONE:
                return rows
            default:
                return nil
            }
        }
    }
}

/// When T3 Code's own state says the user has read a result.
public enum T3CodeReadAcknowledgment {
    /// How long after T3 Code records a run's completion Herdly may first see its result. A Claude result
    /// is dated by the scan that saw its session idle, 0.3 to 2.5 s after the completion when measured
    /// (2026-12-17); the margin covers a slow scan.
    static let observationMargin: Double = 60

    /// The thread's latest run has completed and the read marker has reached that completion: T3 Code's
    /// own rule for a read thread, so one marked unread, still running, or viewed only before the
    /// result stays queued. The result must also be that run's, not a later turn T3 Code has no run for:
    /// seen within `observationMargin` of the completion, or the thread was opened after it arrived.
    public static func isRead(arrivedAt: Double, thread: T3CodeThread) -> Bool {
        guard arrivedAt.isFinite, let completed = thread.completedAt, let visited = thread.lastVisitedAt,
              visited >= completed else { return false }
        return arrivedAt <= completed + observationMargin || thread.openedAt.map { $0 >= arrivedAt } == true
    }
}

/// What one Open of a T3 Code session does, decided from fresh readings. Pure: opening the link,
/// raising the app and reading the state belong to HerdlyApp.
public enum T3CodeOpen {
    /// How long Open waits for T3 Code to record opening the thread. It took 0.2 s when running
    /// (2026-12-17); a wider margin covers a busy Mac.
    public static let verificationTimeout: TimeInterval = 5

    /// Where the session runs at click time.
    public enum Holder: Equatable, Sendable {
        /// Running in T3 Code, and nowhere else.
        case t3Code
        /// No process holds it. T3 Code stops idle agents and keeps their threads, so it still opens.
        case ended
        /// Held by another app, held twice, or the registry is incomplete.
        case elsewhereOrUnknown

        /// A Claude session's holder from every configured root's registry.
        /// - Parameters:
        ///   - complete: every configured root was read and is available.
        ///   - holders: interactive entries across those reads that hold the session.
        ///   - t3Holder: the session's own root lists it as T3 Code's.
        ///   - listedAnywhere: any read lists the session at all, background included.
        public static func claude(complete: Bool, holders: Int, t3Holder: Bool, listedAnywhere: Bool) -> Holder {
            guard complete else { return .elsewhereOrUnknown }
            if holders == 0 { return listedAnywhere ? .elsewhereOrUnknown : .ended }
            return holders == 1 && t3Holder ? .t3Code : .elsewhereOrUnknown
        }
    }

    public enum Plan: Equatable, Sendable {
        /// Open this link, then verify T3 Code opened the thread.
        case exact(URL)
        /// Running in T3 Code with no exact thread: raise T3 Code only.
        case raise
        case unavailable(OpenUnavailableReason)
    }

    /// - Parameters:
    ///   - link: the session's exact thread link from a fresh read, nil when it has none.
    ///   - running: T3 Code is running now. Herdly never launches it.
    public static func plan(holder: Holder, link: URL?, running: Bool) -> Plan {
        if holder == .elsewhereOrUnknown { return .unavailable(.appNotIdentified) }
        guard running else { return .unavailable(.t3CodeNotRunning) }
        if let link { return .exact(link) }
        return holder == .ended ? .unavailable(.sessionEnded) : .raise
    }

    /// Whether T3 Code reached the thread: it recorded opening it at or after the click, or it was
    /// already the thread opened last, which T3 Code does not record again while it stays selected.
    public static func verified(openedAt: Double?, clickedAt: Double, wasLastOpened: Bool) -> Bool {
        if wasLastOpened { return true }
        guard let openedAt else { return false }
        return openedAt >= clickedAt - 0.05
    }

    public enum Result: Equatable, Sendable {
        case opened
        /// T3 Code was brought forward without a verified jump to the thread.
        case raised
        case unavailable(OpenUnavailableReason)

        /// Reached the session or raised its app, so an actionable request is handed back with no
        /// decision (ADR 0015, #411). An unavailable Open hands nothing back.
        public var handsBackRequest: Bool {
            if case .unavailable = self { return false }
            return true
        }

        /// The result as the card records it: the fallback's note shows, as Claude Desktop's does.
        public var recorded: TerminalOpenResult {
            switch self {
            case .opened: .opened
            case .raised: .unavailable(.t3CodeSessionNotFound)
            case .unavailable(let reason): .unavailable(reason)
            }
        }
    }
}
