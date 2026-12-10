import Foundation

// Signing in to another account from Settings › General › Usage (docs/claude-usage.md, docs/codex-usage.md).
// The agent's own program does the sign-in, in a folder of Herdly's, and keeps the login; the user approves
// it in their browser. Herdly never sees a password, and the user's own logins are untouched.

/// What a line of the sign-in program's output means.
public enum UsageSignInEvent: Equatable, Sendable {
    /// The page to approve the sign-in on.
    case link(URL)
    case finished(Bool)
}

public enum UsageSignInRules {
    /// How long a sign-in waits for the user.
    public static let timeout: TimeInterval = 15 * 60
    public static let maximumLineBytes = 64 * 1024

    /// A sign-in page Herdly may open or copy: https on one of the agent's own hosts.
    static func link(_ text: String, hosts: [String]) -> URL? {
        guard text.utf8.count <= 8192, let url = URL(string: text), url.scheme == "https", url.user == nil, url.port == nil,
              let host = url.host?.lowercased(), hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        return url
    }
}

/// Claude Code's `claude auth login`. It opens the browser itself and finishes when the page returns to
/// this Mac. The link it prints is for any other browser or profile, and ends in a code to paste back.
public enum ClaudeSignIn {
    public static let arguments = ["auth", "login", "--claudeai"]
    public static let signOutArguments = ["auth", "logout"]
    /// Claude Code's own usage report: it needs a working login, so Claude Code renews an expired one
    /// first, and it asks no model, so it uses none of the plan.
    public static let renewArguments = ["-p", "/usage", "--output-format", "json", "--no-session-persistence",
                                        "--strict-mcp-config", "--tools", ""]
    public static let renewTimeout: TimeInterval = 30

    public static func event(line: Data) -> UsageSignInEvent? {
        let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return UsageSignInRules.link(text, hosts: ["claude.ai", "claude.com", "anthropic.com"]).map { .link($0) }
    }

    /// The pasted code ready to send, or nil when it isn't a whole one: two parts joined by "#".
    public static func code(_ pasted: String) -> String? {
        let code = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = code.split(separator: "#", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }), code.utf8.count <= 4096,
              code.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 0x20 && $0.value < 0x7f }) else { return nil }
        return code
    }

    /// The environment for Claude Code in one of Herdly's folders: none of the variables that would point
    /// it at another login, such as those Claude Desktop gives its own sessions.
    public static func environment(_ inherited: [String: String], folder: String) -> [String: String] {
        var environment = inherited.filter { !$0.key.hasPrefix("CLAUDE") && !$0.key.hasPrefix("ANTHROPIC") }
        environment["CLAUDE_CONFIG_DIR"] = folder
        return environment
    }
}

/// Codex's `account/login/start`, asked of its app server. Codex gives the link and Herdly opens it; the
/// page returns to this Mac from any browser, so there is no code.
public enum CodexSignIn {
    static let startID = 1

    public static func requests(version: String) -> Data {
        CodexAccountUsage.conversation(version: version, [["id": startID, "method": "account/login/start", "params": ["type": "chatgpt"]]])
    }

    public static func signOutRequests(version: String) -> Data {
        CodexAccountUsage.conversation(version: version, [["id": startID, "method": "account/logout"]])
    }

    public static func event(line: Data) -> UsageSignInEvent? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        if object["method"] as? String == "account/login/completed" {
            return .finished((object["params"] as? [String: Any])?["success"] as? Bool == true)
        }
        guard object["method"] == nil, (object["id"] as? NSNumber)?.intValue == startID else { return nil }
        guard let text = (object["result"] as? [String: Any])?["authUrl"] as? String,
              let link = UsageSignInRules.link(text, hosts: ["openai.com", "chatgpt.com"]) else { return .finished(false) }
        return .link(link)
    }

    /// Codex answered the sign-out, whether or not there was a login.
    public static func signedOut(line: Data) -> UsageSignInEvent? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any], object["method"] == nil,
              (object["id"] as? NSNumber)?.intValue == startID else { return nil }
        return .finished(object["result"] != nil)
    }

    public static func environment(_ inherited: [String: String], folder: String) -> [String: String] {
        var environment = inherited.filter { !$0.key.hasPrefix("CODEX") && !$0.key.hasPrefix("OPENAI") }
        environment["CODEX_HOME"] = folder
        return environment
    }
}
