import Foundation

/// Which account Claude Desktop uses, so it can be listed under Usage. Claude Desktop keeps its login to
/// itself and Herdly never reads it; its Code session folder is named by account and organization, which
/// is all this takes from it. Undocumented, so anything unexpected names no account.
public enum ClaudeDesktopAccount {
    /// An account not used for this long is no longer offered.
    public static let recent: TimeInterval = 30 * 24 * 60 * 60
    public static let maximumConfigBytes = 16 * 1024 * 1024
    public static let unnamed = "Claude Desktop account"

    /// The account of the most recently changed Code session.
    /// - Parameter claudeConfig: Claude Code's `~/.claude.json`, which names the account it last ran as;
    ///   used only for the name, and only when its IDs match.
    public static func read(applicationSupport: URL, claudeConfig: URL, now: Date) -> UsageAccount? {
        let root = applicationSupport.appendingPathComponent(ClaudeDesktopSessionIndex.directoryName, isDirectory: true)
        var latest: (account: UUID, organization: UUID, changed: Date)?
        var count = 0
        for person in ClaudeDesktopSessionIndex.directories(in: root) ?? [] {
            guard let account = UUID(uuidString: person.lastPathComponent) else { continue }
            for group in ClaudeDesktopSessionIndex.directories(in: person) ?? [] {
                guard let organization = UUID(uuidString: group.lastPathComponent) else { continue }
                let names = (try? FileManager.default.contentsOfDirectory(atPath: group.path)) ?? []
                for name in names where name.hasPrefix("local_") && name.hasSuffix(".json") {
                    count += 1
                    guard count <= ClaudeDesktopSessionIndex.maximumFiles else { return nil }
                    let file = group.appendingPathComponent(name)
                    guard let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                          latest.map({ changed > $0.changed }) ?? true else { continue }
                    latest = (account, organization, changed)
                }
            }
        }
        guard let latest, now.timeIntervalSince(latest.changed) < recent else { return nil }
        let id = ClaudeAccountUsage.accountID(person: latest.account, organization: latest.organization)
        return SafeFile.read(claudeConfig, limit: maximumConfigBytes).flatMap { named($0, id: id) } ?? UsageAccount(id: id, name: unnamed)
    }

    private static func named(_ config: Data, id: String) -> UsageAccount? {
        guard let object = try? JSONSerialization.jsonObject(with: config) as? [String: Any],
              let saved = object["oauthAccount"] as? [String: Any],
              let person = (saved["accountUuid"] as? String).flatMap(UUID.init(uuidString:)),
              let organization = (saved["organizationUuid"] as? String).flatMap(UUID.init(uuidString:)),
              ClaudeAccountUsage.accountID(person: person, organization: organization) == id,
              let name = UsageAccountText.clean(saved["organizationName"]) else { return nil }
        return UsageAccount(id: id, name: name, email: UsageAccountText.clean(saved["emailAddress"]))
    }
}
