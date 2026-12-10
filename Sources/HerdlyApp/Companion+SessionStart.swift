import AppKit
import HerdlyCore

/// Connects onboarding's start step (#518) to what Herdly knows: the agents' programs, the terminal
/// switches, the known sessions' folders, the hook events and the notch.
extension Companion {
    /// How long Ready keeps the notch open when the user doesn't touch it.
    private static let readyNotchDuration: Double = 10

    func sessionStartActions() -> SessionStartActions {
        let starter = SessionStarter(support: setupRoots.helperDirectory,
                                     helper: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/HerdlyHook"))
        return SessionStartActions(
            options: { [weak self] in self?.sessionStartOptions ?? SessionStartOptions() },
            folders: { [weak self] in self?.sessionStartFolders ?? [] },
            chooseFolder: { [weak self] in await self?.chooseSessionStartFolder() },
            launch: { [weak self] attempt, options in
                guard let self else { return false }
                if attempt.place == .desktopApps {
                    return await SessionStarter.openDesktopApp(attempt, app: self.desktopApp(attempt.agent))
                }
                return await starter.launch(attempt, executable: options.executables[attempt.agent])
            },
            proofs: { [weak self] attempts in
                guard let self else { return [:] }
                // Never asks macOS: without access the tabs are unreadable, and Codex stays unconfirmed.
                let terminalReadable = self.terminalAppActive, herdrReadable = self.hostSwitches.isOn(.herdrApp)
                return await starter.proofs(attempts, installations: self.sessionStartInstallations) { host in
                    switch host {
                    case .terminalApp where terminalReadable: TerminalAppNavigation.snapshot().inventory
                    case .herdrApp where herdrReadable: HerdrAppNavigation.read().inventory
                    default: .unreadable
                    }
                }
            },
            finish: { starter.finish() },
            showNotch: { [weak self] in self?.showNotch(for: Self.readyNotchDuration) })
    }

    private var sessionStartOptions: SessionStartOptions {
        var options = SessionStartOptions()
        options.terminals = Set(SessionStart.terminals.filter { hostSwitches.isOn($0) && OnboardingTerminals.isFound($0) })
        if terminalApp.shownAccess == .denied { options.terminals.remove(.terminalApp) }
        options.executables[.codex] = CodexSetupDetection.cliExecutable(desktopPath: setupCapabilities.desktopPath)?.path
        options.executables[.claude] = claude.roots.first?.capabilities.executablePath
        options.desktopApps = Set(OnboardingFlow.agentOrder.filter { desktopApp($0) != nil })
        return options
    }

    private func desktopApp(_ agent: AgentSource) -> URL? {
        switch agent {
        case .codex: setupCapabilities.desktopPath.map { URL(fileURLWithPath: $0) }
        case .claude: NSWorkspace.shared.urlForApplication(withBundleIdentifier: ClaudeDesktopSessionIndex.bundleIdentifier)
        }
    }

    private var sessionStartInstallations: [AgentSource: SessionStarter.Installation] {
        let codex = setupRoots
        var result = [AgentSource.codex: SessionStarter.Installation(events: codex.eventsDirectory, record: codex.stateURL)]
        if let root = claude.roots.first {
            result[.claude] = SessionStarter.Installation(events: URL(fileURLWithPath: root.eventsPath, isDirectory: true),
                                                          record: URL(fileURLWithPath: root.statePath))
        }
        return result
    }

    /// The home folder and Herdly's own folders are never offered.
    private var sessionStartFolders: [String] {
        let home = NSHomeDirectory(), own = setupRoots.helperDirectory.path
        let queued = orderedAgentAttentionItems.compactMap { item in
            projectFolder(for: item).map { SessionStartFolder(path: $0, usedAt: item.arrivedAt) }
        }
        let claude = claudeInventories.values.flatMap(\.sessions).compactMap { session in
            session.directory.map { SessionStartFolder(path: $0, usedAt: session.statusUpdatedAt ?? session.startedAt) }
        }
        return SessionStartFolder.recent(queued + claude) {
            $0 != home && $0 != "/" && $0 != own && !$0.hasPrefix(own + "/") && SessionStarter.isFolder($0)
        }
    }

    private func chooseSessionStartFolder() async -> String? {
        guard let window = onboarding?.window else { return nil }
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.allowsMultipleSelection = false
        picker.prompt = "Choose"
        return await picker.beginSheetModal(for: window) == .OK ? picker.url?.path : nil
    }
}
