import Foundation
import Testing
@testable import HerdlyCore
@testable import HerdlyApp

@Test func setupPreviewRequiresConfigureAndPreservesExistingHooks() throws {
    let capabilities = CodexCapabilities(cli: true, desktop: true, ghostty: true, supported: true)
    let hooks = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/usr/local/bin/other"}]}]}}"#
    let plan = CodexSetupPlanner.plan(capabilities: capabilities,
                                      config: "[tui]\nfont_size = 14\n",
                                      hooks: Data(hooks.utf8),
                                      helperPath: URL(fileURLWithPath: "/tmp/Herdly/HerdlyHook"),
                                      eventsPath: URL(fileURLWithPath: "/tmp/Herdly/events"))
    #expect(plan.status == .ready)
    #expect(plan.requiresConfigure)
    #expect(plan.configChange == "[tui]\nfont_size = 14\nterminal_title = [\"session-id\"]\n\n[features]\nhooks = true\n")
    #expect(CodexSetupValidator.hasHooksEnabled(in: plan.configChange))
    let object = try #require(JSONSerialization.jsonObject(with: plan.hooksChange) as? [String: Any])
    let stop = try #require(object["hooks"] as? [String: Any])["Stop"] as? [[String: Any]]
    #expect(stop?.count == 2)
    #expect((stop?.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String == "/usr/local/bin/other")
    #expect(plan.hooksChange != Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/usr/local/bin/other"}]}]}}"#.utf8))
    #expect(CodexSetupValidator.hasRequiredHooks(plan.hooksChange, command: plan.helperCommand))
    #expect(CodexSetupValidator.hasSessionTitle(in: plan.configChange))
}

@Test func setupPreviewRefusesMalformedConfigurationAndUnsupportedRuntime() {
    let unsupported = CodexSetupPlanner.plan(
        capabilities: CodexCapabilities(cli: false, desktop: false, ghostty: true, supported: false),
        config: "not = [valid",
        hooks: Data("{}".utf8),
        helperPath: URL(fileURLWithPath: "/tmp/helper"),
        eventsPath: URL(fileURLWithPath: "/tmp/events"))
    #expect(unsupported.status == .unsupported("No supported Codex runtime was detected."))

    let malformed = CodexSetupPlanner.plan(
        capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true),
        config: "[tui\n",
        hooks: Data("{}".utf8),
        helperPath: URL(fileURLWithPath: "/tmp/helper"),
        eventsPath: URL(fileURLWithPath: "/tmp/events"))
    #expect(malformed.status == .malformed("Codex config.toml is not valid enough to edit safely."))

    for config in ["broken =", "x = [not valid TOML]", "[tui]\na = 1\n[tui]\nb = 2\n",
                   "foo bar = 1\n", "[foo bar]\na = 1\n", "name = \"bad\\q\"\n",
                   "name = \"bad\u{1}\"\n", "[\"bad\\q\"]\na = 1\n"] {
        let malformed = CodexSetupPlanner.plan(
            capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true),
            config: config, hooks: Data("{}".utf8), helperPath: URL(fileURLWithPath: "/tmp/helper"),
            eventsPath: URL(fileURLWithPath: "/tmp/events"))
        #expect(malformed.status == .malformed("Codex config.toml is not valid enough to edit safely."))
    }

    let duplicateKey = CodexSetupPlanner.plan(
        capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true),
        config: "[projects.\"/tmp/a\"]\nname = \"a\"\nname = \"b\"\n", hooks: Data("{}".utf8),
        helperPath: URL(fileURLWithPath: "/tmp/helper"), eventsPath: URL(fileURLWithPath: "/tmp/events"))
    #expect(duplicateKey.status == .malformed("Codex config.toml is not valid enough to edit safely."))
    let quotedProject = CodexSetupPlanner.plan(
        capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true),
        config: "[projects.\"/tmp/project with space\"]\nname = \"project\"\n", hooks: Data("{}".utf8),
        helperPath: URL(fileURLWithPath: "/tmp/helper"), eventsPath: URL(fileURLWithPath: "/tmp/events"))
    #expect(quotedProject.status == .ready)

    let unbalanced = CodexSetupPlanner.plan(
        capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true),
        config: "[tui]\nterminal_title = [\"session-id\"\n",
        hooks: Data("{}".utf8), helperPath: URL(fileURLWithPath: "/tmp/helper"), eventsPath: URL(fileURLWithPath: "/tmp/events"))
    #expect(unbalanced.status == .malformed("Codex config.toml is not valid enough to edit safely."))
}

@Test func setupInstallIsIdempotentAndUndoPreservesLaterConfigEdits() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex")
    let helperRoot = root.appendingPathComponent("Herdly")
    let eventsRoot = helperRoot.appendingPathComponent("events")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data("[tui]\nfont_size = 14\n".utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    let existing = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/keep"}]}]}}"#
    try Data(existing.utf8).write(to: configRoot.appendingPathComponent("hooks.json"))
    let helper = Data("helper-v1".utf8)
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot, eventsDirectory: eventsRoot)
    let plan = CodexSetupPlanner.plan(capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true),
                                      config: "[tui]\nfont_size = 14\n", hooks: Data(existing.utf8),
                                      helperPath: roots.helperURL, eventsPath: eventsRoot, hooksPath: roots.hooksURL)
    let installer = CodexSetupInstaller()
    let firstStatus = try installer.install(plan, roots: roots, helper: helper,
                                  capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true))
    #expect(firstStatus == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))
    #expect(try installer.install(plan, roots: roots, helper: helper,
                                  capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true)) == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))
    #expect(((try FileManager.default.attributesOfItem(atPath: roots.helperURL.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o111 != 0)
    let staleEvent: [String: Any] = ["hook_event_name": "SessionStart", "session_id": UUID().uuidString, "source": CodexSetupRequirements.helperSource, "installation_id": plan.installationID, "received_at": "2026-01-01T00:00:00Z", "captured_at": 0]
    try JSONSerialization.data(withJSONObject: staleEvent).write(to: eventsRoot.appendingPathComponent("stale.json"))
    #expect(installer.status(roots: roots, capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true)) == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))
    let wrongIDEvent: [String: Any] = ["hook_event_name": "SessionStart", "session_id": UUID().uuidString, "source": CodexSetupRequirements.helperSource, "installation_id": UUID().uuidString, "received_at": "2026-09-12T00:00:00Z", "captured_at": Date().timeIntervalSince1970 + 1]
    try JSONSerialization.data(withJSONObject: wrongIDEvent).write(to: eventsRoot.appendingPathComponent("wrong-id.json"))
    #expect(installer.status(roots: roots, capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true)) == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))
    let event: [String: Any] = ["hook_event_name": "SessionStart", "session_id": UUID().uuidString, "source": CodexSetupRequirements.helperSource, "installation_id": plan.installationID, "received_at": "2026-09-12T00:00:00Z", "captured_at": Date().timeIntervalSince1970 + 1]
    try JSONSerialization.data(withJSONObject: event).write(to: eventsRoot.appendingPathComponent("event.json"))
    #expect(installer.status(roots: roots, capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true)) == .connected)
    try FileManager.default.removeItem(at: eventsRoot.appendingPathComponent("event.json"))
    let configBeforeMalformed = try String(contentsOf: roots.configURL)
    try Data((configBeforeMalformed + "broken =\n").utf8).write(to: roots.configURL)
    #expect(installer.status(roots: roots, capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true)) == .malformed("Codex config.toml is not valid enough to verify safely."))
    try Data(configBeforeMalformed.utf8).write(to: roots.configURL)
    let futureEvent: [String: Any] = ["hook_event_name": "SessionStart", "session_id": UUID().uuidString, "source": CodexSetupRequirements.helperSource, "installation_id": plan.installationID, "received_at": "2099-01-01T00:00:00Z", "captured_at": Date().timeIntervalSince1970 + 3600]
    try JSONSerialization.data(withJSONObject: futureEvent).write(to: eventsRoot.appendingPathComponent("future.json"))
    #expect(installer.status(roots: roots, capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true)) == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))
    let installed = try String(contentsOf: roots.configURL)
    let edited = installed.replacingOccurrences(of: "[features]\nhooks = true\n", with: "[features]\nhooks = true\nuser_note = true\n")
    #expect(edited != installed)
    try Data(edited.utf8).write(to: roots.configURL)
    // Codex rewrites config.toml on its own after setup; Herdly keeps working and re-baselines.
    let rebaselinePlan = CodexSetupPlanner.plan(capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true),
                                                 config: edited, hooks: try Data(contentsOf: roots.hooksURL),
                                                 helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    #expect(!rebaselinePlan.requiresConfigure)
    #expect(installer.status(roots: roots, capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true)) == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))
    #expect(try installer.install(rebaselinePlan, roots: roots, helper: helper, capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true)) == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))
    #expect(try String(contentsOf: roots.configURL) == edited)
    // Undo removes only Herdly's lines and trust tables; the user's later edit survives in the [features] table it shares.
    #expect(try installer.undo(roots: roots) == .notConfigured)
    let afterUndo = try String(contentsOf: roots.configURL)
    #expect(afterUndo == "[tui]\nfont_size = 14\n\n[features]\nuser_note = true\n", "actual: \(afterUndo.debugDescription)")
    let restoredHooks = try JSONSerialization.jsonObject(with: Data(contentsOf: roots.hooksURL)) as! [String: Any]
    let stop = (restoredHooks["hooks"] as! [String: Any])["Stop"] as! [[String: Any]]
    #expect((stop.first!["hooks"] as! [[String: Any]]).first!["command"] as! String == "/keep")
    #expect(!FileManager.default.fileExists(atPath: roots.helperURL.path))
}

