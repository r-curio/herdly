import Foundation
import Testing
@testable import HerdlyCore

private func temporaryDirectory() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-scan-cache-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

/// Rewrites `url` in place (same inode) with `text` of the same length and restores its modification time,
/// so only a reader that reuses its cache can still see the old contents.
private func overwriteKeepingStamp(_ url: URL, with text: String) throws {
    var info = stat()
    #expect(stat(url.path, &info) == 0)
    let handle = try FileHandle(forWritingTo: url)
    try handle.write(contentsOf: Data(text.utf8))
    try handle.close()
    // Restored to the nanosecond: `Date` would round it, and the stamp would differ.
    var times = [info.st_atimespec, info.st_mtimespec]
    #expect(utimensat(AT_FDCWD, url.path, &times, 0) == 0)
    #expect(FileStamp(url, followingLinks: true) != nil)
}

@Test func anUnchangedRolloutIsReusedAndAChangedOneIsReread() throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let session = UUID(), turn = UUID()
    let start: [String: String] = ["session_id": session.uuidString, "hook_event_name": "SessionStart",
                                   "received_at": "2026-01-01T00:00:00Z"]
    try JSONSerialization.data(withJSONObject: start).write(to: root.appendingPathComponent("start.json"))
    let rollout = root.appendingPathComponent("rollout-" + session.uuidString.lowercased() + ".jsonl")
    let meta = "{\"type\":\"session_meta\",\"payload\":{\"id\":\"\(session)\",\"source\":\"cli\"}}\n"
    let done = "{\"type\":\"event_msg\",\"payload\":{\"type\":\"task_complete\",\"turn_id\":\"\(turn)\"}}\n"
    try Data(meta.utf8).write(to: rollout)

    let first = ReminderReader.scan(events: root, rollouts: root)
    #expect(first.cliSessions == [session])
    #expect(first.completed.isEmpty)
    #expect(first.rolloutCache.count == 1)

    // Same stamp: the cached read stands even though the bytes on disk are now unreadable.
    try overwriteKeepingStamp(rollout, with: String(repeating: "x", count: meta.utf8.count - 1) + "\n")
    let reused = ReminderReader.scan(events: root, rollouts: root, rolloutCache: first.rolloutCache)
    #expect(reused.cliSessions == [session])
    #expect(reused.rolloutCache.count == 1)
    // Without the cache the same bytes fail closed.
    #expect(ReminderReader.scan(events: root, rollouts: root).cliSessions.isEmpty)

    // An append changes the stamp, so the next scan rereads and sees the ended turn.
    try Data((meta + done).utf8).write(to: rollout)
    let changed = ReminderReader.scan(events: root, rollouts: root, rolloutCache: reused.rolloutCache)
    #expect(changed.cliSessions == [session])
    #expect(changed.completed == [TurnIdentity(session: session, turn: turn)])

    // A rollout no longer read is not carried forward.
    try FileManager.default.removeItem(at: rollout)
    let gone = ReminderReader.scan(events: root, rollouts: root, rolloutCache: changed.rolloutCache)
    #expect(gone.cliSessions.isEmpty)
    #expect(gone.rolloutCache.count == 0)
}

@Test func aRolloutWithAnApprovalProbeIsAlwaysReadFresh() throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let session = UUID(), turn = UUID()
    let request = ApprovalRequest(requestID: UUID(), sessionID: session, turnID: turn,
                                  details: ApprovalDetails(command: "touch MARKER"),
                                  receivedAt: Date().timeIntervalSince1970, outcome: .noDecision)
    #expect(ApprovalStore.publish(request, in: root))
    let rollout = root.appendingPathComponent("rollout-" + session.uuidString.lowercased() + ".jsonl")
    let meta = "{\"type\":\"session_meta\",\"payload\":{\"id\":\"\(session)\"}}\n"
    // Same length as `done`, so the rewrite below keeps the file's size.
    let filler = "{\"type\":\"event_msg\",\"payload\":{\"type\":\"other_event00\",\"turn_id\":\"\(turn)\"}}\n"
    let done = "{\"type\":\"event_msg\",\"payload\":{\"type\":\"task_complete\",\"turn_id\":\"\(turn)\"}}\n"
    try Data((meta + filler).utf8).write(to: rollout)
    let first = ReminderReader.scan(events: root, rollouts: root)
    #expect(first.attentionRequests.map(\.id) == [request.id])
    #expect(first.completed.isEmpty)

    // The stamp is unchanged, but a session holding a request is read fresh every scan, because
    // only its current bytes can say the request resolved.
    try overwriteKeepingStamp(rollout, with: meta + done)
    let next = ReminderReader.scan(events: root, rollouts: root, rolloutCache: first.rolloutCache)
    #expect(next.completed == [TurnIdentity(session: session, turn: turn)])
}

