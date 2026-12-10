import Foundation
import os
import Testing
@testable import HerdlyCore
@testable import HerdlyApp

// Uninstall Herdly (#527). Every agent folder, support folder and "app" is in a temporary directory, and
// the login item, Keychain, permissions and Trash are stand-ins: nothing of the user's is read or changed.

private let claudeCapabilities = ClaudeCapabilities(installed: true, supported: true, version: "2.1.300")
private let codexCapabilities = CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true,
                                                  cliVersion: "0.150.0", cliInstalled: true)

@MainActor
private final class Mac {
    let home: URL
    let support: URL
    let codex: CodexSetupRoots
    var listed: [URL]
    var steps: [String] = []
    var loginLine: String?
    var trashWorks = true
    let background = OSAllocatedUnfairLock(initialState: [String]())

    static let codexConfig = Data("[tui]\nfont_size = 14\n".utf8)
    static let codexHooks = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/keep"}]}]}}"#.utf8)
    static let claudeSettings = Data(#"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"/keep"}]}]}}"#.utf8)

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-uninstall-" + UUID().uuidString, isDirectory: true)
        support = home.appendingPathComponent("Library/Application Support/Herdly", isDirectory: true)
        codex = CodexSetupRoots(configDirectory: home.appendingPathComponent(".codex", isDirectory: true), helperDirectory: support,
                                eventsDirectory: support.appendingPathComponent("events", isDirectory: true))
        listed = [home.appendingPathComponent(".claude", isDirectory: true)]
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: support.appendingPathComponent("attention-snapshot.json"))
    }

    func remove() { try? FileManager.default.removeItem(at: home) }
    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func connectCodex() throws {
        try FileManager.default.createDirectory(at: codex.configDirectory, withIntermediateDirectories: true)
        try Self.codexConfig.write(to: codex.configURL)
        try Self.codexHooks.write(to: codex.hooksURL)
        let plan = try #require(CodexSetupDetection.setupSnapshot(roots: codex, capabilities: codexCapabilities).plan)
        _ = try CodexSetupInstaller().install(plan, roots: codex, helper: Data("helper".utf8), capabilities: codexCapabilities)
    }

    @discardableResult
    func connectClaude(_ folder: String) throws -> ClaudeSetupRoots {
        let config = home.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        let roots = ClaudeSetupDetection.setupRoots(configDirectory: config, applicationSupport: support)
        try Self.claudeSettings.write(to: roots.settingsURL)
        let plan = ClaudeSetupPlanner.plan(capabilities: claudeCapabilities, settings: Self.claudeSettings, helperPath: roots.helperURL,
                                           eventsPath: roots.eventsDirectory, sourceScope: config,
                                           policy: ClaudeSetupPolicy(titleSettingRequired: false), usageEnabled: true,
                                           settingsExisted: true, installRecordPresent: false)
        _ = try ClaudeSetupInstaller().install(plan, roots: roots, helper: Data("helper".utf8), capabilities: claudeCapabilities)
        #expect(try Data(contentsOf: roots.settingsURL) != Self.claudeSettings)
        return roots
    }

    func uninstall() async -> UninstallResult {
        let background = background
        return await Uninstaller(
            folders: UninstallFolders(home: home, support: support, codex: codex, listedClaude: listed),
            turnOffLaunchAtLogin: { self.steps.append("login"); return self.loginLine },
            removeKeychainItem: { background.withLock { $0.append("keychain") }; return true },
            resetPermissions: { background.withLock { $0.append("permissions") } },
            trashApp: { self.steps.append("trash"); return self.trashWorks }).run()
    }

    /// Nothing past the agents ran.
    func expectOnlyAgentsTouched() {
        #expect(steps.isEmpty)
        #expect(background.withLock { $0 }.isEmpty)
        #expect(exists(support.appendingPathComponent("attention-snapshot.json")))
    }
}

@MainActor
@Test func uninstallWithNothingConnectedRemovesHerdlysOwnThings() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    #expect(await mac.uninstall() == .finished(leftovers: []))
    #expect(!mac.exists(mac.support))
    #expect(mac.steps == ["login", "trash"])
    #expect(mac.background.withLock { $0 } == ["keychain", "permissions"])
}

@MainActor
@Test func uninstallRestoresEveryAgentIncludingAFolderNoLongerInSettings() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    try mac.connectCodex()
    let main = try mac.connectClaude(".claude")
    // Set up, then taken off the Settings list: only its install record still names it.
    let unlisted = try mac.connectClaude(".claude-work")
    #expect(await mac.uninstall() == .finished(leftovers: []))
    #expect(try Data(contentsOf: mac.codex.configURL) == Mac.codexConfig)
    #expect(try Data(contentsOf: mac.codex.hooksURL) == Mac.codexHooks)
    #expect(try Data(contentsOf: main.settingsURL) == Mac.claudeSettings)
    #expect(try Data(contentsOf: unlisted.settingsURL) == Mac.claudeSettings)
    #expect(!mac.exists(mac.support))
}