@Test func setupInstallRejectsAConfigurationRaceWithoutWriting() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex")
    let helperRoot = root.appendingPathComponent("Herdly")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = "[tui]\n"
    let hooks = Data("{}".utf8)
    try Data(config.utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    try hooks.write(to: configRoot.appendingPathComponent("hooks.json"))
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot, eventsDirectory: helperRoot.appendingPathComponent("events"))
    let plan = CodexSetupPlanner.plan(capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true),
                                      config: config, hooks: hooks, helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    try Data("changed = true\n".utf8).write(to: roots.configURL)
    #expect(throws: CodexSetupError.conflict("Codex configuration changed after the preview. Review setup again.")) {
        _ = try CodexSetupInstaller().install(plan, roots: roots, helper: Data("helper".utf8), capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true))
    }
    #expect(try String(contentsOf: roots.configURL) == "changed = true\n")
    #expect(!FileManager.default.fileExists(atPath: roots.helperURL.path))
}

@Test func setupInstallRejectsAnIdenticalUnownedHelper() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex")
    let helperRoot = root.appendingPathComponent("Herdly")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = "[tui]\n"
    let hooks = Data("{}".utf8)
    let helper = Data("same-bytes-but-unowned".utf8)
    try Data(config.utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    try hooks.write(to: configRoot.appendingPathComponent("hooks.json"))
    try FileManager.default.createDirectory(at: helperRoot, withIntermediateDirectories: true)
    try helper.write(to: helperRoot.appendingPathComponent("HerdlyHook"))
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot,
                                eventsDirectory: helperRoot.appendingPathComponent("events"))
    let capabilities = CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true)
    let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: config, hooks: hooks,
                                      helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    #expect(throws: CodexSetupError.conflict("A different file already exists at Herdly's helper path.")) {
        _ = try CodexSetupInstaller().install(plan, roots: roots, helper: helper, capabilities: capabilities)
    }
    #expect(try String(contentsOf: roots.configURL) == config)
    #expect(try Data(contentsOf: roots.hooksURL) == hooks)
    #expect(!FileManager.default.fileExists(atPath: roots.stateURL.path))
}

@Test func setupRepairsMissingHelperWithoutLosingUndoSnapshots() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex")
    let helperRoot = root.appendingPathComponent("Herdly")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let originalConfig = "[tui]\nfont_size = 14\n"
    let originalHooks = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/keep"}]}]}}"#.utf8)
    try Data(originalConfig.utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    try originalHooks.write(to: configRoot.appendingPathComponent("hooks.json"))
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot,
                                eventsDirectory: helperRoot.appendingPathComponent("events"))
    let capabilities = CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true)
    let helper = Data("helper".utf8)
    let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: originalConfig, hooks: originalHooks,
                                      helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    let installer = CodexSetupInstaller()
    _ = try installer.install(plan, roots: roots, helper: helper, capabilities: capabilities)
    let sibling = helperRoot.appendingPathComponent("user-owned-note")
    try Data("keep me".utf8).write(to: sibling)
    let ownedEvent: [String: Any] = ["source": CodexSetupRequirements.helperSource,
                                     "installation_id": plan.installationID,
                                     "hook_event_name": "SessionStart", "session_id": UUID().uuidString,
                                     "received_at": "2026-01-01T00:00:00Z", "captured_at": 0]
    try JSONSerialization.data(withJSONObject: ownedEvent).write(to: roots.eventsDirectory.appendingPathComponent("owned.json"))
    try Data("keep this event directory file".utf8).write(to: roots.eventsDirectory.appendingPathComponent("user-note.txt"))
    #expect(FileManager.default.fileExists(atPath: helperRoot.appendingPathComponent("backups").path))
    try FileManager.default.removeItem(at: roots.helperURL)
    #expect(installer.status(roots: roots, capabilities: capabilities) == .repairRequired("Herdly's helper is missing; Configure Codex to repair setup."))
    let installedConfig = try String(contentsOf: roots.configURL)
    let installedHooks = try Data(contentsOf: roots.hooksURL)
    let repairPlan = CodexSetupPlanner.plan(capabilities: capabilities, config: installedConfig, hooks: installedHooks,
                                            helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    #expect(!repairPlan.requiresConfigure)
    _ = try installer.install(repairPlan, roots: roots, helper: helper, capabilities: capabilities)
    #expect(installer.status(roots: roots, capabilities: capabilities) == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))
    #expect(try installer.undo(roots: roots) == .notConfigured)
    #expect(try String(contentsOf: roots.configURL) == originalConfig)
    #expect(try Data(contentsOf: roots.hooksURL) == originalHooks)
    #expect(FileManager.default.fileExists(atPath: roots.eventsDirectory.path))
    #expect(!FileManager.default.fileExists(atPath: roots.eventsDirectory.appendingPathComponent("owned.json").path))
    #expect(FileManager.default.fileExists(atPath: roots.eventsDirectory.appendingPathComponent("user-note.txt").path))
    #expect(!FileManager.default.fileExists(atPath: helperRoot.appendingPathComponent("backups").path))
    #expect(FileManager.default.fileExists(atPath: sibling.path))
    #expect(FileManager.default.fileExists(atPath: helperRoot.path))
}

@Test func setupPreviewReopensTuiAfterALaterSection() {
    let plan = CodexSetupPlanner.plan(
        capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true),
        config: "[tui]\nfont_size = 14\n[network]\nproxy = \"none\"\n",
        hooks: Data("{}".utf8), helperPath: URL(fileURLWithPath: "/tmp/helper"), eventsPath: URL(fileURLWithPath: "/tmp/events"))
    #expect(plan.configChange == "[tui]\nfont_size = 14\nterminal_title = [\"session-id\"]\n[network]\nproxy = \"none\"\n\n[features]\nhooks = true\n")
}

