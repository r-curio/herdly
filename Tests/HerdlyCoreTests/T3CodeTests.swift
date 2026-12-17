import Foundation
import SQLite3
import Testing
@testable import HerdlyCore

// T3 Code sessions (ADR 0030): recognising them, the join to their thread, the read marker, and Open's plan.

private let session = "c78c1fab-22db-4899-aa3f-4297b55c00b8"
private let other = "6fc557a8-186a-463c-9ecc-e22e313a37f8"
private let environment = "ced1df29-0351-4f62-b42b-87f94893f685"

/// A copy of the tables and columns Herdly reads, in a fresh folder.
private final class Store {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-t3-\(UUID().uuidString)", isDirectory: true)
    var reader: T3CodeStore { T3CodeStore(directory: directory) }
    var database: URL { directory.appendingPathComponent(T3CodeStore.databaseName) }

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try run("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE orchestration_v2_projection_provider_threads (provider_thread_id TEXT PRIMARY KEY, thread_id TEXT, payload_json TEXT NOT NULL);
            CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT PRIMARY KEY, deleted_at TEXT, payload_json TEXT NOT NULL);
            CREATE TABLE orchestration_v2_projection_runs (run_id TEXT PRIMARY KEY, thread_id TEXT NOT NULL, ordinal INTEGER NOT NULL, completed_at TEXT);
            """)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    func run(_ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open(database.path, &handle) == SQLITE_OK)
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    }

    func add(_ native: String, thread: String, visited: String? = nil, opened: Int? = nil, completed: [String?] = [],
             deleted: Bool = false) throws {
        let visit = visited.map { "\"\($0)\"" } ?? "null"
        let opens = opened.map { "{\"openedAt\":\($0)}" } ?? "null"
        try run("""
            INSERT INTO orchestration_v2_projection_provider_threads VALUES ('\(UUID().uuidString)', '\(thread)', '{"nativeThreadRef":{"nativeId":"\(native)"}}');
            INSERT OR IGNORE INTO orchestration_v2_projection_threads VALUES ('\(thread)', \(deleted ? "'2026-12-17T00:00:00.000Z'" : "NULL"), '{"lastVisitedAt":\(visit),"opens":\(opens)}');
            """)
        for (ordinal, time) in completed.enumerated() {
            try run("INSERT INTO orchestration_v2_projection_runs VALUES ('\(UUID().uuidString)', '\(thread)', \(ordinal), \(time.map { "'\($0)'" } ?? "NULL"));")
        }
    }
}

private func time(_ text: String) -> Double { RolloutTimestamp.parse(text)! }

@Test func claudeRegistryNamesT3CodeAsTheHostOnlyForItsEntrypoint() {
    #expect(ClaudeSessionHost(entrypoint: "t3-code") == .t3Code)
    #expect(ClaudeSessionHost(entrypoint: "claude-desktop") == .claudeDesktop)
    for value: Any? in [nil, "cli", "T3-Code", "t3", 3] { #expect(ClaudeSessionHost(entrypoint: value) == .terminal) }
}

@Test func t3CodeStoreJoinsASessionToItsThread() throws {
    let store = try Store()
    try store.add(session, thread: "thread-a", visited: "2026-12-17T04:03:17.500Z",
                  opened: 1_797_480_213_560, completed: ["2026-12-17T03:00:33.446Z", "2026-12-17T04:03:17.492Z"])
    // Its latest run is still going: the earlier completion is not this thread's latest.
    try store.add(other, thread: "thread-b", completed: ["2026-12-17T03:00:33.446Z", nil])
    let threads = try #require(store.reader.threads(for: [session.uppercased()]))
    #expect(threads == [session: T3CodeThread(threadID: "thread-a", lastVisitedAt: time("2026-12-17T04:03:17.500Z"),
                                              completedAt: time("2026-12-17T04:03:17.492Z"), openedAt: 1_797_480_213.56)])
    #expect(store.reader.threads(for: [other]) == [other: T3CodeThread(threadID: "thread-b")])
    #expect(store.reader.threads(for: [UUID().uuidString]) == [:])
    #expect(store.reader.threads(for: []) == [:])
}

@Test func t3CodeStoreLeavesOutAmbiguousAndDeletedThreads() throws {
    let store = try Store()
    try store.add(session, thread: "thread-a")
    try store.add(session, thread: "thread-b")
    try store.add(other, thread: "thread-c", deleted: true)
    #expect(store.reader.threads(for: [session, other]) == [:])
    // The same thread named twice is still one exact thread.
    let twice = try Store()
    try twice.add(session, thread: "thread-a")
    try twice.add(session, thread: "thread-a")
    #expect(twice.reader.threads(for: [session])?[session]?.threadID == "thread-a")
}

@Test func t3CodeStoreSkipsMalformedRowsAndRefusesAnUnknownLayout() throws {
    let store = try Store()
    try store.run("""
        INSERT INTO orchestration_v2_projection_provider_threads VALUES ('bad', 'thread-x', 'not json');
        INSERT INTO orchestration_v2_projection_threads VALUES ('thread-x', NULL, '{');
        """)
    try store.add(session, thread: "thread-a", visited: "yesterday", opened: 2000)
    #expect(store.reader.threads(for: [session]) == [session: T3CodeThread(threadID: "thread-a", openedAt: 2)])
    #expect(store.reader.lastOpenedThread() == "thread-a")
    try store.run("DROP TABLE orchestration_v2_projection_runs;")
    #expect(store.reader.threads(for: [session]) == nil)
}

@Test func t3CodeStoreReadsNothingFromAMissingSymlinkedOrForeignFile() throws {
    let store = try Store()
    try store.add(session, thread: "thread-a")
    let folder = store.directory.appendingPathComponent("elsewhere", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let reader = T3CodeStore(directory: folder)
    #expect(reader.threads(for: [session]) == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    let file = folder.appendingPathComponent(T3CodeStore.databaseName)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: store.database)
    #expect(reader.threads(for: [session]) == nil)
    try FileManager.default.removeItem(at: file)
    try Data("not a database, but long enough to look at".utf8).write(to: file)
    #expect(reader.threads(for: [session]) == nil)
    #expect(store.reader.threads(for: Set((0...T3CodeStore.maximumSessions).map(String.init))) == nil)
}

@Test func t3CodeStoreReadsTheLastOpenedThread() throws {
    let store = try Store()
    #expect(store.reader.lastOpenedThread() == nil)
    try store.add(session, thread: "thread-a", opened: 1_797_480_536_800)
    try store.add(other, thread: "thread-b", opened: 1_797_480_419_724)
    #expect(store.reader.lastOpenedThread() == "thread-a")
    #expect(store.reader.openedAt(threadID: "thread-a") == 1_797_480_536.8)
    #expect(store.reader.openedAt(threadID: "missing") == nil)
    try store.add(UUID().uuidString, thread: "thread-c", opened: 1_797_480_536_800)
    #expect(store.reader.lastOpenedThread() == nil)
}

@Test func t3CodeEnvironmentIDMustBeAPlainID() throws {
    let store = try Store()
    let file = store.directory.appendingPathComponent(T3CodeStore.environmentFileName)
    #expect(store.reader.environmentID() == nil)
    try Data((environment + "\n").utf8).write(to: file)
    #expect(store.reader.environmentID() == environment)
    for bad in ["", "a/b", "../x", "a b", String(repeating: "a", count: 65)] {
        try Data(bad.utf8).write(to: file)
        #expect(store.reader.environmentID() == nil)
    }
}

@Test func t3CodeLinkNamesTheExactThread() {
    #expect(T3Code.threadURL(environmentID: environment, threadID: "3ed792fe-93a8-4982-ab10-f2d9d8638306")?.absoluteString
            == "t3code://threads/\(environment)/3ed792fe-93a8-4982-ab10-f2d9d8638306")
    // A delegated task's id holds ":" and an escape of its own, which must survive T3 Code's decoding.
    let delegated = "thread:delegated-task:command%3Amcp%3A38:delegate-task%3Abuild"
    let link = T3Code.threadURL(environmentID: environment, threadID: delegated)
    #expect(link?.absoluteString.hasSuffix("/thread%3Adelegated-task%3Acommand%253Amcp%253A38%3Adelegate-task%253Abuild") == true)
    #expect(link?.absoluteString.split(separator: "/").last.flatMap { String($0).removingPercentEncoding } == delegated)
    #expect(T3Code.threadURL(environmentID: environment, threadID: "a/b?prompt=x")?.absoluteString.hasSuffix("/a%2Fb%3Fprompt%3Dx") == true)
    for bad in ["", ".", ".."] { #expect(T3Code.threadURL(environmentID: environment, threadID: bad) == nil) }
    #expect(T3Code.threadURL(environmentID: "a/b", threadID: "x") == nil)
}

@Test func t3CodeResultIsReadOnlyOnceTheMarkerReachesTheLatestRun() {
    func read(_ arrived: Double, completed: Double?, visited: Double?, opened: Double? = nil) -> Bool {
        T3CodeReadAcknowledgment.isRead(arrivedAt: arrived, thread: T3CodeThread(
            threadID: "t", lastVisitedAt: visited, completedAt: completed, openedAt: opened))
    }
    // Recorded 2026-12-17: results are seen up to 2.5 s after T3 Code's completion, or just before it.
    #expect(read(1002.5, completed: 1000, visited: 1000.01))
    #expect(read(999.8, completed: 1000, visited: 1000.01))
    // Never viewed since, marked unread (just before the completion), still running, never viewed.
    #expect(!read(1001, completed: 1000, visited: 400, opened: 390))
    #expect(!read(1001, completed: 1000, visited: 999.999, opened: 1005))
    #expect(!read(1001, completed: nil, visited: 1002))
    #expect(!read(1001, completed: 1000, visited: nil))
    // Long after the latest run: a turn T3 Code has no run for, or one Herdly saw late. Only opening the
    // thread after it arrived clears it.
    #expect(read(1060, completed: 1000, visited: 1000.01))
    #expect(!read(1060.1, completed: 1000, visited: 1000.01, opened: 1030))
    #expect(read(1060.1, completed: 1000, visited: 1000.01, opened: 1070))
    #expect(!read(.nan, completed: 1000, visited: 1001))
}

@Test func t3CodeOpenHolderTrustsOnlyACompleteRegistry() {
    func holder(complete: Bool = true, holders: Int, t3: Bool = false, listed: Bool = true) -> T3CodeOpen.Holder {
        .claude(complete: complete, holders: holders, t3Holder: t3, listedAnywhere: listed)
    }
    #expect(holder(holders: 1, t3: true) == .t3Code)
    #expect(holder(holders: 0, listed: false) == .ended)
    #expect(holder(holders: 0, listed: true) == .elsewhereOrUnknown)
    // Resumed in a terminal, held twice, or not fully read.
    #expect(holder(holders: 1) == .elsewhereOrUnknown)
    #expect(holder(holders: 2, t3: true) == .elsewhereOrUnknown)
    #expect(holder(complete: false, holders: 1, t3: true) == .elsewhereOrUnknown)
    #expect(holder(complete: false, holders: 0, listed: false) == .elsewhereOrUnknown)
}

@Test func t3CodeOpenPlanReachesOnlyAnExactThread() throws {
    let link = try #require(T3Code.threadURL(environmentID: environment, threadID: "thread-a"))
    #expect(T3CodeOpen.plan(holder: .t3Code, link: link, running: true) == .exact(link))
    #expect(T3CodeOpen.plan(holder: .ended, link: link, running: true) == .exact(link))
    #expect(T3CodeOpen.plan(holder: .t3Code, link: nil, running: true) == .raise)
    #expect(T3CodeOpen.plan(holder: .ended, link: nil, running: true) == .unavailable(.sessionEnded))
    #expect(T3CodeOpen.plan(holder: .ended, link: nil, running: false) == .unavailable(.t3CodeNotRunning))
    #expect(T3CodeOpen.plan(holder: .elsewhereOrUnknown, link: link, running: true) == .unavailable(.appNotIdentified))
}

@Test func t3CodeOpenVerifiesAndRecordsItsResult() {
    #expect(T3CodeOpen.verified(openedAt: 100.2, clickedAt: 100, wasLastOpened: false))
    #expect(!T3CodeOpen.verified(openedAt: 99, clickedAt: 100, wasLastOpened: false))
    #expect(!T3CodeOpen.verified(openedAt: nil, clickedAt: 100, wasLastOpened: false))
    #expect(T3CodeOpen.verified(openedAt: 50, clickedAt: 100, wasLastOpened: true))
    #expect(T3CodeOpen.Result.opened.handsBackRequest && T3CodeOpen.Result.raised.handsBackRequest)
    #expect(!T3CodeOpen.Result.unavailable(.t3CodeNotRunning).handsBackRequest)
    #expect(T3CodeOpen.Result.opened.recorded == .opened)
    #expect(T3CodeOpen.Result.raised.recorded.unavailableLine
            == "Herdly couldn't find this session in T3 Code, so it brought T3 Code forward.")
    #expect(T3CodeOpen.Result.unavailable(.t3CodeNotRunning).recorded.unavailableLine == "T3 Code isn't running.")
}

@Test func codexSessionsT3CodeRunsNeedT3CodeNotTheCodexApp() throws {
    func rollout(originator: String) throws -> Data {
        let lines: [[String: Any]] = [
            ["type": "session_meta", "payload": ["id": session, "source": "vscode", "originator": originator]],
            ["type": "event_msg", "timestamp": "2026-12-17T04:00:00.000Z", "payload": ["type": "task_started", "turn_id": other]]]
        return try lines.map { try JSONSerialization.data(withJSONObject: $0) }.reduce(into: Data()) { $0 += $1 + Data("\n".utf8) }
    }
    let inT3Code = try #require(SessionDiscovery.parse(try rollout(originator: "T3 Code")))
    let inCodexApp = try #require(SessionDiscovery.parse(try rollout(originator: "Codex Desktop")))
    #expect(inT3Code.inT3Code && !inCodexApp.inT3Code)
    func running(desktop: Bool, t3: Bool) -> [UUID] {
        SessionDiscovery.running([inT3Code], liveness: SessionLiveness(desktopRunning: desktop, cliProcessRunning: false,
                                                                       cliSessionsInGhostty: [], sessionEnds: [:], t3CodeRunning: t3)).map(\.session)
    }
    #expect(running(desktop: true, t3: false).isEmpty)
    #expect(running(desktop: false, t3: true) == [inT3Code.session])
}

@Test func anOpenedT3CodeRowSaysWhereItRuns() {
    func place(_ source: AgentSource, _ surface: AgentSurface, inT3Code: Bool) -> String {
        let identity = AgentSessionIdentity(source: source, sourceScope: "/root", session: session, surface: surface)
        return RunningRowDetails.make(AgentRunning(session: identity, turn: "t", arrivedAt: 1), host: nil, inT3Code: inT3Code, now: 2).place
    }
    #expect(place(.claude, .cli, inT3Code: true) == "Claude Code · T3 Code")
    #expect(place(.codex, .desktop, inT3Code: true) == "Codex · T3 Code")
    #expect(place(.codex, .desktop, inT3Code: false) == "Codex Desktop")
}
