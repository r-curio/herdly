import Foundation
import Testing
@testable import HerdlyApp
@testable import HerdlyCore

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("usage-sign-in-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@Test func onlyTheAgentsOwnSignInPagesAreOpenedOrCopied() {
    func claude(_ line: String) -> UsageSignInEvent? { ClaudeSignIn.event(line: Data(line.utf8)) }
    #expect(claude("https://claude.ai/oauth/authorize?abc") == .link(URL(string: "https://claude.ai/oauth/authorize?abc")!))
    for line in ["Opening browser to sign in…", "http://claude.ai/x", "https://claude.ai.example.com/x", "https://notclaude.ai/x",
                 "https://claude.ai@example.com/x", "file:///etc/hosts", ""] {
        #expect(claude(line) == nil)
    }
    func codex(_ line: String) -> UsageSignInEvent? { CodexSignIn.event(line: Data(line.utf8)) }
    #expect(codex(#"{"id":1,"result":{"type":"chatgpt","loginId":"a","authUrl":"https://auth.openai.com/x"}}"#)
            == .link(URL(string: "https://auth.openai.com/x")!))
    #expect(codex(#"{"id":1,"result":{"authUrl":"https://example.com/x"}}"#) == .finished(false))
    #expect(codex(#"{"id":1,"error":{"message":"no"}}"#) == .finished(false))
    #expect(codex(#"{"method":"account/login/completed","params":{"success":true}}"#) == .finished(true))
    #expect(codex(#"{"method":"account/login/completed","params":{"success":false}}"#) == .finished(false))
    #expect(codex(#"{"id":0,"result":{}}"#) == nil && codex("noise") == nil)
}

@Test func aCodeIsSentOnlyWhenWhole() {
    #expect(ClaudeSignIn.code("  abc_1-2#def \n") == "abc_1-2#def")
    for pasted in ["", "abc", "abc#", "#def", "a#b#c", "a b#c", "a#b\nc"] { #expect(ClaudeSignIn.code(pasted) == nil) }
}

@Test func aSignInNeverInheritsAnotherLogin() {
    let claude = ClaudeSignIn.environment(["PATH": "/bin", "CLAUDE_CONFIG_DIR": "/mine", "CLAUDE_CODE_OAUTH_TOKEN": "x",
                                           "ANTHROPIC_API_KEY": "x"], folder: "/new")
    #expect(claude == ["PATH": "/bin", "CLAUDE_CONFIG_DIR": "/new"])
    let codex = CodexSignIn.environment(["PATH": "/bin", "CODEX_HOME": "/mine", "OPENAI_API_KEY": "x"], folder: "/new")
    #expect(codex == ["PATH": "/bin", "CODEX_HOME": "/new"])
}

@Test func onlyHerdlysOwnFoldersAreDeleted() throws {
    let support = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: support) }
    let folders = UsageAccountFolders(support: support, agent: "claude")
    let made = try #require(folders.make())
    #expect(try FileManager.default.attributesOfItem(atPath: made)[.posixPermissions] as? Int == 0o700)
    #expect(folders.contains(made) && folders.all() == [made])
    let others = [NSHomeDirectory() + "/.claude", folders.root.path, made + "/..", made + "/inside",
                  UsageAccountFolders(support: support, agent: "codex").root.path + "/" + UUID().uuidString]
    for other in others { #expect(!folders.contains(other) && !folders.delete(other)) }
    #expect(folders.delete(made) && folders.all().isEmpty)
}

private func script(_ body: String, in folder: URL) throws -> UsageSignInProcess.Command {
    let program = folder.appendingPathComponent("program")
    try Data("#!/bin/sh\n\(body)\n".utf8).write(to: program)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    return .init(executable: program, arguments: [], environment: ["PATH": "/usr/bin:/bin"])
}

@Test func aPastedCodeReachesTheSignInAndItsExitDecides() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let command = try script("echo https://claude.ai/oauth/authorize?x; printf 'Paste code > '; read code; [ \"$code\" = 'good#code' ]", in: folder)
    for (code, outcome) in [("good#code", UsageSignInProcess.Outcome.succeeded), ("bad#code", .failed)] {
        let control = UsageSignInControl()
        let result = await UsageSignInProcess.run(command, control: control, event: ClaudeSignIn.event) { _ in control.send(code) }
        #expect(result == outcome)
    }
}

@Test func cancellingOrWaitingTooLongStopsTheSignIn() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    var command = try script("echo $$ > '\(folder.path)/pid'; echo https://claude.ai/oauth/authorize?x; exec sleep 600", in: folder)
    func running() throws -> Bool {
        let pid = try #require(pid_t(String(contentsOf: folder.appendingPathComponent("pid"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)))
        return kill(pid, 0) == 0
    }
    let control = UsageSignInControl()
    let cancelled = await UsageSignInProcess.run(command, control: control, event: ClaudeSignIn.event) { _ in control.cancel() }
    #expect(cancelled == .cancelled)
    for _ in 0..<500 where try running() { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try !running())
    command.timeout = 0.3
    #expect(await UsageSignInProcess.run(command) == .timedOut)
}

@Test func claudeDesktopsAccountIsItsLatestSessionsAndNamedOnlyByAMatch() throws {
    let support = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: support) }
    let person = UUID(), work = UUID(), old = UUID(), now = Date()
    for (organization, age) in [(work, 60.0), (old, 86_400.0)] {
        let folder = support.appendingPathComponent("claude-code-sessions/\(person)/\(organization)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("local_1.json")
        try Data("{}".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: file.path)
    }
    let config = support.appendingPathComponent("claude.json")
    func read(_ date: Date = now) -> UsageAccount? { ClaudeDesktopAccount.read(applicationSupport: support, claudeConfig: config, now: date) }
    func name(_ organization: UUID) throws {
        try Data(#"{"oauthAccount":{"accountUuid":"\#(person)","organizationUuid":"\#(organization)","organizationName":"Acme"}}"#.utf8).write(to: config)
    }
    let id = "\(person)/\(work)".lowercased()
    #expect(read() == UsageAccount(id: id, name: ClaudeDesktopAccount.unnamed))
    try name(old)
    #expect(read()?.name == ClaudeDesktopAccount.unnamed)
    try name(work)
    #expect(read() == UsageAccount(id: id, name: "Acme"))
    #expect(read(now.addingTimeInterval(ClaudeDesktopAccount.recent)) == nil)
}

@Test func anUnsignedCopyOfClaudeCodeIsNeverRun() throws {
    let support = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: support) }
    for (path, version) in [("claude-code/2.1.99/a", "2.1.99"), ("claude-code/2.1.335/b", "2.1.335"), ("claude-code-fixed/a", "2.1.330")] {
        let contents = support.appendingPathComponent("\(path)/claude.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version], format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let program = contents.appendingPathComponent("MacOS/claude")
        try Data("#!/bin/sh\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    }
    #expect(ClaudeDesktopCLI.newest(applicationSupport: support)?.path.contains("2.1.335") == true)
    #expect(ClaudeDesktopCLI.executable(applicationSupport: support) == nil)
}