@Test(arguments: CodexSetupRequirements.legacyHookTimeouts)
func setupMigratesLegacyHerdlyTimeoutWithoutAddingDuplicateHandlers(legacyTimeout: Int) throws {
    let helper = URL(fileURLWithPath: "/tmp/herdly/HerdlyHook")
    let events = URL(fileURLWithPath: "/tmp/herdly/events")
    let id = UUID().uuidString
    let command = CodexSetupPlanner.command(helperPath: helper, eventsPath: events, installationID: id)
    let hooks: [String: Any] = ["hooks": Dictionary(uniqueKeysWithValues: CodexSetupRequirements.hookEvents.map { event in
        (event, [["hooks": [["type": "command", "command": command, "timeout": legacyTimeout]]]])
    })]
    let data = try JSONSerialization.data(withJSONObject: hooks)
    let plan = CodexSetupPlanner.plan(capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true),
                                      config: "[tui]\nterminal_title = [\"session-id\"]\n", hooks: data,
                                      helperPath: helper, eventsPath: events)
    #expect(plan.installationID == id)
    #expect(plan.requiresConfigure)
    guard let root = try JSONSerialization.jsonObject(with: plan.hooksChange) as? [String: Any],
          let migrated = root["hooks"] as? [String: Any] else {
        Issue.record("migrated hooks were not valid JSON")
        return
    }
    for event in CodexSetupRequirements.hookEvents {
        guard let entries = migrated[event] as? [[String: Any]], let nested = entries.first?["hooks"] as? [[String: Any]] else {
            Issue.record("missing migrated hooks for \(event)")
            continue
        }
        #expect(nested.count == 1)
        #expect((nested.first?["timeout"] as? NSNumber)?.intValue == CodexSetupRequirements.hookTimeout)
    }
}

@Test func setupInstallRollbackRestoresAfterInjectedWriteFailure() throws {
    struct Failure: Error {}
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex")
    let helperRoot = root.appendingPathComponent("Herdly")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = "[tui]\n"
    let hooks = Data("{}".utf8)
    try Data(config.utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    try hooks.write(to: configRoot.appendingPathComponent("hooks.json"))
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot, eventsDirectory: helperRoot.appendingPathComponent("events"))
    let plan = CodexSetupPlanner.plan(capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true), config: config, hooks: hooks, helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    var failed = false
    let installer = CodexSetupInstaller { url in
        if url == roots.configURL && !failed { failed = true; throw Failure() }
    }
    #expect(throws: CodexSetupError.failed("Setup was not completed; the original configuration was restored.")) {
        _ = try installer.install(plan, roots: roots, helper: Data("helper".utf8), capabilities: CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true))
    }
    #expect(try String(contentsOf: roots.configURL) == config)
    #expect(try Data(contentsOf: roots.hooksURL) == hooks)
    #expect(!FileManager.default.fileExists(atPath: roots.helperURL.path))
}

@Test func setupUndoRollbackRestoresInstalledStateAfterInjectedWriteFailure() throws {
    struct Failure: Error {}
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex")
    let helperRoot = root.appendingPathComponent("Herdly")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = "[tui]\n"
    let hooks = Data("{}".utf8)
    try Data(config.utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    try hooks.write(to: configRoot.appendingPathComponent("hooks.json"))
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot, eventsDirectory: helperRoot.appendingPathComponent("events"))
    let capabilities = CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true)
    let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: config, hooks: hooks, helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    let installer = CodexSetupInstaller()
    _ = try installer.install(plan, roots: roots, helper: Data("helper".utf8), capabilities: capabilities)
    let installedConfig = try String(contentsOf: roots.configURL)
    let installedHooks = try Data(contentsOf: roots.hooksURL)
    var writes = 0
    let failingUndo = CodexSetupInstaller { _ in
        writes += 1
        if writes == 2 { throw Failure() }
    }
    #expect(throws: CodexSetupError.failed("Undo was not completed; the installed configuration was restored.")) {
        _ = try failingUndo.undo(roots: roots)
    }
    #expect(try String(contentsOf: roots.configURL) == installedConfig)
    #expect(try Data(contentsOf: roots.hooksURL) == installedHooks)
    #expect(FileManager.default.fileExists(atPath: roots.helperURL.path))
    #expect(FileManager.default.fileExists(atPath: roots.stateURL.path))
}

@Test func setupUndoCleanupFailureRestoresOwnedEventsAndBackups() throws {
    struct Failure: Error {}
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex")
    let helperRoot = root.appendingPathComponent("Herdly")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = "[tui]\n"
    let hooks = Data("{}".utf8)
    try Data(config.utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    try hooks.write(to: configRoot.appendingPathComponent("hooks.json"))
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot, eventsDirectory: helperRoot.appendingPathComponent("events"))
    let capabilities = CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true)
    let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: config, hooks: hooks, helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    _ = try CodexSetupInstaller().install(plan, roots: roots, helper: Data("helper".utf8), capabilities: capabilities)

    let sessionID = UUID().uuidString
    let ownedEvent = try JSONSerialization.data(withJSONObject: [
        "hook_event_name": "SessionStart",
        "session_id": sessionID,
        "source": CodexSetupRequirements.helperSource,
        "installation_id": plan.installationID,
        "received_at": "2026-09-12T00:00:00Z",
        "captured_at": Date().timeIntervalSince1970
    ])
    try FileManager.default.createDirectory(at: roots.eventsDirectory, withIntermediateDirectories: true)
    let ownedEventURL = roots.eventsDirectory.appendingPathComponent("owned.json")
    let foreignEventURL = roots.eventsDirectory.appendingPathComponent("foreign.json")
    try ownedEvent.write(to: ownedEventURL)
    try Data("keep".utf8).write(to: foreignEventURL)
    let backupsDirectory = helperRoot.appendingPathComponent("backups")
    let backup = try #require(FileManager.default.contentsOfDirectory(at: backupsDirectory, includingPropertiesForKeys: nil).first)
    var eventWasRemovedBeforeFailure = false
    let failingUndo = CodexSetupInstaller(beforeCleanup: { _ in
        eventWasRemovedBeforeFailure = !FileManager.default.fileExists(atPath: ownedEventURL.path)
        throw Failure()
    })

    #expect(throws: CodexSetupError.failed("Undo was not completed; the installed configuration was restored.")) {
        _ = try failingUndo.undo(roots: roots)
    }
    #expect(eventWasRemovedBeforeFailure)
    #expect(FileManager.default.fileExists(atPath: ownedEventURL.path))
    #expect(try Data(contentsOf: ownedEventURL) == ownedEvent)
    #expect(FileManager.default.fileExists(atPath: foreignEventURL.path))
    #expect(FileManager.default.fileExists(atPath: backup.path))
    #expect(try String(contentsOf: backup.appendingPathComponent("config.toml")) == config)
    #expect(try Data(contentsOf: backup.appendingPathComponent("hooks.json")) == hooks)
    #expect(FileManager.default.fileExists(atPath: roots.helperURL.path))
    #expect(FileManager.default.fileExists(atPath: roots.stateURL.path))
}

