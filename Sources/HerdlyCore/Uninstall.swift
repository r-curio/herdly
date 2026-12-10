import Foundation

// What Uninstall Herdly disconnects, and in which order (#527, product.md "Uninstall"). The only code that
// edits an agent's files is the Undo Setup each installer already has.

/// One agent folder Herdly set up, found from its install record rather than the Settings list: a Claude
/// folder can be taken off that list while its setup stays.
public enum UninstallTarget: Equatable, Sendable {
    case codex(CodexSetupRoots)
    case claude(ClaudeSetupRoots)

    /// "Codex", "Claude Code", or "Claude Code · ~/.claude-work" for an added folder.
    public func name(home: String) -> String {
        switch self {
        case .codex: "Codex"
        case .claude(let roots): Self.claudeName(roots.configDirectory, home: home)
        }
    }

    static func claudeName(_ folder: URL, home: String) -> String {
        let path = folder.standardizedFileURL.path
        if path == home + "/.claude" { return "Claude Code" }
        return "Claude Code · " + (path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path)
    }

    /// Undo Setup. When the agent's own files are gone there is nothing of Herdly's left in them.
    public func disconnect() throws {
        let manager = FileManager.default
        switch self {
        case .codex(let roots):
            guard [roots.configURL, roots.hooksURL].contains(where: { manager.fileExists(atPath: $0.path) }) else { return }
            _ = try CodexSetupInstaller().undo(roots: roots)
        case .claude(let roots):
            guard manager.fileExists(atPath: roots.settingsURL.path) else { return }
            _ = try ClaudeSetupInstaller().undo(roots: roots)
        }
    }
}

/// Why an agent stopped the uninstall.
public struct UninstallProblem: Error, Equatable, Sendable {
    public let agent: String
    public let reason: String

    public init(agent: String, reason: String) {
        self.agent = agent
        self.reason = reason
    }
}

/// Herdly's support folder and the agent folders it may have written to.
public struct UninstallFolders: Equatable, Sendable {
    public let home: URL
    public let support: URL
    public let codex: CodexSetupRoots
    /// The Claude folders in Settings. Folders with an install record are found without it.
    public let listedClaude: [URL]

    public init(home: URL, support: URL, codex: CodexSetupRoots, listedClaude: [URL]) {
        self.home = home
        self.support = support
        self.codex = codex
        self.listedClaude = listedClaude
    }

    private struct ClaudeRecord: Decodable { let rootPath: String }

    /// Codex, then each Claude folder, for every install record. A record that can't be read stops the
    /// uninstall, because deleting it would strand the hooks it describes.
    public func targets() throws -> [UninstallTarget] {
        let manager = FileManager.default
        var targets: [UninstallTarget] = []
        if manager.fileExists(atPath: codex.stateURL.path) { targets.append(.codex(codex)) }
        let claude = support.appendingPathComponent("claude", isDirectory: true)
        guard manager.fileExists(atPath: claude.path) else { return targets }
        let keys: [String]
        do { keys = try manager.contentsOfDirectory(atPath: claude.path).sorted() }
        catch { throw UninstallProblem(agent: "Claude Code", reason: error.localizedDescription) }
        for key in keys {
            let helper = support.appendingPathComponent("claude/\(key)", isDirectory: true)
            let record = helper.appendingPathComponent("install.json")
            guard manager.fileExists(atPath: record.path) else { continue }
            guard let data = try? Data(contentsOf: record),
                  let root = try? JSONDecoder().decode(ClaudeRecord.self, from: data), root.rootPath.hasPrefix("/") else {
                throw UninstallProblem(agent: "Claude Code", reason: "Herdly can't read its install record at \(record.path).")
            }
            targets.append(.claude(ClaudeSetupRoots(
                configDirectory: URL(fileURLWithPath: root.rootPath, isDirectory: true), helperDirectory: helper,
                eventsDirectory: support.appendingPathComponent("claude-events/\(key)", isDirectory: true))))
        }
        return targets
    }

    /// Herdly's hooks or status line still in an agent's file, as after its install record was lost. Undo
    /// Setup can't remove those, and deleting the helper would leave the agent calling a missing command.
    public func strandedHooks(after targets: [UninstallTarget]) -> UninstallProblem? {
        var files = [("Codex", codex.hooksURL)]
        var seen: Set<String> = []
        let recorded: [URL] = targets.compactMap { if case .claude(let roots) = $0 { roots.configDirectory } else { nil } }
        for folder in listedClaude + recorded where seen.insert(folder.standardizedFileURL.path).inserted {
            files.append((UninstallTarget.claudeName(folder, home: home.path), folder.appendingPathComponent("settings.json")))
        }
        for (agent, file) in files where runsHelper(file) {
            let path = (file.path as NSString).abbreviatingWithTildeInPath
            return UninstallProblem(agent: agent, reason: "Herdly's hooks are still in \(path), but its record of adding them is gone. "
                                    + "Remove the entries that run HerdlyHook from that file.")
        }
        return nil
    }

    /// Looks only where an agent runs commands, so a permission rule or note naming the helper doesn't count.
    private func runsHelper(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        func found(_ value: Any?) -> Bool {
            switch value {
            case let text as String: text.contains(support.path + "/") && text.contains("HerdlyHook")
            case let list as [Any]: list.contains { found($0) }
            case let table as [String: Any]: table.values.contains { found($0) }
            default: false
            }
        }
        return found(object["hooks"]) || found(object["statusLine"])
    }
}
