import Foundation

// Where a terminal or multiplexer is, and the rules for one the user chose because its fixed locations
// have none (ADR 0028, issue #517). Pure rules only: HerdlyApp's `TerminalLocator` reads the disk, the
// signature and the version, and caches them.

/// What the user picks for a host Herdly runs a file of.
public enum TerminalChoiceKind: Equatable, Sendable {
    case app
    case file

    public var buttonTitle: String {
        switch self {
        case .app: "Choose App…"
        case .file: "Choose File…"
        }
    }
}

extension TerminalHost {
    /// Nil for a host Herdly reaches through macOS by bundle identifier, wherever it is: a chosen path would
    /// have no use there.
    public var choiceKind: TerminalChoiceKind? {
        switch self {
        case .wezTerm, .rex, .herdrApp: .app
        case .tmux, .zellij, .herdr: .file
        case .ghostty, .iTerm2, .terminalApp: nil
        }
    }

    public static let choosable = allCases.filter { $0.choiceKind != nil }

    /// The host in a sentence. "the Herdr app" keeps it apart from the herdr multiplexer.
    public var nameInSentence: String { self == .herdrApp ? "the Herdr app" : displayName }
    public var notFoundLine: String { "Herdly can't find \(nameInSentence)." }
    public var wrongChoiceLine: String { "That isn't \(nameInSentence)." }

    /// The user-defaults key holding the user's `TerminalChoice`.
    public var choiceDefaultsKey: String { "\(rawValue)ChosenLocation" }
}

/// What Herdly remembers of a choice that passed ADR 0028's checks.
public struct TerminalChoice: Codable, Equatable, Sendable {
    /// The app bundle or the file, with symlinks resolved.
    public let path: String
    /// An app's signing team, or a file's SHA-256. The choice is used only while this still matches.
    public let identity: String

    public init(path: String, identity: String) {
        self.path = path
        self.identity = identity
    }
}

/// Where a host is now.
public enum TerminalLocation: Equatable, Sendable {
    /// In its fixed locations, which win over any choice.
    case fixed
    /// Only where the user chose, which passes its checks now. `path` is the app or file.
    case chosen(path: String)
    case missing
}

/// What a row shows about where its host is, in Settings › Terminals and in onboarding alike.
public struct TerminalLocationRow: Equatable, Sendable {
    /// "Herdly can't find WezTerm." or "That isn't WezTerm."; nil when there is nothing to fix.
    public let line: String?
    /// The button beside `line`.
    public let button: String?
    /// The folder of a choice in use, shown in dim text.
    public let folder: String?
    /// The host is on and Herdly has nothing to run.
    public let isMissing: Bool

    /// - Parameters:
    ///   - location: nil while not checked yet, which shows nothing.
    ///   - rejected: the latest pick was wrong. An earlier choice stays in use.
    ///   - scanFoundNothing: the latest scan had nothing to run, which can be newer than `location`.
    public init(host: TerminalHost, on: Bool, location: TerminalLocation?, rejected: Bool = false,
                scanFoundNothing: Bool = false, home: String) {
        guard on, let kind = host.choiceKind else {
            line = nil; button = nil; folder = nil; isMissing = false
            return
        }
        let isMissing = location == .missing || scanFoundNothing
        self.isMissing = isMissing
        line = rejected ? host.wrongChoiceLine : isMissing ? host.notFoundLine : nil
        button = line == nil ? nil : kind.buttonTitle
        if !isMissing, case .chosen(let path)? = location {
            folder = Self.folder(of: path, home: home)
        } else {
            folder = nil
        }
    }

    /// The folder holding `path`, with the user's home as "~".
    static func folder(of path: String, home: String) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        if folder == home { return "~" }
        return folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder
    }
}

