import Foundation
import Testing
@testable import HerdlyCore
@testable import HerdlyApp

// The first-launch window (#516). Files live in temporary folders and every action on the Mac is an
// injected closure: the real ~/.codex, ~/.claude, preferences, login items and macOS prompts are never touched.

private let available = AgentSettingsRow(badge: .off, hooksInstalled: false, setupCanRun: true, lines: [])
private let missingRow = AgentSettingsRow(badge: .off, hooksInstalled: false, setupCanRun: false,
                                          lines: [.note("Codex isn't installed")])
private let codexChanges = [OnboardingFileChange(path: "~/.codex/hooks.json", adds: "Hooks")]

private func launch(_ change: (inout OnboardingLaunch) -> Void = { _ in }) -> Bool {
    var launch = OnboardingLaunch(interactive: true, opensAtLogin: false, answered: false, agentSetUp: false,
                                  watchesEvents: false, storedSwitches: [:])
    change(&launch)
    return launch.showsOnboarding
}

/// `#expect` can't call a mutating method, so these do.
private func begin(_ flow: inout OnboardingFlow, applied: Set<TerminalHost>) -> Bool { flow.beginConnect(applied: applied) }
private func next(_ flow: inout OnboardingFlow, running: Bool = true) -> OnboardingAction? {
    flow.nextAction(isRunning: { _ in running })
}

/// Both agents found and ready, at the terminals step.
private func flowAtTerminals(found: Set<TerminalHost>) -> OnboardingFlow {
    var flow = OnboardingFlow(found: found)
    flow.detected(.codex, OnboardingAgent(installed: true, row: available, changes: codexChanges))
    flow.detected(.claude, OnboardingAgent(installed: true, row: available))
    flow.goForward()
    flow.goForward()
    return flow
}

/// Records what the window did, answering from fixed results.
@MainActor
private final class Recorder {
    var log: [String] = []
    var running: Set<TerminalHost> = []
    var denies: Set<TerminalHost> = []
    var failures: [AgentSource: String] = [:]
    var openPrompts = 0
    var mostOpenPrompts = 0
    var whilePrompting: () -> Void = {}

    func model(found: Set<TerminalHost>) -> OnboardingModel {
        let model = OnboardingModel(found: found, actions: OnboardingActions(
            answer: { self.log.append("answer") },
            isRunning: { self.running.contains($0) },
            configure: { agent in
                self.log.append("configure \(agent.rawValue)")
                return self.failures[agent]
            },
            setTerminal: { host, on in
                self.log.append("\(host.rawValue) \(on ? "on" : "off")")
                guard on, host.needsAutomationAccess, self.running.contains(host) else { return .applied }
                self.openPrompts += 1
                self.mostOpenPrompts = max(self.mostOpenPrompts, self.openPrompts)
                await Task.yield()
                self.whilePrompting()
                self.openPrompts -= 1
                return self.denies.contains(host) ? .denied : .applied
            },
            setLaunchAtLogin: { self.log.append("login \($0)") },
            openSettings: { self.log.append("settings") }))
        model.detected(.codex, OnboardingAgent(installed: true, row: available, changes: codexChanges))
        model.detected(.claude, OnboardingAgent(installed: true, row: available))
        return model
    }
}

// MARK: - Who sees it

@Test func onlyAFirstInteractiveLaunchWithNoSetupShowsOnboarding() {
    #expect(launch())
    #expect(!launch { $0.interactive = false })
    #expect(!launch { $0.opensAtLogin = true })
    #expect(!launch { $0.answered = true })
    #expect(!launch { $0.agentSetUp = true })
    #expect(!launch { $0.watchesEvents = true })
    #expect(!launch { $0.storedSwitches = [.ghostty: false] })
    #expect(!launch { $0.storedSwitches = [.tmux: true] })
    #expect(!launch { $0.storedSwitches = [.herdr: true] })
    // Herdly writes herdr's off by itself on any launch.
    #expect(launch { $0.storedSwitches = [.herdr: false] })
}