@Test func setupEnablesCodexHooksFeatureWithoutOverridingTheUsersChoice() {
    let capabilities = CodexCapabilities(cli: true, desktop: true, ghostty: true, supported: true)
    let helper = URL(fileURLWithPath: "/tmp/Herdly/HerdlyHook"), events = URL(fileURLWithPath: "/tmp/Herdly/events")
    // An existing [features] table gets the flag inserted before the next table, keeping other keys.
    let inserted = CodexSetupPlanner.plan(capabilities: capabilities,
                                          config: "[tui]\nterminal_title = [\"session-id\"]\n\n[features]\nmemories = true\n\n[mcp_servers.x]\nurl = \"u\"\n",
                                          hooks: Data("{}".utf8), helperPath: helper, eventsPath: events)
    #expect(inserted.status == .ready)
    #expect(inserted.configChange == "[tui]\nterminal_title = [\"session-id\"]\n\n[features]\nmemories = true\nhooks = true\n\n[mcp_servers.x]\nurl = \"u\"\n")
    #expect(inserted.requiresConfigure)

    // Already enabled: the config is left untouched.
    let enabled = CodexSetupPlanner.plan(capabilities: capabilities,
                                         config: "[features]\nhooks = true\n[tui]\nterminal_title = [\"session-id\"]\n",
                                         hooks: Data("{}".utf8), helperPath: helper, eventsPath: events)
    #expect(enabled.configChange == "[features]\nhooks = true\n[tui]\nterminal_title = [\"session-id\"]\n")

    // Explicitly disabled: Herdly refuses rather than flipping the user's setting.
    let disabled = CodexSetupPlanner.plan(capabilities: capabilities,
                                          config: "[features]\nhooks = false\n",
                                          hooks: Data("{}".utf8), helperPath: helper, eventsPath: events)
    #expect(disabled.status == .conflict("Codex has hooks disabled (features.hooks = false); enable them in config.toml before connecting Herdly."))
    #expect(!disabled.requiresConfigure)
}

@Test func setupRepairsAnEarlierInstallThatNeverEnabledCodexHooks() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-hooks-repair-" + UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex"), helperRoot = root.appendingPathComponent("herdly")
    let eventsRoot = helperRoot.appendingPathComponent("events")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let original = "[tui]\nfont_size = 14\n"
    try Data(original.utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    let capabilities = CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true)
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot, eventsDirectory: eventsRoot)
    let installer = CodexSetupInstaller()
    let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: original, hooks: Data("{}".utf8),
                                      helperPath: roots.helperURL, eventsPath: eventsRoot, hooksPath: roots.hooksURL)
    _ = try installer.install(plan, roots: roots, helper: Data("helper-v1".utf8), capabilities: capabilities)

    // Rewind to what an earlier Herdly version installed: the same files without the hooks flag.
    let legacyConfig = plan.configChange.replacingOccurrences(of: "\n[features]\nhooks = true\n", with: "")
    #expect(legacyConfig != plan.configChange)
    try Data(legacyConfig.utf8).write(to: roots.configURL)
    var state = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: roots.stateURL)) as? [String: Any])
    state["installedConfig"] = legacyConfig
    try JSONSerialization.data(withJSONObject: state).write(to: roots.stateURL)
    #expect(installer.status(roots: roots, capabilities: capabilities)
            == .repairRequired("Codex hooks are not enabled in config.toml; Configure Codex to repair setup."))

    // Configure Codex again: the plan from the current files adds the flag and the install repairs in place.
    let repairPlan = CodexSetupPlanner.plan(capabilities: capabilities, config: legacyConfig,
                                            hooks: try Data(contentsOf: roots.hooksURL),
                                            helperPath: roots.helperURL, eventsPath: eventsRoot, hooksPath: roots.hooksURL)
    #expect(repairPlan.status == .ready && repairPlan.requiresConfigure)
    let repaired = try installer.install(repairPlan, roots: roots, helper: Data("helper-v1".utf8), capabilities: capabilities)
    #expect(repaired == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))
    #expect(CodexSetupValidator.hasHooksEnabled(in: try String(contentsOf: roots.configURL)))

    // Undo still returns the file the user had before Herdly ever touched it.
    #expect(try installer.undo(roots: roots) == .notConfigured)
    #expect(try String(contentsOf: roots.configURL) == original)
}

@Test func setupSurvivesCodexRewritingItsOwnFilesAndUndoRemovesOnlyHerdlysLines() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-drift-" + UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex"), helperRoot = root.appendingPathComponent("herdly")
    let eventsRoot = helperRoot.appendingPathComponent("events")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let original = "model_reasoning_effort = \"medium\"\n\n[features]\nmemories = true\n"
    let originalHooks = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/keep"}]}]}}"#.utf8)
    try Data(original.utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    try originalHooks.write(to: configRoot.appendingPathComponent("hooks.json"))
    let capabilities = CodexCapabilities(cli: true, desktop: true, ghostty: true, supported: true)
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot, eventsDirectory: eventsRoot)
    let installer = CodexSetupInstaller()
    let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: original, hooks: originalHooks,
                                      helperPath: roots.helperURL, eventsPath: eventsRoot, hooksPath: roots.hooksURL)
    _ = try installer.install(plan, roots: roots, helper: Data("helper-v1".utf8), capabilities: capabilities)

    // Codex changes a setting and records hook trust; another tool adds its own hook.
    let drifted = try String(contentsOf: roots.configURL)
        .replacingOccurrences(of: "\"medium\"", with: "\"low\"") + "\n[hooks.state.\"x\"]\ntrusted_hash = \"sha256:abc\"\n"
    try Data(drifted.utf8).write(to: roots.configURL)
    var hooksObject = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: roots.hooksURL)) as? [String: Any])
    var hooksTable = try #require(hooksObject["hooks"] as? [String: Any])
    hooksTable["PreCompact"] = [["hooks": [["type": "command", "command": "/other"]]]]
    hooksObject["hooks"] = hooksTable
    try JSONSerialization.data(withJSONObject: hooksObject).write(to: roots.hooksURL)

    // Still configured: Herdly's own lines and entries are present.
    #expect(installer.status(roots: roots, capabilities: capabilities) == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))

    // Undo keeps every foreign change and strips exactly Herdly's contribution.
    #expect(try installer.undo(roots: roots) == .notConfigured)
    #expect(try String(contentsOf: roots.configURL) == "model_reasoning_effort = \"low\"\n\n[features]\nmemories = true\n\n[hooks.state.\"x\"]\ntrusted_hash = \"sha256:abc\"\n")
    let restored = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: roots.hooksURL)) as? [String: Any])
    let restoredHooks = try #require(restored["hooks"] as? [String: Any])
    #expect(Set(restoredHooks.keys) == ["Stop", "PreCompact"])
    #expect(((restoredHooks["Stop"] as? [[String: Any]])?.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String == "/keep")
    #expect(!FileManager.default.fileExists(atPath: roots.helperURL.path))
    #expect(!FileManager.default.fileExists(atPath: roots.stateURL.path))
}

@Test func hookTrustHashMatchesCodexForNormalizedHandlers() {
    // Vectors reproduce Codex's own trust hashes (verified against seven entries a Codex 0.145.0 CLI
    // and 0.153.4 desktop build recorded in a real config.toml). The command keeps the pre-rename
    // Steer paths because those recorded hashes cover this exact string.
    let command = "'/tmp/Steer/SteerHook' --events-dir '/tmp/Steer/events' --installation-id '0F4C0E52-4B3B-4E2B-9C3D-7A1B2C3D4E5F'"
    #expect(CodexHookTrust.hash(event: "SessionStart", command: command, timeout: 38) == "sha256:8ef43d663dd92b22e404378d324d4071c04db964092d87f4d8653295e28f5366")
    // SessionEnd is clamped to three seconds before hashing, so 38 and 3 hash the same.
    #expect(CodexHookTrust.hash(event: "SessionEnd", command: command, timeout: 38) == "sha256:8b8e974bb8349a515f4b0903a9515f0b4475a1ea5af59a2f6ab14ff2a9957ec7")
    #expect(CodexHookTrust.hash(event: "SessionEnd", command: command, timeout: 3) == "sha256:8b8e974bb8349a515f4b0903a9515f0b4475a1ea5af59a2f6ab14ff2a9957ec7")
    #expect(CodexHookTrust.hash(event: "PreToolUse", command: command, timeout: 38) != nil)
    #expect(CodexHookTrust.hash(event: "PostToolUse", command: command, timeout: 38) != nil)
    #expect(CodexHookTrust.table(hooksPath: "/Users/me/.codex/hooks.json", event: "Stop", group: 1, handler: 0)
            == "hooks.state.\"/Users/me/.codex/hooks.json:stop:1:0\"")
}

