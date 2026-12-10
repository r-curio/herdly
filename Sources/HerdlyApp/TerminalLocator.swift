import CryptoKit
import Darwin
import Foundation
import HerdlyCore
import os
import Security

/// Where Herdly runs WezTerm, Rex, the Herdr app, tmux, Zellij and herdr from: their fixed locations, or
/// else the app or file the user chose, checked again before every use (ADR 0028). Never `PATH`. A choice
/// that fails any check is not found, and nothing runs. Only `check`, for a pick, runs a file to ask what it is.
/// Blocking: call off the main actor. Rules are HerdlyCore's (`TerminalLocation.swift`).
final class TerminalLocator: Sendable {
    struct Probes: Sendable {
        /// The signing team when the bundle and its executable satisfy the rule; nil otherwise.
        var team: @Sendable (_ bundle: String, _ executable: String, _ rule: TerminalAppRule) -> String? = TerminalSignature.team
        /// What the file prints when asked for its version; nil when it fails, stalls or prints too much.
        var version: @Sendable (_ file: String, _ rule: TerminalFileRule) -> String? = TerminalLocator.reportedVersion
        var facts: @Sendable (_ path: String) -> TerminalFileFacts? = TerminalLocator.facts
    }

    struct Store: Sendable {
        var load: @Sendable (TerminalHost) -> Data?
        var save: @Sendable (TerminalHost, Data) -> Void

        static let defaults = Store(load: { UserDefaults.standard.data(forKey: $0.choiceDefaultsKey) },
                                    save: { UserDefaults.standard.set($1, forKey: $0.choiceDefaultsKey) })
    }

    static let shared = TerminalLocator()

    private struct Checked: Sendable {
        let facts: [TerminalFileFacts]
        /// Nil for a failed check, which is remembered too.
        let identity: String?
    }

    private let store: Store
    private let probes: Probes
    private let fixed: @Sendable (TerminalHost) -> String?
    /// The latest signature or hash result per path, good only while every fact is unchanged.
    private let cache = OSAllocatedUnfairLock(initialState: [String: Checked]())

    init(store: Store = .defaults, probes: Probes = Probes(),
         fixed: @escaping @Sendable (TerminalHost) -> String? = TerminalLocator.fixedExecutable) {
        self.store = store
        self.probes = probes
        self.fixed = fixed
    }

    /// The file to run for `host` now; nil means run nothing.
    func executable(_ host: TerminalHost) -> String? {
        fixed(host) ?? chosenExecutable(host)
    }

    /// The choice's file to run when the choice passes every check now, whatever the fixed locations have.
    func chosenExecutable(_ host: TerminalHost) -> String? {
        verifiedChoice(host)?.executable
    }

    func location(_ host: TerminalHost) -> TerminalLocation {
        if fixed(host) != nil { return .fixed }
        return verifiedChoice(host).map { .chosen(path: $0.choice.path) } ?? .missing
    }

    /// Checks the user's pick and remembers it. False leaves any earlier choice as it was.
    func choose(_ host: TerminalHost, path picked: String) -> Bool {
        check(host, path: picked).map { save(host, $0) } ?? false
    }

    /// Checks the user's pick, asking a command-line file what it is, and writes nothing.
    func check(_ host: TerminalHost, path picked: String) -> TerminalChoice? {
        guard let path = Self.realPath(picked), let found = inspect(host, path: path) else { return nil }
        if let rule = TerminalFileRule(host) {
            guard let reported = probes.version(found.executable, rule), rule.accepts(reported: reported),
                  // Still the file that was checked before it ran.
                  inspect(host, path: path)?.identity == found.identity else { return nil }
        }
        return TerminalChoice(path: path, identity: found.identity)
    }

    /// Remembers a checked pick if it is still what was checked. Runs nothing.
    func save(_ host: TerminalHost, _ choice: TerminalChoice) -> Bool {
        guard inspect(host, path: choice.path)?.identity == choice.identity,
              let data = try? JSONEncoder().encode(choice) else { return false }
        store.save(host, data)
        return true
    }

    private func verifiedChoice(_ host: TerminalHost) -> (choice: TerminalChoice, executable: String)? {
        guard let data = store.load(host), let choice = try? JSONDecoder().decode(TerminalChoice.self, from: data),
              let found = inspect(host, path: choice.path), found.identity == choice.identity else { return nil }
        return (choice, found.executable)
    }

    // MARK: - Checks

    /// The file to run and the identity of what is at `path`, a path without symlinks. Runs nothing.
    private func inspect(_ host: TerminalHost, path: String) -> (executable: String, identity: String)? {
        guard path.hasPrefix("/"), Self.realPath(path) == path else { return nil }
        if let rule = TerminalAppRule(host) { return inspectApp(path, rule) }
        if let rule = TerminalFileRule(host) { return inspectFile(path, rule) }
        return nil
    }

    private func inspectApp(_ bundle: String, _ rule: TerminalAppRule) -> (executable: String, identity: String)? {
        let executable = "\(bundle)/\(rule.executable)"
        guard (bundle as NSString).pathExtension == "app", Self.realPath(executable) == executable else { return nil }
        let me = getuid()
        let read: () -> [TerminalFileFacts]? = { [probes] in
            guard let file = probes.facts(executable), file.isRunnable(by: me) else { return nil }
            var all = [file]
            var folder = (executable as NSString).deletingLastPathComponent
            while folder.count >= bundle.count {
                guard let facts = probes.facts(folder), facts.kind == .directory, facts.isPrivate(to: me) else { return nil }
                all.append(facts)
                folder = (folder as NSString).deletingLastPathComponent
            }
            for sealed in ["Contents/Info.plist", "Contents/_CodeSignature/CodeResources"] {
                guard let facts = probes.facts("\(bundle)/\(sealed)"), facts.kind == .file else { return nil }
                all.append(facts)
            }
            return all
        }
        return identity(of: bundle, facts: read) { [probes] in probes.team(bundle, executable, rule) }
            .map { (executable, $0) }
    }

