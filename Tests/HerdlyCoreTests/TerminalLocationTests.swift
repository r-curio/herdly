import Darwin
import Foundation
import os
import Testing
@testable import HerdlyApp
@testable import HerdlyCore

// ADR 0028 (#517): a terminal the user chose, used only when the fixed locations have none.

/// A locator over a temporary folder, an in-memory store and counted probes. Nothing real is run or stored.
private final class LocatorLab: Sendable {
    struct State {
        var saved: [TerminalHost: Data] = [:]
        var fixed: [TerminalHost: String] = [:]
        var versionRuns: [String] = []
        var signatureChecks = 0
        var team: String? = "ABCDE12345"
        var reported: String? = "tmux 3.5a\n"
        var facts: [String: TerminalFileFacts] = [:]
        var duringVersion: (@Sendable () -> Void)?
    }

    let root: URL
    let state = OSAllocatedUnfairLock(uncheckedState: State())

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("locator-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        root = URL(fileURLWithPath: try #require(TerminalLocator.realPath(folder.path)))
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    func set(_ change: @Sendable (inout State) -> Void) { state.withLock { change(&$0) } }
    var versionRuns: [String] { state.withLock { $0.versionRuns } }
    var signatureChecks: Int { state.withLock { $0.signatureChecks } }
    var saved: [TerminalHost: Data] { state.withLock { $0.saved } }

    func locator() -> TerminalLocator {
        let state = state
        return TerminalLocator(
            store: .init(load: { host in state.withLock { $0.saved[host] } },
                         save: { host, data in state.withLock { $0.saved[host] = data } }),
            probes: .init(team: { _, _, _ in state.withLock { $0.signatureChecks += 1; return $0.team } },
                          version: { file, _ in
                              let (reported, during) = state.withLock { state -> (String?, (@Sendable () -> Void)?) in
                                  state.versionRuns.append(file)
                                  return (state.reported, state.duringVersion)
                              }
                              during?()
                              return reported
                          },
                          facts: { path in state.withLock { $0.facts[path] } ?? TerminalLocator.facts(path) }),
            fixed: { host in state.withLock { $0.fixed[host] } })
    }

    @discardableResult
    func file(_ path: String, bytes: [UInt8] = [0xCF, 0xFA, 0xED, 0xFE, 1, 2, 3], mode: Int = 0o755) throws -> String {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        try Data(bytes).write(to: url)
        try #require(chmod(url.path, mode_t(mode)) == 0)
        return url.path
    }

    func app(_ path: String, host: TerminalHost = .wezTerm) throws -> String {
        let rule = try #require(TerminalAppRule(host))
        try file("\(path)/\(rule.executable)")
        try file("\(path)/Contents/Info.plist", mode: 0o644)
        try file("\(path)/Contents/_CodeSignature/CodeResources", mode: 0o644)
        return root.appendingPathComponent(path).path
    }
}

// MARK: - Correct choices

@Test(arguments: [TerminalHost.wezTerm, .rex, .herdrApp])
func aChosenAppWithAValidSignatureIsUsedFromAnUnusualFolder(host: TerminalHost) throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let app = try lab.app("Odd Place/Renamed.app", host: host)
    #expect(lab.locator().location(host) == .missing)
    #expect(lab.locator().choose(host, path: app))
    // A new locator is a new launch: the choice is remembered.
    let next = lab.locator()
    #expect(next.location(host) == .chosen(path: app))
    #expect(next.executable(host) == "\(app)/\(try #require(TerminalAppRule(host)).executable)")
    #expect(lab.versionRuns.isEmpty)
}

@Test(arguments: [(TerminalHost.tmux, "tmux", "tmux 3.5a\n"), (.zellij, "zellij", "zellij 0.45.1\n"),
                  (.herdr, "herdr", "herdr 0.9.3\n")])
func aChosenFileIsAskedWhatItIsOnceAndThenUsedWithoutRunning(host: TerminalHost, name: String, reported: String) throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    lab.set { $0.reported = reported }
    let file = try lab.file("odd/bin/\(name)")
    #expect(lab.locator().choose(host, path: file))
    #expect(lab.versionRuns == [file])
    let next = lab.locator()
    for _ in 0..<3 { #expect(next.executable(host) == file) }
    #expect(next.location(host) == .chosen(path: file))
    #expect(lab.versionRuns == [file])
}

