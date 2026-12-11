import AppKit
import HerdlyCore

/// How an uninstall ended.
enum UninstallResult: Equatable, Sendable {
    /// An agent couldn't be disconnected. Herdly's files, settings and app are untouched; `disconnected`
    /// names the agents that were done before it.
    case stopped(UninstallProblem, disconnected: [String])
    /// Everything was attempted. `leftovers` says what the user has to remove by hand; normally empty.
    case finished(leftovers: [String])
}

/// Runs Uninstall Herdly (#527): every agent first, and only then Herdly's own things. Each step after
/// the agents goes on past a failure, since stopping halfway would leave more behind.
@MainActor
struct Uninstaller {
    var folders: UninstallFolders
    /// Nil when launch at login is off afterwards, else what to do about it.
    var turnOffLaunchAtLogin: () -> String?
    /// Signs out of the accounts added under Usage. False when something of a login is left.
    var signOutUsageAccounts: @Sendable () async -> Bool = { true }
    /// False when an item exists and couldn't be deleted.
    var removeKeychainItem: @Sendable () -> Bool
    var resetPermissions: @Sendable () -> Void
    /// False when the app is still where it was.
    var trashApp: () async -> Bool
    /// Runs once every agent is disconnected, just before anything of Herdly's own goes.
    var beginRemoval: () -> Void = {}
    var writes = ClaudeSetupWrites.shared

    func run() async -> UninstallResult {
        let folders = folders
        var disconnected: [String] = []
        // Before the install records are read, so no agent can be set up again behind them.
        await writes.setUninstalling(true)
        do {
            let targets = try await writes.run {
                let targets = try folders.targets()
                if let problem = folders.strandedHooks(targets) { throw problem }
                return targets
            }
            for target in targets {
                let name = target.name(home: folders.home.path)
                do {
                    try await writes.run { try target.disconnect() }
                } catch {
                    throw UninstallProblem(agent: name, reason: error.localizedDescription)
                }
                disconnected.append(name)
            }
        } catch {
            await writes.setUninstalling(false)
            let problem = error as? UninstallProblem ?? UninstallProblem(agent: "your agents", reason: error.localizedDescription)
            return .stopped(problem, disconnected: disconnected)
        }

        beginRemoval()
        var leftovers: [String] = []
        if let line = turnOffLaunchAtLogin() { leftovers.append(line) }
        // Before the support folder goes: each sign-in is kept in a folder there.
        if await !signOutUsageAccounts() {
            leftovers.append("Delete any “Claude Code-credentials-…” items you don’t use in Keychain Access.")
        }
        let removeKeychainItem = removeKeychainItem, resetPermissions = resetPermissions
        leftovers += await Task.detached {
            Self.removeSupport(folders.support)
            let removed = removeKeychainItem()
            // Needs the app where macOS can still find it, so before the Trash.
            resetPermissions()
            return removed ? [] : ["Delete “Herdly phone alert topic” in Keychain Access."]
        }.value
        if await !trashApp() { leftovers.append("Move Herdly to the Trash.") }
        // Again, for a record a running session's helper wrote meanwhile.
        if await !Task.detached(operation: { Self.removeSupport(folders.support) }).value {
            leftovers.append("Delete the folder \((folders.support.path as NSString).abbreviatingWithTildeInPath).")
        }
        return .finished(leftovers: leftovers)
    }

    /// False when the folder is still there. A helper writing into it can make one try fail.
    @discardableResult
    nonisolated static func removeSupport(_ folder: URL) -> Bool {
        for _ in 0..<3 where FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.removeItem(at: folder)
        }
        return !FileManager.default.fileExists(atPath: folder.path)
    }
}

/// The words of the uninstall's dialogs.
struct UninstallDialog: Equatable {
    let title: String
    let text: String

    static let confirm = UninstallDialog(
        title: "Uninstall Herdly?",
        text: "This disconnects Herdly from your agents, deletes its settings and history, and moves the app to the Trash. "
            + "Your agents and their sessions aren’t deleted.")

    @MainActor
    static func confirmationAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = confirm.title
        alert.informativeText = confirm.text
        let uninstall = alert.addButton(withTitle: "Uninstall")
        uninstall.hasDestructiveAction = true
        // Return must not uninstall; Escape cancels.
        uninstall.keyEquivalent = ""
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    /// Only the Uninstall button; Cancel or a sheet that ends any other way changes nothing.
    static func confirms(_ response: NSApplication.ModalResponse) -> Bool { response == .alertFirstButtonReturn }