private func writeClaudeRecord(_ record: [String: Any], named name: String, in root: URL,
                               installationID: String = "install") throws {
    var record = record
    record["source"] = ClaudeSetupRequirements.helperSource
    record["installation_id"] = installationID
    try JSONSerialization.data(withJSONObject: record).write(to: root.appendingPathComponent(name), options: .atomic)
}

private func runningPrompts(_ scan: ClaudeObservationScan) -> [String: String] {
    Dictionary(uniqueKeysWithValues: scan.observations.compactMap { observation -> (String, String)? in
        guard case let .running(value) = observation else { return nil }
        return (value.identity.session.session, value.prompt ?? "")
    })
}

@Test func claudeRecordsAreReusedUntilTheirFileChanges() throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "a", "captured_at": 1,
                           "prompt_id": "p1", "prompt": "First"], named: "a.json", in: root)
    let first = ClaudeObservationReader.scan(events: root, sourceScope: root.path, installationID: "install",
                                             now: 10, cache: ClaudeRecordCache())
    #expect(runningPrompts(first.scan) == ["a": "First"])
    #expect(first.cache.count == 1)

    // Same stamp: the cached record stands, as the one-time atomic writes guarantee in use.
    let path = root.appendingPathComponent("a.json")
    let size = try #require(try FileManager.default.attributesOfItem(atPath: path.path)[.size] as? Int)
    try overwriteKeepingStamp(path, with: String(repeating: " ", count: size))
    let reused = ClaudeObservationReader.scan(events: root, sourceScope: root.path, installationID: "install",
                                              now: 10, cache: first.cache)
    #expect(reused.scan == first.scan)

    // A new record is read; a replaced one (new inode) is reread.
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "b", "captured_at": 2,
                           "prompt_id": "p1", "prompt": "Second"], named: "b.json", in: root)
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "a", "captured_at": 1,
                           "prompt_id": "p1", "prompt": "Changed"], named: "a.json", in: root)
    let changed = ClaudeObservationReader.scan(events: root, sourceScope: root.path, installationID: "install",
                                               now: 10, cache: reused.cache)
    #expect(runningPrompts(changed.scan) == ["a": "Changed", "b": "Second"])
    #expect(changed.scan == ClaudeObservationReader.scan(events: root, sourceScope: root.path,
                                                         installationID: "install", now: 10))

    // A deleted record leaves the cache.
    try FileManager.default.removeItem(at: root.appendingPathComponent("b.json"))
    let pruned = ClaudeObservationReader.scan(events: root, sourceScope: root.path, installationID: "install",
                                              now: 10, cache: changed.cache)
    #expect(runningPrompts(pruned.scan) == ["a": "Changed"])
    #expect(pruned.cache.count == 1)
}

@Test func anUnchangedClaudeDirectoryIsNotRecheckedUntilTheLastCheckIsOld() throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "a", "captured_at": 1,
                           "prompt_id": "p1", "prompt": "First"], named: "a.json", in: root)
    func scan(now: Double, cache: ClaudeRecordCache) -> (scan: ClaudeObservationScan, cache: ClaudeRecordCache) {
        ClaudeObservationReader.scan(events: root, sourceScope: root.path, installationID: "install",
                                     now: now, cache: cache)
    }
    let first = scan(now: 100, cache: ClaudeRecordCache())
    #expect(runningPrompts(first.scan) == ["a": "First"])

    // Rewritten in place: the file's stamp changes, the directory's does not.
    let directory = try #require(FileStamp(root, followingLinks: true))
    let path = root.appendingPathComponent("a.json")
    let text = try String(contentsOf: path, encoding: .utf8).replacingOccurrences(of: "First", with: "Again")
    let handle = try FileHandle(forWritingTo: path)
    try handle.write(contentsOf: Data(text.utf8))
    try handle.close()
    #expect(FileStamp(root, followingLinks: true) == directory)

    let age = ClaudeObservationReader.maximumUncheckedAge
    let unchecked = scan(now: 100 + age - 1, cache: first.cache)
    #expect(unchecked.scan == first.scan)
    // The bound: once the last full check is that old, every file is checked again.
    let checked = scan(now: 100 + age, cache: unchecked.cache)
    #expect(runningPrompts(checked.scan) == ["a": "Again"])
    // A clock that went back is not trusted either.
    let rewound = scan(now: 50, cache: first.cache)
    #expect(runningPrompts(rewound.scan) == ["a": "Again"])

    // A new record changes the directory's stamp, so it is read on the very next scan.
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "b", "captured_at": 2,
                           "prompt_id": "p1", "prompt": "Second"], named: "b.json", in: root)
    let added = scan(now: 100 + age + 1, cache: checked.cache)
    #expect(runningPrompts(added.scan) == ["a": "Again", "b": "Second"])
}

