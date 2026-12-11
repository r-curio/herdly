import Foundation
import Testing
@testable import HerdlyCore
@testable import HerdlyApp

private let capabilities = ClaudeCapabilities(installed: true, supported: true, version: "2.1.273")

private func roots(in directory: URL, name: String = "claude") -> ClaudeSetupRoots {
    let root = directory.appendingPathComponent(name, isDirectory: true)
    let support = directory.appendingPathComponent("support", isDirectory: true)
    return ClaudeSetupRoots(configDirectory: root,
                            helperDirectory: support.appendingPathComponent(name, isDirectory: true),
                            eventsDirectory: support.appendingPathComponent(name + "-events", isDirectory: true))
}

private func settingsObject(_ data: Data) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

@Test func claudeSetupPreviewAddsOwnedHooksAndLeavesUsageOff() throws {
    let plan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: Data("{}".utf8),
                                       helperPath: URL(fileURLWithPath: "/tmp/HerdlyHook"),
                                       eventsPath: URL(fileURLWithPath: "/tmp/herdly-claude-events"))

    #expect(plan.status == .ready)
    #expect(plan.requiresConfigure)
    #expect(plan.usageEnabled == false)
    #expect(plan.ownedHooks.count == ClaudeSetupRequirements.hookDefinitions.count)
    #expect(plan.ownedEnvironment == [ClaudeSetupRequirements.titleDisableEnvironmentKey: ClaudeSetupRequirements.titleDisableEnvironmentValue])
    #expect(plan.ownedHooks.contains { $0.event == "SessionStart" && $0.command.contains("--terminal-title") })
    #expect(plan.ownedHooks.contains {
        $0.event == "PreToolUse" && $0.matcher == "AskUserQuestion" && $0.command.contains("--question-helper")
    })
    let questionCommand = ClaudeSetupPlanner.command(helperPath: URL(fileURLWithPath: "/tmp/HerdlyHook"),
                                                     eventsPath: URL(fileURLWithPath: "/tmp/events"),
                                                     installationID: "install-1", questionHelper: true,
                                                     sourceScope: URL(fileURLWithPath: "/tmp/claude-root"))
    #expect(questionCommand.contains("--source-scope '/tmp/claude-root'"))
    #expect(plan.ownedHooks.contains { $0.event == "PermissionRequest" && $0.matcher == "Bash" })
    let settings = try settingsObject(plan.settingsChange)
    #expect((settings["permissions"] as? [String: Any]) == nil)
    #expect((settings["statusLine"] as? [String: Any]) == nil)
    #expect((settings["env"] as? [String: Any])?[ClaudeSetupRequirements.titleDisableEnvironmentKey] as? String
            == ClaudeSetupRequirements.titleDisableEnvironmentValue)
}

@Test func claudeSetupSnapshotPreservesPlannerFailureState() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-snapshot-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = root.appendingPathComponent("config", isDirectory: true)
    let support = root.appendingPathComponent("support", isDirectory: true)
    try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
    try Data(#"{"hooks":{"Stop":{}}}"#.utf8).write(to: config.appendingPathComponent("settings.json"))

    let snapshot = ClaudeSetupDetection.setupSnapshot(
        root: config,
        applicationSupport: support,
        capabilities: capabilities,
        inventoryStatus: .unavailable("test inventory unavailable")
    )
    #expect(snapshot.status == .malformed("Claude settings.json has an unsupported hooks shape and was not changed."))
    #expect(snapshot.plan?.status == .malformed("Claude settings.json has an unsupported hooks shape and was not changed."))
}

@Test func claudeSetupSnapshotPreservesPlannerConflictStateWithoutInventory() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-conflict-snapshot-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = root.appendingPathComponent("config", isDirectory: true)
    let support = root.appendingPathComponent("support", isDirectory: true)
    try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
    try Data(#"{"env":{"CLAUDE_CODE_DISABLE_TERMINAL_TITLE":"0"}}"#.utf8)
        .write(to: config.appendingPathComponent("settings.json"))

    let snapshot = ClaudeSetupDetection.setupSnapshot(
        root: config,
        applicationSupport: support,
        capabilities: capabilities,
        inventoryStatus: .unavailable("test inventory unavailable"),
        titleSettingRequired: true
    )
    #expect(snapshot.status == .conflict("Claude's automatic terminal title setting is owned by another value; review settings.json before reconnecting."))
    #expect(snapshot.plan?.status == .conflict("Claude's automatic terminal title setting is owned by another value; review settings.json before reconnecting."))
}

@Test func claudeSetupSnapshotBlocksReadyPlanWithoutInventory() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-unavailable-snapshot-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = root.appendingPathComponent("config", isDirectory: true)
    let support = root.appendingPathComponent("support", isDirectory: true)
    try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: config.appendingPathComponent("settings.json"))

    let snapshot = ClaudeSetupDetection.setupSnapshot(
        root: config,
        applicationSupport: support,
        capabilities: capabilities,
        inventoryStatus: .unavailable("test inventory unavailable")
    )
    #expect(snapshot.status == .unavailable("Claude setup is blocked until the selected root's agents inventory is available."))
    #expect(snapshot.plan == nil)
}