    /// Nil when nothing is left to say and Herdly just quits.
    init?(_ result: UninstallResult) {
        switch result {
        case .stopped(let problem, let disconnected):
            title = "Herdly couldn’t disconnect \(problem.agent)"
            let done = disconnected.isEmpty ? "" : " Already disconnected: \(disconnected.joined(separator: ", "))."
            text = "\(problem.reason)\n\nHerdly is still installed.\(done)"
        case .finished(let leftovers):
            guard !leftovers.isEmpty else { return nil }
            title = "Finish uninstalling by hand"
            text = "Herdly removed everything else.\n\n" + leftovers.joined(separator: "\n")
        }
    }

    private init(title: String, text: String) {
        self.title = title
        self.text = text
    }
}

extension Companion {
    /// Settings › General › Uninstall….
    func confirmUninstall() {
        guard interactiveLaunch, !uninstalling, let window = controls else { return }
        let alert = UninstallDialog.confirmationAlert()
        Task { @MainActor in
            guard UninstallDialog.confirms(await alert.beginSheetModal(for: window)) else { return }
            await self.uninstall()
        }
    }

    private func uninstall() async {
        guard !uninstalling else { return }
        uninstalling = true
        let result = await uninstaller().run()
        switch result {
        case .stopped:
            // Herdly carries on before the alert, which can stay open for hours.
            uninstalling = false
            if !FileManager.default.fileExists(atPath: setupRoots.stateURL.path) { forgetCodexEvents() }
            refreshSetup()
            claude.refresh()
            refresh()
            await showUninstallAlert(result)
        case .finished:
            // Before the alert too, so quitting at it leaves nothing, and again after it for anything
            // stored or written while it was open.
            removeStoredState()
            await showUninstallAlert(result)
            for window in NSApplication.shared.windows { window.orderOut(nil) }
            removeStoredState()
            quit()
        }
    }

    /// Always a sheet on Settings: `runModal` would stop the refresh timer and block approval cards.
    private func showUninstallAlert(_ result: UninstallResult) async {
        guard let dialog = UninstallDialog(result) else { return }
        showControls()
        guard let window = controls else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = dialog.title
        alert.informativeText = dialog.text
        await alert.beginSheetModal(for: window)
    }

    /// Onboarding is already closed: closing it stores that it was answered, and a reinstall would skip it.
    private func removeStoredState() {
        Uninstaller.removeSupport(setupRoots.helperDirectory)
        guard let identifier = Bundle.main.bundleIdentifier else { return }
        // What Sparkle and the system keep for update checks; nothing of the user's is in them.
        for folder in ["Caches", "HTTPStorages"] {
            try? FileManager.default.removeItem(at: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/\(folder)/\(identifier)", isDirectory: true))
        }
        UserDefaults.standard.removePersistentDomain(forName: identifier)
        UserDefaults.standard.synchronize()
    }

    private func uninstaller() -> Uninstaller {
        let roots = setupRoots
        let app = Bundle.main.bundleURL
        let desktop = setupCapabilities.desktopPath
        let identifier = Bundle.main.bundleIdentifier
        return Uninstaller(
            folders: UninstallFolders(home: FileManager.default.homeDirectoryForCurrentUser, support: roots.helperDirectory,
                                      codex: roots, listedClaude: claude.roots.map(\.url)),
            turnOffLaunchAtLogin: { [weak self] in
                guard let self else { return nil }
                self.refreshLaunchAtLogin()
                if self.launchAtLogin.isOn { self.launchAtLoginChanged(false) }
                return self.launchAtLogin.isOn ? "Remove Herdly in System Settings › General › Login Items & Extensions." : nil
            },
            signOutUsageAccounts: { await Companion.signOutUsageAccounts(support: roots.helperDirectory, desktopPath: desktop) },
            removeKeychainItem: { SystemPhoneAlertKeychainItem().delete() },
            resetPermissions: {
                // Best effort: a permission left behind lets nothing run, and macOS lists it under Automation.
                guard let identifier else { return }
                _ = ClaudeSetupDetection.runBounded(URL(fileURLWithPath: "/usr/bin/tccutil"),
                                                    arguments: ["reset", "AppleEvents", identifier])
            },
            trashApp: {
                _ = try? await NSWorkspace.shared.recycle([app])
                return !FileManager.default.fileExists(atPath: app.path)
            },
            beginRemoval: { [weak self] in self?.beginRemovingFiles() })
    }
}
