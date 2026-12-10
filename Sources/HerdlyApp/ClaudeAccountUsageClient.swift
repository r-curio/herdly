import Foundation
import HerdlyCore

/// Reads Claude Code's saved login for a folder through `/usr/bin/security` and asks Claude which
/// account it is and what its limits are. Rules and parsing are HerdlyCore's (`ClaudeAccountUsage`).
/// Tokens live only here, so dropping the client drops them.
actor ClaudeAccountUsageClient {
    private struct Login {
        let token: ClaudeAccountUsage.AccessToken
        /// Asked once per token: a token's account never changes.
        var account: UsageAccount?
    }

    private enum TokenRead { case token(ClaudeAccountUsage.AccessToken), problem(UsageProblem) }

    private let defaultFolder: String
    /// Renews the login in a folder of Herdly's own; false for the user's folders, which are never renewed.
    private let renew: @Sendable (_ folder: String) async -> Bool
    private var logins: [String: Login] = [:]

    init(defaultFolder: String, renew: @escaping @Sendable (_ folder: String) async -> Bool = { _ in false }) {
        self.defaultFolder = defaultFolder
        self.renew = renew
    }

    /// One poll of one folder. A login that has run out is renewed once, where Herdly may.
    func read(folder: String) async -> UsageFolderRead<ClaudeUsageReading> {
        let read = await readOnce(folder: folder)
        guard read.problem == .expired, await renew(folder) else { return read }
        logins[folder] = nil
        return await readOnce(folder: folder)
    }

    /// The Keychain is read only when no token is kept, it has expired, or
    /// Claude refuses it.
    private func readOnce(folder: String) async -> UsageFolderRead<ClaudeUsageReading> {
        let kept = logins[folder].flatMap { $0.token.isUsable(now: Self.now) ? $0 : nil }
        if let kept {
            let outcome = await ask(kept, folder: folder)
            guard outcome.refusedLogin else { return outcome.read }
        }
        logins[folder] = nil
        switch await readToken(folder: folder) {
        case .problem(let problem): return .failed(problem)
        case .token(let token):
            // Claude refused this same token a moment ago; only a new sign-in changes the answer.
            if let kept, kept.token.value == token.value {
                return .failed(ClaudeAccountUsage.problem(httpStatus: 401))
            }
            return await ask(Login(token: token), folder: folder).read
        }
    }

    private func ask(_ login: Login, folder: String) async -> (read: UsageFolderRead<ClaudeUsageReading>, refusedLogin: Bool) {
        var login = login
        if login.account == nil {
            guard let (status, data) = await Self.get(ClaudeAccountUsage.profileEndpoint, login.token) else {
                return (.failed(ClaudeAccountUsage.unreachable), false)
            }
            guard status == 200, let account = ClaudeAccountUsage.account(data) else {
                return (.failed(ClaudeAccountUsage.problem(httpStatus: status)), Self.refuses(status))
            }
            login.account = account
        }
        guard let account = login.account else { return (.failed(ClaudeAccountUsage.malformedLogin), false) }
        logins[folder] = login
        guard let (status, data) = await Self.get(ClaudeAccountUsage.endpoint, login.token) else {
            return (.unread(account, ClaudeAccountUsage.unreachable), false)
        }
        if status == 200, let reading = ClaudeAccountUsage.reading(data, observedAt: Self.now) {
            return (.reading(account, reading), false)
        }
        if Self.refuses(status) { logins[folder] = nil }
        return (.unread(account, ClaudeAccountUsage.problem(httpStatus: status)), Self.refuses(status))
    }

    private static var now: Double { Date().timeIntervalSince1970 }
    private static func refuses(_ status: Int) -> Bool { status == 401 || status == 403 }

    private static func get(_ url: URL, _ token: ClaudeAccountUsage.AccessToken) async -> (Int, Data)? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        request.setValue(ClaudeAccountUsage.betaHeader, forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Herdly", forHTTPHeaderField: "User-Agent")
        // No cookies, cache or credential store: the token is sent only in this request's header.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        return (http.statusCode, data)
    }

    private func readToken(folder: String) async -> TokenRead {
        let service = ClaudeAccountUsage.keychainService(folder: folder, defaultFolder: defaultFolder)
        let login = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(returning: Self.runSecurity(service: service)) }
        }
        let saved: Data
        switch login {
        case .saved(let data): saved = data
        case .missing: return .problem(.signedOut)
        case .refused: return .problem(.refused)
        }
        switch ClaudeAccountUsage.credential(saved, now: Self.now) {
        case .token(let value): return .token(value)
        case .expired: return .problem(.expired)
        case .malformed: return .problem(ClaudeAccountUsage.malformedLogin)
        }
    }

    /// Runs `security find-generic-password -w` for one item. The login stays in this process's memory:
    /// it is read from a pipe and never logged or written anywhere.
    private static func runSecurity(service: String) -> ClaudeAccountUsage.LoginRead {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ClaudeAccountUsage.securityTool)
        process.arguments = ClaudeAccountUsage.securityArguments(service: service)
        let output = Pipe().closingOnExec()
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
