import AppKit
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
    var loginLine: String?
    var trashWorks = true
    var keychainWorks = true
    /// Runs as the app goes to the Trash.
    var duringTrash: () throws -> Void = {}
    /// Every step past the agents, in the order it ran.
    let steps = OSAllocatedUnfairLock(initialState: [String]())
    /// Its own, so an uninstall here never refuses another test's Configure.
    let writes = ClaudeSetupWrites()

    static let codexConfig = Data("[tui]\nfont_size = 14\n".utf8)
    static let codexHooks = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/keep"}]}]}}"#.utf8)
    static let claudeSettings = Data(#"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"/keep"}]}]}}"#.utf8)

    init(name: String = "herdly-uninstall-") throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(name + UUID().uuidString, isDirectory: true)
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
        let steps = steps, keychainWorks = keychainWorks
        func log(_ step: String) { steps.withLock { $0.append(step) } }
        return await Uninstaller(
            folders: UninstallFolders(home: home, support: support, codex: codex, listedClaude: listed),
            turnOffLaunchAtLogin: { log("login"); return self.loginLine },
            signOutUsageAccounts: { [support] in
                // Each sign-in is kept in the support folder, so it must still be there.
                let there = FileManager.default.fileExists(atPath: support.path)
                steps.withLock { $0.append(there ? "usage" : "usage too late") }
                return true
            },
            removeKeychainItem: { steps.withLock { $0.append("keychain") }; return keychainWorks },
            resetPermissions: { steps.withLock { $0.append("permissions") } },
            trashApp: { log("trash"); try? self.duringTrash(); return self.trashWorks },
            beginRemoval: { log(self.exists(self.support) ? "begin" : "begin too late") }, writes: writes).run()
    }

    /// Nothing past the agents ran.
    func expectOnlyAgentsTouched() {
        #expect(steps.withLock { $0 }.isEmpty)
        #expect(exists(support.appendingPathComponent("attention-snapshot.json")))
    }
}

@MainActor
@Test func uninstallWithNothingConnectedRemovesHerdlysOwnThings() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    #expect(await mac.uninstall() == .finished(leftovers: []))
    #expect(!mac.exists(mac.support))
    #expect(mac.steps.withLock { $0 } == ["begin", "login", "usage", "keychain", "permissions", "trash"])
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
    mac.keychainWorks = false
    let result = await mac.uninstall()
    let keychain = "Delete “Herdly phone alert topic” in Keychain Access."
    #expect(result == .finished(leftovers: ["Remove Herdly in Login Items.", keychain, "Move Herdly to the Trash."]))
    #expect(!mac.exists(mac.support))
    #expect(UninstallDialog(result)?.text
        == "Herdly removed everything else.\n\nRemove Herdly in Login Items.\n\(keychain)\nMove Herdly to the Trash.")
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

@MainActor
@Test func aSupportFolderThatCannotBeDeletedIsListedAndTheRestStillGoes() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    let parent = mac.support.deletingLastPathComponent().path
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent) }
    guard case .finished(let leftovers) = await mac.uninstall() else { Issue.record("Expected a finish"); return }
    #expect(leftovers.count == 1 && leftovers[0].hasPrefix("Delete the folder "))
    #expect(mac.steps.withLock { $0.last } == "trash")
}

@MainActor
@Test func aSupportFolderWrittenAgainMeanwhileIsRemoved() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    mac.duringTrash = {
        try FileManager.default.createDirectory(at: mac.codex.eventsDirectory, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: mac.codex.eventsDirectory.appendingPathComponent("late.json"))
    }
    #expect(await mac.uninstall() == .finished(leftovers: []))
    #expect(!mac.exists(mac.support))
}

@MainActor
@Test func anUnreachableAgentFolderStopsTheUninstall() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    let work = try mac.connectClaude(".claude-work")
    let installed = try Data(contentsOf: work.settingsURL)
    // The folder becomes a link to a drive that isn't connected.
    let drive = mac.home.appendingPathComponent("drive", isDirectory: true)
    try FileManager.default.moveItem(at: work.configDirectory, to: drive)
    try FileManager.default.createSymbolicLink(atPath: work.configDirectory.path, withDestinationPath: mac.home.path + "/unplugged")
    guard case .stopped(let problem, _) = await mac.uninstall() else { Issue.record("Expected a stop"); return }
    #expect(problem.agent == "Claude Code · ~/.claude-work")
    #expect(problem.reason.contains("can’t reach"))
    #expect(mac.exists(work.stateURL) && mac.exists(work.helperURL) && mac.exists(work.backupsURL))
    mac.expectOnlyAgentsTouched()

    // The drive is back.
    try FileManager.default.removeItem(at: work.configDirectory)
    try FileManager.default.moveItem(at: drive, to: work.configDirectory)
    #expect(try Data(contentsOf: work.settingsURL) == installed)
    #expect(await mac.uninstall() == .finished(leftovers: []))
    #expect(try Data(contentsOf: work.settingsURL) == Mac.claudeSettings)
}

@MainActor
@Test func anUnreachableCodexFolderStopsTheUninstall() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    try mac.connectCodex()
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: mac.codex.configDirectory.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mac.codex.configDirectory.path) }
    guard case .stopped(let problem, _) = await mac.uninstall() else { Issue.record("Expected a stop"); return }
    #expect(problem.agent == "Codex")
    #expect(mac.exists(mac.codex.stateURL) && mac.exists(mac.codex.helperURL))
    mac.expectOnlyAgentsTouched()
}

