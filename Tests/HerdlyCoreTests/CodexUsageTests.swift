import Foundation
import Testing
@testable import HerdlyApp
@testable import HerdlyCore

@Test func usageWindowIsCurrentOnlyUntilItResetsAndItsPercentIsClamped() {
    let limit = CodexUsageWindow(usedPercent: 140, resetsAt: 1000)
    #expect(limit.isCurrent(now: 999))
    #expect(!limit.isCurrent(now: 1000))
    #expect(limit.percentText == "100%")
    #expect(CodexUsageWindow(usedPercent: -3, resetsAt: 1).percentText == "0%")
    #expect(CodexUsageWindow(usedPercent: 7.4, resetsAt: 1).percentText == "7%")
}

@Test func expiredFiveHourWindowLeavesTheCurrentReadingWhileTheWeeklyStays() {
    let reading = CodexUsageReading(weekly: CodexUsageWindow(usedPercent: 9, resetsAt: 5000),
                                    fiveHour: CodexUsageWindow(usedPercent: 40, resetsAt: 1000))
    #expect(reading.current(now: 999) == reading)
    #expect(reading.current(now: 1000) == CodexUsageReading(weekly: reading.weekly, fiveHour: nil))
    // A weekly window past its reset goes the same way; nothing current means no reading.
    #expect(reading.current(now: 5000) == nil)
    #expect(CodexUsageReading(weekly: nil, fiveHour: nil).current(now: 0) == nil)
}

private func line(_ object: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: object) }

private func accountReply(user: String? = "user-1", type: String = "chatgpt", workspace: String? = nil) -> Data {
    var account: [String: Any] = ["type": type]
    if type == "chatgpt" { account["email"] = "sam@example.com"; account["planType"] = "plus" }
    if let workspace { account["workspaceName"] = workspace }
    var result: [String: Any] = ["account": account, "requiresOpenaiAuth": true]
    if let user { result["userId"] = user }
    return line(["id": 1, "result": result])
}

private func window(_ used: Double, _ minutes: Int, resets: Double = 2_000) -> [String: Any] {
    ["usedPercent": used, "windowDurationMins": minutes, "resetsAt": resets]
}

private func limitsReply(account: String? = "ws-1", limits: [String: Any]) -> Data {
    var result = limits
    if let account { result["accountId"] = account }
    return line(["id": 2, "result": result])
}

private func read(_ lines: Data...) -> UsageFolderRead<CodexUsageReading> {
    var replies = CodexAccountUsage.Replies()
    lines.forEach { replies.add(line: $0) }
    return replies.read()
}

private var plan: [String: Any] { ["rateLimits": ["limitId": "codex", "primary": window(40, 300), "secondary": window(72, 10080)]] }
private let planReading = CodexUsageReading(weekly: CodexUsageWindow(usedPercent: 72, resetsAt: 2_000),
                                            fiveHour: CodexUsageWindow(usedPercent: 40, resetsAt: 2_000))

@Test func codexRepliesGiveTheAccountAndItsWindowsInAnyOrder() {
    let account = UsageAccount(id: "user-1/ws-1", name: "sam@example.com", email: "sam@example.com")
    #expect(read(accountReply(), limitsReply(limits: plan)) == .reading(account, planReading))
    let notice = line(["method": "account/updated", "params": ["planType": "plus"]])
    #expect(read(notice, limitsReply(limits: plan), Data("log line".utf8), accountReply()) == .reading(account, planReading))
    // The same person in a workspace is another account.
    #expect(read(accountReply(workspace: "Acme"), limitsReply(account: "ws-2", limits: plan)).account
        == UsageAccount(id: "user-1/ws-2", name: "sam@example.com · Acme", email: "sam@example.com"))
}