@Test func theLaunchIsReadFromInstallRecordsAndStoredChoices() throws {
    let support = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-onboarding-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: support) }
    func shows(_ stored: [String: Any] = [:]) -> Bool {
        OnboardingLaunch.read(interactive: true, opensAtLogin: false, eventsPath: "", support: support,
                              stored: { stored[$0] }).showsOnboarding
    }
    #expect(shows())
    #expect(!FileManager.default.fileExists(atPath: support.path))
    // The former Ghostty offer's own key, and its stored switch.
    #expect(!shows(["ghosttyFirstRunOffered": true]))
    #expect(!shows(["ghosttyControlsEnabled": false]))

    let claude = ClaudeSetupDetection.setupRoots(configDirectory: support.appendingPathComponent("any"), applicationSupport: support)
    try FileManager.default.createDirectory(at: claude.helperDirectory, withIntermediateDirectories: true)
    #expect(shows())
    try Data("{}".utf8).write(to: claude.stateURL)
    #expect(!shows())
    try FileManager.default.removeItem(at: claude.stateURL)
    let codex = CodexSetupRoots(configDirectory: support, helperDirectory: support, eventsDirectory: support)
    try Data("{}".utf8).write(to: codex.stateURL)
    #expect(!shows())
}

// MARK: - Starting positions

@Test func agentsStartOnOnlyWhenSetupCanRun() {
    var flow = OnboardingFlow(found: [])
    flow.goForward()
    #expect(flow.status(.codex) == "Checking")
    #expect(!flow.isOn(.codex) && !flow.canChange(.codex) && !flow.primaryEnabled)

    flow.detected(.codex, OnboardingAgent(installed: false, row: missingRow))
    flow.detected(.claude, OnboardingAgent(installed: true, row: available))
    #expect(flow.status(.codex) == "Not installed")
    #expect(!flow.isOn(.codex) && !flow.canChange(.codex))
    #expect(flow.problems(.codex).isEmpty)
    #expect(flow.status(.claude) == nil)
    #expect(flow.isOn(.claude) && flow.canChange(.claude) && flow.primaryEnabled)
    flow.set(.codex, on: true)
    #expect(!flow.isOn(.codex))
}

@Test func anAgentThatCantBeSetUpShowsSettingsReason() {
    let old = CodexCapabilities(cli: false, desktop: false, ghostty: false, supported: false, cliVersion: "0.1.0", cliInstalled: true)
    let row = AgentSettingsRow.codex(old, status: .unsupported("Codex CLI is too old."), statusText: "Codex CLI is too old.",
                                     installed: false, planReady: false, restartAfterUpdate: false)
    var flow = OnboardingFlow(found: [])
    flow.detected(.codex, OnboardingAgent(installed: true, row: row))
    #expect(!flow.isOn(.codex) && !flow.canChange(.codex))
    #expect(flow.status(.codex) == nil)
    #expect(flow.problems(.codex).count == row.lines.count && !row.lines.isEmpty)
    #expect(flow.problems(.codex).contains { $0.contains("Update to \(CodexSetupRequirements.minimumCLIVersion) or later") })
}

@Test func foundTerminalsStartOnAndTheOthersCanStillBeTurnedOn() {
    var flow = OnboardingFlow(found: [.ghostty, .tmux])
    #expect(OnboardingFlow.terminalOrder.map(\.displayName) == ["Ghostty", "Terminal.app", "iTerm2", "WezTerm", "Rex", "Herdr app"])
    #expect(OnboardingFlow.multiplexerOrder.map(\.displayName) == ["tmux", "Zellij", "herdr"])
    #expect(Set(OnboardingFlow.terminalOrder + OnboardingFlow.multiplexerOrder) == Set(TerminalHost.allCases))
    for host in TerminalHost.allCases {
        #expect(flow.isOn(host) == [.ghostty, .tmux].contains(host))
        #expect(flow.status(host) == (flow.isOn(host) ? nil : "Not found"))
        #expect(flow.problem(host) == nil)
    }
    flow.set(.wezTerm, on: true)
    #expect(flow.isOn(.wezTerm) && flow.status(.wezTerm) == nil)
    #expect(flow.problem(.wezTerm)?.message == "Herdly can't find WezTerm.")
}

@Test func terminalsAreFoundByAppOrByFileAlone() {
    let found = OnboardingTerminals.found { host in
        OnboardingTerminals.isFound(host, appInstalled: { $0 == "com.apple.Terminal" }, binary: { $0 == .zellij ? "/x/zellij" : nil })
    }
    #expect(found == [.terminalApp, .zellij])
}

