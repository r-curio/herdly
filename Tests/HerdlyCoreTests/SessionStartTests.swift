import Darwin
import Foundation
import Testing
@testable import HerdlyCore
@testable import HerdlyApp

// Onboarding's start step (#518). Launches, events, tabs and the clock are injected and files live in
// temporary folders: no terminal, agent, desktop app or real Herdly folder is touched.

private let both = SessionStartOptions(terminals: [.terminalApp, .herdrApp],
                                       executables: [.codex: "/bin/codex", .claude: "/bin/claude"],
                                       desktopApps: [.codex, .claude])
private let awkward = #"it's a "test"; $HOME `id` & (x) \ é + %20 #?="#
private let installation = "6B0F5C0E-0B43-4C53-9B4E-0E4B0B2C9A11"

private func flow(_ options: SessionStartOptions = both, agents: [AgentSource] = [.codex, .claude],
                  folders: [String] = ["/code/app"]) -> SessionStartFlow {
    SessionStartFlow(agents: agents, options: options, folders: folders)
}

private func temporaryFolder() throws -> URL {
    // The real path, as `pwd -P` prints it; Foundation drops its "/private".
    let temporary = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
    defer { free(temporary) }
    let url = URL(fileURLWithPath: String(cString: temporary), isDirectory: true)
        .appendingPathComponent("herdly start " + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return url
}

private func event(_ agent: AgentSource, session: UUID, at time: Double, installation id: String = installation,
                   name: String = "SessionStart") -> SessionStartEvent {
    SessionStartEvent(source: agent, installation: id, session: session.uuidString.lowercased(), name: name, capturedAt: time)
}

private func attempt(_ agent: AgentSource, id: UUID = UUID(), at time: Double = 100) -> SessionStartAttempt {
    SessionStartAttempt(id: id, agent: agent, place: .terminal(.terminalApp), folder: "/code/app", clickedAt: time)
}

private func check(_ attempt: SessionStartAttempt, _ events: [SessionStartEvent], title: SessionStartTitle = .none) -> SessionStartProof {
    SessionStartProof.check(attempt, installation: installation, events: events) { title }
}

// MARK: - What is offered

@Test func theButtonCountsTheAgentsThatAreOn() {
    var start = flow()
    #expect(start.primaryTitle == "Start 2 Sessions" && start.primaryEnabled && start.showsSkip)
    start.set(.codex, on: false)
    #expect(start.primaryTitle == "Start Session" && start.primaryEnabled)
    #expect(start.offered == [.codex, .claude])
    start.set(.claude, on: false)
    #expect(start.primaryTitle == "Start Session" && !start.primaryEnabled)

    var apps = flow(SessionStartOptions(desktopApps: [.codex, .claude]))
    #expect(apps.primaryTitle == "Open 2 Apps")
    apps.set(.codex, on: false)
    #expect(apps.primaryTitle == "Open App")
}

@Test func onlyProvenTerminalsThatAreOnAreOffered() {
    #expect(flow().places == [.terminal(.terminalApp), .terminal(.herdrApp)])
    var options = both
    options.terminals = [.herdrApp, .ghostty, .iTerm2, .tmux]
    #expect(flow(options).places == [.terminal(.herdrApp)])
    // Desktop apps only without a usable terminal.
    options.terminals = [.ghostty]
    #expect(flow(options).places == [.desktopApps])
    options.terminals = [.terminalApp]
    options.executables = [:]
    #expect(flow(options).places == [.desktopApps])
    options.desktopApps = []
    #expect(flow(options).places.isEmpty)
}

@Test func onlyAgentsThePlaceCanStartAreOffered() {
    #expect(flow(agents: [.claude]).offered == [.claude])
    var options = both
    options.executables[.codex] = nil
    #expect(flow(options).offered == [.claude])
    options.terminals = []
    options.desktopApps = [.codex]
    let apps = flow(options)
    #expect(apps.offered == [.codex] && apps.primaryTitle == "Open App")
    #expect(apps.note == "Press Return in the app to send the first message.")
}

@Test func recentFoldersComeNewestFirstOnceAndStillExist() {
    let known = [SessionStartFolder(path: "/a", usedAt: 1), SessionStartFolder(path: "/gone", usedAt: 9),
                 SessionStartFolder(path: "/b/", usedAt: 5), SessionStartFolder(path: "/a", usedAt: 7),
                 SessionStartFolder(path: "relative", usedAt: 8)]
    #expect(SessionStartFolder.recent(known) { $0 != "/gone" } == ["/a", "/b"])
    let many = (0..<20).map { SessionStartFolder(path: "/p\($0)", usedAt: Double($0)) }
    #expect(SessionStartFolder.recent(many) { _ in true }.count == SessionStartFolder.limit)
}

@Test func withoutAKnownFolderTheUserMustChooseOne() {
    var start = flow(folders: [])
    #expect(start.folder == nil && !start.primaryEnabled)
    #expect(start.start(at: 0).isEmpty)
    start.choose(folder: "/mine")
    #expect(start.primaryEnabled)
    // A session found later never changes the folder under the user's click.
    start.offer(["/found"])
    #expect(start.folder == "/mine" && start.folders == ["/found", "/mine"])

    // Claude's link carries no folder, so it needs none.
    var claude = flow(SessionStartOptions(desktopApps: [.claude]), folders: [])
    #expect(claude.primaryEnabled && !claude.usesFolder)
    #expect(claude.start(at: 0).map(\.folder) == [nil])
}

// MARK: - Commands and links

@Test func commandsCarryNoPermissionFlags() {
    let id = UUID()
    #expect(SessionStart.arguments(.codex, executable: "/x/codex", session: id) == ["/x/codex", SessionStart.prompt])
    #expect(SessionStart.arguments(.claude, executable: "/x/claude", session: id)
            == ["/x/claude", "--session-id", id.uuidString.lowercased(), SessionStart.prompt])
}