@Test func aPickedSymlinkIsStoredResolvedAndNeverFollowedAgain() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let file = try lab.file("Cellar/tmux/3.5a/bin/tmux")
    let link = lab.root.appendingPathComponent("tmux-link").path
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file)
    let locator = lab.locator()
    #expect(locator.choose(.tmux, path: link))
    #expect(locator.executable(.tmux) == file)
    // The stored path turning into a link is a change, even to identical contents.
    let other = try lab.file("elsewhere/tmux")
    try FileManager.default.removeItem(atPath: file)
    try FileManager.default.createSymbolicLink(atPath: file, withDestinationPath: other)
    #expect(locator.executable(.tmux) == nil)
}

// MARK: - Wrong choices

@Test func anAppWithTheRightNameAndNoValidSignatureIsRefused() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    lab.set { $0.team = nil }
    let locator = lab.locator()
    #expect(!locator.choose(.wezTerm, path: try lab.app("WezTerm.app")))
    #expect(lab.saved.isEmpty)
    #expect(locator.executable(.wezTerm) == nil)
    #expect(lab.versionRuns.isEmpty)
}

@Test func aFileThatReportsAnotherToolIsRefused() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let file = try lab.file("bin/tmux")
    for reported in ["zellij 0.45.1\n", "tmux\n", "", "usage: tmux 3.5\n", "tmux $(x)1\n"] {
        lab.set { $0.reported = reported }
        #expect(!lab.locator().choose(.tmux, path: file), "\(reported)")
    }
    lab.set { $0.reported = nil }
    #expect(!lab.locator().choose(.tmux, path: file))
    #expect(lab.saved.isEmpty)
}

@Test func anUnsafeFileIsRefusedBeforeItIsRun() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let locator = lab.locator()
    #expect(!locator.choose(.tmux, path: try lab.file("a/tmux", mode: 0o757)), "others can write")
    #expect(!locator.choose(.tmux, path: try lab.file("b/tmux", mode: 0o644)), "not executable")
    #expect(!locator.choose(.tmux, path: try lab.file("c/tmux", mode: 0o4755)), "setuid")
    #expect(!locator.choose(.tmux, path: try lab.file("d/tmux", bytes: Array("#!/bin/sh\necho tmux 3.5a\n".utf8))), "a script")
    #expect(!locator.choose(.tmux, path: try lab.file("e/tmux", bytes: [])), "empty")
    #expect(!locator.choose(.tmux, path: try lab.file("f/not-tmux")), "another name")
    let inOpenFolder = try lab.file("g/open/bin/tmux")
    try #require(chmod(lab.root.appendingPathComponent("g/open").path, 0o777) == 0)
    #expect(!locator.choose(.tmux, path: inOpenFolder), "others can write to a folder above it")
    let folder = lab.root.appendingPathComponent("h/tmux")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #expect(!locator.choose(.tmux, path: folder.path), "a folder")
    #expect(!locator.choose(.tmux, path: lab.root.appendingPathComponent("none/tmux").path), "missing")
    let foreign = try lab.file("i/tmux")
    let real = try #require(TerminalLocator.facts(foreign))
    let owner = getuid() + 1
    lab.set { $0.facts[foreign] = TerminalFileFacts(kind: .file, owner: owner, group: real.group, mode: real.mode, stamp: real.stamp) }
    #expect(!locator.choose(.tmux, path: foreign), "another owner")
    #expect(lab.versionRuns.isEmpty)
    #expect(lab.saved.isEmpty)
}

@Test func aFileSwappedWhileItReportsItsVersionIsRefused() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let file = try lab.file("bin/tmux")
    lab.set { $0.duringVersion = { try? Data([0xCF, 0xFA, 0xED, 0xFE, 9]).write(to: URL(fileURLWithPath: file)) } }
    #expect(!lab.locator().choose(.tmux, path: file))
    #expect(lab.saved.isEmpty)
}

@Test func aWrongPickKeepsTheEarlierChoice() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let file = try lab.file("bin/tmux")
    let locator = lab.locator()
    #expect(locator.choose(.tmux, path: file))
    #expect(!locator.choose(.tmux, path: try lab.file("other/tmux", mode: 0o777)))
    #expect(locator.executable(.tmux) == file)
}

// MARK: - Later changes

