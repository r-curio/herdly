import Foundation

// The rules of onboarding's start step (#518, product.md "First launch"): which agents, terminals and
// folders it offers, what each row shows, and what proves that a start worked. Opening a window proves
// nothing: a row reads Started only for a hook event from that exact start (docs/evidence/session-start.md).
// The private files a start travels through are `SessionStartFiles.swift`; everything that touches the Mac
// is HerdlyApp's (`SessionStarter.swift`).

public enum SessionStart {
    /// Harmless, short and free of shell characters.
    public static let prompt = "Reply with the single word ready. Do not use any tools."
    /// Seconds from the click until a row without an event reads Didn't start. A later event still counts.
    public static let wait: Double = 30
    /// The terminals shown live to start a session; another joins only after its own live run.
    public static let terminals: [TerminalHost] = [.terminalApp, .herdrApp]

    /// The agent's command. Nothing here changes its permissions, approvals or sandbox.
    public static func arguments(_ agent: AgentSource, executable: String, session: UUID) -> [String] {
        switch agent {
        case .codex: [executable, prompt]
        case .claude: [executable, "--session-id", session.uuidString.lowercased(), prompt]
        }
    }

    /// The app's own link with the prompt filled in; the user sends it. Claude's link carries no folder:
    /// it isn't settled that Claude Desktop always asks before it trusts a linked folder.
    public static func desktopLink(_ agent: AgentSource, folder: String?) -> URL? {
        var link = URLComponents()
        switch agent {
        case .codex:
            guard let folder else { return nil }
            link.scheme = "codex"
            link.host = "new"
            link.queryItems = [URLQueryItem(name: "prompt", value: prompt), URLQueryItem(name: "path", value: folder)]
        case .claude:
            link.scheme = "claude"
            link.host = "code"
            link.path = "/new"
            link.queryItems = [URLQueryItem(name: "q", value: prompt)]
        }
        // `URLComponents` leaves "+" as it is, and a reader may take it for a space.
        link.percentEncodedQuery = link.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return link.url
    }
}

/// Where the sessions open: one choice for every agent.
public enum SessionStartPlace: Hashable, Sendable {
    case terminal(TerminalHost)
    case desktopApps

    public var title: String {
        switch self {
        case .terminal(let host): host.displayName
        case .desktopApps: "Desktop apps"
        }
    }
}

/// What this Mac can start, as read when the step opens and before each start.
public struct SessionStartOptions: Equatable, Sendable {
    /// The terminals that are found, switched on and not refused by macOS.
    public var terminals: Set<TerminalHost>
    /// Each agent's command-line program, as a full path.
    public var executables: [AgentSource: String]
    /// The agents whose desktop app is installed.
    public var desktopApps: Set<AgentSource>

    public init(terminals: Set<TerminalHost> = [], executables: [AgentSource: String] = [:], desktopApps: Set<AgentSource> = []) {
        self.terminals = terminals
        self.executables = executables
        self.desktopApps = desktopApps
    }

    /// Desktop apps only when no terminal can start any of `agents`.
    func places(for agents: [AgentSource]) -> [SessionStartPlace] {
        let hosts = agents.contains { executables[$0] != nil } ? SessionStart.terminals.filter(terminals.contains) : []
        if !hosts.isEmpty { return hosts.map(SessionStartPlace.terminal) }
        return agents.contains(where: desktopApps.contains) ? [.desktopApps] : []
    }

    func canStart(_ agent: AgentSource, in place: SessionStartPlace) -> Bool {
        switch place {
        case .terminal: executables[agent] != nil
        case .desktopApps: desktopApps.contains(agent)
        }
    }
}

/// A folder a known session works in, and when that session was last seen to do something.
public struct SessionStartFolder: Equatable, Sendable {
    public let path: String
    public let usedAt: Double

    public init(path: String, usedAt: Double) {
        self.path = path
        self.usedAt = usedAt
    }

    /// How many recent folders the menu lists.
    static let limit = 6