    private func inspectFile(_ file: String, _ rule: TerminalFileRule) -> (executable: String, identity: String)? {
        guard (file as NSString).lastPathComponent == rule.name else { return nil }
        let me = getuid()
        let read: () -> [TerminalFileFacts]? = { [probes] in
            guard let facts = probes.facts(file), facts.isRunnable(by: me), access(file, X_OK) == 0 else { return nil }
            var folder = file
            repeat {
                folder = (folder as NSString).deletingLastPathComponent
                guard let facts = probes.facts(folder), facts.kind == .directory, facts.isPrivate(to: me) else { return nil }
            } while folder != "/"
            return [facts]
        }
        return identity(of: file, facts: read) { Self.machOHash(file) }.map { (file, $0) }
    }

    /// The cached identity while every fact is unchanged, otherwise a fresh `check`, kept only when the facts
    /// did not move under it. `facts` applies the permission rule and always runs.
    private func identity(of path: String, facts read: () -> [TerminalFileFacts]?, check: () -> String?) -> String? {
        guard let facts = read() else { return nil }
        if let known = cache.withLock({ $0[path] }), known.facts == facts { return known.identity }
        let identity = check()
        guard read() == facts else { return nil }
        cache.withLock { $0[path] = Checked(facts: facts, identity: identity) }
        return identity
    }

    // MARK: - Disk and process

    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    @Sendable static func facts(_ path: String) -> TerminalFileFacts? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        let kind: TerminalFileFacts.Kind = switch info.st_mode & S_IFMT {
        case S_IFREG: .file
        case S_IFDIR: .directory
        default: .other
        }
        return TerminalFileFacts(kind: kind, owner: info.st_uid, group: info.st_gid, mode: UInt16(info.st_mode & 0o7777),
                                 stamp: [Int64(info.st_dev), Int64(bitPattern: info.st_ino), Int64(info.st_size),
                                         Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec),
                                         Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec)])
    }

    /// The SHA-256 of a Mach-O file within the size limit; nil for anything else.
    private static func machOHash(_ path: String) -> String? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              Int64(info.st_size) <= TerminalFileRule.maximumSize else { return nil }
        var hash = SHA256()
        var total: Int64 = 0
        while true {
            // A failed read must not pass for the end of the file.
            let next: Data?
            do { next = try autoreleasepool { try handle.read(upToCount: 1 << 20) } } catch { return nil }
            guard let chunk = next, !chunk.isEmpty else { break }
            if total == 0, !TerminalFileRule.isMachO(chunk) { return nil }
            total += Int64(chunk.count)
            guard total <= TerminalFileRule.maximumSize else { return nil }
            hash.update(data: chunk)
        }
        return total == 0 ? nil : hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @Sendable static func reportedVersion(_ file: String, _ rule: TerminalFileRule) -> String? {
        try? HerdrSubprocess.run(executable: file, arguments: rule.versionArguments, timeout: TerminalFileRule.versionTimeout,
                                 limit: TerminalFileRule.versionOutputLimit,
                                 environment: TerminalFileRule.versionEnvironment(home: NSHomeDirectory())).get()
    }

    @Sendable static func fixedExecutable(_ host: TerminalHost) -> String? {
        switch host {
        case .wezTerm: WezTermNavigation.fixedBinary()
        case .rex: RexNavigation.fixedBinary()
        case .herdrApp: HerdrAppNavigation.fixedBinary()
        case .tmux: TmuxBinary.resolve(isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
        case .zellij: ZellijBinary.resolve(isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
        case .herdr: HerdrClient.Configuration().fixedExecutable()
        case .ghostty, .iTerm2, .terminalApp: nil
        }
    }
}

/// ADR 0028's signature check with Security.framework. Reads only; makes no network request.
enum TerminalSignature {
    private static let bundleFlags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures
        | kSecCSCheckNestedCode | SecCSFlags.noNetworkAccess.rawValue)

    /// The team that signed `bundle`, when the bundle satisfies `rule` and `executable` is signed by the same team.
    @Sendable static func team(bundle: String, executable: String, rule: TerminalAppRule) -> String? {
        guard let code = valid(bundle, rule.bundleRequirement), let information = information(code),
              let plist = information[kSecCodeInfoPList as String] as? [String: Any],
              plist["CFBundleIdentifier"] as? String == rule.bundleIdentifier,
              let team = information[kSecCodeInfoTeamIdentifier as String] as? String,
              let requirement = TerminalAppRule.executableRequirement(team: team),
              valid(executable, requirement) != nil else { return nil }
        return team
    }

    /// The static code at `path` when its signature is intact and satisfies `requirement`.
    static func valid(_ path: String, _ requirement: String) -> SecStaticCode? {
        var code: SecStaticCode?
        var compiled: SecRequirement?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess, let compiled,
              SecStaticCodeCheckValidity(code, bundleFlags, compiled) == errSecSuccess else { return nil }
        return code
    }

    private static func information(_ code: SecStaticCode) -> [String: Any]? {
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess
        else { return nil }
        return information as? [String: Any]
    }
}