@Test func setupRecordsCodexTrustForItsOwnHooksAndUndoRestoresWhatWasThere() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-trust-" + UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex"), helperRoot = root.appendingPathComponent("herdly")
    let eventsRoot = helperRoot.appendingPathComponent("events")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot, eventsDirectory: eventsRoot)
    let capabilities = CodexCapabilities(cli: true, desktop: true, ghostty: true, supported: true)
    // A foreign Stop hook sits first, so Herdly's Stop handler lands at group 1; a stale trust value
    // already occupies Herdly's SessionStart key and must come back on undo.
    let staleKey = "hooks.state.\"\(roots.hooksURL.path):session_start:0:0\""
    let original = "[tui]\nterminal_title = [\"session-id\"]\n\n[features]\nhooks = true\n\n[\(staleKey)]\ntrusted_hash = \"sha256:stale\"\n"
    let originalHooks = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/keep"}]}]}}"#.utf8)
    try Data(original.utf8).write(to: roots.configURL)
    try originalHooks.write(to: roots.hooksURL)
    let installer = CodexSetupInstaller()
    let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: original, hooks: originalHooks,
                                      helperPath: roots.helperURL, eventsPath: eventsRoot, hooksPath: roots.hooksURL)
    #expect(plan.status == .ready && plan.requiresConfigure)
    let entries = CodexHookTrust.entries(hooksPath: roots.hooksURL.path, hooks: plan.hooksChange, command: plan.helperCommand)
    #expect(entries.count == CodexSetupRequirements.hookEvents.count)
    #expect(entries.contains { $0.table == "hooks.state.\"\(roots.hooksURL.path):stop:1:0\"" })
    for entry in entries {
        #expect(CodexSetupValidator.configValue(in: plan.configChange, table: entry.table, key: "trusted_hash") == "\"\(entry.hash)\"")
    }
    #expect(!plan.configChange.contains("sha256:stale"))

    _ = try installer.install(plan, roots: roots, helper: Data("helper-v1".utf8), capabilities: capabilities)
    #expect(installer.status(roots: roots, capabilities: capabilities) == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))

    // Trust lost (Codex marks a changed hook for review): repair re-records it.
    let installed = try String(contentsOf: roots.configURL)
    try Data(installed.replacingOccurrences(of: entries[0].hash, with: "sha256:changed").utf8).write(to: roots.configURL)
    #expect(installer.status(roots: roots, capabilities: capabilities) == .repairRequired("Codex has not recorded trust for Herdly's hooks; Configure Codex to repair setup."))
    let repairPlan = CodexSetupPlanner.plan(capabilities: capabilities, config: try String(contentsOf: roots.configURL),
                                            hooks: try Data(contentsOf: roots.hooksURL), helperPath: roots.helperURL,
                                            eventsPath: eventsRoot, hooksPath: roots.hooksURL)
    _ = try installer.install(repairPlan, roots: roots, helper: Data("helper-v1".utf8), capabilities: capabilities)
    #expect(installer.status(roots: roots, capabilities: capabilities) == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))

    // Codex edits an unrelated key after setup; undo still strips Herdly's trust entries and puts the stale value back.
    let drifted = (try String(contentsOf: roots.configURL)) + "\nmodel = \"x\"\n"
    try Data(drifted.utf8).write(to: roots.configURL)
    #expect(try installer.undo(roots: roots) == .notConfigured)
    let after = try String(contentsOf: roots.configURL)
    #expect(!after.contains("sha256:" + String(entries[0].hash.dropFirst(7))))
    #expect(CodexSetupValidator.configValue(in: after, table: staleKey, key: "trusted_hash") == "\"sha256:stale\"")
    #expect(!after.contains(":stop:1:0"))
    #expect(after.contains("model = \"x\""))
}

@Test func setupRefreshesItsOwnUnchangedHelperWithoutTouchingCodexFiles() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex")
    let helperRoot = root.appendingPathComponent("Herdly")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data("[tui]\n".utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    try Data("{}".utf8).write(to: configRoot.appendingPathComponent("hooks.json"))
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot, eventsDirectory: helperRoot.appendingPathComponent("events"))
    let capabilities = CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true)
    let installer = CodexSetupInstaller()
    #expect(try installer.refreshHelper(roots: roots, helper: Data("helper-v2".utf8)) == .skipped("Codex setup is not installed."))
    let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: "[tui]\n", hooks: Data("{}".utf8),
                                      helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    _ = try installer.install(plan, roots: roots, helper: Data("helper-v1".utf8), capabilities: capabilities)
    let event: [String: Any] = ["hook_event_name": "SessionStart", "session_id": UUID().uuidString, "source": CodexSetupRequirements.helperSource,
                                "installation_id": plan.installationID, "received_at": "2026-10-08T00:00:00Z", "captured_at": Date().timeIntervalSince1970 + 1]
    try JSONSerialization.data(withJSONObject: event).write(to: roots.eventsDirectory.appendingPathComponent("event.json"))
    #expect(installer.status(roots: roots, capabilities: capabilities) == .connected)
    let config = try Data(contentsOf: roots.configURL)
    let hooks = try Data(contentsOf: roots.hooksURL)

    #expect(try installer.refreshHelper(roots: roots, helper: Data("helper-v1".utf8)) == .current)
    #expect(try installer.refreshHelper(roots: roots, helper: Data("helper-v2".utf8)) == .updated)
    #expect(try Data(contentsOf: roots.helperURL) == Data("helper-v2".utf8))
    #expect(((try FileManager.default.attributesOfItem(atPath: roots.helperURL.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0) == 0o755)
    #expect(installer.status(roots: roots, capabilities: capabilities) == .connected)
    #expect(try Data(contentsOf: roots.configURL) == config)
    #expect(try Data(contentsOf: roots.hooksURL) == hooks)
    #expect(try installer.refreshHelper(roots: roots, helper: Data("helper-v2".utf8)) == .current)
    // Configure again with the same helper is still a no-op after the refresh.
    #expect(try installer.install(plan, roots: roots, helper: Data("helper-v2".utf8), capabilities: capabilities) == .connected)

    // A helper changed by someone else is left alone, and status keeps reporting the conflict.
    try Data("user-edited".utf8).write(to: roots.helperURL)
    #expect(try installer.refreshHelper(roots: roots, helper: Data("helper-v3".utf8))
            == .skipped("Herdly's helper differs from the one it installed."))
    #expect(try Data(contentsOf: roots.helperURL) == Data("user-edited".utf8))
    try Data("helper-v2".utf8).write(to: roots.helperURL)

    #expect(try installer.undo(roots: roots) == .notConfigured)
    #expect(!FileManager.default.fileExists(atPath: roots.helperURL.path))
    #expect(try String(contentsOf: roots.configURL) == "[tui]\n")
}