@Test func aChosenFileThatMovesOrIsReplacedIsNotFoundAndNothingRuns() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let file = try lab.file("bin/tmux")
    let locator = lab.locator()
    #expect(locator.choose(.tmux, path: file))
    let away = lab.root.appendingPathComponent("tmux").path
    try FileManager.default.moveItem(atPath: file, toPath: away)
    #expect(locator.executable(.tmux) == nil)
    #expect(locator.location(.tmux) == .missing)
    // The same file put back is the same choice.
    try FileManager.default.moveItem(atPath: away, toPath: file)
    #expect(locator.executable(.tmux) == file)
    // Another file of the same size and dates that would report the right name is never asked.
    let dates = try FileManager.default.attributesOfItem(atPath: file)[.modificationDate]
    try lab.file("bin/tmux", bytes: [0xCF, 0xFA, 0xED, 0xFE, 3, 2, 1])
    try FileManager.default.setAttributes([.modificationDate: try #require(dates)], ofItemAtPath: file)
    #expect(locator.executable(.tmux) == nil)
    #expect(lab.locator().location(.tmux) == .missing)
    #expect(lab.versionRuns == [file])
}

@Test func aChoiceThatLosesItsPermissionsIsNotFound() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let file = try lab.file("bin/tmux")
    let locator = lab.locator()
    #expect(locator.choose(.tmux, path: file))
    #expect(locator.executable(.tmux) == file)
    let folder = lab.root.appendingPathComponent("bin").path
    try #require(chmod(folder, 0o777) == 0)
    #expect(locator.executable(.tmux) == nil)
    try #require(chmod(folder, 0o755) == 0)
    #expect(locator.executable(.tmux) == file)
}

@Test func aChosenAppReplacedByAnotherSignerOrMovedIsNotFound() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let app = try lab.app("Odd/WezTerm.app")
    let locator = lab.locator()
    #expect(locator.choose(.wezTerm, path: app))
    // An update by the same team passes.
    try lab.file("Odd/WezTerm.app/Contents/MacOS/wezterm", bytes: [1])
    #expect(locator.executable(.wezTerm) != nil)
    for team in ["ZZZZZ99999", nil] {
        lab.set { $0.team = team }
        try lab.file("Odd/WezTerm.app/Contents/MacOS/wezterm", bytes: [2])
        #expect(locator.executable(.wezTerm) == nil)
        #expect(locator.location(.wezTerm) == .missing)
    }
    lab.set { $0.team = "ABCDE12345" }
    try FileManager.default.moveItem(atPath: app, toPath: lab.root.appendingPathComponent("WezTerm.app").path)
    #expect(locator.executable(.wezTerm) == nil)
}

@Test func theSignatureIsCheckedAgainOnlyWhenTheAppChanges() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let locator = lab.locator()
    #expect(locator.choose(.wezTerm, path: try lab.app("WezTerm.app")))
    for _ in 0..<20 { #expect(locator.executable(.wezTerm) != nil) }
    #expect(lab.signatureChecks == 1)
    try lab.file("WezTerm.app/Contents/Info.plist", bytes: [9], mode: 0o644)
    lab.set { $0.team = nil }
    // A failure is remembered too.
    for _ in 0..<5 { #expect(locator.executable(.wezTerm) == nil) }
    #expect(lab.signatureChecks == 2)
}

@Test func aFixedLocationWinsAndTheChoiceIsNotEvenChecked() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let chosen = try lab.app("WezTerm.app")
    #expect(lab.locator().choose(.wezTerm, path: chosen))
    let checks = lab.signatureChecks
    lab.set { $0.fixed[.wezTerm] = "/fixed/wezterm" }
    let locator = lab.locator()
    #expect(locator.executable(.wezTerm) == "/fixed/wezterm")
    #expect(locator.location(.wezTerm) == .fixed)
    #expect(lab.signatureChecks == checks)
    lab.set { $0.fixed = [:] }
    #expect(locator.location(.wezTerm) == .chosen(path: chosen))
}

@Test func herdrsClientPrefersItsFixedFoldersOverTheChoice() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    var configuration = HerdrClient.Configuration(home: lab.root, herdrDirectories: [lab.root.appendingPathComponent("bin")])
    configuration.chosenExecutable = { "/chosen/herdr" }
    let client = HerdrClient(configuration: configuration)
    #expect(client.herdrExecutable() == "/chosen/herdr")
    let fixed = try lab.file("bin/herdr")
    #expect(client.herdrExecutable() == fixed)
}

