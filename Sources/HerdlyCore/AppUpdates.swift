import Foundation

/// Why this copy of Herdly never checks for updates.
public enum UpdateBlock: Equatable, Sendable {
    /// A preview, probe or smoke-test launch.
    case notInteractive
    /// Ad-hoc, development or Developer ID signed without notarization, or altered since signing.
    case notNotarized
    /// No feed address, or not a plain https one.
    case noFeed
    /// No usable update signing key.
    case noKey
}

/// Whether Herdly may look for a new version of itself (ADR 0029). `AgentUpdates` is about the agents.
public enum UpdatePolicy {
    /// What macOS must confirm about the running app: Herdly's identifier, an Apple-issued Developer ID
    /// Application certificate, and a notarization ticket.
    public static let requirement = "identifier \"dev.rcurio.herdly\" and anchor apple generic"
        + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
        + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and notarized"

    /// Nil when updates may run. Anything missing or malformed keeps them off.
    public static func block(interactive: Bool, notarized: Bool, feed: String?, publicKey: String?) -> UpdateBlock? {
        guard interactive else { return .notInteractive }
        guard notarized else { return .notNotarized }
        guard let feed, let url = URLComponents(string: feed), url.scheme == "https",
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return .noFeed }
        guard let publicKey, Data(base64Encoded: publicKey)?.count == 32 else { return .noKey }
        return nil
    }
}

/// The words of the menu item and Settings › General › Updates.
public enum UpdatePresentation {
    public static func menuTitle(found version: String?) -> String {
        version.map { "Update to \($0)" } ?? "Check for Updates"
    }

    /// The row under the switch: the update waiting for the user, else when Herdly last checked.
    public static func status(found version: String?, lastChecked: Date?, now: Date,
                              calendar: Calendar = .current, locale: Locale = .current) -> String {
        if let version { return "Herdly \(version) is available" }
        guard let lastChecked else { return "Never checked" }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        style = style.hour().minute()
        if calendar.isDate(lastChecked, inSameDayAs: now) { return "Last checked today \(lastChecked.formatted(style))" }
        return "Last checked \(lastChecked.formatted(style.day().month(.abbreviated)))"
    }

    public static func buttonTitle(found version: String?) -> String { version == nil ? "Check Now" : "Show Update" }
}