@Test func desktopLinksCarryThePromptAndOnlyCodexsFolder() throws {
    let codex = try #require(SessionStart.desktopLink(.codex, folder: "/tmp/" + awkward))
    let items = try #require(URLComponents(url: codex, resolvingAgainstBaseURL: false)?.queryItems)
    #expect(codex.scheme == "codex" && codex.host == "new")
    #expect(items == [URLQueryItem(name: "prompt", value: SessionStart.prompt), URLQueryItem(name: "path", value: "/tmp/" + awkward)])
    #expect(codex.query(percentEncoded: true)?.contains("+") == false)
    #expect(SessionStart.desktopLink(.codex, folder: nil) == nil)

    let claude = try #require(SessionStart.desktopLink(.claude, folder: "/tmp/x"))
    #expect(claude.absoluteString.hasPrefix("claude://code/new?q="))
    #expect(!claude.absoluteString.contains("folder") && !claude.absoluteString.contains("tmp"))
}

// MARK: - Proof

@Test func claudeIsProvenOnlyByItsChosenSession() {
    let start = attempt(.claude)
    #expect(check(start, [event(.claude, session: start.id, at: 101)]) == .started)
    #expect(check(start, [event(.claude, session: start.id, at: 101, name: "UserPromptSubmit")]) == .started)
}