@MainActor
@Test func aFailedDisconnectKeepsHerdlyAndTryingAgainFinishes() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    try mac.connectCodex()
    let work = try mac.connectClaude(".claude-work")
    let installed = try Data(contentsOf: work.settingsURL)
    let broken = Data("{ not json".utf8)
    try broken.write(to: work.settingsURL)

    let stopped = await mac.uninstall()
    guard case .stopped(let problem, let disconnected) = stopped else { Issue.record("Expected a stop, got \(stopped)"); return }
    #expect(problem.agent == "Claude Code · ~/.claude-work")
    #expect(!problem.reason.isEmpty)
    #expect(disconnected == ["Codex"])
    #expect(try Data(contentsOf: work.settingsURL) == broken)
    #expect(mac.exists(work.stateURL))
    #expect(mac.exists(work.helperURL))
    #expect(mac.exists(work.backupsURL))
    mac.expectOnlyAgentsTouched()
    let dialog = try #require(UninstallDialog(stopped))
    #expect(dialog.title == "Herdly couldn’t disconnect Claude Code · ~/.claude-work")
    #expect(dialog.text.hasSuffix("Herdly is still installed. Already disconnected: Codex."))

    try installed.write(to: work.settingsURL)
    #expect(await mac.uninstall() == .finished(leftovers: []))
    #expect(try Data(contentsOf: work.settingsURL) == Mac.claudeSettings)
    #expect(!mac.exists(mac.support))
}

@MainActor
@Test func anUnreadableInstallRecordStopsBeforeAnyAgentIsTouched() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    try mac.connectCodex()
    let hooks = try Data(contentsOf: mac.codex.hooksURL)
    let claude = try mac.connectClaude(".claude")
    try Data("{}".utf8).write(to: claude.stateURL)
    guard case .stopped(let problem, let disconnected) = await mac.uninstall() else { Issue.record("Expected a stop"); return }
    #expect(problem.agent == "Claude Code")
    #expect(disconnected.isEmpty)
    #expect(try Data(contentsOf: mac.codex.hooksURL) == hooks)
    mac.expectOnlyAgentsTouched()
}

@MainActor
@Test func hooksWithoutAnInstallRecordStopTheUninstall() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    let claude = try mac.connectClaude(".claude")
    try FileManager.default.removeItem(at: claude.stateURL)
    let settings = try Data(contentsOf: claude.settingsURL)
    guard case .stopped(let problem, _) = await mac.uninstall() else { Issue.record("Expected a stop"); return }
    #expect(problem.agent == "Claude Code")
    #expect(problem.reason.contains("HerdlyHook"))
    #expect(try Data(contentsOf: claude.settingsURL) == settings)
    #expect(mac.exists(claude.helperURL))
    mac.expectOnlyAgentsTouched()
}

@MainActor
@Test func aPermissionRuleNamingTheHelperDoesNotBlockUninstall() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    let settings = mac.listed[0].appendingPathComponent("settings.json")
    try FileManager.default.createDirectory(at: mac.listed[0], withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: ["permissions": ["allow": ["Bash(\(mac.support.path)/HerdlyHook *)"]]]).write(to: settings)
    #expect(await mac.uninstall() == .finished(leftovers: []))
}

@MainActor
@Test func aDeletedAgentFolderDoesNotBlockUninstall() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    try mac.connectCodex()
    let claude = try mac.connectClaude(".claude-old")
    try FileManager.default.removeItem(at: mac.codex.configDirectory)
    try FileManager.default.removeItem(at: claude.configDirectory)
    #expect(await mac.uninstall() == .finished(leftovers: []))
    #expect(!mac.exists(mac.codex.configDirectory))
    #expect(!mac.exists(claude.configDirectory))
    #expect(!mac.exists(mac.support))
}

@MainActor
@Test func whatCannotBeRemovedIsListedAndTheRestStillGoes() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    mac.loginLine = "Remove Herdly in Login Items."
    mac.trashWorks = false
    let result = await mac.uninstall()
    #expect(result == .finished(leftovers: ["Remove Herdly in Login Items.", "Move Herdly to the Trash."]))
    #expect(!mac.exists(mac.support))
    #expect(UninstallDialog(result)?.text == "Herdly removed everything else.\n\nRemove Herdly in Login Items.\nMove Herdly to the Trash.")
    #expect(UninstallDialog(.finished(leftovers: [])) == nil)
}

/// Busy Claude sessions keep thousands of records; a real folder with 6,423 stopped the first live uninstall.
@MainActor
@Test func aBusyEventsFolderDoesNotBlockDisconnecting() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    let claude = try mac.connectClaude(".claude")
    try FileManager.default.createDirectory(at: claude.eventsDirectory, withIntermediateDirectories: true)
    for index in 0..<4_200 {
        try Data("{}".utf8).write(to: claude.eventsDirectory.appendingPathComponent("\(index).json"))
    }
    #expect(await mac.uninstall() == .finished(leftovers: []))
    #expect(try Data(contentsOf: claude.settingsURL) == Mac.claudeSettings)
    #expect(!mac.exists(mac.support))
}