@Test func setupHelperRefreshRollsBackWhenTheRecordCannotBeWritten() throws {
    struct Failure: Error {}
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex")
    let helperRoot = root.appendingPathComponent("Herdly")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data("[tui]\n".utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    try Data("{}".utf8).write(to: configRoot.appendingPathComponent("hooks.json"))
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot, eventsDirectory: helperRoot.appendingPathComponent("events"))
    let capabilities = CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true)
    let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: "[tui]\n", hooks: Data("{}".utf8),
                                      helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    _ = try CodexSetupInstaller().install(plan, roots: roots, helper: Data("helper-v1".utf8), capabilities: capabilities)
    let state = try Data(contentsOf: roots.stateURL)
    var failed = false
    let installer = CodexSetupInstaller { url in
        if url == roots.stateURL && !failed { failed = true; throw Failure() }
    }
    #expect(throws: CodexSetupError.failed("The helper update was not completed; the previous helper was restored.")) {
        _ = try installer.refreshHelper(roots: roots, helper: Data("helper-v2".utf8))
    }
    #expect(try Data(contentsOf: roots.helperURL) == Data("helper-v1".utf8))
    #expect(try Data(contentsOf: roots.stateURL) == state)
    #expect(installer.status(roots: roots, capabilities: capabilities)
            == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))
}

@Test func setupAcceptsArraysOfTablesOutsideHerdlyOwnedTables() throws {
    let capabilities = CodexCapabilities(cli: true, desktop: false, ghostty: true, supported: true)
    // Codex writes one `[[skills.config]]` element per disabled skill.
    let config = "model = \"gpt-5\"\n\n[[skills.config]]\npath = \"/tmp/a/SKILL.md\"\nenabled = false\n\n"
        + "[[skills.config]]\npath = \"/tmp/b/SKILL.md\"\nenabled = false\n"
    let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: config, hooks: Data("{}".utf8),
                                      helperPath: URL(fileURLWithPath: "/tmp/helper"), eventsPath: URL(fileURLWithPath: "/tmp/events"))
    #expect(plan.status == .ready)
    #expect(plan.configChange.hasPrefix(config))
    #expect(CodexSetupValidator.hasSessionTitle(in: plan.configChange))
    #expect(CodexSetupValidator.hasHooksEnabled(in: plan.configChange))
    #expect(CodexSetupPlanner.isSafeTOML(plan.configChange))

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let configRoot = root.appendingPathComponent("codex")
    let helperRoot = root.appendingPathComponent("Herdly")
    try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data(config.utf8).write(to: configRoot.appendingPathComponent("config.toml"))
    try Data("{}".utf8).write(to: configRoot.appendingPathComponent("hooks.json"))
    let roots = CodexSetupRoots(configDirectory: configRoot, helperDirectory: helperRoot,
                                eventsDirectory: helperRoot.appendingPathComponent("events"))
    let installable = CodexSetupPlanner.plan(capabilities: capabilities, config: config, hooks: Data("{}".utf8),
                                             helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    let installer = CodexSetupInstaller()
    _ = try installer.install(installable, roots: roots, helper: Data("helper".utf8), capabilities: capabilities)
    #expect(installer.status(roots: roots, capabilities: capabilities)
        == .configuredAwaitingRestart("Configured; start a new Codex session to verify delivery. Existing sessions keep running without Herdly's hooks."))
}

@Test func setupRefusesArraysOfTablesItCannotEditAround() {
    for config in ["[[tui]]\na = 1\n", "[[features]]\na = 1\n", "[[hooks.state]]\na = 1\n", "[[\"tui\"]]\na = 1\n",
                   "[skills]\na = 1\n[[skills]]\nb = 1\n", "[[skills]]\na = 1\n[skills]\nb = 1\n",
                   "[[skills.config]]\npath = \"a\"\npath = \"b\"\n", "[[]]\n", "[[skills.config]\n", "[[bad key]]\n"] {
        #expect(!CodexSetupPlanner.isSafeTOML(config), "\(config)")
    }
}

// MARK: - Configurations Herdly did not write (#422)

private struct ForeignCodex {
    static let capabilities = CodexCapabilities(cli: true, desktop: true, ghostty: true, supported: true)
    static let hooks = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/keep"}]}]}}"#.utf8)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-foreign-codex-" + UUID().uuidString)
    let roots: CodexSetupRoots
    let installer = CodexSetupInstaller()

    init(config: String, hooks: Data = Self.hooks) throws {
        let support = root.appendingPathComponent("Herdly")
        roots = CodexSetupRoots(configDirectory: root.appendingPathComponent("codex"), helperDirectory: support,
                                eventsDirectory: support.appendingPathComponent("events"))
        try FileManager.default.createDirectory(at: roots.configDirectory, withIntermediateDirectories: true)
        try Data(config.utf8).write(to: roots.configURL)
        try hooks.write(to: roots.hooksURL)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
    var config: String { get throws { String(decoding: try Data(contentsOf: roots.configURL), as: UTF8.self) } }
    var hooks: Data { get throws { try Data(contentsOf: roots.hooksURL) } }

    func plan() throws -> CodexSetupPlan {
        CodexSetupPlanner.plan(capabilities: Self.capabilities, config: try config, hooks: try hooks,
                               helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, hooksPath: roots.hooksURL)
    }

    @discardableResult func install(_ plan: CodexSetupPlan? = nil) throws -> CodexConnectionStatus {
        try installer.install(plan ?? self.plan(), roots: roots, helper: Data("helper".utf8), capabilities: Self.capabilities)
    }

    func status() -> CodexConnectionStatus { installer.status(roots: roots, capabilities: Self.capabilities) }

    /// Everything on disk: each path with its bytes, or a link's destination.
    func files() throws -> [String: Data] { try filesOnDisk(root) }
}

private func filesOnDisk(_ root: URL) throws -> [String: Data] {
    var result: [String: Data] = [:]
    for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
        let full = root.appendingPathComponent(path).path
        if let link = try? FileManager.default.destinationOfSymbolicLink(atPath: full) { result[path] = Data("-> \(link)".utf8) }
        else { result[path] = FileManager.default.contents(atPath: full) ?? Data() }
    }
    return result
}

private func lineCount(_ text: String, _ line: String) -> Int { text.components(separatedBy: "\n").filter { $0 == line }.count }

