import CryptoKit
import Foundation

/// Claude usage read with the user's own Claude Code login: the strip's only source, because a login
/// says which account its limits belong to and a status line does not (`docs/claude-usage.md`). Off
/// unless the user turns Claude Code on in Settings › General › Usage.
///
/// The endpoint is the one Claude's own usage page uses. It is not documented by Anthropic and may
/// change or stop answering; every doubt reads unavailable, never an estimate. Herdly only reads the
/// access token Claude Code saved and never refreshes it itself: refreshing would rotate the login
/// Claude Code depends on. The user's own expired login waits for them to use Claude; for a sign-in made
/// from Settings, which nothing else uses, Herdly has Claude Code renew it (`ClaudeSignIn.renewArguments`).
///
/// Herdly reads the login through `/usr/bin/security`, the tool Claude Code saves it with. Claude Code
/// rewrites the Keychain item whenever it refreshes its token, and the rewritten item trusts only that
/// tool, so a direct Keychain read would ask for the login password after every refresh even after
/// "Always Allow". The token is kept in memory until it expires or Claude refuses it, and a refused
/// read stops reading until the user asks again: background polls never repeat a Keychain prompt.
public enum ClaudeAccountUsage {
    /// The Keychain generic-password service under which Claude Code saves the default folder's login on
    /// macOS. Any other folder (`CLAUDE_CONFIG_DIR`) adds the start of its path's SHA-256.
    public static let keychainService = "Claude Code-credentials"

    /// The service for one Claude folder, as Claude Code 2.1.333 names it: no suffix for the default
    /// folder, else "-" and the first 8 hex digits of the SHA-256 of the path, normalized to NFC.
    public static func keychainService(folder: String, defaultFolder: String) -> String {
        guard folder != defaultFolder else { return keychainService }
        let digest = SHA256.hash(data: Data(folder.precomposedStringWithCanonicalMapping.utf8))
        return keychainService + "-" + digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }
    /// Claude Code saves its login with this tool, so the item always trusts it (see the type comment).
    public static let securityTool = "/usr/bin/security"
    public static func securityArguments(service: String) -> [String] { ["find-generic-password", "-s", service, "-w"] }
    /// `security` exits with this when no item matches (`errSecItemNotFound`).
    public static let securityItemNotFound: Int32 = 44
    /// Seconds a read may take. Long enough for the user to answer a Keychain prompt if `security` shows
    /// one; a read still running then is stopped and counts as refused.
    public static let readTimeout: Double = 120
    public static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    /// Names the account and organization a token belongs to.
    public static let profileEndpoint = URL(string: "https://api.anthropic.com/api/oauth/profile")!
    public static let betaHeader = "oauth-2025-04-20"
    /// The reading's root scope; it never matches a Claude folder's path.
    public static let sourceScope = "claude-account"
    /// Account readings come from no session; this stands in for one so `current(now:)` accepts them.
    public static let sessionID = "claude-account"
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

    static func accountID(person: UUID, organization: UUID) -> String {
        "\(person.uuidString)/\(organization.uuidString)".lowercased()
    }

    /// The account in a 200 profile response. Limits belong to a person within an organization, so the ID
    /// joins `account.uuid` and `organization.uuid`; a reply without both can't be matched and reads nil.
    public static func account(_ data: Data) -> UsageAccount? {
        guard data.count <= maximumResponseBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = object["account"] as? [String: Any],
              let organization = object["organization"] as? [String: Any],
              let person = (account["uuid"] as? String).flatMap(UUID.init(uuidString:)),
              let group = (organization["uuid"] as? String).flatMap(UUID.init(uuidString:)) else { return nil }
        let email = UsageAccountText.clean(account["email"])
        return UsageAccount(id: accountID(person: person, organization: group),
                            name: UsageAccountText.clean(organization["name"]) ?? email ?? "Claude account", email: email)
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

    /// Why a reply that isn't a readable 200 gave nothing. A 401 or 403 means the saved login no longer
    /// works; Herdly never repairs the user's own.
    public static func problem(httpStatus: Int) -> UsageProblem {
        switch httpStatus {
        case 200: .other("Claude's usage reply wasn't readable.")
        case 401, 403: .expired
        case 429: .other("Claude is limiting usage requests. Herdly will try again later.")
        default: .other("Claude's usage service answered \(httpStatus).")
        }
    }

    public static let keychainDenied = "Herdly wasn't allowed to read your Claude Code login. Try again to allow it."
    public static let malformedLogin = UsageProblem.other("Herdly couldn't read your Claude Code login.")
    public static let unreachable = UsageProblem.other("Claude's usage service couldn't be reached.")
}

/// Account names come from a service and go into a menu: one line, bounded, never empty.
enum UsageAccountText {
    static func clean(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        let line = value.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? nil : String(line.prefix(80))
    }
}