@Test func aCachedClaudeScanStillAgesItsToolCalls() throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "a", "captured_at": 100,
                           "prompt_id": "p1", "prompt": "Build"], named: "a.json", in: root)
    try writeClaudeRecord(["hook_event_name": "PreToolUse", "session_id": "a", "captured_at": 105,
                           "prompt_id": "p1", "tool_name": "Bash", "tool_use_id": "t1",
                           "tool_input": ["command": "swift test"]], named: "b.json", in: root)
    func toolName(_ scan: ClaudeObservationScan) -> String? {
        scan.observations.compactMap { observation -> String? in
            guard case let .running(value) = observation else { return nil }
            return value.toolName
        }.first
    }
    let fresh = ClaudeObservationReader.maximumToolFreshness
    var cache = ClaudeRecordCache()
    // Before the call, while it is fresh, at the boundary, just past it, and long after: the cached
    // scan of the unchanged directory always equals a scan from nothing at the same time.
    for now in [104, 106, 105 + fresh, 105 + fresh + 0.5, 105 + fresh + 1, 105 + fresh + 20] {
        let cached = ClaudeObservationReader.scan(events: root, sourceScope: root.path, installationID: "install",
                                                  now: now, cache: cache)
        #expect(cached.scan == ClaudeObservationReader.scan(events: root, sourceScope: root.path,
                                                            installationID: "install", now: now))
        #expect((toolName(cached.scan) == "Bash") == (now >= 105 && now <= 105 + fresh))
        cache = cached.cache
    }
}

@Test func claudeRecordCacheResetsForAnotherInstallationAndNeverFollowsLinks() throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "a", "captured_at": 1,
                           "prompt_id": "p1", "prompt": "Mine"], named: "a.json", in: root)
    let mine = ClaudeObservationReader.scan(events: root, sourceScope: root.path, installationID: "install",
                                            now: 10, cache: ClaudeRecordCache())
    #expect(runningPrompts(mine.scan) == ["a": "Mine"])
    // Another installation's scan does not reuse records accepted for this one.
    let other = ClaudeObservationReader.scan(events: root, sourceScope: root.path, installationID: "other",
                                             now: 10, cache: mine.cache)
    #expect(other.scan.observations.isEmpty)

    // A link to a valid record is not a record, cached or not.
    let outside = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: outside) }
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "b", "captured_at": 2,
                           "prompt_id": "p1", "prompt": "Linked"], named: "b.json", in: outside)
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("b.json"),
                                               withDestinationURL: outside.appendingPathComponent("b.json"))
    let linked = ClaudeObservationReader.scan(events: root, sourceScope: root.path, installationID: "install",
                                              now: 10, cache: mine.cache)
    #expect(runningPrompts(linked.scan) == ["a": "Mine"])
}

@Test func codexHookRecordsAreSharedBetweenReadersAndReusedUntilTheyChange() throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let session = UUID(), turn = UUID()
    func write(_ event: String, at time: String, named name: String) throws {
        let record: [String: String] = ["session_id": session.uuidString, "turn_id": turn.uuidString,
                                        "hook_event_name": event, "received_at": time]
        try JSONSerialization.data(withJSONObject: record).write(to: root.appendingPathComponent(name), options: .atomic)
    }
    try write("SessionStart", at: "2026-01-01T00:00:00Z", named: "start.json")
    try write("UserPromptSubmit", at: "2026-01-01T00:00:01Z", named: "prompt.json")

    let first = ReminderReader.scan(events: root, rollouts: root)
    #expect(first.hookCache.count == 2)
    let desktop = DesktopEventReader.read(from: root, cache: first.hookCache)
    #expect(desktop.events == DesktopEventReader.read(from: root))
    #expect(desktop.events.count == 2)

    // Same stamp: the cached bytes stand for both readers, even though the file on disk changed.
    let start = root.appendingPathComponent("start.json")
    let size = try #require(try FileManager.default.attributesOfItem(atPath: start.path)[.size] as? Int)
    try overwriteKeepingStamp(start, with: String(repeating: " ", count: size))
    let cache = first.hookCache.merging(desktop.cache)
    #expect(DesktopEventReader.read(from: root, cache: cache).events.count == 2)
    #expect(DesktopEventReader.read(from: root).count == 1)

    // A new or replaced record is read; a deleted one leaves the cache.
    try write("Stop", at: "2026-01-01T00:00:02Z", named: "stop.json")
    try write("SessionStart", at: "2026-01-01T00:00:00Z", named: "start.json")
    try FileManager.default.removeItem(at: root.appendingPathComponent("prompt.json"))
    let next = ReminderReader.scan(events: root, rollouts: root, hookCache: cache)
    let replay = DesktopEventReader.read(from: root, cache: next.hookCache)
    #expect(replay.events == DesktopEventReader.read(from: root))
    #expect(replay.events.count == 2)
    #expect(next.hookCache.merging(replay.cache).count == 2)
}