@Test func unreadableStoredChoicesAreIgnored() throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    lab.set { $0.saved[.tmux] = Data("junk".utf8) }
    #expect(lab.locator().location(.tmux) == .missing)
    let relative = try JSONEncoder().encode(TerminalChoice(path: "bin/tmux", identity: ""))
    lab.set { $0.saved[.tmux] = relative }
    #expect(lab.locator().executable(.tmux) == nil)
}

// MARK: - Picker and rows

@MainActor @Test func cancelChangesNothingAndAWrongPickCanBeChosenAgain() async throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    final class Picks { var next: [URL?] = [] }
    let picks = Picks()
    let locations = TerminalLocations(locator: lab.locator(), pick: { _ in picks.next.removeFirst() })
    var changed: [TerminalHost] = []
    locations.onChange = { changed.append($0) }
    await locations.refresh()
    let missing = locations.row(.tmux, on: true)
    #expect(missing.line == "Herdly can't find tmux.")
    #expect(missing.button == "Choose File…")

    picks.next = [nil]
    await locations.choose(.tmux)
    #expect(locations.row(.tmux, on: true) == missing)
    #expect(lab.saved.isEmpty && lab.versionRuns.isEmpty && changed.isEmpty)

    picks.next = [URL(fileURLWithPath: try lab.file("bad/tmux", mode: 0o777)), nil]
    await locations.choose(.tmux)
    #expect(locations.row(.tmux, on: true).line == "That isn't tmux.")
    await locations.choose(.tmux)
    #expect(locations.row(.tmux, on: true).line == "That isn't tmux.")

    let file = try lab.file("good/tmux")
    picks.next = [URL(fileURLWithPath: file)]
    await locations.choose(.tmux)
    let found = locations.row(.tmux, on: true)
    #expect(found.line == nil && found.button == nil && !found.isMissing)
    #expect(found.folder == lab.root.appendingPathComponent("good").path)
    #expect(changed == [.tmux])

    try FileManager.default.removeItem(atPath: file)
    await locations.refresh()
    #expect(locations.row(.tmux, on: true) == missing)
    #expect(changed == [.tmux, .tmux])
}

@MainActor @Test func aPickBeforeTheFirstLookStillStartsTheHostOver() async throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let file = URL(fileURLWithPath: try lab.file("bin/tmux"))
    let locations = TerminalLocations(locator: lab.locator(), pick: { _ in file })
    var changed: [TerminalHost] = []
    locations.onChange = { changed.append($0) }
    await locations.choose(.tmux)
    #expect(changed == [.tmux])
}