@Test func codexReadsThePlansLimitNeverAModels() {
    let model: [String: Any] = ["limitId": "codex_model", "primary": window(1, 300), "secondary": window(2, 10080)]
    let byID: [String: Any] = ["rateLimits": model, "rateLimitsByLimitId": ["codex_model": model, "codex": plan["rateLimits"]!]]
    #expect(read(accountReply(), limitsReply(limits: byID)).reading == planReading)
    #expect(read(accountReply(), limitsReply(limits: ["rateLimits": model])).problem == CodexAccountUsage.limitsUnavailable)
    // A weekly-only plan reports the week as primary; a window of another length is neither.
    let weekly: [String: Any] = ["rateLimits": ["primary": window(7, 10080), "secondary": window(9, 60)]]
    #expect(read(accountReply(), limitsReply(limits: weekly)).reading
        == CodexUsageReading(weekly: CodexUsageWindow(usedPercent: 7, resetsAt: 2_000), fiveHour: nil))
}

@Test func codexLimitsWithoutAConfirmedAccountAreNeverAReading() {
    #expect(read(accountReply(user: nil), limitsReply(limits: plan)) == .failed(CodexAccountUsage.unconfirmed))
    #expect(read(accountReply(), limitsReply(account: nil, limits: plan)) == .failed(CodexAccountUsage.unconfirmed))
    #expect(read(limitsReply(limits: plan)) == .failed(CodexAccountUsage.noAnswer))
    #expect(read(accountReply(type: "apiKey"), limitsReply(limits: plan)) == .failed(CodexAccountUsage.noLimits))
    // The two replies a signed-out Codex 0.171.0-alpha.13.2 gave.
    #expect(read(line(["id": 1, "result": ["account": NSNull(), "userId": NSNull(), "requiresOpenaiAuth": true]]),
                 line(["id": 2, "error": ["code": -32600, "message": "codex account authentication required to read rate limits"]]))
        == .failed(.signedOut))
}

/// A stand-in `codex` that records how it was started.
private func fakeCodex(_ script: String, _ body: (URL, URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("codex-usage-\(UUID().uuidString)")
    let home = root.appendingPathComponent("home")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let executable = root.appendingPathComponent("codex")
    try Data("#!/bin/sh\n\(script)\n".utf8).write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    try body(executable, home)
}

@Test func codexClientAsksInTheFolderAndLetsCodexExitByItself() throws {
    let replies = [accountReply(), limitsReply(limits: plan)].map { String(decoding: $0, as: UTF8.self) }
    let script = """
    echo "$@" > "$CODEX_HOME/arguments"
    for n in 1 2 3 4; do read -r request; done
    echo '\(replies[0])'; echo '\(replies[1])'
    cat > /dev/null
    touch "$CODEX_HOME/closed"
    """
    try fakeCodex(script) { executable, home in
        // A folder Codex never used is not touched.
        #expect(CodexAccountUsageClient.run(folder: home.path, executable: executable) == .failed(.signedOut))
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.path).isEmpty)
        try Data().write(to: home.appendingPathComponent("config.toml"))
        #expect(CodexAccountUsageClient.run(folder: home.path, executable: executable).reading == planReading)
        #expect(try String(contentsOf: home.appendingPathComponent("arguments"), encoding: .utf8)
            == "app-server -c features.plugins=false\n")
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("closed").path))
        #expect(CodexAccountUsageClient.run(folder: home.path, executable: nil) == .failed(CodexAccountUsage.notInstalled))
    }
}

@Test func codexClientGivesUpOnACodexThatExitsOrNeverAnswers() throws {
    for script in ["exit 1", "exec sleep 30"] {
        try fakeCodex(script) { executable, home in
            try Data().write(to: home.appendingPathComponent("auth.json"))
            let started = Date()
            #expect(CodexAccountUsageClient.run(folder: home.path, executable: executable, timeout: 0.5)
                == .failed(CodexAccountUsage.noAnswer))
            #expect(Date().timeIntervalSince(started) < 20)
        }
    }
}
