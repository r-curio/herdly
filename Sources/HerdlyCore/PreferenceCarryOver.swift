import Foundation

/// The one-time carry-over of settings from the pre-launch bundle identifier (#420).
///
/// Herdly ran as `dev.rcurio.herdly.prototype` until the identifier lost its suffix before launch.
/// macOS keys preferences by bundle identifier, so without this step the renamed app would start
/// with default settings. The rule is deliberately narrow: it copies preference keys only, runs
/// once per user, and never replaces a value already set under the new identifier. Automation
/// grants and the login item are keyed by macOS and are not carried over.
public enum PreferenceCarryOver {
    /// The preferences domain the app used before the rename.
    public static let formerDomain = "dev.rcurio.herdly.prototype"
    /// Written to the new domain once the carry-over has run, whether or not anything was copied.
    public static let completedKey = "preferencesCarriedOverFromPrototype"

    /// The values to write into the current domain, or nil when the carry-over already ran.
    ///
    /// - Parameters:
    ///   - former: the former domain's persisted values; nil or empty when it does not exist.
    ///   - current: the current domain's persisted values.
    /// - Returns: every former key that the current domain does not hold, plus `completedKey`.
    ///   An empty or missing former domain still returns `completedKey`, so a fresh install
    ///   never looks at the former domain again.
    public static func values(former: [String: Any]?, current: [String: Any]) -> [String: Any]? {
        guard current[completedKey] == nil else { return nil }
        var copied: [String: Any] = [:]
        for (key, value) in former ?? [:] where key != completedKey && current[key] == nil {
            copied[key] = value
        }
        copied[completedKey] = true
        return copied
    }
}
