import Foundation
import HerdlyCore

/// The copy of Claude Code that Claude Desktop installs for its Code tab, for people who haven't installed
/// Claude Code themselves. It sits in a folder the user can write to, so it runs only with Anthropic's
/// signature intact.
enum ClaudeDesktopCLI {
    static let folders = ["claude-code", "claude-code-fixed"]
    static let requirement = "anchor apple generic and identifier \"com.anthropic.claude-code\" and certificate leaf[subject.OU] = \"Q6L2SF6YDW\""

    private struct Checked { let path: String, modified: Date?, valid: Bool }
    // `nonisolated(unsafe)`: read and written only while holding `lock`.
    nonisolated(unsafe) private static var checked: Checked?
    private static let lock = NSLock()

    /// The newest copy, or nil when there is none or its signature isn't right. Blocks while it checks.
    static func executable(applicationSupport: URL = ClaudeDesktopSessionIndex.defaultApplicationSupport) -> URL? {
        guard let app = newest(applicationSupport: applicationSupport) else { return nil }
        let executable = app.appendingPathComponent("Contents/MacOS/claude")
        let modified = (try? FileManager.default.attributesOfItem(atPath: executable.path))?[.modificationDate] as? Date
        lock.lock()
        defer { lock.unlock() }
        if let checked, checked.path == app.path, checked.modified == modified { return checked.valid ? executable : nil }
        let valid = TerminalSignature.valid(app.path, requirement) != nil
        checked = Checked(path: app.path, modified: modified, valid: valid)
        return valid ? executable : nil
    }

    /// `claude-code/<version>/<build>/claude.app` and `claude-code-fixed/<name>/claude.app`, by the app's
    /// own version.
    static func newest(applicationSupport: URL) -> URL? {
        let manager = FileManager.default
        func children(_ folder: URL) -> [URL] {
            ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).sorted().prefix(64)
                .map { folder.appendingPathComponent($0, isDirectory: true) }
        }
        let parents = folders.map { applicationSupport.appendingPathComponent($0, isDirectory: true) }.flatMap(children)
        return (parents + parents.flatMap(children)).compactMap { parent -> (app: URL, version: String)? in
            let app = parent.appendingPathComponent("claude.app", isDirectory: true)
            guard manager.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/claude").path) else { return nil }
            let info = SafeFile.read(app.appendingPathComponent("Contents/Info.plist"), limit: 64 * 1024)
                .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
            return (app, info?["CFBundleShortVersionString"] as? String ?? "0")
        }.max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }?.app
    }
}