@Test func locationRowsFollowTheSwitchTheScanAndTheKind() {
    func row(_ host: TerminalHost, on: Bool = true, _ location: TerminalLocation?, rejected: Bool = false,
             scan: Bool = false) -> TerminalLocationRow {
        TerminalLocationRow(host: host, on: on, location: location, rejected: rejected, scanFoundNothing: scan, home: "/Users/me")
    }
    #expect(row(.wezTerm, .missing).button == "Choose App…")
    #expect(row(.herdrApp, .missing).line == "Herdly can't find the Herdr app.")
    #expect(row(.herdrApp, .missing, rejected: true).line == "That isn't the Herdr app.")
    #expect(row(.herdr, .missing).line == "Herdly can't find herdr.")
    #expect(row(.wezTerm, on: false, .missing).line == nil)
    #expect(row(.wezTerm, nil).line == nil)
    #expect(row(.wezTerm, .fixed) == row(.wezTerm, nil))
    #expect(row(.wezTerm, .chosen(path: "/Users/me/Tools/WezTerm.app")).folder == "~/Tools")
    #expect(row(.wezTerm, .chosen(path: "/Users/me/WezTerm.app")).folder == "~")
    #expect(row(.wezTerm, .chosen(path: "/Users/meg/WezTerm.app")).folder == "/Users/meg")
    // The scan can notice a move before the row's own look does.
    let moved = row(.wezTerm, .chosen(path: "/x/WezTerm.app"), scan: true)
    #expect(moved.isMissing && moved.folder == nil && moved.line == "Herdly can't find WezTerm.")
    // A wrong pick beside a working choice keeps the choice.
    let kept = row(.wezTerm, .chosen(path: "/x/WezTerm.app"), rejected: true)
    #expect(!kept.isMissing && kept.folder == "/x" && kept.line == "That isn't WezTerm.")
    for host in [TerminalHost.ghostty, .iTerm2, .terminalApp] { #expect(row(host, .missing).button == nil) }
}

// MARK: - Onboarding: a pick waits for Connect

/// The onboarding window over the lab's locator. `log` holds everything that would touch the Mac; a pick and
/// its check are not in it.
@MainActor
private final class OnboardingLab {
    let lab: LocatorLab
    let locator: TerminalLocator
    let model: OnboardingModel
    final class Record {
        var log: [String] = []
        var pick: URL?
        var on: Set<TerminalHost> = []
        var denies: Set<TerminalHost> = []
        /// Runs while a switch's macOS prompt would be open.
        var duringPrompt: () -> Void = {}
    }
    let record = Record()

    init(_ lab: LocatorLab, found: Set<TerminalHost> = []) {
        self.lab = lab
        let locator = lab.locator(), record = record
        self.locator = locator
        model = OnboardingModel(found: found, actions: OnboardingActions(
            answer: { record.log.append("answer") },
            switchedOn: { record.on },
            isRunning: { _ in true },
            pickTerminal: { _ in record.pick },
            checkChoice: { locator.check($0, path: $1.path) },
            saveChoice: { host, choice in
                let saved = locator.save(host, choice)
                record.log.append("save \(host.rawValue) \(saved)")
                return saved
            },
            setTerminal: { host, on in
                record.log.append("\(host.rawValue) \(on ? "on" : "off")")
                record.duringPrompt()
                if record.denies.contains(host) { return .denied }
                if on { record.on.insert(host) } else { record.on.remove(host) }
                return .applied
            }))
        for agent in OnboardingFlow.agentOrder {
            model.detected(agent, OnboardingAgent(installed: false, row: AgentSettingsRow(badge: .off, hooksInstalled: false,
                                                                                         setupCanRun: false, lines: [])))
        }
        model.primary()
        model.primary()
    }

    func turn(_ host: TerminalHost, on: Bool) { model.binding(host).wrappedValue = on }

    func choose(_ host: TerminalHost, _ path: String?) async {
        record.pick = path.map { URL(fileURLWithPath: $0) }
        await model.choose(host)?.value
    }
}

@MainActor @Test func onboardingOffersThePickerOnlyWhereAChoiceHasAUse() async throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let onboarding = OnboardingLab(lab)
    #expect(onboarding.model.flow.step == .terminals)
    for host in TerminalHost.allCases {
        #expect(onboarding.model.flow.status(host) == "Not found")
        onboarding.turn(host, on: true)
        // One wording for Settings and onboarding.
        #expect(onboarding.model.flow.problem(host)?.message == host.notFoundLine)
        let offered = onboarding.model.choose(host)
        #expect((offered != nil) == (host.choiceKind != nil))
        await offered?.value
    }
    #expect(onboarding.model.flow.problem(.herdrApp)?.message == "Herdly can't find the Herdr app.")
}

@MainActor @Test func anOnboardingPickShowsItsFolderAndIsSavedByConnectBeforeItsSwitch() async throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let onboarding = OnboardingLab(lab, found: [.ghostty])
    let model = onboarding.model
    onboarding.turn(.tmux, on: true)
    await onboarding.choose(.tmux, nil)
    #expect(model.flow.problem(.tmux) == .notFound(.tmux))
    await onboarding.choose(.tmux, try lab.file("bad/tmux", mode: 0o777))
    #expect(model.flow.problem(.tmux)?.message == "That isn't tmux.")
    await onboarding.choose(.tmux, nil)
    #expect(model.flow.problem(.tmux)?.message == "That isn't tmux.")
    let file = try lab.file("good/tmux")
    await onboarding.choose(.tmux, file)
    #expect(model.flow.problem(.tmux) == nil)
    #expect(model.flow.status(.tmux) == lab.root.appendingPathComponent("good").path)
    // Asked what it is once, at the pick; nothing is stored, switched or answered yet.
    #expect(lab.versionRuns == [file])
    #expect(lab.saved.isEmpty && onboarding.record.log.isEmpty)

    await model.primary()?.value
    #expect(onboarding.record.log == ["answer", "ghostty on", "save tmux true", "tmux on"])
    #expect(lab.locator().executable(.tmux) == file)
    #expect(lab.versionRuns == [file])
    #expect(model.flow.step == .ready)
}