@Test func reminderScanDecodesAHookRecordOnceAndAgainOnlyWhenItsBytesChange() throws {
    let root = try temporaryDirectory(), rollouts = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: rollouts) }
    // Its own cache: the shared one is scanned by tests running in parallel and starts over past its
    // directory bound, counts included.
    let decoded = DecodedHookRecords<ReminderReader.Hook>(maximumEntries: 3 * HookEventListing.maximumRecords)
    let ended = UUID(), live = UUID(), unreadable = UUID()
    func record(_ session: UUID, _ event: String, at time: String) -> Data {
        Data("{\"session_id\":\"\(session.uuidString)\",\"hook_event_name\":\"\(event)\",\"received_at\":\"\(time)\"}".utf8)
    }
    func time(_ text: String) throws -> Double { try #require(RolloutTimestamp.parse(text)) }
    let end = root.appendingPathComponent("end.json")
    try record(ended, "SessionStart", at: "2026-01-01T00:00:00Z").write(to: root.appendingPathComponent("a.json"))
    try record(ended, "SessionEnd", at: "2026-01-01T00:00:05Z").write(to: end)
    try record(live, "SessionStart", at: "2026-01-01T00:00:01Z").write(to: root.appendingPathComponent("b.json"))
    try record(unreadable, "SessionEnd", at: "sometime").write(to: root.appendingPathComponent("c.json"))
    try Data("not json".utf8).write(to: root.appendingPathComponent("d.json"))
    func decodes() -> Int { decoded.decodes(in: root) }

    var cache = HookFileCache()
    /// A scan with the kept file cache, checked against one that reads every file again.
    func scan(_ comment: Comment, sourceLocation: SourceLocation = #_sourceLocation) -> ReminderScan {
        let warm = ReminderReader.scan(events: root, rollouts: rollouts, hookCache: cache, decodedHooks: decoded)
        let cold = ReminderReader.scan(events: root, rollouts: rollouts, decodedHooks: decoded)
        #expect(warm.sessionEnds == cold.sessionEnds, comment, sourceLocation: sourceLocation)
        #expect(warm.endedSessions == cold.endedSessions, comment, sourceLocation: sourceLocation)
        #expect(String(describing: warm.cliEvents) == String(describing: cold.cliEvents), comment, sourceLocation: sourceLocation)
        cache = warm.hookCache
        return warm
    }
    #expect(scan("first").sessionEnds == [ended: try time("2026-01-01T00:00:05Z")])
    #expect(decodes() == 5)
    // Unchanged: nothing is decoded, with or without the file cache. A record that did not decode,
    // or whose end time cannot be read, stays that way.
    #expect(scan("unchanged").sessionEnds == [ended: try time("2026-01-01T00:00:05Z")])
    #expect(scan("unchanged again").endedSessions == [ended])
    #expect(decodes() == 5)

    // Replaced atomically, then rewritten in place at another length: each is decoded once more.
    try record(ended, "SessionEnd", at: "2026-01-01T00:00:06Z").write(to: end, options: .atomic)
    #expect(scan("replaced").sessionEnds == [ended: try time("2026-01-01T00:00:06Z")])
    #expect(decodes() == 6)
    try record(ended, "SessionEnd", at: "2026-01-01T00:00:07.500Z").write(to: end)
    #expect(scan("rewritten").sessionEnds == [ended: try time("2026-01-01T00:00:07.500Z")])
    #expect(decodes() == 7)

    // Rewritten in place under the same stamp: the file cache still holds the old bytes, as it did
    // before decoded records were kept, and a scan that reads the file again decodes the new ones.
    try overwriteKeepingStamp(end, with: String(decoding: record(ended, "SessionEnd", at: "2026-01-01T00:00:09.500Z"), as: UTF8.self))
    #expect(ReminderReader.scan(events: root, rollouts: rollouts, hookCache: cache, decodedHooks: decoded).sessionEnds
        == [ended: try time("2026-01-01T00:00:07.500Z")])
    #expect(decodes() == 7)
    #expect(ReminderReader.scan(events: root, rollouts: rollouts, decodedHooks: decoded).sessionEnds == [ended: try time("2026-01-01T00:00:09.500Z")])
    #expect(decodes() == 8)

    // The record whose time could not be read becomes readable, and the first session's end is removed.
    try record(unreadable, "SessionEnd", at: "2026-01-01T00:00:08Z").write(to: root.appendingPathComponent("c.json"), options: .atomic)
    try FileManager.default.removeItem(at: end)
    cache = HookFileCache()
    #expect(scan("one fixed, one removed").sessionEnds == [unreadable: try time("2026-01-01T00:00:08Z")])
    #expect(decodes() == 9)
}