    /// The newest folders first, each once, without ones that are gone.
    public static func recent(_ folders: [SessionStartFolder], exists: (String) -> Bool) -> [String] {
        var result: [String] = []
        for folder in folders.sorted(by: { ($0.usedAt, $1.path) > ($1.usedAt, $0.path) }) where folder.path.hasPrefix("/") {
            let path = folder.path.count > 1 && folder.path.hasSuffix("/") ? String(folder.path.dropLast()) : folder.path
            if !result.contains(path), exists(path) { result.append(path) }
            if result.count == limit { break }
        }
        return result
    }
}

/// One launch of one agent from one click.
public struct SessionStartAttempt: Equatable, Sendable, Identifiable {
    /// Also the session id chosen for Claude.
    public let id: UUID
    public let agent: AgentSource
    public let place: SessionStartPlace
    public let folder: String?
    /// When the user clicked, in seconds since 1970.
    public let clickedAt: Double

    public init(id: UUID, agent: AgentSource, place: SessionStartPlace, folder: String?, clickedAt: Double) {
        self.id = id
        self.agent = agent
        self.place = place
        self.folder = folder
        self.clickedAt = clickedAt
    }
}

// MARK: - Proof

/// One of Herdly's hook records, reduced to what the proof needs.
public struct SessionStartEvent: Equatable, Sendable {
    public let source: AgentSource
    public let installation: String
    public let session: String
    public let name: String
    public let capturedAt: Double

    public init(source: AgentSource, installation: String, session: String, name: String, capturedAt: Double) {
        self.source = source
        self.installation = installation
        self.session = session
        self.name = name
        self.capturedAt = capturedAt
    }

    static let maximumRecord = 64 * 1024

    /// The record in `data`, nil when it is malformed, oversized or not Herdly's.
    public init?(record data: Data) {
        guard data.count <= Self.maximumRecord,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["hook_event_name"] as? String, let session = object["session_id"] as? String,
              let installation = object["installation_id"] as? String,
              let captured = (object["captured_at"] as? NSNumber)?.doubleValue, captured.isFinite else { return nil }
        switch object["source"] as? String {
        case CodexSetupRequirements.helperSource: source = .codex
        case ClaudeSetupRequirements.helperSource: source = .claude
        default: return nil
        }
        self.installation = installation
        self.session = session
        self.name = name
        capturedAt = captured
    }

    /// The records written to `directory` since `time`, newest first.
    public static func read(in directory: URL, since time: Double) -> [SessionStartEvent] {
        guard let listing = HookEventListing.listing(in: directory) else { return [] }
        return listing.records.reversed()
            .prefix { HookEventListing.created($0).timeIntervalSince1970 >= time - 1 }
            .compactMap { SafeFile.read($0, limit: maximumRecord).flatMap(SessionStartEvent.init(record:)) }
    }
}

/// What the terminal shows on the tty of the tab Herdly started, for Codex.
public enum SessionStartTitle: Equatable, Sendable {
    /// The launcher hasn't run, its process has gone, or no tab is on its tty.
    case none
    /// The terminal's tabs can't be read, such as without Automation access.
    case unreadable
    case title(String)
}

public enum SessionStartProof: Equatable, Sendable {
    case started
    /// Codex sent an event since the click, but Herdly can't read which tab it belongs to.
    case untied
    case none

    /// Claude's event must carry the session id chosen for this start. Codex chooses its own, and its hooks
    /// can carry another tab's terminal ids, so its event must be from the session that the started tab's
    /// title names (ADR 0013). An end of session proves no start.
    public static func check(_ attempt: SessionStartAttempt, installation: String?, events: [SessionStartEvent],
                             title: () -> SessionStartTitle) -> SessionStartProof {
        guard case .terminal = attempt.place, let installation else { return .none }
        let candidates = events.filter {
            $0.source == attempt.agent && $0.installation == installation && $0.capturedAt >= attempt.clickedAt
                && $0.name != "SessionEnd"
        }
        switch attempt.agent {
        case .claude:
            return candidates.contains { UUID(uuidString: $0.session) == attempt.id } ? .started : .none
        case .codex:
            guard !candidates.isEmpty else { return .none }
            switch title() {
            case .none: return .none
            case .unreadable: return .untied
            case .title(let title):
                let named = Set(candidates.map { $0.session.lowercased() })
                    .filter { HerdrCodexBindingRules.title(forSession: $0) == title }
                return named.count == 1 ? .started : .none
            }
        }
    }
}

// MARK: - The step

