import AppKit
import Combine
import HerdlyCore

/// One agent's usage limits in the running app: polls every signed-in folder while the agent is on under
/// both Settings › Agents and Settings › General › Usage, and reads nothing otherwise. The rules are
/// HerdlyCore's (`AgentUsageLimits`).
@MainActor
final class AgentUsageModel<Reading: Equatable & Sendable>: ObservableObject {
    typealias Read = @Sendable (_ folder: String) async -> UsageFolderRead<Reading>

    /// A sign-in started from Settings, until it ends in an account or is dismissed.
    enum SignIn: Equatable {
        case starting
        case waiting(URL)
        case finishing
        case failed(String)
        /// The user approved another account than the one they were signing in to; it was not kept.
        case otherAccount(signedIn: String, wanted: String)
    }

    @Published private(set) var limits: AgentUsageLimits<Reading>
    /// Whether the agent is on under Settings › Agents.
    @Published private(set) var agentOn = false
    @Published private(set) var signIn: SignIn?
    /// The pasted code isn't a whole one.
    @Published private(set) var codeIsIncomplete = false

    /// Makes a reader for one stretch of being on; it holds any tokens, so dropping it forgets them.
    private let makeReader: @MainActor () -> Read
    private let save: (UsageLimitsSettings) -> Void
    private let service: UsageSignInService
    private var reader: Read?
    private var polling: Task<Void, Never>?
    private var signInControl: UsageSignInControl?
    private var wanted: UsageAccount?
    private var sentCode = false

    init(settings: UsageLimitsSettings = .init(), save: @escaping (UsageLimitsSettings) -> Void = { _ in },
         service: UsageSignInService = .none, makeReader: @escaping @MainActor () -> Read) {
        limits = AgentUsageLimits(settings: settings, ownFolders: [])
        self.save = save
        self.service = service
        self.makeReader = makeReader
    }

    /// Whether the ring and the agent's options show.
    var isShown: Bool { agentOn && limits.settings.isOn }
    var acceptsCode: Bool { service.acceptsCode }

    /// Follows Settings › Agents: `folders` are the agent's connected folders, empty when it is off.
    func agentChanged(folders: [String]) {
        let on = !folders.isEmpty
        var next = limits
        next.setOwnFolders(folders)
        guard on != agentOn || next.folders != limits.folders else { return }
        agentOn = on
        if !on {
            next.clearReads()
            cancelSignIn()
        }
        update(next)
        restart()
    }

    func setOn(_ on: Bool) {
        var next = limits
        next.setOn(on)
        cancelSignIn()
        update(next)
        restart()
    }

    func choose(accountID: String) {
        var next = limits
        next.choose(accountID: accountID)
        cancelSignIn()
        update(next)
    }

    /// Reads again after a refused Keychain read; the user's click is what allows a new prompt.
    func retry() {
        var next = limits
        next.clearRefusals()
        update(next)
        restart()
    }

    /// Opens the browser to sign in to the chosen account, or to any other with `adding`.
    func startSignIn(adding: Bool = false) {
        cancelSignIn()
        guard isShown, let reader else { return }
        guard let folder = service.makeFolder() else {
            signIn = .failed("Herdly couldn't make a folder for this sign-in.")
            return
        }
        let control = UsageSignInControl()
        signInControl = control
        wanted = adding ? nil : limits.settings.choice?.account
        signIn = .starting
        Task { [service] in
            let outcome = await service.signIn(folder, control) { link in
                Task { @MainActor [weak self] in
                    guard let self, self.signInControl === control, self.signIn == .starting else { return }
                    self.signIn = .waiting(link)
                }
            }
            guard self.signInControl === control, outcome == .succeeded else {
                _ = await service.signOut(folder)
                guard self.signInControl === control else { return }
                let ending: SignIn? = switch outcome {
                case nil: .failed("Herdly couldn't find the program that signs in.")
                case .timedOut?: .failed("The sign-in took too long.")
                case .cancelled?: nil
                default: .failed(self.sentCode ? "That code wasn't accepted. Sign in again for a new one." : "The sign-in didn't finish.")
                }
                self.endSignIn(ending)
                return
            }
            self.signIn = .finishing
            await self.finish(await reader(folder), folder: folder, control: control)
        }
    }

