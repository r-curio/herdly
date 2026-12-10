import Foundation
import Testing
@testable import HerdlyCore
@testable import HerdlyApp

// The local log the user can attach to Send Feedback (#424): fixed words, times and version numbers.

private let secret = "/Users/someone/secret-project: rm -rf build"

private func temporaryFile() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("herdly-diagnostics-\(UUID().uuidString)/diagnostics.json")
}

@Test func agentStatesLoseTheReasonBesideThem() {
    let codex: [CodexConnectionStatus] = [.unavailable(secret), .unsupported(secret), .notConfigured, .repairRequired(secret), .connected,
                                          .permissionRequired(secret), .configuredAwaitingRestart(secret), .malformed(secret), .conflict(secret)]
    let claude: [ClaudeConnectionStatus] = [.unavailable(secret), .unsupported(secret), .notConfigured, .configuredAwaitingRestart(secret),
                                            .connected, .repairRequired(secret), .blockedByPolicy(secret), .shadowed(secret),
                                            .malformed(secret), .conflict(secret)]
    var log = DiagnosticLog()
    for status in codex { log.record(.codex(DiagnosticConnection(status)), at: 0) }
    for status in claude { log.record(.claude(folder: 1, DiagnosticConnection(status)), at: 0) }
    let text = log.lines().joined(separator: "\n")
    #expect(!text.contains("/") && !text.contains("secret") && !text.contains("rm -rf"))
    #expect(text.contains("Codex: connected") && text.contains("Claude Code folder 1: needs repair"))
}

@Test func onlyAVersionNumberPassesAsAVersion() {
    for good in ["0.1.0", "702", "2.1.300-beta.1+5"] { #expect(DiagnosticVersion(good).text == good) }
    for bad in [nil, "", secret, "1.0 /Users/someone", "v1", "1\n2", String(repeating: "1", count: 33), "١"] {
        #expect(DiagnosticVersion(bad).text == "unknown")
    }
}

@Test func anUpdateErrorKeepsOnlySparklesNumber() {
    let sparkle = NSError(domain: "SUSparkleErrorDomain", code: 2001, userInfo: [NSLocalizedDescriptionKey: secret])
    let other = NSError(domain: NSCocoaErrorDomain, code: 260, userInfo: [NSFilePathErrorKey: secret])
    #expect(DiagnosticEvent.updateFailed(code: AppUpdater.code(sparkle)).text == "Update failed: error 2001")
    #expect(DiagnosticEvent.updateFailed(code: AppUpdater.code(other)).text == "Update failed: error 0")
}

@Test func theLogKeepsTwoHundredEventsAndSevenDays() {
    var log = DiagnosticLog()
    for index in 0..<250 { log.record(.updateFailed(code: index), at: Double(index)) }
    #expect(log.entries.count == DiagnosticLog.maximumEntries)
    #expect(log.entries.first?.event == .updateFailed(code: 50))
    log.record(.quit, at: 249 + DiagnosticLog.maximumAge)
    #expect(log.entries.map(\.event) == [.updateFailed(code: 249), .quit])
    log.record(.quit, at: .nan)
    #expect(log.entries.count == 2)
    // The relay refuses a line over 200 characters.
    #expect(log.lines().allSatisfy { $0.count <= 200 })
}

@Test func aLaunchAfterNoQuitSaysSo() {
    var log = DiagnosticLog()
    log.recordLaunch(version: "0.1.0", build: "702", at: 1)
    log.record(.quit, at: 2)
    log.recordLaunch(version: "0.1.0", build: "702", at: 3)
    #expect(!log.entries.contains { $0.event == .previousLaunchEndedUnexpectedly })
    log.recordLaunch(version: "0.1.1", build: "710", at: 4)
    #expect(log.lines(timeZone: TimeZone(identifier: "UTC")!).suffix(2) == [
        "01-01 00:00  Herdly didn't quit normally last time", "01-01 00:00  Opened Herdly 0.1.1 (710)"])
}

@Test func theLogSurvivesARoundTripAndABadFileIsEmpty() throws {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    #expect(DiagnosticLogStore.load(from: file) == DiagnosticLog())
    var log = DiagnosticLog()
    log.recordLaunch(version: "0.1.0", build: "702", at: 1)
    log.record(.claude(folder: 2, .conflict), at: 2)
    log.record(.terminal(.ghostty, on: true), at: 3)
    #expect(DiagnosticLogStore.save(log, to: file))
    #expect(DiagnosticLogStore.load(from: file) == log)
    #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)

    // Text put into the file by hand can't come out as a line.
    let edited = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "\"0.1.0\"", with: "\"my secret plan\"")
    try edited.write(to: file, atomically: true, encoding: .utf8)
    #expect(DiagnosticLogStore.load(from: file).lines()[0].hasSuffix("Opened Herdly unknown (702)"))
    try Data("{".utf8).write(to: file)
    #expect(DiagnosticLogStore.load(from: file) == DiagnosticLog())
}

@Test func aLinkWhereTheLogGoesIsLeftAlone() throws {
    let file = temporaryFile()
    let folder = file.deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let other = folder.appendingPathComponent("other")
    try Data("keep".utf8).write(to: other)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
    #expect(!DiagnosticLogStore.save(DiagnosticLog(), to: file))
    #expect(try Data(contentsOf: other) == Data("keep".utf8))
}

@MainActor
@Test func theRecorderWritesChangesOnlyAndNothingOnceStopped() {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let recorder = DiagnosticsRecorder(now: { 100 })
    recorder.record(.quit)
    #expect(recorder.log.entries.isEmpty && !FileManager.default.fileExists(atPath: file.path))
    recorder.start(file: file, version: "0.1.0", build: "702")
    recorder.noteCodex(.connected)
    recorder.noteCodex(.connected)
    recorder.noteClaude([.connected, .notConfigured])
    recorder.noteClaude([.connected, .repairRequired])
    var switches = TerminalHostSwitches()
    switches.set(.ghostty, on: true)
    recorder.noteTerminals(switches)
    recorder.noteTerminals(switches)
    let expected: [DiagnosticEvent] = [.launched(version: DiagnosticVersion("0.1.0"), build: DiagnosticVersion("702")), .codex(.connected),
                                       .claude(folder: 1, .connected), .claude(folder: 2, .notConfigured), .claude(folder: 2, .repairRequired)]
    #expect(Array(recorder.log.entries.map(\.event).prefix(5)) == expected)
    #expect(recorder.log.entries.filter { $0.event == .terminal(.ghostty, on: true) }.count == 1)
    #expect(DiagnosticLogStore.load(from: file) == recorder.log)
    recorder.stop()
    try? FileManager.default.removeItem(at: file)
    recorder.record(.quit)
    #expect(!FileManager.default.fileExists(atPath: file.path))
}

@Test func diagnosticsAreSentOnlyWhenTurnedOnAndExactlyAsShown() throws {
    var draft = FeedbackDraft()
    draft.description = "The card stayed up."
    let lines = ["12-10 14:02  Codex: connected", "12-10 14:31  Quit"]
    func sent(_ draft: FeedbackDraft, _ lines: [String]) throws -> [String]? {
        let body = try #require(FeedbackRelay.request(draft: draft, details: nil, diagnostics: lines)?.httpBody)
        return try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])["diagnostics"] as? [String]
    }
    #expect(!draft.includeDiagnostics)
    #expect(try sent(draft, lines) == nil)
    draft.includeDiagnostics = true
    #expect(try sent(draft, lines) == lines)
    #expect(try sent(draft, []) == nil)
}
