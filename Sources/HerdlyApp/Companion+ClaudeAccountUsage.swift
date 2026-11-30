import Foundation
import HerdlyCore
import Security

// Claude usage from the user's own Claude Code login, for Claude Desktop users (no status line runs
// there). Off by default; Settings › General › Usage turns it on. Rules and parsing are HerdlyCore's
// (`ClaudeAccountUsage`); this file reads the Keychain, sends the request and schedules the next one.

/// Reads Claude Code's saved login from the Keychain and asks Claude's usage service for the current
/// windows. Runs off the main actor: the Keychain read can wait on the user's permission prompt.
enum ClaudeAccountUsageClient {
    static func fetch(now: @Sendable () -> Double = { Date().timeIntervalSince1970 }) async -> ClaudeAccountUsage.Status {
        let saved: Data
        switch readLogin() {
        case let .success(data): saved = data
        case let .failure(status): return .unavailable(status)
        }
        let token: String
        switch ClaudeAccountUsage.credential(saved, now: now()) {
        case let .token(value): token = value
        case .expired: return .unavailable(ClaudeAccountUsage.expiredLogin)
        case .malformed: return .unavailable(ClaudeAccountUsage.malformedLogin)
        }
        var request = URLRequest(url: ClaudeAccountUsage.endpoint, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(ClaudeAccountUsage.betaHeader, forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Herdly", forHTTPHeaderField: "User-Agent")
        // No cookies, cache or credential store: the token is sent only in this request's header.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .unavailable("Claude's usage service didn't answer.")
            }
            let reading = http.statusCode == 200 ? ClaudeAccountUsage.reading(data, observedAt: now()) : nil
            return ClaudeAccountUsage.status(httpStatus: http.statusCode, reading: reading)
        } catch {
            return .unavailable("Claude's usage service couldn't be reached.")
        }
    }

    private enum LoginRead { case success(Data), failure(String) }

    private static func readLogin() -> LoginRead {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: ClaudeAccountUsage.keychainService,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { return .failure(ClaudeAccountUsage.malformedLogin) }
            return .success(data)
        case errSecItemNotFound: return .failure(ClaudeAccountUsage.noLogin)
        default: return .failure(ClaudeAccountUsage.keychainDenied)
        }
    }
}

extension Companion {
    static let claudeAccountUsageKey = "claudeAccountUsage"

    /// Resumes the saved choice at launch; preview and probe launches never call this.
    func startClaudeAccountUsage() {
        setClaudeAccountUsage(UserDefaults.standard.bool(forKey: Self.claudeAccountUsageKey))
    }

    /// Turns reading on or off and remembers the choice. Off clears the reading at once; on reads now,
    /// then every `pollInterval` (or `retryInterval` after a failure) until turned off.
    func setClaudeAccountUsage(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.claudeAccountUsageKey)
        claudeAccountPoll?.cancel()
        claudeAccountPoll = nil
        guard enabled else {
            claudeAccountUsage = .off
            return
        }
        if claudeAccountUsage == .off { claudeAccountUsage = .checking }
        claudeAccountPoll = Task { [weak self] in
            while !Task.isCancelled {
                // Detached so the Keychain read and request never run on the main actor.
                let status = await Task.detached { await ClaudeAccountUsageClient.fetch() }.value
                guard !Task.isCancelled, let self else { return }
                // A failed request keeps nothing from an earlier success: the ring reads unavailable.
                if self.claudeAccountUsage != status { self.claudeAccountUsage = status }
                let wait = status.reading == nil ? ClaudeAccountUsage.retryInterval : ClaudeAccountUsage.pollInterval
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    var claudeAccountUsageEnabled: Bool { claudeAccountUsage != .off }

    /// Every Claude reading the strip chooses from: each folder's status-line reading, plus the
    /// account reading while it is on. `ClaudeUsageReading.newest` picks the most recent current one.
    var claudeUsageReadings: [ClaudeUsageReading] {
        Array(claudeUsage.values) + [claudeAccountUsage.reading].compactMap { $0 }
    }
}