    private func finish(_ read: UsageFolderRead<Reading>, folder: String, control: UsageSignInControl) async {
        let current = signInControl === control && isShown
        guard current, let account = read.account, wanted == nil || wanted?.id == account.id else {
            if current {
                if let account = read.account, let wanted {
                    endSignIn(.otherAccount(signedIn: account.name, wanted: limits.label(wanted)))
                } else if case .other(let message)? = read.problem {
                    endSignIn(.failed(message))
                } else {
                    endSignIn(.failed("Herdly couldn't read the account you signed in to."))
                }
            }
            _ = await service.signOut(folder)
            return
        }
        var next = limits
        let replaced = next.signedIn(account, folder: folder, read: read)
        endSignIn(nil)
        update(next)
        restart()
        for folder in replaced { _ = await service.signOut(folder) }
    }

    private func endSignIn(_ result: SignIn?) {
        signInControl = nil
        wanted = nil
        codeIsIncomplete = false
        sentCode = false
        signIn = result
    }

    func cancelSignIn() {
        signInControl?.cancel()
        endSignIn(nil)
    }

    /// Sends the code the copied link's page showed. True when it was whole and sent.
    @discardableResult
    func submit(code pasted: String) -> Bool {
        guard case .waiting? = signIn, let signInControl else { return false }
        let code = ClaudeSignIn.code(pasted)
        codeIsIncomplete = code == nil
        guard let code else { return false }
        signInControl.send(code)
        sentCode = true
        signIn = .finishing
        return true
    }

    /// Signs Herdly out of an account it was signed in to from here; the user's own logins are untouched.
    func signOut(accountID: String) async {
        cancelSignIn()
        var next = limits
        let folders = next.signOut(accountID: accountID)
        update(next)
        restart()
        for folder in folders { _ = await service.signOut(folder) }
    }

    /// Stops reading for good: Herdly is quitting or being uninstalled.
    func stop() {
        cancelSignIn()
        polling?.cancel()
        polling = nil
        reader = nil
    }

    /// A fixed reading for preview launches, which never read a login.
    func preview(_ reading: Reading?) {
        var next = AgentUsageLimits<Reading>(settings: .init(isOn: true), ownFolders: ["preview"])
        if let reading { next.apply(.reading(UsageAccount(id: "preview", name: "Preview"), reading), folder: "preview") }
        limits = next
        agentOn = true
    }

    private func update(_ next: AgentUsageLimits<Reading>) {
        let changed = next.settings != limits.settings
        if next != limits { limits = next }
        if changed { save(next.settings) }
    }

    private func restart() {
        polling?.cancel()
        polling = nil
        guard isShown else {
            reader = nil
            return
        }
        let read = reader ?? makeReader()
        reader = read
        polling = Task { [weak self] in
            while !Task.isCancelled {
                // First, so the desktop app's account is the one chosen when there is none.
                guard let service = self?.service else { return }
                let desktop = await service.desktopAccount()
                guard !Task.isCancelled, let model = self else { return }
                var next = model.limits
                next.setDesktopAccount(desktop)
                model.update(next)
                for folder in self?.limits.pollableFolders ?? [] {
                    let result = await read(folder)
                    guard !Task.isCancelled, let self else { return }
                    var next = self.limits
                    next.apply(result, folder: folder)
                    self.update(next)
                }
                guard let wait = self?.limits.nextPoll else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }
}

/// Where each agent's usage choices are kept.
enum UsageLimitsStore {
    static let claudeKey = "usageLimits.claude"
    static let codexKey = "usageLimits.codex"
    /// "Read usage with my Claude login", the opt-in this replaced.
    static let claudeLoginKey = "claudeAccountUsage"

    static func load(_ key: String, from defaults: UserDefaults) -> UsageLimitsSettings {
        if let data = defaults.data(forKey: key),
           let settings = try? JSONDecoder().decode(UsageLimitsSettings.self, from: data) { return settings }
        // Someone who had let Herdly read their Claude login keeps their ring; everyone else starts off.
        return UsageLimitsSettings(isOn: key == claudeKey && defaults.bool(forKey: claudeLoginKey))
    }

    static func save(_ settings: UsageLimitsSettings, _ key: String, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
    }
}

extension Companion {
    nonisolated static var defaultClaudeFolder: String { homeFolder(".claude") }
    nonisolated static var defaultCodexFolder: String { homeFolder(".codex") }

    nonisolated private static func homeFolder(_ name: String) -> String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name, isDirectory: true).standardizedFileURL.path
    }