@Test(arguments: [
    // An existing status line, and comments everywhere TOML allows one.
    "# mine\nmodel = \"gpt\" # why\n\n[tui] # display\n# left to right\nstatus_line = [\"model\", \"git-branch\"] # \"#\" here\n\n[features] # flags\nmemories = true\n",
    "[tui]\nstatus_line = [\n  \"model\",\n  \"git-branch\"\n]\n",
    // The title Herdly needs, already there with a note.
    "[tui]\nterminal_title = [\"session-id\"] # mine\n",
    // Tables in an unusual order, spacing, and no final newline.
    "[mcp_servers.x]\nurl = \"u\"\n\n[features]\n  memories   =   true\n\n[tui.extra]\na = 1\n\n[tui]\ntheme = \"dark\"",
    // Tables written as dotted keys, which can't also have a header.
    "model = \"gpt\"\ntui.theme = \"dark\"\nfeatures.memories = true\n\n[projects.\"/a\"]\ntrust_level = \"trusted\"\n",
    // Another table's dotted key is not Codex's own setting.
    "[profiles.work]\nfeatures.hooks = true\ntui.terminal_title = [\"project\"]\n"
])
func codexSetupKeepsAForeignConfigThroughInstallReinstallAndRemoval(original: String) throws {
    let codex = try ForeignCodex(config: original)
    defer { codex.remove() }
    #expect(try codex.install().isAwaitingRestart)
    let installed = try codex.config, installedHooks = try codex.hooks
    for line in original.components(separatedBy: "\n") where !line.isEmpty {
        #expect(lineCount(installed, line) >= lineCount(original, line), "lost: \(line)")
    }
    #expect(CodexSetupValidator.hasSessionTitle(in: installed) && CodexSetupValidator.hasHooksEnabled(in: installed))
    for table in ["[tui]", "[features]"] {
        let headers = installed.components(separatedBy: "\n").filter { $0.hasPrefix(table) }.count
        #expect(headers == (original.contains("\ntui.theme") ? 0 : 1))
    }

    // Installing again changes nothing.
    #expect(try !codex.plan().requiresConfigure)
    try codex.install()
    #expect(try codex.config == installed && codex.hooks == installedHooks)

    // Removal after someone else's edit keeps every line but Herdly's.
    let edit = "\n[added.later]\na = 1\n"
    try Data((installed + edit).utf8).write(to: codex.roots.configURL)
    #expect(try codex.installer.undo(roots: codex.roots) == .notConfigured)
    let meaningful = { (text: String) in text.components(separatedBy: "\n").filter { !$0.isEmpty } }
    #expect(try meaningful(codex.config) == meaningful(original + edit))

    // Removal of untouched files restores them byte for byte.
    try Data(original.utf8).write(to: codex.roots.configURL)
    try codex.install()
    #expect(try codex.installer.undo(roots: codex.roots) == .notConfigured)
    #expect(try codex.config == original && codex.hooks == ForeignCodex.hooks)
}

@Test(arguments: [
    // Another terminal title.
    "[tui]\nterminal_title = [\"project\"]\n", "tui.terminal_title = [\"project\"]\n",
    // Other spellings of what Herdly writes: adding its own would duplicate them.
    "[ tui ]\ntheme = \"dark\"\n", "[\"tui\"]\ntheme = \"dark\"\n", "['features']\na = true\n", "[tui]\n\"terminal_title\" = [\"x\"]\n",
    "\"tui\".theme = \"dark\"\n", "[hooks.state.'/x:stop:0:0']\ntrusted_hash = \"sha256:a\"\n",
    // Windows line endings, which read as one long line.
    "# mine\r\n[tui]\r\ntheme = \"dark\"\r\n",
    // Cut off partway.
    "model = \"gp", "[tui]\nstatus_line = [\"model\",", "[tui]\nstatus_line = [\n  \"model\",\n", "[tu", "[tui]\nterminal_ti"
])
func codexSetupRefusesAConfigItCannotEditAndWritesNothing(original: String) throws {
    let codex = try ForeignCodex(config: original)
    defer { codex.remove() }
    let before = try codex.files()
    let plan = try codex.plan()
    #expect(plan.status != .ready && !plan.requiresConfigure)
    #expect(throws: CodexSetupError.self) { try codex.install(plan) }
    #expect(try codex.files() == before)
}

@Test(arguments: ["{\"hooks\":{\"Stop\":[", "", "// mine\n{\"hooks\":{}}", "{\"hooks\":{} /* mine */}"])
func codexSetupRefusesPartialOrCommentedHooks(hooks: String) throws {
    let codex = try ForeignCodex(config: "", hooks: Data(hooks.utf8))
    defer { codex.remove() }
    let before = try codex.files()
    #expect(try codex.plan().status == .malformed("Codex hooks.json is not valid JSON and was not changed."))
    #expect(throws: CodexSetupError.self) { try codex.install() }
    #expect(try codex.files() == before)
}

@Test func codexSetupKeepsForeignHooksInTheirPositionWhateverTheirKeyOrder() throws {
    let original = Data(#"{"version":1,"hooks":{"Stop":[{"hooks":[],"matcher":"none"},{"hooks":[{"timeout":4,"command":"/keep","type":"command","note":"x"}],"matcher":"a"}],"Other":[]},"a":null}"#.utf8)
    let codex = try ForeignCodex(config: "", hooks: original)
    defer { codex.remove() }
    try codex.install()
    let installed = try #require(JSONSerialization.jsonObject(with: codex.hooks) as? [String: Any])
    let source = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
    let stop = try #require((installed["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
    let sourceStop = try #require((source["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
    // Codex keys hook trust by position, so someone else's groups must not move.
    #expect(NSArray(array: Array(stop.prefix(2))) == NSArray(array: sourceStop))
    let bytes = try codex.hooks
    try codex.install()
    #expect(try codex.hooks == bytes)

    // Rewritten by another tool with different formatting, then removed.
    try JSONSerialization.data(withJSONObject: installed).write(to: codex.roots.hooksURL)
    #expect(try codex.installer.undo(roots: codex.roots) == .notConfigured)
    let left = try #require(JSONSerialization.jsonObject(with: codex.hooks) as? [String: Any])
    #expect(NSDictionary(dictionary: left) == NSDictionary(dictionary: source))
}

@Test func codexRemovalAndReinstallLeaveHalfWrittenFilesAlone() throws {
    let codex = try ForeignCodex(config: "model = \"gpt\"\n")
    defer { codex.remove() }
    try codex.install()
    let config = try codex.config, hooks = try codex.hooks
    for partial in [String(config.dropLast(8)), config + "[mcp_ser", config + "[a]\nb = ", config + "[a]\nb = [1,", config + "\nkey"] {
        try Data(partial.utf8).write(to: codex.roots.configURL)
        let before = try codex.files()
        #expect(throws: CodexSetupError.conflict("Codex config.toml ends partway through a line; undo made no changes.")) {
            try codex.installer.undo(roots: codex.roots)
        }
        #expect(throws: CodexSetupError.self) { try codex.install() }
        #expect(try codex.files() == before)
    }
    try Data(config.utf8).write(to: codex.roots.configURL)
    try hooks.prefix(hooks.count / 2).write(to: codex.roots.hooksURL)
    let before = try codex.files()
    #expect(throws: CodexSetupError.conflict("Codex hooks.json is not valid JSON; undo made no changes.")) {
        try codex.installer.undo(roots: codex.roots)
    }
    #expect(throws: CodexSetupError.self) { try codex.install() }
    #expect(try codex.files() == before)
}

/// TOML that setup can't edit, added after setup, must not stop Herdly removing its own lines.
@Test(arguments: ["\n[mcp_servers.x]\nenv = { A = \"b\" }", "\n[a]\nb = [\n  1,\n]", "\n[a]\nb = \"\"\"\ntext\n\"\"\"", "\n[a] # note"])
func codexRemovalWorksBesideTOMLSetupCannotEdit(added: String) throws {
    let codex = try ForeignCodex(config: "model = \"gpt\"\n")
    defer { codex.remove() }
    try codex.install()
    try Data((codex.config + added).utf8).write(to: codex.roots.configURL)
    #expect(try codex.installer.undo(roots: codex.roots) == .notConfigured)
    let left = try codex.config
    #expect(left.hasPrefix("model = \"gpt\"\n") && left.hasSuffix(added + "\n"))
    #expect(!left.contains("terminal_title") && !left.contains("trusted_hash"))
}