@Test func anEventFromAnotherSessionNeverMarksAStart() {
    let claude = attempt(.claude), codex = attempt(.codex), own = UUID(), other = UUID()
    let ownTitle = SessionStartTitle.title(HerdrCodexBindingRules.title(forSession: own.uuidString)!)
    // Another session, another agent, another installation, an earlier time, and an end.
    let notClaude = [event(.claude, session: other, at: 101), event(.codex, session: claude.id, at: 101),
                     event(.claude, session: claude.id, at: 101, installation: UUID().uuidString),
                     event(.claude, session: claude.id, at: 99), event(.claude, session: claude.id, at: 101, name: "SessionEnd")]
    for event in notClaude { #expect(check(claude, [event], title: ownTitle) == .none) }
    #expect(check(claude, notClaude, title: ownTitle) == .none)

    let notCodex = [event(.codex, session: other, at: 101), event(.claude, session: own, at: 101),
                    event(.codex, session: own, at: 101, installation: UUID().uuidString),
                    event(.codex, session: own, at: 99), event(.codex, session: own, at: 101, name: "SessionEnd")]
    for event in notCodex { #expect(check(codex, [event], title: ownTitle) == .none) }
    #expect(check(codex, notCodex, title: ownTitle) == .none)

    let real = event(.codex, session: own, at: 101)
    #expect(check(codex, [real], title: ownTitle) == .started)
    // Its own event still needs its own tab.
    #expect(check(codex, [real], title: .none) == .none)
    #expect(check(codex, [real], title: .title("codex")) == .none)
    #expect(check(codex, [real], title: .unreadable) == .untied)
    #expect(SessionStartProof.check(codex, installation: nil, events: [real]) { ownTitle } == .none)
}

@Test func theStartedTabIsFoundByItsTTYAlone() {
    let tabs = TerminalHostInventory.tabs([TerminalTab(tabID: "1", tty: "/dev/ttys001", title: "other", paneCount: 1),
                                           TerminalTab(tabID: "2", tty: "/dev/ttys002", title: "mine", paneCount: 1)])
    #expect(SessionStarter.title(on: "/dev/ttys002", in: tabs) == .title("mine"))
    #expect(SessionStarter.title(on: "/dev/ttys003", in: tabs) == .none)
    #expect(SessionStarter.title(on: nil, in: tabs) == .none)
    #expect(SessionStarter.title(on: "/dev/ttys002", in: .unreadable) == .unreadable)
    let twice = TerminalHostInventory.tabs([TerminalTab(tabID: "1", tty: "/dev/ttys002", title: "a", paneCount: 1),
                                            TerminalTab(tabID: "2", tty: "/dev/ttys002", title: "b", paneCount: 1)])
    #expect(SessionStarter.title(on: "/dev/ttys002", in: twice) == .none)
}

@Test func malformedRecordsProveNothing() {
    func record(_ change: (inout [String: Any]) -> Void) -> SessionStartEvent? {
        var object: [String: Any] = ["source": ClaudeSetupRequirements.helperSource, "hook_event_name": "SessionStart",
                                     "session_id": "s", "installation_id": "i", "captured_at": 5.0]
        change(&object)
        return SessionStartEvent(record: try! JSONSerialization.data(withJSONObject: object))
    }
    #expect(record { _ in }?.source == .claude)
    #expect(record { $0["source"] = "someone-else" } == nil)
    #expect(record { $0["captured_at"] = "5" } == nil)
    #expect(record { $0["session_id"] = nil } == nil)
    #expect(record { $0["extra"] = String(repeating: "x", count: SessionStartEvent.maximumRecord) } == nil)
    #expect(SessionStartEvent(record: Data("{".utf8)) == nil)
}

// MARK: - Rows

@Test func aRowWaitsThirtySecondsAndALateEventStillStartsIt() {
    var start = flow()
    let attempts = start.start(at: 100)
    #expect(attempts.map(\.agent) == [.codex, .claude] && !start.primaryEnabled && start.showsSkip)
    #expect(start.primaryTitle == "Start 2 Sessions")
    for attempt in attempts { start.launched(attempt, true) }
    start.observed([attempts[1].id: .started], at: 129.9)
    #expect(start.row(.codex) == .starting && start.row(.claude) == .started)
    start.observed([:], at: 130)
    #expect(start.row(.codex) == .didNotStart && start.row(.claude) == .started)
    #expect(start.primaryTitle == "Continue" && start.primaryEnabled && !start.showsSkip && !start.finished)
    #expect(start.note == "Check the new window first. The agent may be waiting for an answer there.")
    start.observed([attempts[0].id: .started], at: 500)
    #expect(start.row(.codex) == .started && start.finished)
}

@Test func tryAgainStartsThatAgentAloneAndTheEarlierStartStillCounts() throws {
    var start = flow()
    let first = start.start(at: 100)
    start.launched(first[0], false)
    #expect(start.row(.codex) == .didNotStart && start.row(.claude) == .starting)
    // No window opened, so there is none to check.
    #expect(start.note == nil)
    start.observed([first[1].id: .started], at: 101)
    let refused = start.tryAgain(.claude, at: 102)
    #expect(refused == nil)
    start.choose(.terminal(.herdrApp))
    let retry = start.tryAgain(.codex, at: 200)
    let second = try #require(retry)
    #expect(second.agent == .codex && second.place == .terminal(.herdrApp) && second.id != first[0].id)
    #expect(start.row(.codex) == .starting && start.row(.claude) == .started)
    #expect(start.watched.map(\.id) == [first[0].id, second.id])
    // The second start has its own 30 seconds.
    start.observed([:], at: 229)
    #expect(start.row(.codex) == .starting)
    start.observed([first[0].id: .started], at: 229)
    #expect(start.row(.codex) == .started && start.watched.isEmpty)
    // A late answer about the launch changes nothing.
    start.launched(second, false)
    #expect(start.row(.codex) == .started)
}

@Test func codexWithoutReadableTabsIsNeverCalledStarted() {
    var start = flow(agents: [.codex])
    let first = start.start(at: 100)[0]
    start.launched(first, true)
    start.observed([first.id: .untied], at: 110)
    #expect(start.row(.codex) == .starting)
    start.observed([first.id: .untied], at: 130)
    #expect(start.row(.codex) == .unconfirmed && !start.finished && start.primaryTitle == "Continue")
    #expect(start.problem(.codex) == "Herdly can't read Terminal.app's tabs, so it can't confirm this session.")
    #expect(start.needsAutomation(.codex))
    start.observed([first.id: .started], at: 140)
    #expect(start.row(.codex) == .started && start.problem(.codex) == nil)
}

@Test func anOpenedAppIsNeverCalledStarted() {
    var start = flow(SessionStartOptions(desktopApps: [.codex, .claude]))
    let attempts = start.start(at: 100)
    start.launched(attempts[0], true)
    start.launched(attempts[1], false)
    start.observed(Dictionary(uniqueKeysWithValues: attempts.map { ($0.id, .started) }), at: 500)
    #expect(start.row(.codex) == .opened && start.row(.claude) == .didNotOpen)
    #expect(start.primaryTitle == "Continue" && !start.finished)
}

// MARK: - The window

@MainActor
private final class StartRecorder {
    var launched: [SessionStartAttempt] = []
    var refuses: Set<AgentSource> = []
    var options = both
    var proofs: [UUID: SessionStartProof] = [:]
    var now = 100.0
    var notchOpened = 0
    var whileLaunching: () -> Void = {}

    /// A window at the start step, with both agents connected.
    func model() async -> OnboardingModel {
        let row = AgentSettingsRow(badge: .off, hooksInstalled: false, setupCanRun: true, lines: [])
        let model = OnboardingModel(found: [], actions: OnboardingActions(start: SessionStartActions(
            options: { self.options },
            folders: { ["/code/app"] },
            launch: { attempt, _ in
                self.launched.append(attempt)
                self.whileLaunching()
                return !self.refuses.contains(attempt.agent)
            },
            proofs: { _ in self.proofs },
            showNotch: { self.notchOpened += 1 },
            now: { self.now },
            // The tests look at the events themselves.
            pause: { try? await Task.sleep(for: .seconds(3600)) })))
        for agent in OnboardingFlow.agentOrder { model.detected(agent, OnboardingAgent(installed: true, row: row)) }
        model.primary()
        model.primary()
        await model.primary()?.value
        return model
    }
}

@MainActor
@Test func nothingStartsUntilTheClickAndAllStartedLeadsToReady() async {
    let recorder = StartRecorder()
    let model = await recorder.model()
    #expect(model.flow.step == .start && recorder.launched.isEmpty)
    await model.checkStarts()
    #expect(recorder.launched.isEmpty)
    await model.primary()?.value
    #expect(recorder.launched.map(\.agent) == [.codex, .claude])
    // A second click starts nothing more.
    #expect(model.primary() == nil)
    recorder.proofs = Dictionary(uniqueKeysWithValues: recorder.launched.map { ($0.id, .started) })
    await model.checkStarts()
    #expect(model.flow.step == .start && recorder.notchOpened == 0)
    await model.checkStarts()
    #expect(model.flow.step == .ready && recorder.notchOpened == 1 && model.startTask == nil)
}

@MainActor
@Test func oneAgentFailingLeavesTheOtherAlone() async {
    let recorder = StartRecorder()
    recorder.refuses = [.codex]
    let model = await recorder.model()
    await model.primary()?.value
    #expect(recorder.launched.map(\.agent) == [.codex, .claude])
    recorder.proofs = [recorder.launched[1].id: .started]
    await model.checkStarts()
    #expect(model.flow.start.row(.codex) == .didNotStart && model.flow.start.row(.claude) == .started)
    recorder.refuses = []
    await model.tryAgain(.codex)?.value
    #expect(recorder.launched.map(\.agent) == [.codex, .claude, .codex])
    #expect(model.flow.start.row(.codex) == .starting && model.flow.start.row(.claude) == .started)
    recorder.now = 200
    await model.checkStarts()
    #expect(model.flow.start.row(.codex) == .didNotStart)
    model.primary()
    #expect(model.flow.step == .ready)
}

@MainActor
@Test func skipStartsNothingAndGoesToReady() async {
    let recorder = StartRecorder()
    let model = await recorder.model()
    #expect(model.flow.secondaryTitle == "Skip")
    model.secondary()
    #expect(model.flow.step == .ready && recorder.launched.isEmpty && recorder.notchOpened == 1)
}

@MainActor
@Test(arguments: [true, false])
func leavingDuringAStartStartsNothingMore(closes: Bool) async {
    let recorder = StartRecorder()
    let model = await recorder.model()
    recorder.whileLaunching = { if closes { model.didClose() } else { model.secondary() } }
    await model.primary()?.value
    #expect(recorder.launched.map(\.agent) == [.codex])
    #expect(model.tryAgain(.codex) == nil && model.startTask == nil)
    #expect(recorder.notchOpened == (closes ? 0 : 1))
}

@MainActor
@Test func aTerminalTurnedOffSinceNeedsAnotherClick() async {
    let recorder = StartRecorder()
    let model = await recorder.model()
    recorder.options.terminals = [.herdrApp]
    #expect(model.primary() == nil && recorder.launched.isEmpty)
    #expect(model.flow.start.place == .terminal(.herdrApp))
    await model.primary()?.value
    #expect(recorder.launched.count == 2)
}

@MainActor
@Test func withNothingToStartTheStepIsPassedOver() async {
    let recorder = StartRecorder()
    recorder.options = SessionStartOptions()
    let model = await recorder.model()
    #expect(model.flow.step == .ready)
}

// MARK: - The notch on Ready

@Test func readyHoldsTheQueueForAWhileWithoutThePointer() {
    func mode(_ controller: inout NotchPresentationController, at now: Double, interacting: Bool = false) -> NotchPresentationMode {
        controller.update(interacting: interacting, now: now)
    }
    var notch = NotchPresentationController()
    notch.showQueue(now: 10, for: 10)
    #expect(mode(&notch, at: 10) == .queue && mode(&notch, at: 19.9) == .queue)
    #expect(mode(&notch, at: 20) == .collapsed)
    // The pointer takes over, and leaving folds it as usual.
    notch.showQueue(now: 30, for: 10)
    #expect(mode(&notch, at: 31, interacting: true) == .queue)
    #expect(mode(&notch, at: 32) == .collapsed)
    notch.showQueue(now: 40, for: 10)
    notch.collapse()
    #expect(mode(&notch, at: 41) == .collapsed)
}

// MARK: - The real launcher

/// The built helper, beside the test bundle.
private final class BundleMarker {}
private func helper() throws -> URL {
    let url = Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent().appendingPathComponent("HerdlyHook")
    try #require(FileManager.default.isExecutableFile(atPath: url.path), "HerdlyHook isn't built at \(url.path)")
    return url
}

private func run(_ arguments: [String]) throws -> (status: Int32, error: String) {
    let process = Process(), error = Pipe()
    process.executableURL = URL(fileURLWithPath: arguments[0])
    process.arguments = Array(arguments.dropFirst())
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = error
    try process.run()
    let data = error.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

/// A stand-in agent that writes its working folder and arguments beside itself, NUL-separated.
private func standIn(in root: URL) throws -> URL {
    let url = root.appendingPathComponent("stand in")
    try Data("#!/bin/sh\nprintf '%s\\0' \"$(/bin/pwd -P)\" \"$PWD\" \"$$\" \"$@\" > \"${0%/*}/seen\"\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    return url
}

@MainActor
@Test(arguments: [true, false])
func anAwkwardFolderReachesTheAgentAsData(throughTheScript: Bool) async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent(awkward, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let agent = try standIn(in: root), support = root.appendingPathComponent("Application Support", isDirectory: true)
    var opened: SessionStartFiles?
    let starter = SessionStarter(support: support, helper: try helper()) { host, files, given in
        #expect(host == .terminalApp && given == folder.path)
        opened = files
        return true
    }
    let start = SessionStartAttempt(id: UUID(), agent: .claude, place: .terminal(.terminalApp), folder: folder.path, clickedAt: 1)
    #expect(await starter.launch(start, executable: agent.path))
    let files = try #require(opened)

    // Private, and without quarantine, so Gatekeeper has nothing to ask about.
    func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }
    #expect(try mode(files.folder) == 0o700 && mode(SessionStartFiles.parent(in: support)) == 0o700)
    #expect(try mode(files.request) == 0o600 && mode(files.command) == 0o700)
    #expect(getxattr(files.command.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) == -1)
    #expect(try String(contentsOf: files.command, encoding: .utf8) == SessionStartFiles.script)

    let command = throughTheScript ? [files.command.path] : files.launcherArguments
    let result = try run(command)
    #expect(result.status == 0, "\(result.error)")
    let seen = try String(contentsOf: root.appendingPathComponent("seen"), encoding: .utf8).split(separator: "\0").map(String.init)
    let launch = try #require(files.launch())
    // The same process became the agent.
    #expect(seen == [folder.path, folder.path, String(launch.pid), "--session-id", start.id.uuidString.lowercased(), SessionStart.prompt])
    #expect(launch.processStart > 0)

    // Single use: only the launcher's note is left, then nothing.
    #expect(try FileManager.default.contentsOfDirectory(atPath: files.folder.path) == ["launched.json"])
    #expect(try run([try helper().path, SessionStartFiles.launcherArgument, files.folder.path]).status == 1)
    starter.finish()
    #expect(!FileManager.default.fileExists(atPath: files.folder.path))
}

@Test func theLauncherRefusesAFolderOthersCanWrite() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let request = SessionStartRequest(folder: root.path, arguments: [try standIn(in: root).path])
    let files = try #require(SessionStartFiles.prepare(request, id: UUID(), helper: try helper(), support: root))
    try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: files.folder.path)
    #expect(try run(files.launcherArguments).status == 1)
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("seen").path))
    #expect(SessionStartFiles.prepare(SessionStartRequest(folder: "relative", arguments: ["/bin/ls"]), id: UUID(),
                                      helper: try helper(), support: root) == nil)
    SessionStartFiles.removeAll(in: root)
    #expect(!FileManager.default.fileExists(atPath: SessionStartFiles.parent(in: root).path))
}