    /// Loads the saved choices and follows Settings › Agents; preview and probe launches never call this.
    func startUsageLimits() {
        guard usageObservations.isEmpty else { return }
        let defaults = UserDefaults.standard
        objectWillChange.send()
        let support = setupRoots.helperDirectory
        let folders = Self.usageAccountFolders(support: support)
        let claudeSignIns = Self.claudeSignIns(support: support)
        let codexSignIns = Self.codexSignIns(support: support) { @MainActor [weak self] in self?.setupCapabilities.desktopPath }
        let claudeSettings = UsageLimitsStore.load(UsageLimitsStore.claudeKey, from: defaults)
        let codexSettings = UsageLimitsStore.load(UsageLimitsStore.codexKey, from: defaults)
        claudeLimits = AgentUsageModel(
            settings: claudeSettings,
            save: { UsageLimitsStore.save($0, UsageLimitsStore.claudeKey, to: defaults) },
            service: claudeSignIns,
            makeReader: {
                let client = ClaudeAccountUsageClient(defaultFolder: Companion.defaultClaudeFolder) { folder in
                    guard folders.claude.contains(folder) else { return false }
                    await UsageSignInService.renewClaude(folder: folder)
                    return true
                }
                return { await client.read(folder: $0) }
            })
        codexLimits = AgentUsageModel(
            settings: codexSettings,
            save: { UsageLimitsStore.save($0, UsageLimitsStore.codexKey, to: defaults) },
            service: codexSignIns,
            makeReader: { [weak self] in
                let desktop = self?.setupCapabilities.desktopPath
                return { folder in
                    await CodexAccountUsageClient.read(folder: folder,
                                                       executable: CodexSetupDetection.cliExecutable(desktopPath: desktop))
                }
            })
        // Sign-ins Herdly quit in the middle of.
        let unfinished = (folders.claude.all().filter { folder in !claudeSettings.signIns.contains { $0.folder == folder } },
                          folders.codex.all().filter { folder in !codexSettings.signIns.contains { $0.folder == folder } })
        Task.detached {
            for folder in unfinished.0 { _ = await claudeSignIns.signOut(folder) }
            for folder in unfinished.1 { _ = await codexSignIns.signOut(folder) }
        }
        // The strip observes the companion, so a change to either agent's limits redraws it.
        let redraw: () -> Void = { [weak self] in self?.objectWillChange.send() }
        usageObservations = [
            // A sign-in waits for its browser page even after Herdly is gone, so it is stopped here.
            NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.claudeLimits.stop()
                    self?.codexLimits.stop()
                }
            },
            claudeLimits.objectWillChange.sink(receiveValue: redraw),
            codexLimits.objectWillChange.sink(receiveValue: redraw),
            claude.$roots.sink { [weak self] roots in
                let folders = roots.filter(\.installed).map(\.url.standardizedFileURL.path)
                MainActor.assumeIsolated { self?.claudeLimits.agentChanged(folders: folders) }
            },
            $setupInstalled.sink { [weak self] installed in
                MainActor.assumeIsolated { self?.codexLimits.agentChanged(folders: installed ? [Companion.defaultCodexFolder] : []) }
            }
        ]
    }

    nonisolated static func usageAccountFolders(support: URL) -> (claude: UsageAccountFolders, codex: UsageAccountFolders) {
        (UsageAccountFolders(support: support, agent: "claude"), UsageAccountFolders(support: support, agent: "codex"))
    }

    nonisolated static func claudeSignIns(support: URL) -> UsageSignInService { .claude(folders: usageAccountFolders(support: support).claude) }

    nonisolated static func codexSignIns(support: URL, desktopPath: @escaping @Sendable () async -> String?) -> UsageSignInService {
        .codex(folders: usageAccountFolders(support: support).codex) {
            CodexSetupDetection.cliExecutable(desktopPath: await desktopPath())
        }
    }

    /// Signs out of every account under Usage; used by Uninstall. False when something of a login is left.
    nonisolated static func signOutUsageAccounts(support: URL, desktopPath: String?) async -> Bool {
        let folders = usageAccountFolders(support: support)
        let claude = claudeSignIns(support: support), codex = codexSignIns(support: support) { desktopPath }
        var clean = true
        for folder in folders.claude.all() where await !claude.signOut(folder) { clean = false }
        for folder in folders.codex.all() where await !codex.signOut(folder) { clean = false }
        return clean
    }
}