/// The facts of one file or folder that ADR 0028's permission rule and cache use, from `lstat`.
public struct TerminalFileFacts: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case file, directory, other }

    public let kind: Kind
    public let owner: UInt32
    public let group: UInt32
    /// Permission bits, setuid, setgid and sticky included.
    public let mode: UInt16
    /// Device, inode, size, and modification and status-change times: with the fields above, the cache's key.
    public let stamp: [Int64]

    public init(kind: Kind, owner: UInt32, group: UInt32, mode: UInt16, stamp: [Int64] = []) {
        self.kind = kind
        self.owner = owner
        self.group = group
        self.mode = mode
        self.stamp = stamp
    }

    /// `wheel` and `admin`, whose members can already become root.
    static let administrators: Set<UInt32> = [0, 80]

    /// Only the user, root or an administrator can change it. A sticky folder passes: others can't replace
    /// an entry they don't own.
    public func isPrivate(to me: UInt32) -> Bool {
        guard owner == me || owner == 0 else { return false }
        if kind == .directory, mode & 0o1000 != 0 { return true }
        return mode & 0o002 == 0 && (mode & 0o020 == 0 || Self.administrators.contains(group))
    }

    /// A regular file Herdly may run, as far as its type and permissions go.
    public func isRunnable(by me: UInt32) -> Bool {
        kind == .file && mode & 0o111 != 0 && mode & 0o6000 == 0 && isPrivate(to: me)
    }
}

/// ADR 0028's rule for a chosen app.
public struct TerminalAppRule: Equatable, Sendable {
    public let bundleIdentifier: String
    /// The one file Herdly runs, inside the bundle.
    public let executable: String
    /// The vendor's Team ID where it was read from a real copy; nil accepts any Developer ID team at the
    /// pick and holds the choice to that team afterwards.
    public let team: String?

    public init?(_ host: TerminalHost) {
        guard let identifier = host.bundleIdentifier else { return nil }
        switch host {
        case .wezTerm: (executable, team) = ("Contents/MacOS/wezterm", nil)
        case .rex: (executable, team) = ("Contents/Helpers/Rex Server.rex/Contents/MacOS/rex", nil)
        // Read on 2026-12-10 from an installed Herdr.app (Developer ID Application: Herdr, Inc.).
        case .herdrApp: (executable, team) = ("Contents/MacOS/Herdr", "2W9652Q7QR")
        case .ghostty, .iTerm2, .terminalApp, .tmux, .zellij, .herdr: return nil
        }
        bundleIdentifier = identifier
    }

    /// Apple's anchor and a Developer ID Application certificate: what a notarized app outside the App Store has.
    static let developerID = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
        + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"

    /// The code requirement the bundle must satisfy.
    public var bundleRequirement: String {
        let base = "identifier \"\(bundleIdentifier)\" and \(Self.developerID)"
        return team.map { base + " and certificate leaf[subject.OU] = \"\($0)\"" } ?? base
    }

    /// The code requirement the executable must satisfy: the bundle's own team. Nil for a malformed team,
    /// which must never reach a requirement string.
    public static func executableRequirement(team: String) -> String? {
        guard team.utf8.count == 10, team.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else { return nil }
        return "\(developerID) and certificate leaf[subject.OU] = \"\(team)\""
    }
}

/// ADR 0028's rule for a chosen command-line file.
public struct TerminalFileRule: Equatable, Sendable {
    /// The exact file name, which ADR 0014's process checks rely on, and the first word it reports.
    public let name: String
    public let versionArguments: [String]

    public static let maximumSize: Int64 = 512 * 1024 * 1024
    public static let versionTimeout: Double = 2
    public static let versionOutputLimit = 1024

    public init?(_ host: TerminalHost) {
        switch host {
        case .tmux: (name, versionArguments) = ("tmux", ["-V"])
        case .zellij: (name, versionArguments) = ("zellij", ["--version"])
        case .herdr: (name, versionArguments) = ("herdr", ["--version"])
        case .ghostty, .iTerm2, .terminalApp, .wezTerm, .rex, .herdrApp: return nil
        }
    }

    public static func versionEnvironment(home: String) -> [String: String] {
        ["HOME": home, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
    }

    /// Whether the file says it is this tool: its own name, then a version ("tmux 3.5a", "tmux next-3.6").
    public func accepts(reported output: String) -> Bool {
        guard output.utf8.count <= Self.versionOutputLimit,
              let words = output.split(whereSeparator: \.isNewline).first?.split(separator: " "),
              words.count >= 2, words[0] == name else { return false }
        return words[1].contains(where: \.isNumber)
            && words[1].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-._+".contains($0)) }
    }

    /// A thin or universal Mach-O file. Scripts are refused: they run something Herdly did not check.
    public static func isMachO(_ head: Data) -> Bool {
        let magics: [[UInt8]] = [[0xCF, 0xFA, 0xED, 0xFE], [0xCA, 0xFE, 0xBA, 0xBE], [0xCA, 0xFE, 0xBA, 0xBF]]
        return magics.contains(Array(head.prefix(4)))
    }
}