@Test func decodedHookRecordsAreDroppedOnceAScanNoLongerListsThem() throws {
    let root = try temporaryDirectory(), rollouts = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: rollouts) }
    // Its own cache: the shared one is scanned by tests running in parallel and starts over past its
    // directory bound, counts included.
    let decoded = DecodedHookRecords<ReminderReader.Hook>(maximumEntries: 3 * HookEventListing.maximumRecords)
    let session = UUID()
    func write(_ name: String, _ event: String) throws {
        let record: [String: String] = ["session_id": session.uuidString, "hook_event_name": event, "received_at": "2026-01-01T00:00:00Z"]
        try JSONSerialization.data(withJSONObject: record).write(to: root.appendingPathComponent(name), options: .atomic)
    }
    func kept() -> Int { decoded.count(in: root) }
    try write("a.json", "SessionStart")
    try write("b.json", "UserPromptSubmit")
    try write("c.json", "Stop")
    _ = ReminderReader.scan(events: root, rollouts: rollouts, decodedHooks: decoded)
    #expect(kept() == 3)
    // A pruned record leaves with the scan that no longer lists it; the others are not decoded again.
    try FileManager.default.removeItem(at: root.appendingPathComponent("b.json"))
    let decodes = decoded.decodes(in: root)
    _ = ReminderReader.scan(events: root, rollouts: rollouts, decodedHooks: decoded)
    #expect(kept() == 2)
    #expect(decoded.decodes(in: root) == decodes)
    // A directory that can no longer be read keeps nothing.
    try FileManager.default.removeItem(at: root)
    _ = ReminderReader.scan(events: root, rollouts: rollouts, decodedHooks: decoded)
    #expect(kept() == 0)
}

@Test func decodedHookRecordsKeepOnlyWhatTheLastScanOfADirectoryUsed() {
    let records = DecodedHookRecords<Int>(maximumEntries: 3, maximumDirectories: 2)
    let directory = URL(fileURLWithPath: "/events"), other = URL(fileURLWithPath: "/other")
    var decoded = 0
    func read(_ name: String, in folder: URL = directory, scan: UInt64, bytes: String = "1") -> Int? {
        records.record(folder.appendingPathComponent(name).path, in: folder, scan: scan, bytes: Data(bytes.utf8)) {
            decoded += 1
            return Int(bytes)
        }
    }
    var scan = records.begin()
    #expect(read("a", scan: scan) == 1)
    #expect(read("b", scan: scan, bytes: "x") == nil)
    #expect(read("o", in: other, scan: scan) == 1)
    records.end(scan, in: directory)
    #expect(decoded == 3)
    #expect(records.count(in: directory) == 2)

    // Reused for the same bytes, a failed decode included; decoded again for other bytes.
    scan = records.begin()
    #expect(read("a", scan: scan) == 1)
    #expect(read("b", scan: scan, bytes: "x") == nil)
    #expect(decoded == 3)
    #expect(read("a", scan: scan, bytes: "2") == 2)
    #expect(decoded == 4)
    records.end(scan, in: directory)
    #expect(records.count(in: directory) == 2)

    // What a scan did not read is dropped at its end, in that directory only.
    scan = records.begin()
    #expect(read("b", scan: scan, bytes: "x") == nil)
    records.end(scan, in: directory)
    #expect(records.count(in: directory) == 1)
    #expect(records.count(in: other) == 1)
    #expect(read("a", scan: scan, bytes: "2") == 2)
    #expect(decoded == 5)

    // Past its bound a directory starts over, and so does the whole of it past its directories.
    scan = records.begin()
    for name in ["c", "d", "e"] { #expect(read(name, scan: scan) == 1) }
    #expect(records.count(in: directory) <= 3)
    #expect(read("p", in: URL(fileURLWithPath: "/third"), scan: scan) == 1)
    #expect(records.count(in: directory) == 0)
    #expect(records.count(in: other) == 0)
    records.forget(URL(fileURLWithPath: "/third"))
    #expect(records.count(in: URL(fileURLWithPath: "/third")) == 0)
}

/// A fixed sequence, so a failure repeats.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        var value = state
        value ^= value >> 33
        value = value &* 0xff51afd7ed558ccd
        value ^= value >> 33
        return value
    }
}

