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
    /// False when an item exists and couldn't be deleted.
    var removeKeychainItem: @Sendable () -> Bool
    var resetPermissions: @Sendable () -> Void
    /// False when the app is still where it was.
    var trashApp: () async -> Bool

    func run() async -> UninstallResult {
        let folders = folders
        var disconnected: [String] = []
        do {
            let targets = try folders.targets()
            for target in targets {
                let name = target.name(home: folders.home.path)
                do {
                    // In turn with the Claude setup writes a detection may still be making.
                    try await ClaudeSetupWrites.shared.run { try target.disconnect() }
                } catch {
                    throw UninstallProblem(agent: name, reason: error.localizedDescription)
                }
                disconnected.append(name)
            }
            if let problem = folders.strandedHooks(after: targets) { throw problem }
        } catch let problem as UninstallProblem {
            return .stopped(problem, disconnected: disconnected.filter { $0 != problem.agent })
        } catch {
            return .stopped(UninstallProblem(agent: "your agents", reason: error.localizedDescription), disconnected: disconnected)
        }

        var leftovers: [String] = []
        if let line = turnOffLaunchAtLogin() { leftovers.append(line) }
        let removeKeychainItem = removeKeychainItem, resetPermissions = resetPermissions
        leftovers += await Task.detached {
            var lines: [String] = []
            let manager = FileManager.default
            if manager.fileExists(atPath: folders.support.path) {
                do { try manager.removeItem(at: folders.support) }
                catch { lines.append("Delete the folder \((folders.support.path as NSString).abbreviatingWithTildeInPath).") }
            }
            if !removeKeychainItem() { lines.append("Delete “Herdly phone alert topic” in Keychain Access.") }
            // Needs the app where macOS can still find it, so before the Trash.
            resetPermissions()
            return lines
        }.value
        if await !trashApp() { leftovers.append("Move Herdly to the Trash.") }
        return .finished(leftovers: leftovers)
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
        let alert = NSAlert()
        alert.messageText = UninstallDialog.confirm.title
        alert.informativeText = UninstallDialog.confirm.text
        let uninstall = alert.addButton(withTitle: "Uninstall")
        uninstall.hasDestructiveAction = true
        // Return must not uninstall; Escape cancels.
        uninstall.keyEquivalent = ""
        alert.addButton(withTitle: "Cancel")
        Task { @MainActor in
            guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return }
            await self.uninstall()
        }
    }

    private func uninstall() async {
        guard !uninstalling else { return }
        // Also stops `refresh` and `saveCompletions`, which would write the support folder again.
        uninstalling = true
        let result = await uninstaller().run()
        if let dialog = UninstallDialog(result) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = dialog.title
            alert.informativeText = dialog.text
            if let window = controls, window.isVisible { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        }
        switch result {
        case .stopped:
            uninstalling = false
            if !FileManager.default.fileExists(atPath: setupRoots.stateURL.path) { forgetCodexEvents() }
            refreshSetup()
            claude.refresh()
            refresh()
        case .finished:
            // Closing onboarding stores that it was answered, which would make a reinstall skip it, so it
            // closes before the preferences go. They go last, so nothing stores a setting again.
            onboarding?.close()
            for window in NSApplication.shared.windows { window.orderOut(nil) }
            if let identifier = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: identifier)
                UserDefaults.standard.synchronize()
            }
            quit()
        }
    }

    private func uninstaller() -> Uninstaller {
        let roots = setupRoots
        let app = Bundle.main.bundleURL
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
            })
    }
}
