import Foundation
import HerdlyCore

// Claude usage from the user's own Claude Code login, for Claude Desktop users (no status line runs
// there). Off by default; Settings › General › Usage turns it on. Rules and parsing are HerdlyCore's
// (`ClaudeAccountUsage`); this file reads the Keychain, sends the request and schedules the next one.

/// Reads Claude Code's saved login through `/usr/bin/security` and asks Claude's usage service for the
/// current windows. Runs off the main actor: the read can wait on a Keychain prompt.
enum ClaudeAccountUsageClient {
    /// One poll. `cached` is the token kept from the last poll; the Keychain is read only when there is
    /// none, it has expired, or Claude refuses it. Returns the status and the token to keep, if any.
    static func fetch(cached: ClaudeAccountUsage.AccessToken?,
                      now: @Sendable () -> Double = { Date().timeIntervalSince1970 })
        async -> (ClaudeAccountUsage.Status, ClaudeAccountUsage.AccessToken?) {
        var token: ClaudeAccountUsage.AccessToken
        var fresh = false
        if let cached, cached.isUsable(now: now()) {
            token = cached
        } else {
            switch await readToken(now: now()) {
            case let .success(value): token = value
            case let .failure(status): return (status, nil)
            }
            fresh = true
        }
        var outcome = await request(token, now: now)
        // Claude refused a kept token: Claude Code may have signed in again since. Read once more and
        // retry only if the saved token changed.
        if outcome.refusedLogin, !fresh {
            switch await readToken(now: now()) {
            case let .success(value) where value.value != token.value:
                token = value
                outcome = await request(token, now: now)
            case .success: break
            case let .failure(status): return (status, nil)
            }
        }
        return (outcome.status, outcome.refusedLogin ? nil : token)
    }

    private enum TokenRead { case success(ClaudeAccountUsage.AccessToken), failure(ClaudeAccountUsage.Status) }

    private static func readToken(now: Double) async -> TokenRead {
        let saved: Data
        switch await readLogin() {
        case let .saved(data): saved = data
        case .missing: return .failure(.unavailable(ClaudeAccountUsage.noLogin))
        case .refused: return .failure(.refused)
        }
        switch ClaudeAccountUsage.credential(saved, now: now) {
        case let .token(value): return .success(value)
        case .expired: return .failure(.unavailable(ClaudeAccountUsage.expiredLogin))
        case .malformed: return .failure(.unavailable(ClaudeAccountUsage.malformedLogin))
        }
    }

    private static func request(_ token: ClaudeAccountUsage.AccessToken, now: @Sendable () -> Double)
        async -> (status: ClaudeAccountUsage.Status, refusedLogin: Bool) {
        var request = URLRequest(url: ClaudeAccountUsage.endpoint, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 15)
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        request.setValue(ClaudeAccountUsage.betaHeader, forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Herdly", forHTTPHeaderField: "User-Agent")
        // No cookies, cache or credential store: the token is sent only in this request's header.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return (.unavailable("Claude's usage service didn't answer."), false)
            }
            let reading = http.statusCode == 200 ? ClaudeAccountUsage.reading(data, observedAt: now()) : nil
            return (ClaudeAccountUsage.status(httpStatus: http.statusCode, reading: reading),
                    http.statusCode == 401 || http.statusCode == 403)
        } catch {
            return (.unavailable("Claude's usage service couldn't be reached."), false)
        }
    }

    /// Runs `security find-generic-password -w` for Claude Code's item. The login stays in this
    /// process's memory: it is read from a pipe and never logged or written anywhere.
    private static func readLogin() async -> ClaudeAccountUsage.LoginRead {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: runSecurity())
            }
        }
    }

    private static func runSecurity() -> ClaudeAccountUsage.LoginRead {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ClaudeAccountUsage.securityTool)
        process.arguments = ClaudeAccountUsage.securityArguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return .refused }
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + ClaudeAccountUsage.readTimeout,
                                                       execute: timeout)
        // Read before waiting so a full pipe can't stall the tool; stop past the size limit.
        var data = Data()
        let handle = output.fileHandleForReading
        while let chunk = try? handle.read(upToCount: 16 * 1024), !chunk.isEmpty {
            data.append(chunk)
            if data.count > ClaudeAccountUsage.maximumCredentialBytes + 2 {
                process.terminate()
                break
            }
        }
        process.waitUntilExit()
        timeout.cancel()
        guard process.terminationReason == .exit else { return .refused }
        return ClaudeAccountUsage.loginRead(exitStatus: process.terminationStatus, output: data)
    }
}

extension Companion {
    static let claudeAccountUsageKey = "claudeAccountUsage"

    /// Resumes the saved choice at launch; preview and probe launches never call this.
    func startClaudeAccountUsage() {
        setClaudeAccountUsage(UserDefaults.standard.bool(forKey: Self.claudeAccountUsageKey))
    }

    /// Turns reading on or off and remembers the choice. Off clears the reading at once; on reads now,
    /// then every `pollInterval` (or `retryInterval` after a failure) until turned off. A refused
    /// Keychain read stops polling until the user tries again (`retryClaudeAccountUsage`) or turns it
    /// off and on.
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
            // The token lives only in this task: turning reading off drops it.
            var token: ClaudeAccountUsage.AccessToken?
            while !Task.isCancelled {
                // Detached so the Keychain read and request never run on the main actor.
                let kept = token
                let (status, next) = await Task.detached { await ClaudeAccountUsageClient.fetch(cached: kept) }.value
                token = next
                guard !Task.isCancelled, let self else { return }
                // A failed request keeps nothing from an earlier success: the ring reads unavailable.
                if self.claudeAccountUsage != status { self.claudeAccountUsage = status }
                guard let wait = status.nextPoll else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// Reads again after a refused Keychain read; the user's click is what allows a new prompt.
    func retryClaudeAccountUsage() {
        guard claudeAccountUsage == .refused else { return }
        claudeAccountUsage = .checking
        setClaudeAccountUsage(true)
    }

    var claudeAccountUsageEnabled: Bool { claudeAccountUsage != .off }

    /// Every Claude reading the strip chooses from: each folder's status-line reading, plus the
    /// account reading while it is on. `ClaudeUsageReading.newest` picks the most recent current one.
    var claudeUsageReadings: [ClaudeUsageReading] {
        Array(claudeUsage.values) + [claudeAccountUsage.reading].compactMap { $0 }
    }
}
