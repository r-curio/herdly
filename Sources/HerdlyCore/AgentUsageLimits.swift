import Foundation

/// The account one usage reading belongs to. `id` is the agent's own identifier and the only thing
/// accounts are matched by; the name and email are for the menu.
public struct UsageAccount: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// Tells two accounts with the same name apart in the menu.
    public let email: String?

    public init(id: String, name: String, email: String? = nil) {
        self.id = id
        self.name = name
        self.email = email
    }
}

/// Why a folder's login gave no reading.
public enum UsageProblem: Equatable, Sendable {
    case signedOut
    /// The saved login has run out or is no longer accepted.
    case expired
    /// The Keychain read was refused: that folder is not read again until the user asks, so no
    /// background poll ever repeats a Keychain prompt.
    case refused
    case other(String)
}

/// What one read of one folder's login found.
public enum UsageFolderRead<Reading: Equatable & Sendable>: Equatable, Sendable {
    case reading(UsageAccount, Reading)
    /// The login's account is known, but its limits could not be read.
    case unread(UsageAccount, UsageProblem)
    case failed(UsageProblem)

    public var account: UsageAccount? {
        switch self {
        case .reading(let account, _), .unread(let account, _): account
        case .failed: nil
        }
    }

    public var reading: Reading? {
        if case .reading(_, let reading) = self { reading } else { nil }
    }

    public var problem: UsageProblem? {
        switch self {
        case .reading: nil
        case .unread(_, let problem), .failed(let problem): problem
        }
    }
}

/// One agent's choices under Settings › General › Usage. Off until the user turns it on.
public struct UsageLimitsSettings: Codable, Equatable, Sendable {
    public struct Choice: Codable, Equatable, Sendable {
        public let account: UsageAccount
        /// The folder the account was last read from; nil while it has not been read from any.
        public let folder: String?

        public init(account: UsageAccount, folder: String?) {
            self.account = account
            self.folder = folder
        }
    }

    /// A sign-in made from Settings and kept in a folder of Herdly's own, apart from the user's logins.
    public struct SignIn: Codable, Equatable, Sendable {
        public let account: UsageAccount
        public let folder: String

        public init(account: UsageAccount, folder: String) {
            self.account = account
            self.folder = folder
        }
    }

    public var isOn: Bool
    public var choice: Choice?
    public var signIns: [SignIn]

    public init(isOn: Bool = false, choice: Choice? = nil, signIns: [SignIn] = []) {
        self.isOn = isOn
        self.choice = choice
        self.signIns = signIns
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isOn = try values.decode(Bool.self, forKey: .isOn)
        choice = try values.decodeIfPresent(Choice.self, forKey: .choice)
        signIns = try values.decodeIfPresent([SignIn].self, forKey: .signIns) ?? []
    }
}

/// One agent's usage limits: its settings and the last read of each signed-in folder. Only a reading
/// whose account ID is the chosen one is ever shown; anything else is unknown.
public struct AgentUsageLimits<Reading: Equatable & Sendable>: Equatable, Sendable {
    public private(set) var settings: UsageLimitsSettings
    /// The agent's own folders, the default one first.
    public private(set) var ownFolders: [String]
    /// The account the agent's desktop app uses, when that app keeps its login to itself: it can be
    /// listed and chosen, but has limits only once the user signs in to it here.
    public private(set) var desktopAccount: UsageAccount?
    public private(set) var reads: [String: UsageFolderRead<Reading>] = [:]

    public init(settings: UsageLimitsSettings, ownFolders: [String], desktopAccount: UsageAccount? = nil) {
        self.settings = settings
        self.ownFolders = ownFolders
        self.desktopAccount = desktopAccount
    }