// MARK: - Before Connect

@MainActor
@Test func nothingIsWrittenOrAskedBeforeConnect() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-onboarding-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let settings = home.appendingPathComponent(".claude/settings.json")
    // An empty session registry, so detection has no reason to run the installed `claude`.
    try FileManager.default.createDirectory(at: settings.deletingLastPathComponent().appendingPathComponent("sessions"),
                                            withIntermediateDirectories: true)
    try Data(#"{"model":"opus"}"#.utf8).write(to: settings)
    let before = try FileManager.default.subpathsOfDirectory(atPath: home.path).sorted()

    // The detection the Agents step shows, against a temporary home.
    let claude = ClaudeSetupModel(home: home, bundledHelper: home.appendingPathComponent("helper"), validateHelper: { _ in true },
                                  detectCapabilities: { ClaudeCapabilities(installed: true, supported: true, version: "2.1.300") })
    await claude.startRefresh().value

    let recorder = Recorder()
    recorder.running = Set(TerminalHost.allCases)
    let model = recorder.model(found: Set(TerminalHost.allCases))
    model.primary()
    model.showChanges()
    #expect(model.flow.step == .changes)
    model.secondary()
    model.primary()
    model.binding(AgentSource.claude).wrappedValue = false
    model.primary()
    #expect(model.flow.step == .terminals)
    model.binding(TerminalHost.rex).wrappedValue = false
    model.binding(TerminalHost.rex).wrappedValue = true
    model.secondary()
    model.primary()
    #expect(model.flow.step == .terminals)
    #expect(recorder.log.isEmpty)
    var flow = model.flow
    #expect(next(&flow, running: true) == nil)

    #expect(try FileManager.default.subpathsOfDirectory(atPath: home.path).sorted() == before)
    #expect(try Data(contentsOf: settings) == Data(#"{"model":"opus"}"#.utf8))
}

@MainActor
@Test func setUpLaterAndClosingOnlyRememberTheAnswer() {
    let later = Recorder()
    let model = later.model(found: [.ghostty])
    var closed = 0
    model.close = { closed += 1; model.didClose() }
    #expect(model.flow.secondaryTitle == "Set Up Later")
    model.secondary()
    #expect(closed == 1)
    #expect(later.log == ["answer"])

    let button = Recorder()
    let other = button.model(found: [.ghostty])
    other.primary()
    other.didClose()
    other.didClose()
    #expect(button.log == ["answer"])
}

// MARK: - Connect

@MainActor
@Test func connectSetsUpAgentsThenAsksOneRunningAppAtATime() async {
    let recorder = Recorder()
    recorder.running = [.iTerm2, .ghostty, .tmux]
    let model = recorder.model(found: [.ghostty, .terminalApp, .iTerm2, .tmux])
    recorder.whilePrompting = {
        #expect(!model.flow.primaryEnabled && !model.flow.secondaryEnabled)
        #expect(model.flow.step == .terminals && model.flow.primaryTitle == "Connect")
    }
    model.primary()
    model.primary()
    #expect(model.flow.primaryTitle == "Connect")
    await model.primary()?.value
    // Terminal.app isn't running, so it is switched on only after every prompt is answered.
    #expect(recorder.log == ["answer", "configure codex", "configure claude", "ghostty on", "iTerm2 on", "terminalApp on", "tmux on"])
    #expect(recorder.mostOpenPrompts == 1)
    #expect(model.flow.step == .ready)
    #expect(model.flow.connected == [.codex, .claude])
}

@MainActor
@Test func agentsAndTerminalsSwitchedOffAreLeftAlone() async {
    let recorder = Recorder()
    let model = recorder.model(found: [.ghostty, .zellij])
    model.binding(AgentSource.codex).wrappedValue = false
    model.binding(TerminalHost.ghostty).wrappedValue = false
    model.primary()
    model.primary()
    await model.primary()?.value
    #expect(recorder.log == ["answer", "configure claude", "zellij on"])
    #expect(!model.flow.isConnected(.codex))
    // Open at login changes only when the user turns it on.
    #expect(!model.ready.launchAtLogin.isOn)
}