@Test(arguments: ["config.toml", "hooks.json"], [true, false])
func codexSetupRefusesASymlinkedFileAndSaysSo(name: String, targetExists: Bool) throws {
    let codex = try ForeignCodex(config: "model = \"gpt\"\n")
    defer { codex.remove() }
    let manager = FileManager.default
    let file = codex.roots.configDirectory.appendingPathComponent(name), target = codex.root.appendingPathComponent("dotfiles-" + name)
    let reason = "\(name) is a symbolic link, which Herdly doesn't edit; it was not changed."
    func link() throws {
        try manager.moveItem(at: file, to: target)
        try manager.createSymbolicLink(at: file, withDestinationURL: target)
        if !targetExists { try manager.removeItem(at: target) }
    }

    let plan = try codex.plan()
    try link()
    var before = try codex.files()
    #expect(throws: CodexSetupError.conflict(reason)) { try codex.install(plan) }
    #expect(try codex.files() == before)
    let snapshot = CodexSetupDetection.setupSnapshot(roots: codex.roots, capabilities: ForeignCodex.capabilities)
    #expect(snapshot.plan == nil && snapshot.status == .malformed(reason))

    // Linked after setup: re-install and removal refuse too.
    try manager.removeItem(at: file)
    try? manager.removeItem(at: target)
    try Data((name == "config.toml" ? "model = \"gpt\"\n" : "{}").utf8).write(to: file)
    try codex.install()
    let again = try codex.plan()
    try link()
    before = try codex.files()
    #expect(codex.status() == .malformed(reason))
    #expect(throws: CodexSetupError.conflict(reason)) { try codex.install(again) }
    #expect(throws: CodexSetupError.conflict(reason)) { try codex.installer.undo(roots: codex.roots) }
    #expect(throws: CodexSetupError.conflict(reason)) { try codex.installer.undo(roots: codex.roots, allowingMissingFiles: true) }
    #expect(try codex.files() == before)
}

@Test func codexSetupAcceptsAnEmptyConfigAndRemovalLeavesItEmpty() throws {
    let codex = try ForeignCodex(config: "")
    defer { codex.remove() }
    let snapshot = CodexSetupDetection.setupSnapshot(roots: codex.roots, capabilities: ForeignCodex.capabilities)
    #expect(snapshot.status == .notConfigured)
    #expect(try codex.install(#require(snapshot.plan)).isAwaitingRestart)
    #expect(try codex.installer.undo(roots: codex.roots) == .notConfigured)
    #expect(FileManager.default.fileExists(atPath: codex.roots.configURL.path))
    #expect(try codex.config.isEmpty)
}

@Test func codexSetupStillNamesADirectory() throws {
    let codex = try ForeignCodex(config: "")
    defer { codex.remove() }
    let plan = try codex.plan()
    try FileManager.default.removeItem(at: codex.roots.configURL)
    try FileManager.default.createDirectory(at: codex.roots.configURL, withIntermediateDirectories: false)
    #expect(throws: CodexSetupError.conflict("config.toml is a directory; it was not changed.")) { try codex.install(plan) }
}

@Test func codexSetupWorksInASymlinkedFolderAndKeepsTheFileMode() throws {
    let codex = try ForeignCodex(config: "model = \"gpt\"\n")
    defer { codex.remove() }
    let manager = FileManager.default
    try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: codex.roots.configURL.path)
    let target = codex.root.appendingPathComponent("dotfiles")
    try manager.moveItem(at: codex.roots.configDirectory, to: target)
    try manager.createSymbolicLink(at: codex.roots.configDirectory, withDestinationURL: target)
    #expect(try codex.install().isAwaitingRestart)
    #expect(try manager.attributesOfItem(atPath: codex.roots.configURL.path)[.posixPermissions] as? Int == 0o600)
    #expect(try codex.installer.undo(roots: codex.roots) == .notConfigured)
    #expect(try codex.config == "model = \"gpt\"\n" && codex.hooks == ForeignCodex.hooks)
    #expect(try manager.attributesOfItem(atPath: codex.roots.configURL.path)[.posixPermissions] as? Int == 0o600)
    #expect(try manager.destinationOfSymbolicLink(atPath: codex.roots.configDirectory.path) == target.path)
}

private func editRecord(_ url: URL, _ edit: (inout [String: Any]) -> Void) throws {
    var record = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    edit(&record)
    try JSONSerialization.data(withJSONObject: record).write(to: url)
}

private func recordVersion(_ url: URL) throws -> Int? {
    try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])["formatVersion"] as? Int
}

@Test func codexReadsARecordFromBeforeFormatsWereNumbered() throws {
    let codex = try ForeignCodex(config: "model = \"gpt\"\n")
    defer { codex.remove() }
    try codex.install()
    #expect(try recordVersion(codex.roots.stateURL) == 1)
    try editRecord(codex.roots.stateURL) { $0["formatVersion"] = nil }
    #expect(codex.status().isAwaitingRestart)
    #expect(try codex.installer.refreshHelper(roots: codex.roots, helper: Data("newer".utf8)) == .updated)
    #expect(try recordVersion(codex.roots.stateURL) == 1)
    try editRecord(codex.roots.stateURL) { $0["formatVersion"] = nil }
    #expect(try codex.installer.undo(roots: codex.roots) == .notConfigured)
    #expect(try codex.config == "model = \"gpt\"\n" && codex.hooks == ForeignCodex.hooks)
}

@Test(arguments: ["2", "0", "\"next\""], [true, false])
func codexChangesNothingForAnUnknownRecordFormat(version: String, sameFields: Bool) throws {
    let codex = try ForeignCodex(config: "model = \"gpt\"\n")
    defer { codex.remove() }
    try codex.install()
    if sameFields {
        let value = try JSONSerialization.jsonObject(with: Data(version.utf8), options: .fragmentsAllowed)
        try editRecord(codex.roots.stateURL) { $0["formatVersion"] = value }
    } else {
        try Data("{\"formatVersion\":\(version),\"other\":true}".utf8).write(to: codex.roots.stateURL)
    }
    // With its helper gone too, nothing but the record stops Configure from starting over.
    try FileManager.default.removeItem(at: codex.roots.helperURL)
    try Data((codex.config + "\n[added]\na = 1\n").utf8).write(to: codex.roots.configURL)
    let before = try codex.files()
    let number = Int(version).map { " (\($0))" } ?? ""
    let message = "Herdly's Codex setup record has a format this version of Herdly doesn't know\(number); nothing was changed. Update Herdly, then try again."
    #expect(codex.status() == .conflict(message))
    #expect(throws: CodexSetupError.conflict(message)) { try codex.install() }
    #expect(throws: CodexSetupError.conflict(message)) { try codex.installer.undo(roots: codex.roots) }
    #expect(try codex.installer.refreshHelper(roots: codex.roots, helper: Data("newer".utf8)) == .skipped(message))
    #expect(try codex.files() == before)
}

/// The support folder was deleted without disconnecting, so the hooks are Herdly's but no record says so.
/// Connecting again and then disconnecting must not put them back as if they were the user's.
@Test(arguments: [true, false])
func codexRemovalAfterALostRecordLeavesNoHerdlyHooks(configChangesLater: Bool) throws {
    let codex = try ForeignCodex(config: "model = \"gpt\"\n")
    defer { codex.remove() }
    try codex.install()
    try FileManager.default.removeItem(at: codex.roots.helperDirectory)
    #expect(try codex.install().isAwaitingRestart)
    // A repair in between keeps the same baseline.
    try FileManager.default.removeItem(at: codex.roots.helperURL)
    try codex.install()
    if configChangesLater { try Data((codex.config + "\n[added]\na = 1\n").utf8).write(to: codex.roots.configURL) }
    #expect(try codex.installer.undo(roots: codex.roots) == .notConfigured)
    let hooks = try #require(JSONSerialization.jsonObject(with: codex.hooks) as? [String: Any])
    let source = try #require(JSONSerialization.jsonObject(with: ForeignCodex.hooks) as? [String: Any])
    #expect(NSDictionary(dictionary: hooks) == NSDictionary(dictionary: source))
    #expect(try codex.config.hasPrefix("model = \"gpt\"\n") && !codex.config.contains("trusted_hash"))
}