    /// Every folder read: the agent's own, then Herdly's sign-ins.
    public var folders: [String] {
        (ownFolders + settings.signIns.map(\.folder)).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// A folder no longer listed loses its read.
    public mutating func setOwnFolders(_ own: [String]) {
        ownFolders = own
        reads = reads.filter { folders.contains($0.key) }
    }

    /// Before the user has an account, the desktop app's becomes it: that is where they work, and
    /// another login's number would be the wrong one.
    public mutating func setDesktopAccount(_ account: UsageAccount?) {
        desktopAccount = account
        chooseFirstAccount()
    }

    /// Off drops every read and keeps the choices for when it is turned on again.
    public mutating func setOn(_ on: Bool) {
        settings.isOn = on
        if !on { reads = [:] }
    }

    /// Drops what was read without touching the settings: the agent was turned off under Agents.
    public mutating func clearReads() { reads = [:] }

    public mutating func clearRefusals() { reads = reads.filter { $0.value.problem != .refused } }

    /// Records one folder's read. Once there is a chosen account only the user changes which one it is;
    /// its name and folder follow the latest read.
    public mutating func apply(_ read: UsageFolderRead<Reading>, folder: String) {
        guard settings.isOn, folders.contains(folder) else { return }
        reads[folder] = read
        guard let account = read.account else { return }
        if let index = settings.signIns.firstIndex(where: { $0.folder == folder && $0.account.id == account.id }) {
            settings.signIns[index] = .init(account: account, folder: folder)
        }
        guard let choice = settings.choice else { return chooseFirstAccount() }
        guard choice.account.id == account.id else { return }
        // Two folders can hold the same account: keep the remembered one while it still does.
        let kept = choice.folder.flatMap { reads[$0]?.account?.id == account.id ? $0 : nil }
        settings.choice = .init(account: account, folder: kept ?? folder)
    }

    /// Takes the desktop app's account, else the default folder's, when none is chosen.
    private mutating func chooseFirstAccount() {
        guard settings.isOn, settings.choice == nil else { return }
        if let desktopAccount {
            choose(accountID: desktopAccount.id)
        } else if let folder = ownFolders.first, let account = reads[folder]?.account {
            settings.choice = .init(account: account, folder: folder)
        }
    }

    public mutating func choose(accountID: String) {
        guard let account = accounts.first(where: { $0.id == accountID }) else { return }
        settings.choice = .init(account: account, folder: folders.first { reads[$0]?.account?.id == accountID }
            ?? settings.signIns.first { $0.account.id == accountID }?.folder)
    }

    /// Keeps a finished sign-in and chooses its account. Returns the folders of older sign-ins to the same
    /// account, which it replaces.
    public mutating func signedIn(_ account: UsageAccount, folder: String, read: UsageFolderRead<Reading>) -> [String] {
        let replaced = settings.signIns.filter { $0.account.id == account.id && $0.folder != folder }.map(\.folder)
        settings.signIns.removeAll { $0.account.id == account.id }
        settings.signIns.append(.init(account: account, folder: folder))
        reads = reads.filter { !replaced.contains($0.key) }
        reads[folder] = read
        settings.choice = .init(account: account, folder: folder)
        return replaced
    }

    public func isSignedInHere(_ accountID: String) -> Bool { settings.signIns.contains { $0.account.id == accountID } }

    /// Forgets Herdly's sign-in to an account and returns its folders. The account stays chosen while it
    /// is still listed because the user uses it elsewhere.
    public mutating func signOut(accountID: String) -> [String] {
        let removed = settings.signIns.filter { $0.account.id == accountID }.map(\.folder)
        settings.signIns.removeAll { $0.account.id == accountID }
        reads = reads.filter { !removed.contains($0.key) }
        if settings.choice?.account.id == accountID {
            settings.choice = nil
            if accounts.contains(where: { $0.id == accountID }) { choose(accountID: accountID) } else { chooseFirstAccount() }
        }
        return removed
    }

    /// The chosen account's reads, its remembered folder's first.
    private var chosenReads: [UsageFolderRead<Reading>] {
        guard let choice = settings.choice else { return [] }
        return ([choice.folder].compactMap { $0 } + folders.filter { $0 != choice.folder })
            .compactMap { reads[$0] }.filter { $0.account?.id == choice.account.id }
    }

    /// The chosen account's latest reading; nil whenever that account can't be confirmed or read.
    public var reading: Reading? { chosenReads.lazy.compactMap(\.reading).first }

    /// Folders a background poll may read: not those whose Keychain read was refused.
    public var pollableFolders: [String] { folders.filter { reads[$0]?.problem != .refused } }

    /// Seconds until the next poll: 5 minutes while the chosen account reads, 10 after a failure, and nil
    /// when every folder waits for the user.
    public var nextPoll: Double? {
        pollableFolders.isEmpty ? nil : reading == nil ? 600 : 300
    }

    /// The accounts the menu offers: the desktop app's, those signed in to, and the chosen one while it
    /// can't be read. A read account's name is used over a remembered one.
    public var accounts: [UsageAccount] {
        let read = folders.compactMap { reads[$0]?.account }
        let listed = [desktopAccount].compactMap { $0 } + read + settings.signIns.map(\.account)
            + [settings.choice?.account].compactMap { $0 }
        return listed.reduce(into: []) { result, account in
            guard !result.contains(where: { $0.id == account.id }) else { return }
            result.append(read.first { $0.id == account.id } ?? account)
        }
    }

    /// Whether one of the agent's own folders is signed in to the account.
    public func isOwn(_ accountID: String) -> Bool { ownFolders.contains { reads[$0]?.account?.id == accountID } }

    /// The account's name, with its email when another account in the menu has the same name.
    public func label(_ account: UsageAccount) -> String {
        guard let email = account.email, email != account.name,
              accounts.contains(where: { $0.id != account.id && $0.name == account.name }) else { return account.name }
        return "\(account.name) · \(email)"
    }

    /// What Settings says under the menu while the ring has no reading.
    public enum Notice: Equatable, Sendable {
        case checking
        /// Nothing Herdly can read is signed in to the chosen account, or to any when none is chosen.
        case signIn
        /// The agent's own login was the chosen account and is now another one.
        case otherAccount(chosen: String, current: String)
        /// The user's own login ran out; using the agent renews it.
        case ownLoginExpired
        /// Herdly's sign-in to this account ran out and couldn't be renewed.
        case signInExpired(String)
        case refused
        case problem(String)
    }

    public var notice: Notice? {
        guard settings.isOn, reading == nil else { return nil }
        if let problem = chosenReads.lazy.compactMap(\.problem).first { return notice(problem) }
        if folders.contains(where: { reads[$0] == nil }) { return .checking }
        // No folder holds the chosen account now: its own sign-in says why, else where it was last read.
        guard let choice = settings.choice else {
            return ownFolders.first.flatMap { reads[$0]?.problem }.map(notice) ?? .signIn
        }
        let folder = settings.signIns.first { $0.account.id == choice.account.id }?.folder ?? choice.folder
        guard let folder, let read = reads[folder] else { return .signIn }
        if let current = read.account { return .otherAccount(chosen: label(choice.account), current: label(current)) }
        return read.problem.map(notice) ?? .signIn
    }

    private func notice(_ problem: UsageProblem) -> Notice {
        switch problem {
        case .signedOut: return .signIn
        case .refused: return .refused
        case .other(let message): return .problem(message)
        case .expired:
            guard let account = settings.choice?.account, isSignedInHere(account.id) else { return .ownLoginExpired }
            return .signInExpired(label(account))
        }
    }
}