@MainActor
@Test func aDenialTurnsTheTerminalOffAndContinueStillWorks() async {
    let recorder = Recorder()
    recorder.running = [.ghostty, .terminalApp]
    recorder.denies = [.terminalApp]
    let model = recorder.model(found: [.ghostty, .terminalApp])
    model.primary()
    model.primary()
    await model.primary()?.value
    #expect(model.flow.step == .terminals)
    #expect(model.flow.isOn(.ghostty) && !model.flow.isOn(.terminalApp))
    #expect(model.flow.problem(.terminalApp)?.message == "Herdly isn't allowed to control Terminal.app.")
    #expect(model.flow.primaryTitle == "Continue" && model.flow.primaryEnabled && model.flow.secondaryEnabled)

    // Turning it back on asks again, for that terminal alone.
    recorder.log = []
    recorder.denies = []
    var retry = model.flow
    retry.set(.terminalApp, on: true)
    #expect(retry.problem(.terminalApp) == nil && retry.primaryTitle == "Connect")
    #expect(begin(&retry, applied: [.ghostty]))
    #expect(next(&retry, running: true) == .setTerminal(.terminalApp, on: true))

    model.primary()
    #expect(model.flow.step == .ready)
    #expect(recorder.log.isEmpty)
}

@MainActor
@Test func aFailedSetupShowsItsMessageOnAgentsAndIsNeverConnected() async {
    let recorder = Recorder()
    recorder.failures = [.codex: "The bundled Herdly helper failed its self-test. Reinstall Herdly and try again."]
    let model = recorder.model(found: [.tmux])
    model.primary()
    model.primary()
    await model.primary()?.value
    #expect(recorder.log == ["answer", "configure codex", "configure claude", "tmux on"])
    #expect(model.flow.step == .agents)
    #expect(model.flow.problems(.codex) == ["The bundled Herdly helper failed its self-test. Reinstall Herdly and try again."])
    #expect(!model.flow.isConnected(.codex) && model.flow.connected == [.claude])
    // Even an install record left behind doesn't make it connected.
    model.detected(.codex, OnboardingAgent(installed: true, row: AgentSettingsRow(badge: .needsAttention, hooksInstalled: true,
                                                                                  setupCanRun: false, lines: [])))
    #expect(!model.flow.isConnected(.codex) && !model.flow.isOn(.codex))
    model.detected(.codex, OnboardingAgent(installed: true, row: available))

    // Connect tries only the failed agent again.
    model.primary()
    #expect(model.flow.primaryTitle == "Connect")
    recorder.log = []
    recorder.failures = [:]
    var retry = model.flow
    #expect(begin(&retry, applied: [.tmux]))
    #expect(next(&retry, running: false) == .configure(.codex))
    retry.configured(.codex, failure: nil)
    #expect(next(&retry, running: false) == nil)
    #expect(retry.step == .start && retry.connectedAgents == [.codex, .claude])

    // Switching it off instead goes on to Ready.
    model.binding(AgentSource.codex).wrappedValue = false
    #expect(model.flow.problems(.codex).isEmpty && model.flow.primaryTitle == "Continue")
    model.primary()
    #expect(model.flow.step == .ready && recorder.log.isEmpty)
}

@MainActor
@Test func closingDuringAPromptAsksForNothingMore() async {
    let recorder = Recorder()
    recorder.running = [.ghostty, .iTerm2]
    let model = recorder.model(found: [.ghostty, .iTerm2, .tmux])
    recorder.whilePrompting = { model.didClose() }
    model.primary()
    model.primary()
    await model.primary()?.value
    #expect(recorder.log == ["answer", "configure codex", "configure claude", "ghostty on", "answer"])
}

@Test func aSwitchMovedWhileConnectingNeedsAnotherConnect() {
    var flow = flowAtTerminals(found: [.ghostty])
    #expect(begin(&flow, applied: []))
    #expect(next(&flow, running: true) == .configure(.codex))
    flow.configured(.codex, failure: nil)
    #expect(next(&flow, running: true) == .configure(.claude))
    flow.configured(.claude, failure: nil)
    #expect(next(&flow, running: true) == .setTerminal(.ghostty, on: true))
    flow.set(.ghostty, on: false)
    flow.terminalSet(.ghostty, on: true, .applied)
    #expect(next(&flow, running: true) == nil)
    #expect(flow.step == .terminals && flow.primaryTitle == "Connect")
}

