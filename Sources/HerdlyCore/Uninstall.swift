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

    /// Undo Setup. A file that was deleted has nothing of Herdly's left in it; one that only can't be
    /// reached may, so that throws.
    public func disconnect() throws {
        switch self {
        case .codex(let roots):
            let config = try AgentFile.exists(roots.configURL, record: roots.stateURL)
            let hooks = try AgentFile.exists(roots.hooksURL, record: roots.stateURL)
            guard config || hooks else { return }
            _ = try CodexSetupInstaller().undo(roots: roots, allowingMissingFiles: true)
        case .claude(let roots):
            guard try AgentFile.exists(roots.settingsURL, record: roots.stateURL) else { return }
            _ = try ClaudeSetupInstaller().undo(roots: roots)
        }
    }
}

/// Tells an agent's file that was deleted from one on a drive that isn't connected or in a folder
/// Herdly may not look in, which `FileManager.fileExists` reports alike.
enum AgentFile {
    private struct Unreachable: LocalizedError { let errorDescription: String? }

    /// False only when the file is gone. `record` is the install record to name when it can't be reached.
    static func exists(_ file: URL, record: URL, volumes: String = "/Volumes") throws -> Bool {
        var info = stat()
        if lstat(file.path, &info) == 0 { return true }
        guard errno == ENOENT || errno == ENOTDIR else { throw unreachable(file, record) }
        // The nearest folder that is there says why the file isn't.
        var folder = file.deletingLastPathComponent().standardizedFileURL
        while lstat(folder.path, &info) != 0 {
            guard errno == ENOENT || errno == ENOTDIR, folder.path != "/" else { throw unreachable(file, record) }
            folder.deleteLastPathComponent()
        }
        // A link to nowhere, or a drive missing from /Volumes.
        guard stat(folder.path, &info) == 0, folder.path != volumes else { throw unreachable(file, record) }
        return false
    }

    private static func unreachable(_ file: URL, _ record: URL) -> Unreachable {
        func short(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }
        return Unreachable(errorDescription: "Herdly can’t reach \(short(file)). Connect its drive or allow access to its folder, "
            + "then try again. If it’s gone for good, delete \(short(record)) first.")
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

    /// Herdly's hooks or status line that undoing `targets` would leave in an agent's file, as when an
    /// install record was lost or settings were copied between folders. Checked before any undo: each
    /// deletes a helper, and these would be left calling it.
    public func strandedHooks(_ targets: [UninstallTarget]) -> UninstallProblem? {
        var codexRecorded = false
        var claudeRecorded: [String: ClaudeSetupRoots] = [:]
        for target in targets {
            switch target {
            case .codex: codexRecorded = true
            case .claude(let roots): claudeRecorded[roots.configDirectory.standardizedFileURL.path] = roots
            }
        }
        // An undo that can't work out what it would leave reports its own reason when it runs.
        if let problem = stranded("Codex", codex.hooksURL, read: {
            codexRecorded ? (try? CodexSetupInstaller().hooksAfterUndo(roots: codex)) ?? Data()
                : try contents(codex.hooksURL)
        }) { return problem }
        var seen: Set<String> = []
        for folder in listedClaude + claudeRecorded.values.map(\.configDirectory).sorted(by: { $0.path < $1.path }) {
            let path = folder.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            let settings = folder.appendingPathComponent("settings.json")
            if let problem = stranded(UninstallTarget.claudeName(folder, home: home.path), settings, read: {
                guard let roots = claudeRecorded[path] else { return try contents(settings) }
                return (try? ClaudeSetupInstaller().settingsAfterUndo(roots: roots)) ?? Data()
            }) { return problem }
        }
        return nil
    }

    private func stranded(_ agent: String, _ file: URL, read: () throws -> Data) -> UninstallProblem? {
        let path = (file.path as NSString).abbreviatingWithTildeInPath
        guard let data = try? read() else {
            return UninstallProblem(agent: agent, reason: "Herdly can’t read \(path) to check it for Herdly’s hooks.")
        }
        guard let entries = helperEntries(in: data) else { return nil }
        return UninstallProblem(agent: agent, reason: "\(path) has \(entries) that run HerdlyHook, but Herdly has no record of "
                                + "adding them. Remove them from that file, then try again.")
    }

    /// Empty when there is no file to read; throws when there is one and it can't be read.
    private func contents(_ file: URL) throws -> Data {
        guard FileManager.default.fileExists(atPath: file.path) else { return Data() }
        guard try file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnknown)
        }
        return try Data(contentsOf: file)
    }

    /// Looks only where an agent runs commands, so a permission rule or note naming the helper doesn't count.
    private func helperEntries(in data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(decoding: data, as: UTF8.self).contains("HerdlyHook") ? "entries" : nil
        }
        // Commands hold the path shell-quoted, which changes an apostrophe in it.
        let paths = [support.path + "/", support.path.replacingOccurrences(of: "'", with: "'\\''") + "/"]
        func found(_ value: Any?) -> Bool {
            switch value {
            case let text as String: text.contains("HerdlyHook") && paths.contains { text.contains($0) }
            case let list as [Any]: list.contains { found($0) }
            case let table as [String: Any]: table.values.contains { found($0) }
            default: false
            }
        }
        return switch (found(object["hooks"]), found(object["statusLine"])) {
        case (true, true): "hooks and a status line"
        case (true, false): "hooks"
        case (false, true): "status line settings"
        case (false, false): nil
        }
    }
}