@Test func claudeSetupActiveSessionSummaryValidatesBoundedInventory() throws {
    let data = Data(#"""
    [
        {"sessionId":"11111111-1111-4111-8111-111111111111","kind":"interactive","cwd":"/tmp/one","name":"one","status":"idle","startedAt":"2026-09-20T00:00:00Z"},
        {"sessionId":"22222222-2222-4222-8222-222222222222","kind":"background","cwd":"/tmp/two","name":"two","status":"busy","state":"working","startedAt":"2026-09-20T00:00:00Z"},
        {"sessionId":"33333333-3333-4333-8333-333333333333","kind":"background","cwd":"/tmp/three","name":"three","status":"busy","state":"done","startedAt":"2026-09-20T00:00:00Z"}
    ]
    """#.utf8)
    #expect(ClaudeSetupDetection.activeSessionSummary(data) == .available(restartCount: 2))
    #expect(ClaudeSetupDetection.activeSessionSummary(Data("{}".utf8))
            == .unavailable("Unavailable: Claude returned an invalid agents inventory."))
    let duplicate = Data(#"""
    [
        {"sessionId":"11111111-1111-4111-8111-111111111111","kind":"interactive","cwd":"/tmp/one","name":"one","status":"idle","startedAt":"2026-09-20T00:00:00Z"},
        {"sessionId":"11111111-1111-4111-8111-111111111111","kind":"interactive","cwd":"/tmp/one","name":"one","status":"busy","startedAt":"2026-09-20T00:00:00Z"}
    ]
    """#.utf8)
    #expect(ClaudeSetupDetection.activeSessionSummary(duplicate)
            == .unavailable("Unavailable: Claude returned an incomplete or duplicate agents inventory."))

    #expect(ClaudeSetupDetection.activeSessionSummary(data, installedAt: 2_000_000_000,
                                                     deliveredSessionIDs: ["11111111-1111-4111-8111-111111111111"])
            == .available(restartCount: 1))

    let missingStartedAt = Data(#"[{"sessionId":"11111111-1111-4111-8111-111111111111","kind":"interactive","status":"idle"}]"#.utf8)
    #expect(ClaudeSetupDetection.activeSessionSummary(missingStartedAt)
            == .unavailable("Unavailable: Claude returned an incomplete or duplicate agents inventory."))
}

@Test func claudeInventorySubprocessHasHardTimeoutAndBoundedDrain() throws {
    // These calls check the drain, not the deadline (the hang below does), so they get a deadline a
    // loaded test machine should not reach: with the 2 s default, full-suite runs timed out here.
    let completed = ClaudeSetupDetection.runBounded(URL(fileURLWithPath: "/bin/echo"), arguments: ["ok"], timeout: 30)
    #expect(completed?.status == 0)
    #expect(String(data: completed?.output ?? Data(), encoding: .utf8) == "ok\n")

    let inventory = #"[{"sessionId":"11111111-1111-4111-8111-111111111111","kind":"interactive","cwd":"/tmp/one","name":"one","status":"idle","startedAt":1}]"#
    for _ in 0..<20 {
        let result = ClaudeSetupDetection.runBounded(URL(fileURLWithPath: "/usr/bin/printf"),
                                                     arguments: ["%s", inventory], timeout: 30)
        #expect(result?.status == 0)
        #expect(String(data: result?.output ?? Data(), encoding: .utf8) == inventory)
    }

    let script = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-hang-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: script) }
    try Data("#!/bin/sh\ntrap '' TERM\nwhile :; do printf x; done\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)

    let started = Date()
    let result = ClaudeSetupDetection.runBounded(URL(fileURLWithPath: "/bin/sh"), arguments: [script.path], timeout: 0.05)
    #expect(result == nil)
    #expect(Date().timeIntervalSince(started) < 1)
}

@Test func claudeSetupPreservesUnrelatedSettingsBytes() throws {
    let original = Data("{\"permissions\": { \"allow\": [\"Read\"] }, \"hooks\": {} }".utf8)
    let plan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: original,
                                       helperPath: URL(fileURLWithPath: "/tmp/HerdlyHook"),
                                       eventsPath: URL(fileURLWithPath: "/tmp/events"))
    #expect(plan.status == .ready)
    let changed = try #require(String(data: plan.settingsChange, encoding: .utf8))
    #expect(changed.hasPrefix("{\"permissions\": { \"allow\": [\"Read\"] }, \"hooks\": "))
    let changedSettings = try settingsObject(plan.settingsChange)
    #expect((changedSettings["env"] as? [String: Any])?[ClaudeSetupRequirements.titleDisableEnvironmentKey] as? String
            == ClaudeSetupRequirements.titleDisableEnvironmentValue)

    let missingRecord = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: plan.settingsChange,
                                                helperPath: URL(fileURLWithPath: "/tmp/HerdlyHook"),
                                                eventsPath: URL(fileURLWithPath: "/tmp/events"),
                                                installRecordPresent: false)
    #expect(missingRecord.status == .conflict("Herdly Claude setup state is missing; review this root's settings.json before reconnecting."))
}

@Test func claudeSetupPreservesForeignHooksAndRejectsPolicyOrShadowing() throws {
    let original = Data(#"{"permissions":{"deny":["Bash(rm -rf /)"]},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/keep","timeout":4}]}]}}"#.utf8)
    let plan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: original,
                                       helperPath: URL(fileURLWithPath: "/tmp/HerdlyHook"),
                                       eventsPath: URL(fileURLWithPath: "/tmp/events"))
    #expect(plan.status == .ready)
    let settings = try settingsObject(plan.settingsChange)
    let permissions = try #require(settings["permissions"] as? [String: Any])
    #expect(permissions["deny"] as? [String] == ["Bash(rm -rf /)"])
    let hooks = try #require(settings["hooks"] as? [String: Any])
    let stop = try #require(hooks["Stop"] as? [[String: Any]])
    #expect(((stop.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String) == "/keep")

    let managed = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: original,
                                          helperPath: URL(fileURLWithPath: "/tmp/HerdlyHook"),
                                          eventsPath: URL(fileURLWithPath: "/tmp/events"),
                                          policy: ClaudeSetupPolicy(managedHooksOnly: true))
    #expect(managed.status == .blockedByPolicy("Claude managed policy allows only managed hooks; Herdly did not change settings."))

    let shadowed = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: original,
                                           helperPath: URL(fileURLWithPath: "/tmp/HerdlyHook"),
                                           eventsPath: URL(fileURLWithPath: "/tmp/events"),
                                           policy: ClaudeSetupPolicy(shadowedBy: "project settings.json"))
    #expect(shadowed.status == .shadowed("Claude settings are shadowed by project settings.json; Herdly did not change settings."))
}

@Test func claudeSetupPreservesUnrelatedEnvironmentBytesAndRejectsTitleConflict() throws {
    let original = Data("{\"env\": { \"KEEP\": \"value\", \"NESTED\": { \"x\": 1 } }, \"hooks\": {} }".utf8)
    let plan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: original,
                                       helperPath: URL(fileURLWithPath: "/tmp/HerdlyHook"),
                                       eventsPath: URL(fileURLWithPath: "/tmp/events"))
    #expect(plan.status == .ready)
    let changed = try #require(String(data: plan.settingsChange, encoding: .utf8))
    #expect(changed.contains("\"env\": { \"KEEP\": \"value\", \"NESTED\": { \"x\": 1 }"))

    let preexisting = Data("{\"env\": { \"KEEP\": \"value\", \"CLAUDE_CODE_DISABLE_TERMINAL_TITLE\": \"1\" }}".utf8)
    let preexistingPlan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: preexisting,
                                                   helperPath: URL(fileURLWithPath: "/tmp/HerdlyHook"),
                                                   eventsPath: URL(fileURLWithPath: "/tmp/events"))
    #expect(preexistingPlan.status == .ready)
    #expect(preexistingPlan.ownedEnvironment.isEmpty)

    let conflicting = Data("{\"env\": { \"CLAUDE_CODE_DISABLE_TERMINAL_TITLE\": \"0\" }}".utf8)
    #expect(ClaudeSetupPlanner.plan(capabilities: capabilities, settings: conflicting,
                                    helperPath: URL(fileURLWithPath: "/tmp/HerdlyHook"),
                                    eventsPath: URL(fileURLWithPath: "/tmp/events")).status
            == .conflict("Claude's automatic terminal title setting is owned by another value; review settings.json before reconnecting."))
}

@Test func claudeSetupFailsClosedForKnownProjectShadowing() throws {
    let project = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-project-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: project) }
    let projectConfig = project.appendingPathComponent(".claude", isDirectory: true)
    try FileManager.default.createDirectory(at: projectConfig, withIntermediateDirectories: true)
    try Data(#"{"disableAllHooks":true}"#.utf8).write(to: projectConfig.appendingPathComponent("settings.local.json"))

    let policy = ClaudeSetupDetection.policy(for: project.appendingPathComponent("user-root", isDirectory: true),
                                             projectDirectory: project)
    #expect(policy == ClaudeSetupPolicy(shadowedBy: "project settings at \(projectConfig.path)/settings.local.json disables all hooks"))
    #expect(ClaudeSetupDetection.policy(for: project.appendingPathComponent("user-root", isDirectory: true))
            == ClaudeSetupPolicy())
}

@Test func claudeSetupRepairOwnsTitleKeyOnlyWhenItReaddsAUserRemovedValue() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-title-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let setupRoots = roots(in: root)
    let helper = Data("helper-v1".utf8)
    let installer = ClaudeSetupInstaller()
    let original = Data("{\"env\": { \"CLAUDE_CODE_DISABLE_TERMINAL_TITLE\": \"1\" }}".utf8)
    try FileManager.default.createDirectory(at: setupRoots.configDirectory, withIntermediateDirectories: true)
    try original.write(to: setupRoots.settingsURL)
    let firstPlan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: original,
                                             helperPath: setupRoots.helperURL, eventsPath: setupRoots.eventsDirectory)
    #expect(firstPlan.ownedEnvironment.isEmpty)
    _ = try installer.install(firstPlan, roots: setupRoots, helper: helper, capabilities: capabilities)

    var removed = try settingsObject(Data(contentsOf: setupRoots.settingsURL))
    removed.removeValue(forKey: "env")
    try JSONSerialization.data(withJSONObject: removed).write(to: setupRoots.settingsURL)
    #expect(installer.status(roots: setupRoots, capabilities: capabilities)
            == .repairRequired("Herdly's terminal title setting is missing; Configure Claude to repair setup."))
    let repairPlan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: try Data(contentsOf: setupRoots.settingsURL),
                                               helperPath: setupRoots.helperURL, eventsPath: setupRoots.eventsDirectory)
    #expect(repairPlan.ownedEnvironment == [ClaudeSetupRequirements.titleDisableEnvironmentKey: ClaudeSetupRequirements.titleDisableEnvironmentValue])
    _ = try installer.install(repairPlan, roots: setupRoots, helper: helper, capabilities: capabilities)

    var drifted = try settingsObject(Data(contentsOf: setupRoots.settingsURL))
    drifted["model"] = "user-changed"
    try JSONSerialization.data(withJSONObject: drifted).write(to: setupRoots.settingsURL)
    _ = try installer.undo(roots: setupRoots)
    let restored = try settingsObject(Data(contentsOf: setupRoots.settingsURL))
    #expect(restored["env"] == nil)
}

@Test func claudeTitleSettingIsRequiredOnlyForAGhosttyWithoutTTY() {
    #expect(ClaudeSetupRequirements.titleSettingRequired(ghosttyInstalled: true, ttySupport: .unsupported))
    #expect(!ClaudeSetupRequirements.titleSettingRequired(ghosttyInstalled: true, ttySupport: .supported))
    #expect(!ClaudeSetupRequirements.titleSettingRequired(ghosttyInstalled: false, ttySupport: .unsupported))
}

@Test func claudeSetupWithoutTitleRequirementNeitherAddsNorDemandsTheTitleSetting() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-notitle-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let setupRoots = roots(in: root)
    let helper = Data("helper-v1".utf8)
    let installer = ClaudeSetupInstaller()
    let policy = ClaudeSetupPolicy(titleSettingRequired: false)
    let original = Data(#"{"env": { "KEEP": "value" }}"#.utf8)
    try FileManager.default.createDirectory(at: setupRoots.configDirectory, withIntermediateDirectories: true)
    try original.write(to: setupRoots.settingsURL)

    let plan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: original,
                                       helperPath: setupRoots.helperURL, eventsPath: setupRoots.eventsDirectory,
                                       policy: policy)
    #expect(plan.status == .ready)
    #expect(!plan.titleSettingRequired)
    #expect(plan.ownedEnvironment.isEmpty)
    #expect(try settingsObject(plan.settingsChange)["env"] as? [String: String] == ["KEEP": "value"])
    #expect(try installer.install(plan, roots: setupRoots, helper: helper, capabilities: capabilities).isAwaitingRestart)
    #expect(installer.status(roots: setupRoots, capabilities: capabilities, titleSettingRequired: false).isAwaitingRestart)
    // The same root on a Mac whose Ghostty binds Claude by title still asks for the setting.
    #expect(installer.status(roots: setupRoots, capabilities: capabilities)
            == .repairRequired("Herdly's terminal title setting is missing; Configure Claude to repair setup."))

    // A different user value is no conflict when the title is not the binding, and Configure leaves it alone.
    let userValue = Data(#"{"env": { "CLAUDE_CODE_DISABLE_TERMINAL_TITLE": "0" }}"#.utf8)
    let userPlan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: userValue,
                                           helperPath: setupRoots.helperURL, eventsPath: setupRoots.eventsDirectory,
                                           policy: policy)
    #expect(userPlan.status == .ready)
    #expect((try settingsObject(userPlan.settingsChange)["env"] as? [String: String])?[ClaudeSetupRequirements.titleDisableEnvironmentKey] == "0")
}

@Test func claudeSetupToleratesRemovingAHerdlyOwnedTitleSettingOnceItIsNotRequired() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-dropped-title-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let setupRoots = roots(in: root)
    let helper = Data("helper-v1".utf8)
    let installer = ClaudeSetupInstaller()
    try FileManager.default.createDirectory(at: setupRoots.configDirectory, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: setupRoots.settingsURL)
    // Installed while Ghostty bound Claude by title: Herdly added and owns the setting.
    let titledPlan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: Data("{}".utf8),
                                             helperPath: setupRoots.helperURL, eventsPath: setupRoots.eventsDirectory)
    _ = try installer.install(titledPlan, roots: setupRoots, helper: helper, capabilities: capabilities)

    var removed = try settingsObject(Data(contentsOf: setupRoots.settingsURL))
    removed.removeValue(forKey: "env")
    try JSONSerialization.data(withJSONObject: removed).write(to: setupRoots.settingsURL)
    #expect(installer.status(roots: setupRoots, capabilities: capabilities, titleSettingRequired: false).isAwaitingRestart)

    let plan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: try Data(contentsOf: setupRoots.settingsURL),
                                       helperPath: setupRoots.helperURL, eventsPath: setupRoots.eventsDirectory,
                                       policy: ClaudeSetupPolicy(titleSettingRequired: false))
    #expect(plan.ownedEnvironment.isEmpty)
    #expect(try settingsObject(plan.settingsChange)["env"] == nil)
    _ = try installer.undo(roots: setupRoots)
    #expect(try settingsObject(Data(contentsOf: setupRoots.settingsURL))["env"] == nil)
}

@Test func claudeSetupInstallReinstallRepairAndUndoKeepOtherRootIndependent() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let first = roots(in: root, name: "first")
    let second = roots(in: root, name: "second")
    let helper = Data("helper-v1".utf8)
    let installer = ClaudeSetupInstaller()
    let original = Data(#"{"env": { "KEEP": "value", "CLAUDE_CODE_DISABLE_TERMINAL_TITLE": "1" }, "permissions":{"allow":["Read"]},"statusLine":{"type":"command","command":"existing"}}"#.utf8)

    try FileManager.default.createDirectory(at: first.configDirectory, withIntermediateDirectories: true)
    try original.write(to: first.settingsURL)
    let plan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: original,
                                       helperPath: first.helperURL, eventsPath: first.eventsDirectory)
    #expect(plan.ownedEnvironment.isEmpty)
    #expect(try installer.install(plan, roots: first, helper: helper, capabilities: capabilities)
            == .configuredAwaitingRestart("Configured; start a new Claude session in this root to verify delivery. Sessions already running may still report activity; restart them so Herdly can match their terminal tabs."))
    #expect(installer.status(roots: first, capabilities: capabilities)
            == .configuredAwaitingRestart("Configured; start a new Claude session in this root to verify delivery. Sessions already running may still report activity; restart them so Herdly can match their terminal tabs."))

    let installedSettings = try Data(contentsOf: first.settingsURL)
    let stablePlan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: installedSettings,
                                             helperPath: first.helperURL, eventsPath: first.eventsDirectory)
    #expect(stablePlan.settingsChange == installedSettings)
    #expect(stablePlan.requiresConfigure == false)

    let secondPlan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: Data("{}".utf8),
                                              helperPath: second.helperURL, eventsPath: second.eventsDirectory)
    _ = try installer.install(secondPlan, roots: second, helper: helper, capabilities: capabilities)
    #expect(FileManager.default.fileExists(atPath: first.stateURL.path))
    #expect(FileManager.default.fileExists(atPath: second.stateURL.path))

    // An event from before setup never proves a new root connection.
    let stateData = try Data(contentsOf: first.stateURL)
    let state = try #require(JSONSerialization.jsonObject(with: stateData) as? [String: Any])
    let installationID = try #require(state["installationID"] as? String)
    let installedAt = try #require(state["installedAt"] as? Double)
    try FileManager.default.createDirectory(at: first.eventsDirectory, withIntermediateDirectories: true)
    let staleEvent = Data(#"{"hook_event_name":"SessionStart","session_start_source":"startup","source":"herdly-claude-hook-v1","installation_id":"PLACEHOLDER","session_id":"session-old","received_at":"2026-09-20T00:00:00Z","captured_at":PLACEHOLDER_TIME}"#.utf8)
    try Data(String(data: staleEvent, encoding: .utf8)!
        .replacingOccurrences(of: "PLACEHOLDER_TIME", with: String(installedAt - 60))
        .replacingOccurrences(of: "PLACEHOLDER", with: installationID).utf8)
        .write(to: first.eventsDirectory.appendingPathComponent("stale.json"))
    #expect(installer.status(roots: first, capabilities: capabilities)
            == .configuredAwaitingRestart("Configured; start a new Claude session in this root to verify delivery. Sessions already running may still report activity; restart them so Herdly can match their terminal tabs."))
    let event = Data(#"{"hook_event_name":"SessionStart","session_start_source":"startup","source":"herdly-claude-hook-v1","installation_id":"PLACEHOLDER","session_id":"session-a","received_at":"2026-09-20T00:00:00Z","captured_at":PLACEHOLDER_TIME}"#.utf8)
    let eventData = Data(String(data: event, encoding: .utf8)!
        .replacingOccurrences(of: "PLACEHOLDER_TIME", with: String(Date().timeIntervalSince1970))
        .replacingOccurrences(of: "PLACEHOLDER", with: installationID).utf8)
    try eventData.write(to: first.eventsDirectory.appendingPathComponent("event.json"))
    #expect(installer.status(roots: first, capabilities: capabilities) == .connected)
    // Busy sessions keep thousands of tool records inside their one-hour retention (4,785 were seen
    // live). Newer tool records past the old 4,096-entry cap do not hide the startup proof, where the
    // root once flipped to unavailable.
    let toolRecord = Data(#"{"hook_event_name":"PreToolUse","source":"herdly-claude-hook-v1"}"#.utf8)
    let toolCount = 4096
    for index in 0..<toolCount {
        try toolRecord.write(to: first.eventsDirectory.appendingPathComponent("tool-\(index).json"))
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: first.eventsDirectory.path).count > 4096)
    #expect(installer.status(roots: first, capabilities: capabilities) == .connected)
    for index in 0..<toolCount {
        try FileManager.default.removeItem(at: first.eventsDirectory.appendingPathComponent("tool-\(index).json"))
    }

    // Removing one exact hook is repairable; a foreign hook remains untouched.
    var changed = try settingsObject(Data(contentsOf: first.settingsURL))
    var hooks = try #require(changed["hooks"] as? [String: Any])
    hooks.removeValue(forKey: "SubagentStop")
    changed["hooks"] = hooks
    try JSONSerialization.data(withJSONObject: changed, options: [.prettyPrinted, .sortedKeys]).write(to: first.settingsURL)
    #expect(installer.status(roots: first, capabilities: capabilities)
            == .repairRequired("Herdly's Claude hook entries are missing; Configure Claude to repair setup."))
    let repair = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: try Data(contentsOf: first.settingsURL),
                                         helperPath: first.helperURL, eventsPath: first.eventsDirectory)
    _ = try installer.install(repair, roots: first, helper: helper, capabilities: capabilities)

    var drifted = try settingsObject(Data(contentsOf: first.settingsURL))
    drifted["model"] = "user-changed"
    try JSONSerialization.data(withJSONObject: drifted, options: [.prettyPrinted, .sortedKeys]).write(to: first.settingsURL)
    #expect(try installer.undo(roots: first) == .notConfigured)
    let restored = try settingsObject(Data(contentsOf: first.settingsURL))
    #expect(restored["model"] as? String == "user-changed")
    #expect((restored["permissions"] as? [String: Any])?["allow"] as? [String] == ["Read"])
    #expect((restored["statusLine"] as? [String: Any])?["command"] as? String == "existing")
    #expect((restored["env"] as? [String: Any])?["KEEP"] as? String == "value")
    #expect((restored["env"] as? [String: Any])?[ClaudeSetupRequirements.titleDisableEnvironmentKey] as? String
            == ClaudeSetupRequirements.titleDisableEnvironmentValue)
    #expect(!FileManager.default.fileExists(atPath: first.stateURL.path))
    #expect(FileManager.default.fileExists(atPath: second.stateURL.path))
}

// MARK: Which events finish setup (#519)

/// A configured Claude folder in a temporary directory, and the records its sessions would leave.
private struct ConfiguredClaude {
    let roots: ClaudeSetupRoots
    let installer = ClaudeSetupInstaller()

    init(in directory: URL, name: String = "claude") throws {
        roots = HerdlyCoreTests.roots(in: directory, name: name)
        try configure()
    }

    func configure(helper: String = "helper-v1") throws {
        let settings = try? Data(contentsOf: roots.settingsURL)
        let plan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: settings ?? Data("{}".utf8),
                                           helperPath: roots.helperURL, eventsPath: roots.eventsDirectory,
                                           settingsExisted: settings != nil)
        _ = try installer.install(plan, roots: roots, helper: Data(helper.utf8), capabilities: capabilities)
    }

    var status: ClaudeConnectionStatus { installer.status(roots: roots, capabilities: capabilities) }

    func installedAt() throws -> Double { try #require(installer.installedAt(for: roots)) }

    func record(_ event: String = "UserPromptSubmit", startSource: String? = nil, after: Double = 0) throws -> [String: Any] {
        let state = try settingsObject(Data(contentsOf: roots.stateURL))
        var record: [String: Any] = ["hook_event_name": event, "source": ClaudeSetupRequirements.helperSource,
                                     "installation_id": try #require(state["installationID"] as? String),
                                     "session_id": "running", "received_at": "2026-12-10T00:00:00Z",
                                     "captured_at": try installedAt() + after]
        record["session_start_source"] = startSource
        return record
    }

    /// The status with `data` as the folder's only record.
    func status(with data: Data) throws -> ConnectionProof {
        let url = roots.eventsDirectory.appendingPathComponent("record.json")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return ConnectionProof(connected: status == .connected, awaiting: status.isAwaitingRestart,
                               delivered: installer.deliveredSessionIDs(for: roots))
    }

    func status(with record: [String: Any]) throws -> ConnectionProof {
        try status(with: JSONSerialization.data(withJSONObject: record))
    }
}

private struct ConnectionProof: Equatable {
    let connected: Bool
    let awaiting: Bool
    let delivered: Set<String>
    static let proven = ConnectionProof(connected: true, awaiting: false, delivered: ["running"])
    static let unproven = ConnectionProof(connected: false, awaiting: true, delivered: [])
}

private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(directory)
}

@Test func anyInstalledClaudeEventAfterSetupFinishesIt() throws {
    try withTemporaryDirectory { directory in
        let claude = try ConfiguredClaude(in: directory)
        #expect(claude.status.isAwaitingRestart)
        let events = Set(ClaudeSetupRequirements.hookDefinitions.map(\.event))
        #expect(events == ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
                           "PostToolBatch", "PermissionRequest", "Stop", "StopFailure", "SessionEnd",
                           "SubagentStart", "SubagentStop", "Notification"])
        for event in events.sorted() {
            #expect(try claude.status(with: claude.record(event)) == .proven, "\(event)")
        }
        for source in ["startup", "resume", "clear", "compact"] {
            #expect(try claude.status(with: claude.record("SessionStart", startSource: source)) == .proven, "\(source)")
        }
    }
}

@Test func claudeEventsFromElsewhereOrBeforeSetupProveNothing() throws {
    try withTemporaryDirectory { directory in
        let claude = try ConfiguredClaude(in: directory)
        let other = try ConfiguredClaude(in: directory, name: "other")

        // Another folder: its events connect it alone, and its record proves nothing here.
        let elsewhere = try other.record()
        let url = other.roots.eventsDirectory.appendingPathComponent("event.json")
        try JSONSerialization.data(withJSONObject: elsewhere).write(to: url)
        #expect(other.status == .connected)
        #expect(claude.status.isAwaitingRestart)
        #expect(try claude.status(with: elsewhere) == .unproven)

        // Another installation of this folder, such as one undone earlier.
        #expect(try claude.status(with: claude.record().merging(["installation_id": UUID().uuidString]) { $1 }) == .unproven)

        // Before setup, or further ahead than clocks may differ.
        for event in ClaudeSetupRequirements.hookEvents.sorted() {
            #expect(try claude.status(with: claude.record(event, after: -60)) == .unproven, "\(event)")
            #expect(try claude.status(with: claude.record(event, after: -0.5)) == .unproven, "\(event)")
        }
        #expect(try claude.status(with: claude.record(after: 3600)) == .unproven)
    }
}

@Test func malformedClaudeRecordsProveNothing() throws {
    try withTemporaryDirectory { directory in
        let claude = try ConfiguredClaude(in: directory)
        let valid = try claude.record()
        #expect(try claude.status(with: valid) == .proven)
        for key in valid.keys.sorted() {
            #expect(try claude.status(with: valid.filter { $0.key != key }) == .unproven, "missing \(key)")
        }
        let wrong: [(String, Any)] = [
            ("hook_event_name", "SomethingElse"), ("hook_event_name", "userpromptsubmit"), ("hook_event_name", 1),
            ("source", "herdly-hook-v1"), ("session_id", ""), ("session_id", 1), ("received_at", ""),
            ("captured_at", "now"), ("prompt", String(repeating: "x", count: 64 * 1024))
        ]
        for (key, value) in wrong {
            #expect(try claude.status(with: valid.merging([key: value]) { $1 }) == .unproven, "\(key)")
        }
        let data = try JSONSerialization.data(withJSONObject: valid)
        for broken in [Data(), Data("not json".utf8), Data("[]".utf8), data.dropLast()] {
            #expect(try claude.status(with: Data(broken)) == .unproven)
        }
        // A link to a valid record is not a record.
        let outside = directory.appendingPathComponent("outside.json")
        try data.write(to: outside)
        try FileManager.default.createSymbolicLink(at: claude.roots.eventsDirectory.appendingPathComponent("link.json"),
                                                   withDestinationURL: outside)
        #expect(claude.status.isAwaitingRestart)
    }
}

@Test func runningClaudeSetupAgainNeedsAnEventFromAfterIt() throws {
    try withTemporaryDirectory { directory in
        let claude = try ConfiguredClaude(in: directory)
        let events = claude.roots.eventsDirectory
        try JSONSerialization.data(withJSONObject: claude.record()).write(to: events.appendingPathComponent("first.json"))
        #expect(claude.status == .connected)
        let first = try claude.record()
        let firstInstalledAt = try claude.installedAt()

        // A helper update changes no hooks: setup's time, and so its proof, stand.
        #expect(try claude.installer.refreshHelper(roots: claude.roots, helper: Data("helper-v2".utf8)) == .updated)
        #expect(try claude.installedAt() == firstInstalledAt)
        #expect(claude.status == .connected)

        // Configure again after a hook went missing keeps the installation ID, but not the old proof,
        // nor a busy session's event from just before it.
        var settings = try settingsObject(Data(contentsOf: claude.roots.settingsURL))
        var hooks = try #require(settings["hooks"] as? [String: Any])
        hooks.removeValue(forKey: "SubagentStop")
        settings["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: settings).write(to: claude.roots.settingsURL)
        try claude.configure(helper: "helper-v2")
        #expect(try claude.installedAt() > firstInstalledAt)
        #expect(try claude.record()["installation_id"] as? String == first["installation_id"] as? String)
        #expect(claude.status.isAwaitingRestart)
        #expect(try claude.status(with: claude.record("PostToolUse", after: -0.1)) == .unproven)
        #expect(try claude.status(with: claude.record("PostToolUse")) == .proven)
    }
}

@Test func undoingClaudeSetupStillRemovesOnlyStartupRecords() throws {
    try withTemporaryDirectory { directory in
        let claude = try ConfiguredClaude(in: directory)
        let events = claude.roots.eventsDirectory
        for (name, record) in [("startup", try claude.record("SessionStart", startSource: "startup")),
                               ("clear", try claude.record("SessionStart", startSource: "clear")),
                               ("prompt", try claude.record())] {
            try JSONSerialization.data(withJSONObject: record).write(to: events.appendingPathComponent(name + ".json"))
        }
        #expect(try claude.installer.undo(roots: claude.roots) == .notConfigured)
        #expect(try FileManager.default.contentsOfDirectory(atPath: events.path).sorted() == ["clear.json", "prompt.json"])

        // What undo left belongs to the old installation, so setting up again starts unproven.
        try claude.configure()
        #expect(claude.status.isAwaitingRestart)
    }
}

@Test func claudeSetupRejectsChangedOwnedHookAndMalformedSettingsWithoutWriting() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-conflict-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let setupRoots = roots(in: root)
    let original = Data("{}".utf8)
    let installer = ClaudeSetupInstaller()
    try FileManager.default.createDirectory(at: setupRoots.configDirectory, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: setupRoots.helperDirectory, withIntermediateDirectories: true)
    try original.write(to: setupRoots.settingsURL)
    let plan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: original,
                                       helperPath: setupRoots.helperURL, eventsPath: setupRoots.eventsDirectory)
    try Data("not json".utf8).write(to: setupRoots.stateURL)
    #expect(throws: ClaudeSetupError.conflict("Herdly Claude setup state is missing or inconsistent; review setup before changing this root.")) {
        _ = try installer.install(plan, roots: setupRoots, helper: Data("helper".utf8), capabilities: capabilities)
    }
    try FileManager.default.removeItem(at: setupRoots.stateURL)
    _ = try installer.install(plan, roots: setupRoots, helper: Data("helper".utf8), capabilities: capabilities)
    let installed = try settingsObject(Data(contentsOf: setupRoots.settingsURL))
    var hooks = try #require(installed["hooks"] as? [String: Any])
    var starts = try #require(hooks["SessionStart"] as? [[String: Any]])
    var extraField = installed
    var extraHooks = try #require(extraField["hooks"] as? [String: Any])
    var extraStarts = try #require(extraHooks["SessionStart"] as? [[String: Any]])
    var extraHandlers = try #require(extraStarts[0]["hooks"] as? [[String: Any]])
    extraHandlers[0]["description"] = "user mutation"
    extraStarts[0]["hooks"] = extraHandlers
    extraHooks["SessionStart"] = extraStarts
    extraField["hooks"] = extraHooks
    #expect(ClaudeSetupPlanner.plan(capabilities: capabilities,
                                    settings: try JSONSerialization.data(withJSONObject: extraField),
                                    helperPath: setupRoots.helperURL,
                                    eventsPath: setupRoots.eventsDirectory).status
            == .conflict("A Herdly-owned Claude hook was changed; review setup before repair."))

    var shadowedHook = installed
    var shadowedHooks = try #require(shadowedHook["hooks"] as? [String: Any])
    var shadowedStarts = try #require(shadowedHooks["SessionStart"] as? [[String: Any]])
    shadowedStarts[0]["matcher"] = "Bash"
    shadowedHooks["SessionStart"] = shadowedStarts
    shadowedHook["hooks"] = shadowedHooks
    #expect(ClaudeSetupPlanner.plan(capabilities: capabilities,
                                    settings: try JSONSerialization.data(withJSONObject: shadowedHook),
                                    helperPath: setupRoots.helperURL,
                                    eventsPath: setupRoots.eventsDirectory).status
            == .conflict("A Herdly-owned Claude hook was changed; review setup before repair."))

    starts[0]["hooks"] = [["type": "command", "command": "/different", "timeout": 10]]
    hooks["SessionStart"] = starts
    var changed = installed
    changed["hooks"] = hooks
    try JSONSerialization.data(withJSONObject: changed, options: [.prettyPrinted, .sortedKeys]).write(to: setupRoots.settingsURL)
    #expect(installer.status(roots: setupRoots, capabilities: capabilities)
            == .conflict("A Herdly-owned Claude hook was changed; review setup before repair."))
    #expect(throws: ClaudeSetupError.conflict("A Herdly-owned Claude hook was changed; undo made no changes.")) {
        _ = try installer.undo(roots: setupRoots)
    }

    try Data("not json".utf8).write(to: setupRoots.settingsURL)
    let malformed = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: Data("not json".utf8),
                                             helperPath: setupRoots.helperURL, eventsPath: setupRoots.eventsDirectory)
    #expect(malformed.status == .malformed("Claude settings.json is not valid JSON and was not changed."))

    let malformedHooks = ClaudeSetupPlanner.plan(capabilities: capabilities,
                                                 settings: Data(#"{"hooks":{"Stop":{}}}"#.utf8),
                                                 helperPath: setupRoots.helperURL,
                                                 eventsPath: setupRoots.eventsDirectory)
    #expect(malformedHooks.status == .malformed("Claude settings.json has an unsupported hooks shape and was not changed."))
}

@Test func claudeSetupRefreshesItsOwnUnchangedHelperAndConfigureAcceptsANewerOne() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-refresh-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let paths = roots(in: root)
    let installer = ClaudeSetupInstaller()
    #expect(try installer.refreshHelper(roots: paths, helper: Data("helper-v2".utf8)) == .skipped("Claude setup is not installed."))
    try FileManager.default.createDirectory(at: paths.configDirectory, withIntermediateDirectories: true)
    try Data(#"{"model":"keep"}"#.utf8).write(to: paths.settingsURL)
    let plan = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: try Data(contentsOf: paths.settingsURL),
                                       helperPath: paths.helperURL, eventsPath: paths.eventsDirectory)
    _ = try installer.install(plan, roots: paths, helper: Data("helper-v1".utf8), capabilities: capabilities)
    let installedStatus = installer.status(roots: paths, capabilities: capabilities)
    let settings = try Data(contentsOf: paths.settingsURL)

    #expect(try installer.refreshHelper(roots: paths, helper: Data("helper-v1".utf8)) == .current)
    #expect(try installer.refreshHelper(roots: paths, helper: Data("helper-v2".utf8)) == .updated)
    #expect(try Data(contentsOf: paths.helperURL) == Data("helper-v2".utf8))
    #expect(((try FileManager.default.attributesOfItem(atPath: paths.helperURL.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0) == 0o755)
    #expect(installer.status(roots: paths, capabilities: capabilities) == installedStatus)
    #expect(try Data(contentsOf: paths.settingsURL) == settings)
    #expect(try installer.refreshHelper(roots: paths, helper: Data("helper-v2".utf8)) == .current)

    // Configure from a newer app replaces Herdly's own unchanged helper instead of reporting a conflict.
    let repair = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: settings,
                                         helperPath: paths.helperURL, eventsPath: paths.eventsDirectory)
    #expect(try installer.install(repair, roots: paths, helper: Data("helper-v3".utf8), capabilities: capabilities) == installedStatus)
    #expect(try Data(contentsOf: paths.helperURL) == Data("helper-v3".utf8))

    // A helper changed by someone else is never replaced, by refresh or by Configure.
    try Data("user-edited".utf8).write(to: paths.helperURL)
    #expect(try installer.refreshHelper(roots: paths, helper: Data("helper-v4".utf8))
            == .skipped("Herdly's Claude helper differs from the one it installed."))
    #expect(throws: ClaudeSetupError.conflict("A different file already exists at Herdly's Claude helper path.")) {
        _ = try installer.install(repair, roots: paths, helper: Data("helper-v4".utf8), capabilities: capabilities)
    }
    #expect(try Data(contentsOf: paths.helperURL) == Data("user-edited".utf8))
    try Data("helper-v3".utf8).write(to: paths.helperURL)

    #expect(try installer.undo(roots: paths) == .notConfigured)
    #expect(!FileManager.default.fileExists(atPath: paths.helperURL.path))
    #expect(try Data(contentsOf: paths.settingsURL) == Data(#"{"model":"keep"}"#.utf8))
}

@Test func claudeSetupHelperRefreshSkipsAnInconsistentRecord() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-claude-refresh-bad-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let paths = roots(in: root)
    try FileManager.default.createDirectory(at: paths.helperDirectory, withIntermediateDirectories: true)
    try Data("helper-v1".utf8).write(to: paths.helperURL)
    try Data("not json".utf8).write(to: paths.stateURL)
    #expect(try ClaudeSetupInstaller().refreshHelper(roots: paths, helper: Data("helper-v2".utf8))
            == .skipped("Herdly Claude setup state is missing or inconsistent."))
    #expect(try Data(contentsOf: paths.helperURL) == Data("helper-v1".utf8))
}

@Test func claudeSetupAddsTheFileApprovalHookBesideTheExactBashEntry() throws {
    let helper = URL(fileURLWithPath: "/tmp/HerdlyHook"), events = URL(fileURLWithPath: "/tmp/events")
    let fresh = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: Data("{}".utf8), helperPath: helper, eventsPath: events)
    #expect(fresh.addsHooks)
    #expect(fresh.ownedHooks.contains { $0.event == "PermissionRequest" && $0.matcher == "Bash" })
    #expect(fresh.ownedHooks.contains { $0.event == "PermissionRequest" && $0.matcher == ClaudeDirectApproval.fileMatcher })
    #expect(fresh.ownedHooks.contains { $0.event == "PermissionRequest" && $0.matcher == ClaudeDirectApproval.webMatcher })

    // Already configured by this release: nothing to add.
    let current = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: fresh.settingsChange, helperPath: helper, eventsPath: events)
    #expect(current.status == .ready)
    #expect(current.addsHooks == false)
    #expect(current.requiresConfigure == false)

    // Configured by an earlier release that had only the Bash entry: Configure adds the file entry and
    // leaves the existing Bash entry exactly as it was.
    var older = try settingsObject(fresh.settingsChange)
    var hooks = try #require(older["hooks"] as? [String: Any])
    let groups = try #require(hooks["PermissionRequest"] as? [[String: Any]])
    let bash = groups.filter { $0["matcher"] as? String == "Bash" }
    #expect(bash.count == 1)
    hooks["PermissionRequest"] = bash
    older["hooks"] = hooks
    let olderData = try JSONSerialization.data(withJSONObject: older, options: [.sortedKeys])
    let upgrade = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: olderData, helperPath: helper, eventsPath: events)
    #expect(upgrade.status == .ready)
    #expect(upgrade.addsHooks)
    #expect(upgrade.requiresConfigure)
    let upgraded = try #require(try settingsObject(upgrade.settingsChange)["hooks"] as? [String: Any])
    let permissionGroups = try #require(upgraded["PermissionRequest"] as? [[String: Any]])
    #expect(permissionGroups.compactMap { $0["matcher"] as? String }
            == ["Bash", ClaudeDirectApproval.fileMatcher, ClaudeDirectApproval.webMatcher])
    #expect(NSDictionary(dictionary: permissionGroups[0]).isEqual(to: bash[0]))
}

@Test func claudeSetupUpgradesOlderTimeoutsOnHooksThatShareACommandAcrossMatchers() throws {
    let helper = URL(fileURLWithPath: "/tmp/HerdlyHook"), events = URL(fileURLWithPath: "/tmp/events")
    let fresh = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: Data("{}".utf8), helperPath: helper, eventsPath: events)
    // An earlier release wrote every handler with a 38-second timeout. The three PermissionRequest
    // entries share one command and differ only by matcher; each upgrades in place, none is a duplicate.
    let older = try #require(String(data: fresh.settingsChange, encoding: .utf8))
        .replacingOccurrences(of: "\"timeout\" : \(ClaudeSetupRequirements.hookTimeout)", with: "\"timeout\" : 38")
    #expect(older.contains("\"timeout\" : 38"))
    let upgrade = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: Data(older.utf8), helperPath: helper, eventsPath: events)
    #expect(upgrade.status == .ready)
    #expect(upgrade.addsHooks == false)
    #expect(upgrade.requiresConfigure)
    let upgraded = try #require(try settingsObject(upgrade.settingsChange)["hooks"] as? [String: Any])
    let permissionGroups = try #require(upgraded["PermissionRequest"] as? [[String: Any]])
    #expect(permissionGroups.compactMap { $0["matcher"] as? String }
            == ["Bash", ClaudeDirectApproval.fileMatcher, ClaudeDirectApproval.webMatcher])
    for group in permissionGroups {
        let handlers = try #require(group["hooks"] as? [[String: Any]])
        #expect(handlers.map { ($0["timeout"] as? NSNumber)?.intValue } == [ClaudeSetupRequirements.hookTimeout])
    }
}

@Test func configureIsOfferedOnlyWhenItWouldChangeSomething() {
    let awaiting = ClaudeConnectionStatus.configuredAwaitingRestart("Configured")
    #expect(awaiting.isAwaitingRestart)
    #expect(!ClaudeConnectionStatus.connected.isAwaitingRestart)
    // Installed and waiting for a new session: configuring again would write nothing.
    #expect(!awaiting.offersConfigure(requiresConfigure: false, usageMatches: true))
    #expect(!ClaudeConnectionStatus.connected.offersConfigure(requiresConfigure: false, usageMatches: true))
    // New hooks to add, or a changed usage choice, still offer it.
    #expect(awaiting.offersConfigure(requiresConfigure: true, usageMatches: true))
    #expect(awaiting.offersConfigure(requiresConfigure: false, usageMatches: false))
    #expect(ClaudeConnectionStatus.connected.offersConfigure(requiresConfigure: false, usageMatches: false))
    // Missing or broken setup always offers it.
    #expect(ClaudeConnectionStatus.notConfigured.offersConfigure(requiresConfigure: false, usageMatches: true))
    #expect(ClaudeConnectionStatus.repairRequired("missing").offersConfigure(requiresConfigure: false, usageMatches: true))
}

/// A failed Configure reads the folder again, so the next click uses the settings on disk rather than
/// retrying the stale plan forever ("Claude settings changed after the preview" that never cleared).
@Test @MainActor func aFailedConfigureReadsTheFolderAgainSoTheNextClickSucceeds() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-stale-preview-" + UUID().uuidString,
                                                                              isDirectory: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let config = home.appendingPathComponent(".claude", isDirectory: true)
    try FileManager.default.createDirectory(at: config.appendingPathComponent(ClaudeSessionRegistry.directoryName,
                                                                               isDirectory: true),
                                            withIntermediateDirectories: true)
    let settings = config.appendingPathComponent("settings.json")
    try Data("{}".utf8).write(to: settings)
    let helper = home.appendingPathComponent("HerdlyHook")
    try Data("helper".utf8).write(to: helper)

    // The helper's self-test spawns a process with a short timeout; it is not what this test checks.
    let model = ClaudeSetupModel(home: home, bundledHelper: helper, validateHelper: { _ in true },
                                 detectCapabilities: { capabilities })
    await model.startRefresh().value
    let stale = try #require(model.roots.first)
    guard let stalePlan = stale.plan, case .ready = stalePlan.status else {
        Issue.record("expected a ready plan, got \(String(describing: stale.plan?.status))")
        return
    }

    // Something else edits settings.json after the preview was read.
    let edited = Data(#"{"theme":"dark"}"#.utf8)
    try edited.write(to: settings)

    await model.configure(stale)?.value
    #expect(model.message == "Claude settings changed after the preview. Review setup again.")
    #expect(try Data(contentsOf: settings) == edited)
    let fresh = try #require(model.roots.first)
    #expect(fresh.plan?.originalSettings == edited)

    await model.configure(fresh)?.value
    #expect(model.message == "")
    #expect(model.roots.first?.installed == true)
    let written = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any]
    #expect(written?["theme"] as? String == "dark")
}

// MARK: - Configurations Herdly did not write (#422)

private struct ForeignClaude {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-foreign-claude-" + UUID().uuidString)
    let roots: ClaudeSetupRoots
    let installer = ClaudeSetupInstaller()

    init(_ settings: String) throws {
        roots = HerdlyCoreTests.roots(in: directory)
        try FileManager.default.createDirectory(at: roots.configDirectory, withIntermediateDirectories: true)
        try Data(settings.utf8).write(to: roots.settingsURL)
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
    var settings: String { get throws { String(decoding: try Data(contentsOf: roots.settingsURL), as: UTF8.self) } }

    /// Title and usage both on, so every member Herdly can write is written. No status line is run.
    func plan() throws -> ClaudeSetupPlan {
        ClaudeSetupPlanner.plan(capabilities: capabilities, settings: try Data(contentsOf: roots.settingsURL),
                                helperPath: roots.helperURL, eventsPath: roots.eventsDirectory, sourceScope: roots.configDirectory,
                                usageEnabled: true,
                                installRecordPresent: FileManager.default.fileExists(atPath: roots.stateURL.path),
                                statusLineCompatible: true)
    }

    @discardableResult func install(_ plan: ClaudeSetupPlan? = nil) throws -> ClaudeConnectionStatus {
        try installer.install(plan ?? self.plan(), roots: roots, helper: Data("helper".utf8), capabilities: capabilities)
    }

    func files() throws -> [String: Data] {
        var result: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: directory.path) {
            let full = directory.appendingPathComponent(path).path
            if let link = try? FileManager.default.destinationOfSymbolicLink(atPath: full) { result[path] = Data("-> \(link)".utf8) }
            else { result[path] = FileManager.default.contents(atPath: full) ?? Data() }
        }
        return result
    }

    func editRecord(_ edit: (inout [String: Any]) -> Void) throws {
        var record = try settingsObject(Data(contentsOf: roots.stateURL))
        edit(&record)
        try JSONSerialization.data(withJSONObject: record).write(to: roots.stateURL)
    }
}

@Test(arguments: [
    // An existing status line, with its own extra keys.
    #"{"statusLine":{"padding":2,"command":"echo 'it''s' \"mine\"","type":"command"},"model":"opus"}"#,
    // The title setting Herdly needs, already there.
    #"{"env":{"B":"2","CLAUDE_CODE_DISABLE_TERMINAL_TITLE":"1","A":"1"}}"#,
    // Unusual key order, spacing, escapes and line endings, with Herdly's members first, last and between.
    "{\r\n\t\"statusLine\" : { \"type\":\"command\", \"command\":\"s\" },\r\n\t\"zeta\" : [ 1.50, \"\\u00e9\\/\" ],\r\n\t\"hooks\" : { \"Stop\" : [ { \"hooks\" : [ { \"timeout\" : 4, \"command\" : \"/keep\", \"type\" : \"command\" } ], \"matcher\" : \"\" } ] },\r\n\t\"alpha\" : null,\r\n\t\"env\" : { \"Z\" : \"z\", \"A\" : \"a\" }\r\n}\r\n"
])
func claudeSetupKeepsForeignSettingsThroughInstallReinstallAndRemoval(original: String) throws {
    let claude = try ForeignClaude(original)
    defer { claude.remove() }
    #expect(try claude.install().isAwaitingRestart)
    let installed = try claude.settings
    if original.contains("zeta") { #expect(installed.contains("\"zeta\" : [ 1.50, \"\\u00e9\\/\" ],\r\n")) }

    #expect(try !claude.plan().requiresConfigure)
    try claude.install()
    #expect(try claude.settings == installed)

    // Removal after someone else's edit keeps everything but Herdly's entries.
    let close = try #require(installed.lastIndex(of: "}"))
    try Data((installed[..<close] + ",\"later\":true" + installed[close...]).utf8).write(to: claude.roots.settingsURL)
    #expect(try claude.installer.undo(roots: claude.roots) == .notConfigured)
    var expected = try settingsObject(Data(original.utf8))
    expected["later"] = true
    #expect(NSDictionary(dictionary: try settingsObject(Data(claude.settings.utf8))) == NSDictionary(dictionary: expected))

    // Removal of untouched settings restores them byte for byte.
    try Data(original.utf8).write(to: claude.roots.settingsURL)
    try claude.install()
    #expect(try claude.installer.undo(roots: claude.roots) == .notConfigured)
    #expect(try claude.settings == original)
}

@Test(arguments: [
    #"{"env":{"CLAUDE_CODE_DISABLE_TERMINAL_TITLE":"0"}}"#,
    "// mine\n{\"model\":\"opus\"}", "{\"model\":\"opus\" /* mine */}",
    "", "{\"model\":\"op", "{\"hooks\":{\"Stop\":[]}", "{\"hooks\":{},\"hooks\":{}}"
])
func claudeSetupRefusesSettingsItCannotEditAndWritesNothing(original: String) throws {
    let claude = try ForeignClaude(original)
    defer { claude.remove() }
    let before = try claude.files()
    let plan = try claude.plan()
    #expect(plan.status != .ready && !plan.requiresConfigure)
    #expect(throws: ClaudeSetupError.self) { try claude.install(plan) }
    #expect(try claude.files() == before)
}

@Test func claudeRemovalAndReinstallLeaveHalfWrittenSettingsAlone() throws {
    let claude = try ForeignClaude(#"{"model":"opus"}"#)
    defer { claude.remove() }
    try claude.install()
    let installed = try claude.settings
    for partial in ["", String(installed.prefix(installed.count / 2)), String(installed.dropLast()), "// mine\n" + installed] {
        try Data(partial.utf8).write(to: claude.roots.settingsURL)
        let before = try claude.files()
        #expect(throws: ClaudeSetupError.conflict("Claude settings.json is missing or unreadable; undo made no changes.")) {
            try claude.installer.undo(roots: claude.roots)
        }
        #expect(throws: ClaudeSetupError.self) { try claude.install() }
        #expect(try claude.files() == before)
    }
}

@Test(arguments: [true, false])
func claudeSetupRefusesSymlinkedSettingsAndSaysSo(targetExists: Bool) throws {
    let claude = try ForeignClaude(#"{"model":"opus"}"#)
    defer { claude.remove() }
    let manager = FileManager.default
    let file = claude.roots.settingsURL, target = claude.directory.appendingPathComponent("dotfiles.json")
    let reason = "settings.json is a symbolic link, which Herdly doesn't edit; it was not changed."
    func link() throws {
        try manager.moveItem(at: file, to: target)
        try manager.createSymbolicLink(at: file, withDestinationURL: target)
        if !targetExists { try manager.removeItem(at: target) }
    }

    let plan = try claude.plan()
    // What a preview makes of a link to nothing: no settings file yet.
    let empty = ClaudeSetupPlanner.plan(capabilities: capabilities, settings: Data("{}".utf8), helperPath: claude.roots.helperURL,
                                        eventsPath: claude.roots.eventsDirectory, settingsExisted: false, installRecordPresent: false)
    try link()
    var before = try claude.files()
    for plan in [plan, empty] { #expect(throws: ClaudeSetupError.conflict(reason)) { try claude.install(plan) } }
    #expect(try claude.files() == before)
    let snapshot = ClaudeSetupDetection.setupSnapshot(root: claude.roots.configDirectory,
                                                      applicationSupport: claude.directory.appendingPathComponent("app"),
                                                      capabilities: capabilities, inventoryStatus: .unavailable("test"))
    #expect(snapshot.plan == nil && snapshot.status == .malformed(reason))

    // Linked after setup: re-install and removal refuse too.
    try manager.removeItem(at: file)
    try? manager.removeItem(at: target)
    try Data(#"{"model":"opus"}"#.utf8).write(to: file)
    try claude.install()
    let again = try claude.plan()
    try link()
    before = try claude.files()
    #expect(claude.installer.status(roots: claude.roots, capabilities: capabilities) == .malformed(reason))
    #expect(throws: ClaudeSetupError.conflict(reason)) { try claude.install(again) }
    #expect(throws: ClaudeSetupError.conflict(reason)) { try claude.installer.undo(roots: claude.roots) }
    #expect(try claude.files() == before)
}

@Test func claudeSetupKeepsTheSettingsFileMode() throws {
    let claude = try ForeignClaude(#"{"model":"opus"}"#)
    defer { claude.remove() }
    let path = claude.roots.settingsURL.path
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    try claude.install()
    #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
    _ = try claude.installer.undo(roots: claude.roots)
    #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
}

@Test func claudeReadsARecordFromBeforeFormatsWereNumbered() throws {
    let original = #"{"model":"opus"}"#
    let claude = try ForeignClaude(original)
    defer { claude.remove() }
    func version() throws -> Int? { try settingsObject(Data(contentsOf: claude.roots.stateURL))["formatVersion"] as? Int }
    try claude.install()
    #expect(try version() == 1)
    try claude.editRecord { $0["formatVersion"] = nil }
    #expect(claude.installer.status(roots: claude.roots, capabilities: capabilities).isAwaitingRestart)
    #expect(try claude.installer.refreshHelper(roots: claude.roots, helper: Data("newer".utf8)) == .updated)
    #expect(try version() == 1)
    try claude.editRecord { $0["formatVersion"] = nil }
    #expect(try claude.installer.undo(roots: claude.roots) == .notConfigured)
    #expect(try claude.settings == original)
}

@Test(arguments: ["2", "0", "\"next\""], [true, false])
func claudeChangesNothingForAnUnknownRecordFormat(version: String, sameFields: Bool) throws {
    let claude = try ForeignClaude(#"{"model":"opus"}"#)
    defer { claude.remove() }
    try claude.install()
    let plan = try claude.plan()
    if sameFields {
        let value = try JSONSerialization.jsonObject(with: Data(version.utf8), options: .fragmentsAllowed)
        try claude.editRecord { $0["formatVersion"] = value }
    } else {
        try Data("{\"formatVersion\":\(version),\"other\":true}".utf8).write(to: claude.roots.stateURL)
    }
    let before = try claude.files()
    let number = Int(version).map { " (\($0))" } ?? ""
    let message = "Herdly's Claude setup record has a format this version of Herdly doesn't know\(number); nothing was changed. Update Herdly, then try again."
    #expect(claude.installer.status(roots: claude.roots, capabilities: capabilities) == .conflict(message))
    #expect(throws: ClaudeSetupError.conflict(message)) { try claude.install(plan) }
    #expect(throws: ClaudeSetupError.conflict(message)) { try claude.installer.undo(roots: claude.roots) }
    #expect(try claude.installer.refreshHelper(roots: claude.roots, helper: Data("newer".utf8)) == .skipped(message))
    #expect(claude.installer.upgradeUsage(plan, roots: claude.roots, capabilities: capabilities) == .skipped)
    #expect(try claude.files() == before)
}