@MainActor @Test func aPickFollowedBySetUpLaterOrCloseWritesNothing() async throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let file = try lab.file("bin/tmux")
    let later = OnboardingLab(lab)
    later.model.close = { later.model.didClose() }
    later.turn(.tmux, on: true)
    await later.choose(.tmux, file)
    #expect(later.model.flow.picks[.tmux] != nil)
    later.model.secondary()
    later.model.secondary()
    #expect(later.model.flow.secondaryTitle == "Set Up Later")
    later.model.secondary()
    #expect(later.record.log == ["answer"] && lab.saved.isEmpty)

    let closed = OnboardingLab(lab)
    closed.turn(.tmux, on: true)
    await closed.choose(.tmux, file)
    closed.model.didClose()
    #expect(closed.record.log == ["answer"] && lab.saved.isEmpty)
    #expect(lab.locator().location(.tmux) == .missing)
}

@MainActor @Test func closingDuringAnEarlierTerminalsPromptSavesNoPick() async throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let onboarding = OnboardingLab(lab, found: [.ghostty])
    onboarding.turn(.tmux, on: true)
    await onboarding.choose(.tmux, try lab.file("bin/tmux"))
    onboarding.record.duringPrompt = { [model = onboarding.model] in model.didClose() }
    await onboarding.model.primary()?.value
    #expect(onboarding.record.log == ["answer", "ghostty on", "answer"] && lab.saved.isEmpty)
}

@MainActor @Test func closingWhileAPickIsCheckedDropsIt() async throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let onboarding = OnboardingLab(lab)
    onboarding.turn(.tmux, on: true)
    onboarding.record.pick = URL(fileURLWithPath: try lab.file("bin/tmux"))
    let task = onboarding.model.choose(.tmux)
    // Connect and Back wait for the check, and a second picker can't open.
    #expect(!onboarding.model.flow.primaryEnabled && !onboarding.model.flow.secondaryEnabled)
    #expect(onboarding.model.primary() == nil && onboarding.model.choose(.zellij) == nil)
    onboarding.model.didClose()
    await task?.value
    #expect(onboarding.model.flow.picks.isEmpty && lab.saved.isEmpty && lab.versionRuns.isEmpty)
}

@MainActor @Test func aPickForATerminalSwitchedOffAgainIsNotSaved() async throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let onboarding = OnboardingLab(lab)
    onboarding.turn(.tmux, on: true)
    await onboarding.choose(.tmux, try lab.file("bin/tmux"))
    onboarding.turn(.tmux, on: false)
    await onboarding.model.primary()?.value
    #expect(onboarding.record.log == ["answer"] && lab.saved.isEmpty)
    #expect(onboarding.model.flow.step == .ready)
}

@MainActor @Test(arguments: [true, false])
func aPickReplacedOrMovedBeforeConnectGoesBackToCantFind(moved: Bool) async throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let onboarding = OnboardingLab(lab, found: [.zellij])
    let model = onboarding.model
    onboarding.turn(.tmux, on: true)
    let file = try lab.file("bin/tmux")
    await onboarding.choose(.tmux, file)
    if moved {
        try FileManager.default.removeItem(atPath: file)
    } else {
        try lab.file("bin/tmux", bytes: [0xCF, 0xFA, 0xED, 0xFE, 7])
    }
    await model.primary()?.value
    // The rest is connected; tmux's switch is not applied, the replacement is never run, and the step stays.
    #expect(onboarding.record.log == ["answer", "save tmux false", "zellij on"])
    #expect(lab.saved.isEmpty && lab.versionRuns == [file])
    #expect(model.flow.step == .terminals && model.flow.primaryTitle == "Connect")
    #expect(model.flow.isOn(.tmux) && model.flow.status(.tmux) == nil)
    #expect(model.flow.problem(.tmux)?.message == "Herdly can't find tmux.")

    onboarding.record.log = []
    await onboarding.choose(.tmux, try lab.file("bin/tmux"))
    await model.primary()?.value
    #expect(onboarding.record.log == ["answer", "save tmux true", "tmux on"])
    #expect(model.flow.step == .ready)
}