public struct SessionStartFlow: Equatable, Sendable {
    public enum Row: Equatable, Sendable {
        /// Not started yet; its switch shows.
        case choice(on: Bool)
        case starting
        case started
        /// Provisional: a trust prompt no one answered looks the same, so a later event still counts.
        case didNotStart
        /// Codex may be running, but Herdly isn't able to tell which tab its events come from.
        case unconfirmed
        /// A desktop app took the link. The user sends the message, so nothing has started yet.
        case opened
        case didNotOpen

        public var status: String? {
            switch self {
            case .choice: nil
            case .starting: "Starting"
            case .started: "Started"
            case .didNotStart: "Didn't start"
            case .unconfirmed: "Not confirmed"
            case .opened: "Opened"
            case .didNotOpen: "Didn't open"
            }
        }

        public var canTryAgain: Bool { self == .didNotStart || self == .didNotOpen }
    }

    /// The agents connected in this window.
    public let agents: [AgentSource]
    public private(set) var options: SessionStartOptions
    /// Recent project folders, then the one the user chose if it isn't among them.
    public private(set) var folders: [String] = []
    public private(set) var folder: String?
    public private(set) var attempts: [SessionStartAttempt] = []
    /// The attempts whose terminal or app took the launch.
    private var accepted: Set<UUID> = []
    private var chosenPlace: SessionStartPlace?
    private var rows: [AgentSource: Row] = [:]
    /// Every row of the first click has had its answer, so the step can be left with Continue.
    private var answered = false

    public init(agents: [AgentSource] = [], options: SessionStartOptions = SessionStartOptions(), folders: [String] = []) {
        self.agents = agents
        self.options = options
        offer(folders)
    }

    // MARK: Choices

    public var places: [SessionStartPlace] { options.places(for: agents) }

    public var place: SessionStartPlace? {
        chosenPlace.flatMap { places.contains($0) ? $0 : nil } ?? places.first
    }

    /// The agents with a row: those the chosen place can start, and any already tried.
    public var offered: [AgentSource] {
        agents.filter { agent in
            attempts.contains { $0.agent == agent } || place.map { options.canStart(agent, in: $0) } ?? false
        }
    }

    public func row(_ agent: AgentSource) -> Row { rows[agent] ?? .choice(on: true) }

    public var hasStarted: Bool { !attempts.isEmpty }
    private var starting: Bool { rows.values.contains(.starting) }
    /// The menus hold still while a start uses their values.
    public var canChange: Bool { !starting }

    public mutating func set(_ agent: AgentSource, on: Bool) {
        if !hasStarted { rows[agent] = .choice(on: on) }
    }

    public mutating func choose(_ place: SessionStartPlace) {
        if canChange { chosenPlace = place }
    }

    public mutating func choose(folder path: String) {
        guard canChange else { return }
        if !folders.contains(path) { folders.append(path) }
        folder = path
    }

    public mutating func update(_ options: SessionStartOptions) { self.options = options }

    /// Takes the recent folders as sessions are found. The first one is selected only while none is, so the
    /// folder never changes under the user's click.
    public mutating func offer(_ recent: [String]) {
        folders = recent + [folder].compactMap { $0 }.filter { !recent.contains($0) }
        if folder == nil { folder = folders.first }
    }

    private var selected: [AgentSource] {
        offered.filter { row($0) == .choice(on: true) }
    }

    /// Whether the folder is used: Claude Desktop's link carries none.
    public var usesFolder: Bool {
        place != .desktopApps || offered.contains(.codex)
    }

    private func hasFolder(for agents: [AgentSource]) -> Bool {
        folder != nil || (place == .desktopApps && !agents.contains(.codex))
    }

    /// The line under the cards.
    public var note: String? {
        if place == .desktopApps {
            let send = "Press Return in \(offered.count > 1 ? "each" : "the") app to send the first message."
            return offered.contains(.claude) ? send + " Choose Claude's folder in Claude." : send
        }
        let mayWait = attempts.contains { row($0.agent) == .didNotStart && accepted.contains($0.id) }
        return mayWait ? "Check the new window first. The agent may be waiting for an answer there." : nil
    }

