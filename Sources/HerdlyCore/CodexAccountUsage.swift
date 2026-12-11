import Foundation

/// Codex's account and usage limits, asked of Codex itself: Herdly runs `codex app-server` for one
/// folder, sends `account/read` and `account/rateLimits/read`, and closes it. Codex uses its own login;
/// Herdly never reads it. Shapes are from the schema of Codex 0.171.0-alpha.13.2 (docs/codex-usage.md);
/// anything unexpected is a problem, never an estimate.
public enum CodexAccountUsage {
    /// Plugin loading is off: it starts a marketplace download that closing would leave half-finished.
    public static let arguments = ["app-server", "-c", "features.plugins=false"]
    public static let timeout: Double = 20
    public static let maximumReplyBytes = 1024 * 1024
    /// Any of these marks a folder Codex has used, so Herdly never starts Codex in an unrelated folder,
    /// where it would create its own files.
    public static let folderMarkers = ["auth.json", "config.toml", "installation_id"]

    static let accountID = 1
    static let limitsID = 2

    /// The whole conversation, one JSON object per line.
    public static func requests(version: String) -> Data {
        conversation(version: version, [
            ["id": accountID, "method": "account/read", "params": ["refreshToken": false]],
            ["id": limitsID, "method": "account/rateLimits/read"]
        ])
    }

    /// The app server's greeting, then `messages`.
    static func conversation(version: String, _ messages: [[String: Any]]) -> Data {
        let greeting: [[String: Any]] = [
            ["id": 0, "method": "initialize", "params": ["clientInfo": ["name": "herdly", "title": "Herdly", "version": version]]],
            ["method": "initialized"]
        ]
        return (greeting + messages).reduce(into: Data()) { data, message in
            data.append((try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])) ?? Data())
            data.append(UInt8(ascii: "\n"))
        }
    }

    /// Collects the two replies from Codex's output, whatever order they come in.
    public struct Replies {
        private var account: [String: Any]?
        private var limits: [String: Any]?

        public init() {}

        public var complete: Bool { account != nil && limits != nil }

        public mutating func add(line: Data) {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any], object["method"] == nil,
                  let id = (object["id"] as? NSNumber)?.intValue else { return }
            if id == accountID { account = object }
            if id == limitsID { limits = object }
        }

        /// The account needs both the user ID and the account (workspace) ID: the same person can use two
        /// workspaces, and two people one workspace, each with limits of their own.
        public func read() -> UsageFolderRead<CodexUsageReading> {
            guard let result = account?["result"] as? [String: Any] else { return .failed(noAnswer) }
            guard let details = result["account"] as? [String: Any] else { return .failed(.signedOut) }
            guard details["type"] as? String == "chatgpt" else { return .failed(noLimits) }
            guard let limits = limits?["result"] as? [String: Any] else { return .failed(limitsUnavailable) }
            guard let user = identifier(result["userId"]), let workspace = identifier(limits["accountId"]) else {
                return .failed(unconfirmed)
            }
            let email = UsageAccountText.clean(details["email"])
            let name = [email, UsageAccountText.clean(details["workspaceName"])].compactMap { $0 }.joined(separator: " · ")
            let account = UsageAccount(id: "\(user)/\(workspace)", name: name.isEmpty ? "Codex account" : name, email: email)
            return reading(limits).map { .reading(account, $0) } ?? .unread(account, limitsUnavailable)
        }

        private func identifier(_ value: Any?) -> String? {
            guard let value = value as? String, !value.isEmpty, value.utf8.count <= 256 else { return nil }
            return value
        }
    }

    /// The plan's own limit. Codex also reports per-model limits, whose windows are not the plan's.
    static let planLimitID = "codex"

    /// The windows of the plan's limit: `rateLimitsByLimitId.codex`, or `rateLimits` when that is the
    /// plan's or names no limit. The weekly window is whichever of `primary` and `secondary` spans
    /// 10080 minutes and the five-hour one whichever spans 300.
    static func reading(_ result: [String: Any]) -> CodexUsageReading? {
        let single = result["rateLimits"] as? [String: Any]
        let singleIsPlan = (single?["limitId"] as? String ?? planLimitID) == planLimitID
        guard let limits = (result["rateLimitsByLimitId"] as? [String: Any])?[planLimitID] as? [String: Any]
                ?? (singleIsPlan ? single : nil) else { return nil }
        var weekly: CodexUsageWindow?
        var fiveHour: CodexUsageWindow?
        for key in ["primary", "secondary"] {
            guard let entry = limits[key] as? [String: Any],
                  let minutes = (entry["windowDurationMins"] as? NSNumber)?.intValue,
                  let used = (entry["usedPercent"] as? NSNumber)?.doubleValue, used.isFinite,
                  let resets = (entry["resetsAt"] as? NSNumber)?.doubleValue, resets.isFinite else { continue }
            let window = CodexUsageWindow(usedPercent: used, resetsAt: resets)
            if minutes == CodexUsageWindow.weeklyMinutes { weekly = weekly ?? window }
            else if minutes == CodexUsageWindow.fiveHourMinutes { fiveHour = fiveHour ?? window }
        }
        return weekly == nil && fiveHour == nil ? nil : CodexUsageReading(weekly: weekly, fiveHour: fiveHour)
    }

    public static let notInstalled = UsageProblem.other("Herdly couldn't find Codex on this Mac.")
    public static let noAnswer = UsageProblem.other("Codex didn't answer. Herdly will try again later.")
    public static let noLimits = UsageProblem.other("This Codex login has no ChatGPT plan limits to show.")
    public static let limitsUnavailable = UsageProblem.other("Codex couldn't read your limits. Herdly will try again later.")
    public static let unconfirmed = UsageProblem.other("Codex didn't say which account these limits belong to. Updating Codex may help.")
}
