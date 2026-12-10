import AppKit
import Combine
import HerdlyCore

/// Where onboarding looks for each terminal: the same places Settings and the integrations use. A look
/// asks Launch Services for an app or checks that a file is there; it runs and contacts nothing.
enum OnboardingTerminals {
    static func isFound(_ host: TerminalHost,
                        appInstalled: (String) -> Bool = {
                            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
                        },
                        binary: (TerminalHost) -> String? = binary) -> Bool {
        if host.needsAutomationAccess { return host.bundleIdentifier.map(appInstalled) ?? false }
        return binary(host) != nil
    }

    static func found(_ isFound: (TerminalHost) -> Bool = { OnboardingTerminals.isFound($0) }) -> Set<TerminalHost> {
        Set(TerminalHost.allCases.filter(isFound))
    }

    static func binary(_ host: TerminalHost) -> String? {
        switch host {
        case .wezTerm: WezTermNavigation.binary()
        case .rex: RexNavigation.binary()
        case .herdrApp: HerdrAppNavigation.binary()
        case .tmux: TmuxRunner.binary()
        case .zellij: ZellijRunner.binary()
        case .herdr: HerdrClient().herdrExecutable()
        case .ghostty, .iTerm2, .terminalApp: nil
        }
    }
}

extension OnboardingLaunch {
    /// This launch, from Herdly's support folder and stored choices. Reads only.
    static func read(interactive: Bool, opensAtLogin: Bool, eventsPath: String, support: URL,
                     stored: (String) -> Any?) -> OnboardingLaunch {
        let manager = FileManager.default
        let claude = support.appendingPathComponent("claude", isDirectory: true)
        let records = [support] + ((try? manager.contentsOfDirectory(at: claude, includingPropertiesForKeys: nil)) ?? [])
        var switches: [TerminalHost: Bool] = [:]
        for host in TerminalHost.allCases { switches[host] = stored(host.defaultsKey) as? Bool }
        return OnboardingLaunch(interactive: interactive, opensAtLogin: opensAtLogin,
                                answered: stored(answeredKey) as? Bool == true,
                                agentSetUp: records.contains {
                                    manager.fileExists(atPath: $0.appendingPathComponent("install.json").path)
                                },
                                watchesEvents: !eventsPath.isEmpty, storedSwitches: switches)
    }
}

/// Connects the first-launch window (#516) to the setup, terminal and login code Settings uses.
extension Companion {
    func onboardingLaunch() -> OnboardingLaunch {
        .read(interactive: interactiveLaunch, opensAtLogin: launchAtLogin.isOn, eventsPath: eventsPath,
              support: setupRoots.helperDirectory, stored: { UserDefaults.standard.object(forKey: $0) })
    }

    func showOnboarding() {
        // Setup finishing from this window must not open Settings over it.
        shownControlsForSetup = true
        let model = OnboardingModel(found: OnboardingTerminals.found(), actions: OnboardingActions(
            answer: { [weak self] in self?.answerOnboarding() },
            switchedOn: { [weak self] in self?.hostSwitches.enabled ?? [] },
            isRunning: { TerminalApps.isRunning($0) },
            configure: { [weak self] in await self?.configureFromOnboarding($0) },
            pickTerminal: { [weak self] in await TerminalPicker.pick($0, over: self?.onboarding?.window) },
            checkChoice: { host, url in
                await Task.detached(priority: .userInitiated) { TerminalLocator.shared.check(host, path: url.path) }.value
            },
            saveChoice: { [weak self] in await self?.saveOnboardingChoice($0, $1) ?? false },
            setTerminal: { [weak self] in await self?.setTerminalFromOnboarding($0, on: $1) ?? .applied },
            fullText: { [weak self] in self?.onboardingFullText($0) },
            setLaunchAtLogin: { [weak self] in self?.launchAtLoginChanged($0) },
            openLoginItems: { [weak self] in self?.openLoginItemsSettings() },
            openAutomationSettings: GhosttyAutomationPermission.openSettings,
            openSettings: { [weak self] in self?.showControls() },
            start: sessionStartActions()))
        // These publish before they change, so each reading waits for the next turn of the main queue.
        let codex = Publishers.MergeMany($setupChecked.map { _ in () }.eraseToAnyPublisher(),
                                         $setupStatus.map { _ in () }.eraseToAnyPublisher(),
                                         $setupPlan.map { _ in () }.eraseToAnyPublisher(),
                                         $setupInstalled.map { _ in () }.eraseToAnyPublisher())
        let claudeRoots = claude.$roots.map { _ in () }.merge(with: claude.$checked.map { _ in () })
        model.observe(codex.merge(with: claudeRoots).receive(on: DispatchQueue.main).sink { [weak self, weak model] in
            MainActor.assumeIsolated {
                guard let self, let model else { return }
                model.detected(.codex, self.onboardingCodex)
                if let claude = self.onboardingClaude { model.detected(.claude, claude) }
            }
        })
        model.observe($launchAtLogin.map { _ in () }
            .merge(with: $hotkeySetting.map { _ in () }, $hotkeyStatus.map { _ in () })
            .receive(on: DispatchQueue.main).sink { [weak self, weak model] in
                MainActor.assumeIsolated {
                    guard let self, let model else { return }
                    model.ready = OnboardingReady(launchAtLogin: self.launchAtLogin, hotkey: self.hotkeySetting,
                                                  hotkeyStatus: self.hotkeyStatus)
                }
            })
        let window = OnboardingWindowController(model: model) { [weak self] in self?.onboarding = nil }
        onboarding = window
        window.show()
    }