    /// The line under an agent's row.
    public func problem(_ agent: AgentSource) -> String? {
        guard row(agent) == .unconfirmed, let last = attempts.last(where: { $0.agent == agent }) else { return nil }
        return "Herdly can't read \(last.place.title)'s tabs, so it can't confirm this session."
    }

    /// Whether macOS's Automation setting can fix `problem`.
    public func needsAutomation(_ agent: AgentSource) -> Bool {
        guard row(agent) == .unconfirmed, case .terminal(let host)? = attempts.last(where: { $0.agent == agent })?.place
        else { return false }
        return host.needsAutomationAccess
    }

    // MARK: Buttons

    public var primaryTitle: String {
        if answered { return "Continue" }
        // The count holds while the first click's starts are under way.
        let count = hasStarted ? Set(attempts.map(\.agent)).count : selected.count
        if place == .desktopApps { return count > 1 ? "Open \(count) Apps" : "Open App" }
        return count > 1 ? "Start \(count) Sessions" : "Start Session"
    }

    public var primaryEnabled: Bool {
        answered || (!hasStarted && !selected.isEmpty && hasFolder(for: selected))
    }

    public var leavesOnPrimary: Bool { answered }

    /// Skip goes once Continue does the same.
    public var showsSkip: Bool { !answered }

    /// Every agent tried is started: nothing is left to do here.
    public var finished: Bool {
        answered && attempts.allSatisfy { row($0.agent) == .started }
    }

    // MARK: Starting

    /// The user clicked the blue button: one attempt for each agent that is on.
    public mutating func start(at time: Double, id: () -> UUID = UUID.init) -> [SessionStartAttempt] {
        guard !hasStarted, primaryEnabled else { return [] }
        return selected.compactMap { begin($0, at: time, id: id()) }
    }

    /// The user clicked Try Again: a new attempt for that agent alone, where the menus now point. The
    /// earlier attempt stays watched, because its session may still be waiting in its window.
    public mutating func tryAgain(_ agent: AgentSource, at time: Double, id: () -> UUID = UUID.init) -> SessionStartAttempt? {
        guard row(agent).canTryAgain, hasFolder(for: [agent]) else { return nil }
        return begin(agent, at: time, id: id())
    }

    private mutating func begin(_ agent: AgentSource, at time: Double, id: UUID) -> SessionStartAttempt? {
        guard let place, options.canStart(agent, in: place) else { return nil }
        let carriesFolder = place != .desktopApps || agent == .codex
        let attempt = SessionStartAttempt(id: id, agent: agent, place: place, folder: carriesFolder ? folder : nil, clickedAt: time)
        attempts.append(attempt)
        rows[agent] = .starting
        return attempt
    }

    /// Whether the launch was handed over. That is never proof of a session.
    public mutating func launched(_ attempt: SessionStartAttempt, _ accepted: Bool) {
        if accepted { self.accepted.insert(attempt.id) }
        guard attempts.last(where: { $0.agent == attempt.agent }) == attempt, rows[attempt.agent] == .starting else { return }
        if attempt.place == .desktopApps {
            rows[attempt.agent] = accepted ? .opened : .didNotOpen
        } else if !accepted {
            rows[attempt.agent] = .didNotStart
        }
        noteAnswered()
    }

    /// The terminal attempts an event could still prove: every one of an agent that hasn't started.
    public var watched: [SessionStartAttempt] {
        attempts.filter { $0.place != .desktopApps && row($0.agent) != .started }
    }

    /// Takes what the events showed. Any attempt's own event starts its row, however late and whether or
    /// not Try Again followed: that session, too, came from the user's click in this row.
    public mutating func observed(_ proofs: [UUID: SessionStartProof], at time: Double) {
        for agent in Set(watched.map(\.agent)) {
            let own = watched.filter { $0.agent == agent }
            guard let last = own.last else { continue }
            if own.contains(where: { proofs[$0.id] == .started }) {
                rows[agent] = .started
            } else if row(agent) != .opened, row(agent) != .didNotOpen,
                      row(agent) != .starting || time >= last.clickedAt + SessionStart.wait,
                      attempts.last(where: { $0.agent == agent }) == last {
                rows[agent] = proofs[last.id] == .untied ? .unconfirmed : .didNotStart
            }
        }
        noteAnswered()
    }

    private mutating func noteAnswered() {
        if hasStarted, !starting { answered = true }
    }
}
