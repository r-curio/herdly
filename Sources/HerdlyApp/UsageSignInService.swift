import AppKit
import HerdlyCore

/// How one agent signs in to an account for Herdly and out again, always in a folder of Herdly's own.
struct UsageSignInService: Sendable {
    /// Whether the copied link ends in a code to paste back.
    var acceptsCode = false
    /// Nil when the agent's program isn't on this Mac.
    var signIn: @Sendable (_ folder: String, _ control: UsageSignInControl,
                           _ link: @escaping @Sendable (URL) -> Void) async -> UsageSignInProcess.Outcome?
    /// Signs out and deletes the folder. False when something of the login is left.
    var signOut: @Sendable (_ folder: String) async -> Bool
    /// A new, empty folder for one sign-in.
    var makeFolder: @Sendable () -> String?
    /// The account the agent's desktop app uses, when that app keeps its login to itself.
    var desktopAccount: @Sendable () async -> UsageAccount? = { nil }

    /// No sign-in at all: previews and tests.
    static let none = UsageSignInService(signIn: { _, _, _ in nil }, signOut: { _ in true }, makeFolder: { nil })
}

/// Where Herdly keeps its sign-ins: one folder each under its own Application Support folder, named at
/// random and readable only by the user.
struct UsageAccountFolders: Sendable {
    let root: URL

    init(support: URL, agent: String) {
        root = support.appendingPathComponent("usage-accounts/\(agent)", isDirectory: true).standardizedFileURL
    }

    func make() -> String? {
        let folder = root.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        return folder.path
    }

    /// Only a direct child named by `make` is Herdly's to sign out of and delete.
    func contains(_ folder: String) -> Bool {
        let url = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL
        return url.deletingLastPathComponent().path == root.path && UUID(uuidString: url.lastPathComponent) != nil
    }

    func all() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            .map { root.appendingPathComponent($0, isDirectory: true).path }.filter(contains)
    }

    func delete(_ folder: String) -> Bool {
        guard contains(folder) else { return false }
        try? FileManager.default.removeItem(atPath: folder)
        return !FileManager.default.fileExists(atPath: folder)
    }
}

extension UsageSignInService {
    static func claude(folders: UsageAccountFolders) -> UsageSignInService {
        UsageSignInService(
            acceptsCode: true,
            signIn: { folder, control, link in
                guard folders.contains(folder), let executable = await claudeProgram() else { return nil }
                return await UsageSignInProcess.run(claudeCommand(executable, ClaudeSignIn.arguments, folder: folder),
                                                    control: control, event: ClaudeSignIn.event, link: link)
            },
            signOut: { folder in
                guard folders.contains(folder) else { return false }
                if let executable = await claudeProgram() {
                    var command = claudeCommand(executable, ClaudeSignIn.signOutArguments, folder: folder)
                    command.timeout = ClaudeSignIn.renewTimeout
                    _ = await UsageSignInProcess.run(command)
                }
                // Whatever Claude Code did, the saved login must not outlive its folder.
                let service = ClaudeAccountUsage.keychainService(folder: folder, defaultFolder: Companion.defaultClaudeFolder)
                let cleared = await Task.detached {
                    let result = ClaudeSetupDetection.runBounded(URL(fileURLWithPath: ClaudeAccountUsage.securityTool),
                                                                 arguments: ["delete-generic-password", "-s", service], timeout: 10)
                    return result?.status == 0 || result?.status == ClaudeAccountUsage.securityItemNotFound
                }.value
                return folders.delete(folder) && cleared
            },
            makeFolder: { folders.make() },
            desktopAccount: {
                await Task.detached {
                    ClaudeDesktopAccount.read(
                        applicationSupport: ClaudeDesktopSessionIndex.defaultApplicationSupport,
                        claudeConfig: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json"),
                        now: Date())
                }.value
            })
    }

    /// Has Claude Code renew a sign-in nothing else uses. The caller reads the login again to see if it did.
    static func renewClaude(folder: String) async {
        guard let executable = await claudeProgram() else { return }
        var command = claudeCommand(executable, ClaudeSignIn.renewArguments, folder: folder)
        command.timeout = ClaudeSignIn.renewTimeout
        _ = await UsageSignInProcess.run(command)
    }

    private static func claudeProgram() async -> URL? {
        await Task.detached { ClaudeSetupDetection.claudeExecutable() ?? ClaudeDesktopCLI.executable() }.value
    }

    private static func claudeCommand(_ executable: URL, _ arguments: [String], folder: String) -> UsageSignInProcess.Command {
        .init(executable: executable, arguments: arguments,
              environment: ClaudeSignIn.environment(AgentUpdateRunner.environment(for: executable), folder: folder))
    }

    static func codex(folders: UsageAccountFolders, executable: @escaping @Sendable () async -> URL?) -> UsageSignInService {
        @Sendable func command(_ program: URL, _ input: Data, folder: String) -> UsageSignInProcess.Command {
            .init(executable: program, arguments: CodexAccountUsage.arguments,
                  environment: CodexSignIn.environment(AgentUpdateRunner.environment(for: program), folder: folder), input: input)
        }
        return UsageSignInService(
            signIn: { folder, control, link in
                guard folders.contains(folder), let program = await executable() else { return nil }
                return await UsageSignInProcess.run(command(program, CodexSignIn.requests(version: version), folder: folder),
                                                    control: control, event: CodexSignIn.event) { url in
                    // Codex leaves opening the page to its client.
                    DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                    link(url)
                }
            },
            signOut: { folder in
                guard folders.contains(folder) else { return false }
                if let program = await executable() {
                    var signOut = command(program, CodexSignIn.signOutRequests(version: version), folder: folder)
                    signOut.timeout = CodexAccountUsage.timeout
                    _ = await UsageSignInProcess.run(signOut, event: CodexSignIn.signedOut)
                }
                return folders.delete(folder)
            },
            makeFolder: { folders.make() })
    }

    private static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
}
