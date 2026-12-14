import AppKit
import HerdlyCore

/// Carries out onboarding's starts (#518): writes one start's private files, hands them to the chosen
/// terminal, and reads what the hook events show. It never types into a tab, answers a prompt, or ends or
/// restarts an agent.
@MainActor
final class SessionStarter {
    /// Where Herdly's setup puts an agent's events and its install record.
    struct Installation: Sendable {
        let events: URL
        let record: URL
    }

    private let support: URL
    private let helper: URL
    private let openTerminal: @MainActor (TerminalHost, SessionStartFiles, String) async -> Bool
    private var files: [UUID: SessionStartFiles] = [:]

    init(support: URL, helper: URL,
         openTerminal: @escaping @MainActor (TerminalHost, SessionStartFiles, String) async -> Bool = SessionStarter.open) {
        self.support = support
        self.helper = helper
        self.openTerminal = openTerminal
    }

    /// False when nothing was opened.
    func launch(_ attempt: SessionStartAttempt, executable: String?) async -> Bool {
        guard case .terminal(let host) = attempt.place, let folder = attempt.folder, Self.isFolder(folder),
              let executable, FileManager.default.isExecutableFile(atPath: executable),
              FileManager.default.isExecutableFile(atPath: helper.path) else { return false }
        let request = SessionStartRequest(folder: folder,
                                          arguments: SessionStart.arguments(attempt.agent, executable: executable, session: attempt.id))
        guard let start = SessionStartFiles.prepare(request, id: attempt.id, helper: helper, support: support) else { return false }
        files[attempt.id] = start
        guard await openTerminal(host, start, folder) else {
            start.remove()
            files[attempt.id] = nil
            return false
        }
        return true
    }

    /// `tabs` reads one terminal's inventory; it is asked only about a running Codex start with an event
    /// that could be its own.
    func proofs(_ attempts: [SessionStartAttempt], installations: [AgentSource: Installation],
                tabs: @escaping @Sendable (TerminalHost) -> TerminalHostInventory,
                isRunning: @escaping @Sendable (SessionStartLaunch) -> Bool = SessionStarter.isRunning) async -> [UUID: SessionStartProof] {
        let files = files
        return await Task.detached(priority: .userInitiated) {
            var result: [UUID: SessionStartProof] = [:]
            for attempt in attempts {
                guard let installation = installations[attempt.agent] else { continue }
                result[attempt.id] = SessionStartProof.check(
                    attempt, installation: Self.installationID(installation.record),
                    events: SessionStartEvent.read(in: installation.events, since: attempt.clickedAt)) {
                    guard case .terminal(let host) = attempt.place, let launch = files[attempt.id]?.launch(),
                          isRunning(launch) else { return .none }
                    let title = Self.title(on: launch.tty, in: tabs(host))
                    // Still the same process on that tty after the read, so the title was its tab's.
                    return isRunning(launch) ? title : .none
                }
            }
            return result
        }.value
    }

    /// Clears the starts whose launcher has run. One its terminal hasn't run yet keeps its files until
    /// Herdly next opens.
    func finish() {
        for (id, start) in files where start.launch() != nil {
            start.remove()
            files[id] = nil
        }
    }

    nonisolated static func title(on tty: String?, in inventory: TerminalHostInventory) -> SessionStartTitle {
        guard let tty = tty.flatMap(GhosttyTTYMatch.normalizedTTY) else { return .none }
        switch inventory {
        case .notRunning: return .none
        case .unreadable: return .unreadable
        case .tabs(let tabs):
            let own = tabs.filter { $0.tty.flatMap(GhosttyTTYMatch.normalizedTTY) == tty }
            guard own.count == 1, own[0].paneCount == 1, let title = own[0].title else { return .none }
            return .title(title)
        }
    }

    /// The process the launcher became, still on the tty it was started on.
    nonisolated static func isRunning(_ launch: SessionStartLaunch) -> Bool {
        guard let started = HerdrProcessTree.startTime(of: launch.pid), abs(started - launch.processStart) < 0.001,
              let tty = launch.tty.flatMap(GhosttyTTYMatch.normalizedTTY) else { return false }
        return HerdrProcessTree.ancestry(of: launch.pid).first?.tty.flatMap(GhosttyTTYMatch.normalizedTTY) == tty
    }

    nonisolated private static func installationID(_ record: URL) -> String? {
        guard let data = CodexSetupDetection.boundedRegularData(at: record, maximum: 2 * CodexSetupLimits.maximumFileSize),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["installationID"] as? String, UUID(uuidString: id) != nil else { return nil }
        return id
    }

    nonisolated static func isFolder(_ path: String) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }

    // MARK: - Opening

    static func open(_ host: TerminalHost, _ start: SessionStartFiles, folder: String) async -> Bool {
        switch host {
        case .terminalApp:
            // Opening a file needs no Automation access, unlike `do script`, and always makes a new window or tab.
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: TerminalAppNavigation.bundleIdentifier)
            else { return false }
            return await open([start.command], with: app, activates: false, launchArguments: terminalLaunchArguments)
        case .herdrApp:
            return await HerdrAppNavigation.start(start, folder: folder)
        default:
            return false
        }
    }

    /// Used only when this start launches Terminal.app, and only for that run of it: Terminal skips the windows
    /// it would restore, and the click's sessions open as tabs of one window. Terminal keeps preferring tabs
    /// until it quits. An already running Terminal is left as it is, so each session gets its own window.
    static let terminalLaunchArguments = ["-ApplePersistenceIgnoreState", "YES", "-AppleWindowTabbingMode", "always"]

    /// Opens an agent's desktop app on its own link, in that app only.
    static func openDesktopApp(_ attempt: SessionStartAttempt, app: URL?) async -> Bool {
        guard let app, let link = SessionStart.desktopLink(attempt.agent, folder: attempt.folder),
              attempt.folder.map(isFolder) ?? true else { return false }
        return await open([link], with: app, activates: true)
    }

    /// `launchArguments` reach the app only if this call launches it.
    private static func open(_ urls: [URL], with app: URL, activates: Bool, launchArguments: [String] = []) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activates
        configuration.arguments = launchArguments
        configuration.addsToRecentItems = false
        return (try? await NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: configuration)) != nil
    }
}

extension HerdrAppNavigation {
    /// Starts one session in a new space on this Mac, opening Herdr's window first when it is closed. A new
    /// tab could land in a space on another machine. Only onboarding's start step calls this (ADR 0001).
    static func start(_ start: SessionStartFiles, folder: String) async -> Bool {
        guard let binary = binary() else { return false }
        if await !windowAnswers() {
            let app = URL(fileURLWithPath: binary).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            guard (try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)) != nil else { return false }
            let deadline = ContinuousClock.now + .seconds(15)
            while await !windowAnswers() {
                guard ContinuousClock.now < deadline else { return false }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        let command = HerdrAppCLI.newSpace(folder: folder, arguments: start.launcherArguments)
        switch await Task.detached(operation: { run(command, timeout: HerdrAppCLI.startTimeout) }).value {
        case .exited(let status, _, _): return status == 0
        // Herdr may have made the space; the session's own event decides.
        case .timedOut: return true
        case .notRun: return false
        }
    }

    private static func windowAnswers() async -> Bool {
        if case .exited(0, _, _) = await Task.detached(operation: { run(HerdrAppCLI.status) }).value { return true }
        return false
    }
}