    /// Connect, Set Up Later or the close button: the window never opens by itself again.
    private func answerOnboarding() {
        UserDefaults.standard.set(true, forKey: OnboardingLaunch.answeredKey)
        releaseOnboardingHold()
    }

    /// Starts what the launch held back for onboarding. Every terminal switch is still off here.
    func releaseOnboardingHold() {
        guard onboardingHold else { return }
        onboardingHold = false
        workStatus.refreshCLI()
        startGhosttyControls()
        scanSchedule.requestNow()
    }

    // MARK: - Agents

    private func shortened(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }

    private var onboardingCodex: OnboardingAgent {
        let ready: CodexSetupPlan? = if let plan = setupPlan, case .ready = plan.status { plan } else { nil }
        let row = AgentSettingsRow.codex(setupCapabilities, status: setupChecked ? setupStatus : nil,
                                         statusText: setupStatusText, installed: setupInstalled, planReady: ready != nil,
                                         restartAfterUpdate: false)
        let roots = setupRoots
        return OnboardingAgent(installed: !setupChecked || setupCapabilities.cliInstalled || setupCapabilities.desktopInstalled,
                               row: row, changes: ready.map {
                                   OnboardingFileChange.codex($0, hooksPath: shortened(roots.hooksURL),
                                                              configPath: shortened(roots.configURL))
                               } ?? [])
    }

    /// The default Claude folder; added folders are set up in Settings.
    private var onboardingClaude: OnboardingAgent? {
        guard let root = claude.roots.first else { return nil }
        let setup = ClaudeFolderSetup(plan: root.plan, usageInstalled: root.usageInstalled, usageStatus: root.usageStatus,
                                      usageUpgrade: root.usageUpgrade)
        let row = AgentSettingsRow.claude(root.capabilities, status: claude.checked ? root.status : nil,
                                          statusText: ClaudeSetupModel.statusText(root.status), installed: root.installed,
                                          setup: setup, restartAfterUpdate: false)
        return OnboardingAgent(installed: !claude.checked || root.capabilities.installed, row: row,
                               changes: setup.planReady ? root.plan.map {
                                   OnboardingFileChange.claude($0, settingsPath: shortened(URL(fileURLWithPath: root.settingsPath)))
                               } ?? [] : [])
    }

    /// Runs the agent's existing setup and returns its failure message, nil when it worked.
    private func configureFromOnboarding(_ agent: AgentSource) async -> String? {
        switch agent {
        case .codex:
            await configureCodex().value
            let working = switch setupStatus {
            case .connected, .configuredAwaitingRestart, .permissionRequired: true
            default: false
            }
            return OnboardingSetup.failure(installed: setupInstalled, working: working, message: setupMessage,
                                           statusText: setupStatusText)
        case .claude:
            return await claude.configureDefaultRoot()
        }
    }

    private func onboardingFullText(_ agents: [AgentSource]) -> SetupPreview? {
        let previews = agents.compactMap { agent -> SetupPreview? in
            switch agent {
            case .codex: setupPlan.map { .codexChanges($0) }
            case .claude: claude.roots.first.flatMap { root in root.plan.map { .claudeChanges($0, root) } }
            }
        }
        guard previews.count > 1 else { return previews.first }
        return SetupPreview(title: "Setup changes", text: previews.map { "\($0.title)\n\n\($0.text)" }.joined(separator: "\n\n\n"))
    }

    // MARK: - Terminals

    /// Moves the switch as Settings does and waits for macOS's answer, so prompts come one at a time.
    private func setTerminalFromOnboarding(_ host: TerminalHost, on: Bool) async -> OnboardingTerminalResult {
        if host == .ghostty {
            ghosttyEnabled = on
            ghosttyChanged(on)
        } else {
            setHostSwitch(host, on: on)
        }
        while automationCheckOpen(host) { try? await Task.sleep(for: .milliseconds(50)) }
        // Only a denial turns a switch back off.
        return on && !hostSwitches.isOn(host) ? .denied : .applied
    }

    /// `--smoke-test`: the window opens on its first step and closes, with actions that do nothing.
    func checkOnboardingWindow() {
        var closed = false
        let window = OnboardingWindowController(model: OnboardingModel(found: [], actions: OnboardingActions())) { closed = true }
        window.show()
        precondition(window.isOpen, "Onboarding must open its window")
        window.close()
        precondition(closed && !window.isOpen)
    }
}

extension ClaudeSetupModel {
    /// Sets up the default folder for onboarding and returns the failure message, nil when it worked.
    func configureDefaultRoot() async -> String? {
        guard let root = roots.first else { return "Claude setup preview is not ready." }
        await configure(root)?.value
        // A newer detection can replace the one Configure waited for; read the folder again.
        if message.isEmpty, roots.first?.installed != true { await startRefresh().value }
        guard let after = roots.first else { return message }
        return OnboardingSetup.failure(installed: after.installed,
                                       working: after.status == .connected || after.status.isAwaitingRestart,
                                       message: message, statusText: Self.statusText(after.status))
    }
}