@Test func aDoubtfulSetupResultIsAFailure() {
    #expect(OnboardingSetup.failure(installed: true, working: true, message: "", statusText: "s") == nil)
    #expect(OnboardingSetup.failure(installed: true, working: true, message: "m", statusText: "s") == "m")
    #expect(OnboardingSetup.failure(installed: false, working: true, message: "", statusText: "s") == "s")
    #expect(OnboardingSetup.failure(installed: true, working: false, message: "", statusText: "s") == "s")
}

// MARK: - Real setup in a temporary home

@MainActor
@Test(arguments: [true, false])
func claudeSetupFromOnboardingReportsWhatHappened(helperWorks: Bool) async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-onboarding-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let settings = home.appendingPathComponent(".claude/settings.json")
    try FileManager.default.createDirectory(at: settings.deletingLastPathComponent().appendingPathComponent("sessions"),
                                            withIntermediateDirectories: true)
    try Data(#"{"model":"opus"}"#.utf8).write(to: settings)
    let helper = home.appendingPathComponent("helper")
    try Data("helper".utf8).write(to: helper)
    let root = home.appendingPathComponent(".claude", isDirectory: true)
    let support = home.appendingPathComponent("Library/Application Support/Herdly", isDirectory: true)
    let claude = ClaudeSetupModel(home: home, bundledHelper: helper, validateHelper: { _ in helperWorks },
                                  detectCapabilities: { ClaudeCapabilities(installed: true, supported: true, version: "2.1.300") })
    await claude.startRefresh().value
    let record = ClaudeSetupDetection.setupRoots(configDirectory: root, applicationSupport: support).stateURL
    let failure = await claude.configureDefaultRoot()
    #expect((failure == nil) == helperWorks, "\(failure ?? "nil")")
    #expect(FileManager.default.fileExists(atPath: record.path) == helperWorks)
    if !helperWorks {
        #expect(failure == "The bundled Herdly helper is unavailable or failed its self-test. Reinstall Herdly and try again.")
        #expect(try Data(contentsOf: settings) == Data(#"{"model":"opus"}"#.utf8))
    }
}

@Test func whatChangesListsEachFileAndWhatIsAdded() throws {
    let root = URL(fileURLWithPath: "/tmp/herdly-onboarding-none")
    let capabilities = CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true, cliVersion: "0.150.0", cliInstalled: true)
    func codex(_ config: String) -> [OnboardingFileChange] {
        let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: config, hooks: Data("{}".utf8),
                                          helperPath: root.appendingPathComponent("helper"), eventsPath: root.appendingPathComponent("events"),
                                          hooksPath: root.appendingPathComponent("hooks.json"))
        return OnboardingFileChange.codex(plan, hooksPath: "~/.codex/hooks.json", configPath: "~/.codex/config.toml")
    }
    #expect(codex("") == [OnboardingFileChange(path: "~/.codex/hooks.json", adds: "Hooks"),
                          OnboardingFileChange(path: "~/.codex/config.toml", adds: "Hooks on, hook trust, tab title")])
    #expect(codex("[features]\nhooks = true\n").last?.adds == "Hook trust, tab title")

    func claude(titleRequired: Bool) -> [OnboardingFileChange] {
        let plan = ClaudeSetupPlanner.plan(capabilities: ClaudeCapabilities(installed: true, supported: true, version: "2.1.300"),
                                           settings: Data("{}".utf8), helperPath: root.appendingPathComponent("helper"),
                                           eventsPath: root.appendingPathComponent("events"), sourceScope: root,
                                           policy: ClaudeSetupPolicy(titleSettingRequired: titleRequired), usageEnabled: true,
                                           settingsExisted: true, installRecordPresent: false)
        return OnboardingFileChange.claude(plan, settingsPath: "~/.claude/settings.json")
    }
    #expect(claude(titleRequired: false) == [OnboardingFileChange(path: "~/.claude/settings.json", adds: "Hooks, usage status line")])
    #expect(claude(titleRequired: true).first?.adds == "Hooks, usage status line, tab title")
}