/// Sessions are built apart and kept between scans. Whatever arrives, leaves or is replaced, in any
/// order and at any time, a scan carrying its cache must equal one from nothing and one that replays
/// every record in a single pass.
@Test(arguments: [1, 2, 3, 4] as [UInt64])
func aScanBuiltSessionBySessionEqualsOneReplayOfEveryRecord(seed: UInt64) throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    var random = SeededGenerator(state: seed)
    let sessions = ["s1", "s2", "s3", "s4"]
    var prompts: [String: Int] = [:], tools: [String: [String]] = [:], agents: [String: [String]] = [:]
    var files: [String] = []
    var clock = 1_000.0, written = 0, cache = ClaudeRecordCache()

    func record(_ session: String) -> [String: Any] {
        // Mostly forward in time; now and then a record captured before ones already written.
        let at = Int.random(in: 0..<8, using: &random) == 0 ? clock - Double.random(in: 1...40, using: &random) : clock
        var record: [String: Any] = ["session_id": session, "captured_at": at]
        let prompt = "p\(prompts[session] ?? 0)"
        record["prompt_id"] = prompt
        let open = tools[session] ?? [], running = agents[session] ?? []
        switch Int.random(in: 0..<20, using: &random) {
        case 0:
            record["hook_event_name"] = "SessionStart"
        case 1:
            record["hook_event_name"] = "SessionEnd"
        case 2, 3, 4:
            prompts[session, default: 0] += 1
            record["hook_event_name"] = "UserPromptSubmit"
            record["prompt_id"] = "p\(prompts[session] ?? 0)"
            record["prompt"] = "Prompt \(written)"
        case 5, 6, 7, 8, 9:
            let id = "t\(written)", name = ["Bash", "Read", "Edit"].randomElement(using: &random) ?? "Bash"
            tools[session, default: []].append(id)
            record["hook_event_name"] = "PreToolUse"
            record["tool_use_id"] = id
            record["tool_name"] = name
            record["tool_input"] = name == "Bash" ? ["command": "run \(Int.random(in: 0..<3, using: &random))"] : ["file_path": "/tmp/f\(written)"]
            if let agent = running.randomElement(using: &random), Bool.random(using: &random) { record["agent_id"] = agent }
        case 10, 11, 12:
            record["hook_event_name"] = Bool.random(using: &random) ? "PostToolUse" : "PostToolUseFailure"
            record["tool_use_id"] = open.randomElement(using: &random) ?? "t-none"
        case 13:
            record["hook_event_name"] = "PostToolBatch"
            record["tool_input"] = ["tool_use_ids": Array(open.suffix(2))]
        case 14, 15:
            record["hook_event_name"] = "PermissionRequest"
            record["tool_name"] = "Bash"
            record["tool_input"] = ["command": "run \(Int.random(in: 0..<3, using: &random))"]
            record["approval_request_id"] = "a\(written)"
        case 16:
            record["hook_event_name"] = Bool.random(using: &random) ? "Stop" : "StopFailure"
            record["last_assistant_message"] = "Done \(written)"
        case 17, 18:
            let agent = "g\(written)"
            agents[session, default: []].append(agent)
            record["hook_event_name"] = "SubagentStart"
            record["agent_id"] = agent
            record["agent_type"] = "Explore"
        default:
            record["hook_event_name"] = "SubagentStop"
            record["agent_id"] = running.randomElement(using: &random) ?? "g-none"
        }
        return record
    }

    for step in 0..<200 {
        // Sometimes seconds apart, sometimes past the freshness and full-check bounds.
        clock += [0.5, 2, 2, 5, 12, 45].randomElement(using: &random) ?? 2
        let session = sessions.randomElement(using: &random) ?? "s1"
        switch Int.random(in: 0..<20, using: &random) {
        case 0 where !files.isEmpty:
            let index = Int.random(in: 0..<files.count, using: &random)
            try FileManager.default.removeItem(at: root.appendingPathComponent(files.remove(at: index)))
        case 1 where !files.isEmpty:
            // Another record under a name already read: an atomic write gives it a new inode.
            try writeClaudeRecord(record(session), named: files.randomElement(using: &random) ?? files[0], in: root)
        case 2:
            break   // Only time passes.
        default:
            let name = String(format: "r%04d.json", written)
            try writeClaudeRecord(record(session), named: name, in: root)
            files.append(name)
        }
        written += 1
        let now = clock + Double.random(in: 0...3, using: &random)
        let carried = ClaudeObservationReader.scan(events: root, sourceScope: root.path, installationID: "install",
                                                   now: now, cache: cache)
        let reference = ClaudeObservationReader.referenceScan(events: root, sourceScope: root.path,
                                                              installationID: "install", now: now)
        #expect(carried.scan == reference, "step \(step), seed \(seed)")
        #expect(carried.scan == ClaudeObservationReader.scan(events: root, sourceScope: root.path,
                                                             installationID: "install", now: now),
                "step \(step), seed \(seed)")
        cache = carried.cache
    }
}