@MainActor
@Test func aMissingFolderOrProgramOpensNothing() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    var opened = 0
    let starter = SessionStarter(support: root, helper: try helper()) { _, _, _ in opened += 1; return false }
    func start(_ folder: String) -> SessionStartAttempt {
        SessionStartAttempt(id: UUID(), agent: .codex, place: .terminal(.herdrApp), folder: folder, clickedAt: 1)
    }
    #expect(await !starter.launch(start(root.path + "/gone"), executable: "/bin/ls"))
    #expect(await !starter.launch(start(root.path), executable: root.path + "/gone"))
    #expect(await !starter.launch(start(root.path), executable: nil))
    #expect(opened == 0)
    // A terminal that refuses leaves no files.
    #expect(await !starter.launch(start(root.path), executable: "/bin/ls"))
    #expect(opened == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: SessionStartFiles.parent(in: root).path).isEmpty)
}

/// From records on disk to the proof, for Codex: the launcher's tty, its tab's title, and the session's record.
@MainActor
@Test func codexIsTiedFromItsRecordsToTheStartedTab() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let events = root.appendingPathComponent("events", isDirectory: true), record = root.appendingPathComponent("install.json")
    try FileManager.default.createDirectory(at: events, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: ["installationID": installation]).write(to: record)
    var files: SessionStartFiles?
    let starter = SessionStarter(support: root, helper: try helper()) { _, start, _ in files = start; return true }
    let clicked = Date().timeIntervalSince1970
    let start = SessionStartAttempt(id: UUID(), agent: .codex, place: .terminal(.herdrApp), folder: root.path, clickedAt: clicked)
    #expect(await starter.launch(start, executable: "/bin/ls"))

    let own = UUID(), other = UUID()
    func write(_ session: UUID) throws {
        let object: [String: Any] = ["source": CodexSetupRequirements.helperSource, "hook_event_name": "SessionStart",
                                     "session_id": session.uuidString.lowercased(), "installation_id": installation,
                                     "captured_at": clicked + 1]
        try JSONSerialization.data(withJSONObject: object).write(to: events.appendingPathComponent(UUID().uuidString + ".json"))
    }
    let title = HerdrCodexBindingRules.title(forSession: own.uuidString)
    func proof(running: Bool = true) async -> SessionStartProof? {
        await starter.proofs([start], installations: [.codex: .init(events: events, record: record)], tabs: { host in
            host == .herdrApp ? .tabs([TerminalTab(tabID: "t1", tty: "/dev/ttys777", title: title, paneCount: 1)]) : .unreadable
        }, isRunning: { _ in running })[start.id]
    }
    try write(other)
    #expect(await proof() == SessionStartProof.none)
    try write(own)
    // The launcher hasn't run.
    #expect(await proof() == SessionStartProof.none)
    files?.record(SessionStartLaunch(pid: 1, processStart: 1, tty: "/dev/ttys777"))
    #expect(await proof(running: false) == SessionStartProof.none)
    #expect(await proof() == .started)
}
