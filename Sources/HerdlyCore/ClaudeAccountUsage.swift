import Foundation

/// Claude usage read with the user's own Claude Code login, for people who use Claude Code only in
/// Claude Desktop, where no status line runs to report it (`docs/claude-usage.md`). Off unless the
/// user turns it on in Settings › General › Usage.
///
/// The endpoint is the one Claude's own usage page uses. It is not documented by Anthropic and may
/// change or stop answering; every doubt reads unavailable, never an estimate. Herdly only reads the
/// access token Claude Code saved and never refreshes it: refreshing would rotate the login Claude
/// Code itself depends on. An expired token waits for Claude Code to refresh it.
public enum ClaudeAccountUsage {
    /// The Keychain generic-password service under which Claude Code saves its login on macOS.
    public static let keychainService = "Claude Code-credentials"
    public static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    public static let betaHeader = "oauth-2025-04-20"
    /// The reading's root scope; it never matches a Claude folder's path.
    public static let sourceScope = "claude-account"
    /// Account readings come from no session; this stands in for one so `current(now:)` accepts them.
    public static let sessionID = "claude-account"
    /// Seconds between requests while the reading succeeds, and after a failure.
    public static let pollInterval: Double = 300
    public static let retryInterval: Double = 600
    public static let maximumCredentialBytes = 64 * 1024
    public static let maximumResponseBytes = 64 * 1024

    public enum Credential: Equatable, Sendable {
        case token(String)
        /// Claude Code's saved access token has expired; it refreshes it on its next request.
        case expired
        case malformed
    }

    /// The access token in Claude Code's saved login (`claudeAiOauth.accessToken`), unless it has
    /// expired by `now` (seconds; `expiresAt` is saved in milliseconds). A token without an expiry is
    /// used and fails at the server if stale.
    public static func credential(_ data: Data, now: Double) -> Credential {
        guard data.count <= maximumCredentialBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = object["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty,
              !token.contains(where: { $0.isWhitespace || $0.isNewline }) else { return .malformed }
        if let expiresAt = (oauth["expiresAt"] as? NSNumber)?.doubleValue, expiresAt.isFinite,
           expiresAt / 1000 <= now {
            return .expired
        }
        return .token(token)
    }

    /// The reading in a 200 response: `five_hour` and `seven_day`, each `utilization` (0–100) and an
    /// ISO 8601 `resets_at`. A missing, null or malformed window is left out; a body with neither
    /// window, or not an object, reads nil.
    public static func reading(_ data: Data, observedAt: Double) -> ClaudeUsageReading? {
        guard data.count <= maximumResponseBytes, observedAt.isFinite,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let fiveHour = window(object["five_hour"])
        let sevenDay = window(object["seven_day"])
        guard fiveHour != nil || sevenDay != nil else { return nil }
        return ClaudeUsageReading(sourceScope: sourceScope, sessionID: sessionID,
                                  fiveHour: fiveHour, sevenDay: sevenDay, observedAt: observedAt)
    }

    private static func window(_ value: Any?) -> ClaudeUsageWindow? {
        guard let value = value as? [String: Any],
              let used = (value["utilization"] as? NSNumber)?.doubleValue,
              let resetsText = value["resets_at"] as? String,
              let resets = date(resetsText),
              used.isFinite, used >= 0, used <= 100 else { return nil }
        return ClaudeUsageWindow(usedPercentage: used, resetsAt: resets)
    }

    private static func date(_ text: String) -> Double? {
        guard text.utf8.count <= 64 else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date.timeIntervalSince1970 }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)?.timeIntervalSince1970
    }

    /// What a request's outcome means for the Settings line. A 401 or 403 means the saved login no
    /// longer works; Herdly asks the user to sign in to Claude again rather than repairing it.
    public static func status(httpStatus: Int, reading: ClaudeUsageReading?) -> Status {
        switch httpStatus {
        case 200: reading.map(Status.ready) ?? .unavailable("Claude's usage reply wasn't readable.")
        case 401, 403: .unavailable("Claude didn't accept your login. Open Claude to sign in again.")
        case 429: .unavailable("Claude is limiting usage requests. Herdly will try again later.")
        default: .unavailable("Claude's usage service answered \(httpStatus).")
        }
    }

    public enum Status: Equatable, Sendable {
        case off
        case checking
        case ready(ClaudeUsageReading)
        case unavailable(String)

        public var reading: ClaudeUsageReading? {
            if case let .ready(reading) = self { reading } else { nil }
        }

        /// The line under the switch; nil while off.
        public var detail: String? {
            switch self {
            case .off: nil
            case .checking: "Reading usage…"
            case .ready: "Reading usage from your Claude login."
            case let .unavailable(message): message
            }
        }
    }

    public static let noLogin = "No Claude Code login found. Sign in to Claude Code first."
    public static let keychainDenied = "Herdly wasn't allowed to read your Claude Code login."
    public static let expiredLogin = "Your Claude Code login has expired. Use Claude once and Herdly will read it again."
    public static let malformedLogin = "Herdly couldn't read your Claude Code login."
}