@Test func aRecordAlreadyReadIsNotLookedAtAgainWhileItsNameKeepsItsInode() throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "a", "captured_at": 1,
                           "prompt_id": "p1", "prompt": "First"], named: "a.json", in: root)
    func scan(now: Double, cache: ClaudeRecordCache) -> (scan: ClaudeObservationScan, cache: ClaudeRecordCache) {
        ClaudeObservationReader.scan(events: root, sourceScope: root.path, installationID: "install", now: now, cache: cache)
    }
    let first = scan(now: 100, cache: ClaudeRecordCache())

    // Rewritten in place, then another session's record arrives: the directory changed, but a.json
    // keeps its inode, so until the next full check it is not looked at and "First" stands.
    let path = root.appendingPathComponent("a.json")
    let text = try String(contentsOf: path, encoding: .utf8).replacingOccurrences(of: "First", with: "Again")
    let handle = try FileHandle(forWritingTo: path)
    try handle.write(contentsOf: Data(text.utf8))
    try handle.close()
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "b", "captured_at": 2,
                           "prompt_id": "p1", "prompt": "Second"], named: "b.json", in: root)
    let age = ClaudeObservationReader.maximumUncheckedAge
    let trusted = scan(now: 100 + age - 1, cache: first.cache)
    #expect(runningPrompts(trusted.scan) == ["a": "First", "b": "Second"])
    // A third record does not push the full check back: it is due by the first scan's time.
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "c", "captured_at": 3,
                           "prompt_id": "p1", "prompt": "Third"], named: "c.json", in: root)
    let checked = scan(now: 100 + age, cache: trusted.cache)
    #expect(runningPrompts(checked.scan) == ["a": "Again", "b": "Second", "c": "Third"])

    // A replaced file has a new inode: read at once, with no wait for the full check.
    try writeClaudeRecord(["hook_event_name": "UserPromptSubmit", "session_id": "b", "captured_at": 2,
                           "prompt_id": "p1", "prompt": "Replaced"], named: "b.json", in: root)
    #expect(runningPrompts(scan(now: 100 + age + 1, cache: checked.cache).scan)
            == ["a": "Again", "b": "Replaced", "c": "Third"])
}

/// A wall-clock time by which anything written so far has settled.
private var settledNow: Double { Date().timeIntervalSince1970 + 10 }

private func listed(_ directory: URL) -> [String]? {
    HookEventListing.detailedListing(in: directory, now: settledNow).map { $0.entries.map(\.lastPathComponent) }
}

/// The listing a watcher's reports produce must be the one a full read of the directory gives.
private func expectListingMatchesAFullRead(_ directory: URL, _ comment: Comment) {
    let watched = HookEventListing.detailedListing(in: directory, now: settledNow), full = HookEventListing.fullListing(in: directory)
    #expect(watched?.entries == full?.entries, comment)
    #expect(watched.map { Array($0.records) } == full.map { Array($0.records) }, comment)
    #expect(watched?.recordInodes == full?.recordInodes, comment)
}

@Test func aWatchedDirectoryIsListedFromReportedNamesAndMatchesAFullRead() throws {
    let root = try temporaryDirectory()
    defer { HookEventListing.changes.stopWatching(root); try? FileManager.default.removeItem(at: root) }
    func write(_ name: String, _ text: String = "{}") throws {
        try Data(text.utf8).write(to: root.appendingPathComponent(name), options: .atomic)
    }
    try write("a.json")
    HookEventListing.changes.startWatching(root)
    expectListingMatchesAFullRead(root, "first listing after watching starts")

    // An addition, reported: the directory is not read in full again.
    let fullReads = HookEventListing.fullReadCount(in: root)
    try write("b.json")
    HookEventListing.changes.report(["b.json"], in: root)
    expectListingMatchesAFullRead(root, "addition")
    // A removal and a replacement under the same name, reported with a name that changed nothing.
    try FileManager.default.removeItem(at: root.appendingPathComponent("a.json"))
    try write("b.json", "{\"again\":true}")
    HookEventListing.changes.report(["a.json", "b.json", "never-existed.json"], in: root)
    expectListingMatchesAFullRead(root, "removal and replacement")
    // A subdirectory and a file that is not a record.
    try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: false)
    try write("note.txt")
    HookEventListing.changes.report(["sub", "note.txt"], in: root)
    expectListingMatchesAFullRead(root, "subdirectory and other file")
    #expect(HookEventListing.fullReadCount(in: root) == fullReads)

    // A change too recent for its report to be relied on is read in full.
    try write("recent.json")
    HookEventListing.changes.report(["recent.json"], in: root)
    let modifiedAt = try #require(FileStamp(root, followingLinks: true)).modifiedAt
    let recent = HookEventListing.detailedListing(in: root, now: modifiedAt + HookDirectoryChangeLog.settleTime / 2)
    #expect(recent?.entries.map(\.lastPathComponent).contains("recent.json") == true)
    #expect(HookEventListing.fullReadCount(in: root) == fullReads + 1)
    #expect(HookDirectoryChangeLog.settled(modifiedAt: 0, now: HookDirectoryChangeLog.settleTime))
    #expect(!HookDirectoryChangeLog.settled(modifiedAt: 0, now: HookDirectoryChangeLog.settleTime / 2))
    #expect(!HookDirectoryChangeLog.settled(modifiedAt: 100, now: 99))
    #expect(!HookDirectoryChangeLog.settled(modifiedAt: 100, now: .nan))

    // An addition the watcher has not reported yet: the entry count does not match, so it is still listed.
    try write("c.json")
    try write("d.json")
    HookEventListing.changes.report(["c.json"], in: root)
    #expect(listed(root)?.contains("d.json") == true)
    expectListingMatchesAFullRead(root, "unreported addition")
    // Nothing reported at all, or something the watcher cannot name.
    try write("e.json")
    #expect(listed(root)?.contains("e.json") == true)
    try write("f.json")
    HookEventListing.changes.reportUnknown(in: root)
    #expect(listed(root)?.contains("f.json") == true)
    // A late report of something already listed changes nothing.
    HookEventListing.changes.report(["e.json", "f.json"], in: root)
    expectListingMatchesAFullRead(root, "late report")
    // A name that is not a top-level name is never looked at.
    try write("g.json")
    HookEventListing.changes.report(["../g.json", "sub/x"], in: root)
    expectListingMatchesAFullRead(root, "names outside the directory")
}