@MainActor
@Test func aFileOnADriveMissingFromVolumesIsNotTakenForDeleted() throws {
    let mac = try Mac()
    defer { mac.remove() }
    let volumes = mac.home.appendingPathComponent("Volumes", isDirectory: true)
    let file = volumes.appendingPathComponent("Work/.claude/settings.json")
    try FileManager.default.createDirectory(at: volumes, withIntermediateDirectories: true)
    #expect(throws: (any Error).self) { try AgentFile.exists(file, record: mac.codex.stateURL, volumes: volumes.standardizedFileURL.path) }
    // Connected, with the folder deleted from it.
    try FileManager.default.createDirectory(at: volumes.appendingPathComponent("Work"), withIntermediateDirectories: true)
    #expect(try !AgentFile.exists(file, record: mac.codex.stateURL, volumes: volumes.standardizedFileURL.path))
}

@MainActor
@Test(arguments: [true, false])
func oneDeletedCodexFileDoesNotBlockUninstall(hooksDeleted: Bool) async throws {
    let mac = try Mac()
    defer { mac.remove() }
    try mac.connectCodex()
    let (deleted, kept, original) = hooksDeleted ? (mac.codex.hooksURL, mac.codex.configURL, Mac.codexConfig)
        : (mac.codex.configURL, mac.codex.hooksURL, Mac.codexHooks)
    try FileManager.default.removeItem(at: deleted)
    #expect(throws: CodexSetupError.self) { try CodexSetupInstaller().undo(roots: mac.codex) }
    #expect(await mac.uninstall() == .finished(leftovers: []))
    #expect(try Data(contentsOf: kept) == original)
    #expect(!mac.exists(deleted))
}

@MainActor
@Test func hooksCopiedToAnotherFolderStopBeforeAnyAgentIsTouched() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    try mac.connectCodex()
    let main = try mac.connectClaude(".claude")
    let installed = try Data(contentsOf: main.settingsURL)
    let copy = mac.home.appendingPathComponent(".claude-copy", isDirectory: true)
    try FileManager.default.copyItem(at: main.configDirectory, to: copy)
    mac.listed.append(copy)
    guard case .stopped(let problem, let disconnected) = await mac.uninstall() else { Issue.record("Expected a stop"); return }
    #expect(problem.agent == "Claude Code · ~/.claude-copy")
    #expect(disconnected.isEmpty)
    #expect(try Data(contentsOf: main.settingsURL) == installed)
    #expect(mac.exists(main.helperURL) && mac.exists(main.stateURL) && mac.exists(mac.codex.stateURL))
    mac.expectOnlyAgentsTouched()

    try Mac.claudeSettings.write(to: copy.appendingPathComponent("settings.json"))
    #expect(await mac.uninstall() == .finished(leftovers: []))
    #expect(try Data(contentsOf: main.settingsURL) == Mac.claudeSettings)
}

@MainActor
@Test func codexHooksWithoutAnInstallRecordStopTheUninstall() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    try mac.connectCodex()
    try FileManager.default.removeItem(at: mac.codex.stateURL)
    guard case .stopped(let problem, _) = await mac.uninstall() else { Issue.record("Expected a stop"); return }
    #expect(problem.agent == "Codex")
    #expect(mac.exists(mac.codex.helperURL))
    mac.expectOnlyAgentsTouched()
}

@MainActor
@Test func aStatusLineWithoutAnInstallRecordStopsTheUninstall() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    let claude = try mac.connectClaude(".claude")
    try FileManager.default.removeItem(at: claude.stateURL)
    var settings = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: claude.settingsURL)) as? [String: Any])
    settings["hooks"] = nil
    try JSONSerialization.data(withJSONObject: settings).write(to: claude.settingsURL)
    guard case .stopped(let problem, _) = await mac.uninstall() else { Issue.record("Expected a stop"); return }
    #expect(problem.reason.contains("status line"))
    mac.expectOnlyAgentsTouched()
}

@MainActor
@Test func hooksAreFoundWhenTheHomeFolderHasAnApostrophe() async throws {
    let mac = try Mac(name: "herdly-o'brien-")
    defer { mac.remove() }
    let claude = try mac.connectClaude(".claude")
    try FileManager.default.removeItem(at: claude.stateURL)
    guard case .stopped = await mac.uninstall() else { Issue.record("Expected a stop"); return }
    mac.expectOnlyAgentsTouched()
}

@MainActor
@Test func nothingCanBeSetUpOnceAnUninstallStarts() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    #expect(await mac.uninstall() == .finished(leftovers: []))
    await #expect(throws: ClaudeSetupWrites.Uninstalling.self) { try await mac.writes.configure {} }
}

@MainActor
@Test func aStoppedUninstallAllowsSetupAgain() async throws {
    let mac = try Mac()
    defer { mac.remove() }
    let claude = try mac.connectClaude(".claude")
    try Data("{ not json".utf8).write(to: claude.settingsURL)
    guard case .stopped = await mac.uninstall() else { Issue.record("Expected a stop"); return }
    try await mac.writes.configure {}
}

@MainActor
@Test func onlyTheUninstallButtonConfirms() {
    let alert = UninstallDialog.confirmationAlert()
    #expect(alert.buttons.map(\.title) == ["Uninstall", "Cancel"])
    #expect(alert.buttons[0].keyEquivalent.isEmpty && alert.buttons[0].hasDestructiveAction)
    #expect(alert.buttons[1].keyEquivalent == "\u{1b}")
    #expect(UninstallDialog.confirms(.alertFirstButtonReturn))
    for response in [NSApplication.ModalResponse.alertSecondButtonReturn, .cancel, .abort, .stop] {
        #expect(!UninstallDialog.confirms(response))
    }
}
