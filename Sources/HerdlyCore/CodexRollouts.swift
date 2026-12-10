import Foundation

/// Finds the newest session rollouts for the readers that follow Codex sessions.
public enum CodexRollouts {
    /// Only the end of a rollout is read.
    public static let tailBytes = 512 * 1024
    /// Newest rollouts inspected before giving up, and day directories walked to find them.
    public static let maximumFiles = 8
    public static let maximumDays = 14

    public static func defaultRoot(codexHome: URL) -> URL {
        codexHome.appendingPathComponent("sessions", isDirectory: true)
    }

    /// Rollouts from the newest day directories, newest modification first, at most `limit`
    /// (`RolloutDays`, which lists a directory again only when it changed). This is the one place
    /// the readers' wall clock for `RolloutDays` is taken.
    static func newestRollouts(root: URL, limit: Int = maximumFiles) -> [(url: URL, modified: Date)] {
        RolloutDays.newest(root: root, limit: limit, now: Date().timeIntervalSince1970)
    }

    /// An open handle and the size of a regular, non-symlinked file; nil for anything else.
    static func regularFile(_ url: URL) -> (handle: FileHandle, size: Int)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              let size = (attributes[.size] as? NSNumber)?.intValue,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        return (file, size)
    }
}