@Test func reportsAreKeptOnlyForWatchedDirectoriesAndGiveWayWhenTooMany() throws {
    let log = HookDirectoryChangeLog()
    let directory = URL(fileURLWithPath: "/tmp/herdly-watch-\(UUID().uuidString)", isDirectory: true)
    let key = directory.standardizedFileURL.path
    // Not watched: nothing is kept, and the listing is told so.
    log.report(["a.json"], in: directory)
    log.reportUnknown(in: directory)
    #expect(log.take(key) == nil)
    // Watching starts unknown, so the first listing reads the directory in full.
    log.startWatching(directory)
    #expect(log.take(key) == .unknown)
    #expect(log.take(key) == .names([]))
    log.report(["a.json"], in: directory)
    log.report(["b.json"], in: directory)
    #expect(log.take(key) == .names(["a.json", "b.json"]))
    // Unknown stays unknown whatever is reported after it.
    log.reportUnknown(in: directory)
    log.report(["c.json"], in: directory)
    #expect(log.take(key) == .unknown)
    log.report(Set((0...HookDirectoryChangeLog.maximumNames).map { "r\($0).json" }), in: directory)
    #expect(log.take(key) == .unknown)
    log.stopWatching(directory)
    #expect(log.take(key) == nil)
}

/// Reports a watcher is still holding, handed over when the listing asks for them.
private final class HeldReports: @unchecked Sendable {
    // Invariant for `@unchecked Sendable`: `names` is only touched while holding `lock`.
    private let lock = NSLock()
    private var names: Set<String> = []

    func hold(_ more: Set<String>) { lock.lock(); names.formUnion(more); lock.unlock() }
    func release() -> Set<String> { lock.lock(); defer { names = []; lock.unlock() }; return names }
}

/// Random additions, removals and replacements, each reported at once, in part, as unknown, or held
/// until the listing asks: the listing must equal a full read of the directory after every step.
@Test(arguments: [11, 12, 13] as [UInt64])
func aWatchedListingEqualsAFullReadWhateverIsReported(seed: UInt64) throws {
    let root = try temporaryDirectory()
    defer { HookEventListing.changes.stopWatching(root); try? FileManager.default.removeItem(at: root) }
    var random = SeededGenerator(state: seed)
    var files: [String] = []
    let held = HeldReports()
    HookEventListing.changes.startWatching(root) { HookEventListing.changes.report(held.release(), in: root) }
    for step in 0..<220 {
        var touched: Set<String> = []
        for _ in 0..<Int.random(in: 1...3, using: &random) {
            switch Int.random(in: 0..<10, using: &random) {
            case 0 where !files.isEmpty:
                let name = files.remove(at: Int.random(in: 0..<files.count, using: &random))
                try FileManager.default.removeItem(at: root.appendingPathComponent(name))
                touched.insert(name)
            case 1 where !files.isEmpty:
                let name = files.randomElement(using: &random) ?? files[0]
                try Data("{\"step\":\(step)}".utf8).write(to: root.appendingPathComponent(name), options: .atomic)
                touched.insert(name)
            default:
                let name = "r\(step)-\(Int.random(in: 0..<1_000_000, using: &random))" + (Int.random(in: 0..<6, using: &random) == 0 ? ".tmp" : ".json")
                try Data("{}".utf8).write(to: root.appendingPathComponent(name), options: .atomic)
                files.append(name)
                touched.insert(name)
            }
        }
        switch Int.random(in: 0..<10, using: &random) {
        case 0, 1, 2:
            held.hold(touched)                                   // still on its way
        case 3:
            let first = Set(touched.prefix(1))                   // some delivered, the rest on their way
            HookEventListing.changes.report(first, in: root)
            held.hold(touched.subtracting(first))
        case 4:
            HookEventListing.changes.reportUnknown(in: root)
        default:
            HookEventListing.changes.report(touched, in: root)
        }
        expectListingMatchesAFullRead(root, "step \(step), seed \(seed)")
    }
}
