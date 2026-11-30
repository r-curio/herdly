import Foundation

/// Claude usage read with the user's own Claude Code login, for people who use Claude Code only in
/// Claude Desktop, where no status line runs to report it (`docs/claude-usage.md`). Off unless the
/// user turns it on in Settings › General › Usage.
///
/// The endpoint is the one Claude's own usage page uses. It is not documented by Anthropic and may
/// change or stop answering; every doubt reads unavailable, never an estimate. Herdly only reads the
/// access token Claude Code saved and never refreshes it: refreshing would rotate the login Claude
/// Code itself depends on. An expired token waits for Claude Code to refresh it.
///
/// Herdly reads the login through `/usr/bin/security`, the tool Claude Code saves it with. Claude Code
/// rewrites the Keychain item whenever it refreshes its token, and the rewritten item trusts only that
/// tool, so a direct Keychain read would ask for the login password after every refresh even after
/// "Always Allow". The token is kept in memory until it expires or Claude refuses it, and a refused
/// read stops reading until the user asks again: background polls never repeat a Keychain prompt.
public enum ClaudeAccountUsage {
    /// The Keychain generic-password service under which Claude Code saves its login on macOS.
    public static let keychainService = "Claude Code-credentials"
    /// Claude Code saves its login with this tool, so the item always trusts it (see the type comment).
    public static let securityTool = "/usr/bin/security"
    public static let securityArguments = ["find-generic-password", "-s", keychainService, "-w"]
    /// `security` exits with this when no item matches (`errSecItemNotFound`).
    public static let securityItemNotFound: Int32 = 44
    /// Seconds a read may take. Long enough for the user to answer a Keychain prompt if `security` shows
    /// one; a read still running then is stopped and counts as refused.
    public static let readTimeout: Double = 120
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

    /// What one read of the saved login found.
    public enum LoginRead: Equatable, Sendable {
        case saved(Data)
        case missing
        /// The read was refused, cancelled, timed out or failed: Herdly stops until the user asks again.
        case refused
    }

    /// The outcome of `security find-generic-password -w`: the saved login on stdout with a trailing
    /// newline, exit 44 when there is none, and any other exit (or stop) when the read didn't succeed.
    public static func loginRead(exitStatus: Int32, output: Data) -> LoginRead {
        switch exitStatus {
        case 0:
            var saved = output
            while let last = saved.last, last == UInt8(ascii: "\n") || last == UInt8(ascii: "\r") {
                saved.removeLast()
            }
            return .saved(saved)
        case securityItemNotFound: return .missing
        default: return .refused
        }
    }

    /// An access token kept in memory between polls. The refresh token is never kept.
    public struct AccessToken: Equatable, Sendable {
        public let value: String
        /// Seconds since 1970, or nil when the saved login gave no expiry.
        public let expiresAt: Double?

        public init(value: String, expiresAt: Double?) {
            self.value = value
            self.expiresAt = expiresAt
        }

        /// Whether the token can still be sent at `now`, or the Keychain must be read again.
        public func isUsable(now: Double) -> Bool {
            expiresAt.map { now < $0 } ?? true
        }
    }

    public enum Credential: Equatable, Sendable {
        case token(AccessToken)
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
        var expiry: Double?
        if let expiresAt = (oauth["expiresAt"] as? NSNumber)?.doubleValue, expiresAt.isFinite {
            expiry = expiresAt / 1000
        }
        let access = AccessToken(value: token, expiresAt: expiry)
        return access.isUsable(now: now) ? .token(access) : .expired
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
        /// The Keychain read was refused. Reading stops until the user asks to try again, so no
        /// background poll ever repeats a Keychain prompt.
        case refused

        /// Seconds until the next poll, or nil when polling stops until the user asks again.
        public var nextPoll: Double? {
            switch self {
            case .off, .refused: nil
            case .ready: ClaudeAccountUsage.pollInterval
            case .checking, .unavailable: ClaudeAccountUsage.retryInterval
            }
        }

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
            case .refused: ClaudeAccountUsage.keychainDenied
            }
        }
    }

    public static let noLogin = "No Claude Code login found. Sign in to Claude Code first."
    public static let keychainDenied = "Herdly wasn't allowed to read your Claude Code login. Try again to allow it."
    public static let expiredLogin = "Your Claude Code login has expired. Use Claude once and Herdly will read it again."
    public static let malformedLogin = "Herdly couldn't read your Claude Code login."
}