@MainActor @Test func aPickForATerminalAlreadySwitchedOnStillNeedsConnect() async throws {
    let lab = try LocatorLab()
    defer { lab.remove() }
    let onboarding = OnboardingLab(lab, found: [.ghostty])
    let model = onboarding.model
    onboarding.record.denies = [.ghostty]
    onboarding.turn(.tmux, on: true)
    await model.primary()?.value
    // The denial keeps the step open with tmux on and not found.
    #expect(model.flow.step == .terminals && model.flow.primaryTitle == "Continue")
    let file = try lab.file("bin/tmux")
    await onboarding.choose(.tmux, file)
    #expect(model.flow.primaryTitle == "Connect" && lab.saved.isEmpty)
    onboarding.record.log = []
    try FileManager.default.removeItem(atPath: file)
    await model.primary()?.value
    #expect(onboarding.record.log == ["answer", "save tmux false"])
    #expect(model.flow.step == .terminals && model.flow.problem(.tmux) == .notFound(.tmux))
    await onboarding.choose(.tmux, try lab.file("bin/tmux"))
    onboarding.record.log = []
    await model.primary()?.value
    #expect(onboarding.record.log == ["answer", "save tmux true"])
    #expect(model.flow.step == .ready)
}

// MARK: - Rules and the real probes

@Test func thePermissionRuleAllowsOnlyTheUserRootAndAdministrators() {
    func allowed(kind: TerminalFileFacts.Kind = .directory, owner: UInt32 = 501, group: UInt32 = 20, mode: UInt16) -> Bool {
        TerminalFileFacts(kind: kind, owner: owner, group: group, mode: mode).isPrivate(to: 501)
    }
    #expect(allowed(mode: 0o755) && allowed(owner: 0, mode: 0o755))
    #expect(!allowed(owner: 502, mode: 0o755))
    #expect(allowed(group: 80, mode: 0o775) && allowed(group: 0, mode: 0o775))
    #expect(!allowed(group: 20, mode: 0o775) && !allowed(group: 80, mode: 0o777))
    #expect(allowed(owner: 0, mode: 0o1777))
    #expect(!allowed(kind: .file, mode: 0o1777))
}

@Test func aMalformedTeamNeverReachesARequirement() {
    #expect(TerminalAppRule.executableRequirement(team: "ABCDE12345") != nil)
    for team in ["", "abcde12345", "ABCDE1234", "A\" or true", "ABCDE1234\""] {
        #expect(TerminalAppRule.executableRequirement(team: team) == nil)
    }
    #expect(TerminalAppRule(.herdrApp)?.bundleRequirement.contains("\"2W9652Q7QR\"") == true)
}

@Test func securityFrameworkChecksARealSystemApp() throws {
    let terminal = "/System/Applications/Utilities/Terminal.app"
    #expect(TerminalSignature.valid(terminal, "identifier \"com.apple.Terminal\" and anchor apple") != nil)
    #expect(TerminalSignature.valid(terminal, "identifier \"com.github.wez.wezterm\" and anchor apple") == nil)
    // Validly signed, but not the app and not by a Developer ID.
    for host in [TerminalHost.wezTerm, .rex, .herdrApp] {
        let rule = try #require(TerminalAppRule(host))
        #expect(TerminalSignature.valid(terminal, rule.bundleRequirement) == nil)
        #expect(TerminalSignature.team(bundle: terminal, executable: "\(terminal)/Contents/MacOS/Terminal", rule: rule) == nil)
    }
}

@Test func theRealVersionCallIsBoundedAndGetsOnlyItsOwnEnvironment() throws {
    let environment = TerminalFileRule.versionEnvironment(home: "/Users/me")
    let printed = try HerdrSubprocess.run(executable: "/usr/bin/env", arguments: [], timeout: ChildProcessTiming.patience, limit: 1024,
                                          environment: environment).get()
    #expect(Set(printed.split(separator: "\n").map(String.init)) == Set(environment.map { "\($0.key)=\($0.value)" }))
    #expect(HerdrSubprocess.run(executable: "/usr/bin/yes", arguments: [], timeout: ChildProcessTiming.patience, limit: 1024, environment: environment)
            == .failure(.malformedReply))
    #expect(HerdrSubprocess.run(executable: "/bin/sleep", arguments: ["30"], timeout: 0.2, limit: 1024, environment: environment)
            == .failure(.timeout))
}
