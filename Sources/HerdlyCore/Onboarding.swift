import Foundation

// The rules of the first-launch window (#516, product.md "First launch"): who sees it, where its
// switches start, its steps, what Connect does and in which order, and how a denial or a failed setup
// shows. The window and everything that touches the Mac are HerdlyApp's (`OnboardingWindow.swift`,
// `Companion+Onboarding.swift`).

/// What decides whether a launch opens onboarding.
public struct OnboardingLaunch: Equatable, Sendable {
    /// The preference that remembers `answered`. The key is the former Ghostty offer's, so anyone who
    /// answered that never sees onboarding.
    public static let answeredKey = "ghosttyFirstRunOffered"

    /// False for smoke tests, probes and preview queues.
    public var interactive: Bool
    /// Herdly is a login item, so this may be a quiet login launch.
    public var opensAtLogin: Bool
    /// Onboarding was connected or put off, or an earlier version's Ghostty offer was answered.
    public var answered: Bool
    /// An install record exists for Codex or any Claude folder.
    public var agentSetUp: Bool
    /// An events folder was chosen or given for this launch.
    public var watchesEvents: Bool
    /// The terminal switches stored so far.
    public var storedSwitches: [TerminalHost: Bool]

    public init(interactive: Bool, opensAtLogin: Bool, answered: Bool, agentSetUp: Bool, watchesEvents: Bool,
                storedSwitches: [TerminalHost: Bool]) {
        self.interactive = interactive
        self.opensAtLogin = opensAtLogin
        self.answered = answered
        self.agentSetUp = agentSetUp
        self.watchesEvents = watchesEvents
        self.storedSwitches = storedSwitches
    }

    /// Any stored switch is the user's own choice, except herdr's off, which Herdly writes by itself
    /// (`TerminalHostSwitches.restore`).
    private var choseTerminal: Bool {
        storedSwitches.contains { host, on in host != .herdr || on }
    }

    public var showsOnboarding: Bool {
        interactive && !opensAtLogin && !answered && !agentSetUp && !watchesEvents && !choseTerminal
    }
}

/// One file setup changes, and what it adds there.
public struct OnboardingFileChange: Equatable, Hashable, Sendable {
    public let path: String
    public let adds: String

    public init(path: String, adds: String) {
        self.path = path
        self.adds = adds
    }

    /// Nil when the plan adds nothing to the file.
    private init?(path: String, parts: [String]) {
        guard let first = parts.first else { return nil }
        self.init(path: path, adds: ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", "))
    }

    /// Codex's files, from a ready plan. Paths are shown as given.
    public static func codex(_ plan: CodexSetupPlan, hooksPath: String, configPath: String) -> [OnboardingFileChange] {
        [OnboardingFileChange(path: hooksPath, adds: "Hooks"),
         OnboardingFileChange(path: configPath, parts: [plan.hooksFlagAdded ? "hooks on" : nil,
                                                        plan.trustRecords.isEmpty ? nil : "hook trust",
                                                        plan.titleAdded ? "tab title" : nil].compactMap { $0 })]
            .compactMap { $0 }
    }

    /// A Claude folder's settings file, from a ready plan.
    public static func claude(_ plan: ClaudeSetupPlan, settingsPath: String) -> [OnboardingFileChange] {
        [OnboardingFileChange(path: settingsPath, parts: [plan.ownedHooks.isEmpty ? nil : "hooks",
                                                          plan.usageStatus == .ready ? "usage status line" : nil,
                                                          plan.ownedEnvironment.isEmpty ? nil : "tab title"].compactMap { $0 })]
            .compactMap { $0 }
    }
}

/// One agent as detection found it, from the same row Settings › Agents shows.
public struct OnboardingAgent: Equatable, Sendable {
    public let installed: Bool
    public let row: AgentSettingsRow
    public let changes: [OnboardingFileChange]

    public init(installed: Bool, row: AgentSettingsRow, changes: [OnboardingFileChange] = []) {
        self.installed = installed
        self.row = row
        self.changes = changes
    }

    /// Why setup can't run, in Settings' words; empty when it can, or when the agent is missing.
    var reasons: [String] {
        guard installed, !row.canTurnOn, !row.hooksInstalled else { return [] }
        return row.lines.map { line in
            switch line {
            case .restart(let text), .note(let text): text
            case .problem(let problem, _): AgentRowLine.text(problem, value: problem.value)
            }
        }
    }
}

extension TerminalHost {
    /// Whether macOS asks before Herdly may control this app.
    public var needsAutomationAccess: Bool {
        switch self {
        case .ghostty, .iTerm2, .terminalApp: true
        case .wezTerm, .rex, .herdrApp, .tmux, .zellij, .herdr: false
        }
    }
}

/// How setup ended for one agent.
public enum OnboardingSetup {
    /// The line to show when setup did not work, nil when it did. Success needs an install record, a
    /// working status and no failure message, so a doubtful result is never shown as connected.
    public static func failure(installed: Bool, working: Bool, message: String, statusText: String) -> String? {
        if !message.isEmpty { return message }
        return installed && working ? nil : statusText
    }
}

/// What moving one terminal's switch led to.
public enum OnboardingTerminalResult: Equatable, Sendable {
    case applied
    /// macOS doesn't let Herdly control the app; its switch is off again.
    case denied
}

/// The next thing Connect does. One at a time: the next is chosen once this one's result is recorded.
public enum OnboardingAction: Equatable, Sendable {
    case configure(AgentSource)
    /// Check the user's pick again and remember it, just before that terminal's switch moves.
    case saveChoice(TerminalHost, TerminalChoice)
    case setTerminal(TerminalHost, on: Bool)
}

/// The window's state. Nothing here acts: choices only change this value, and only `beginConnect` makes
/// `nextAction` return something to do.
public struct OnboardingFlow: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case welcome
        case agents
        /// "See what changes…", over the agents step.
        case changes
        case terminals
        /// Start the first sessions (`SessionStartFlow`, #518).
        case start
        case ready
    }

    public static let agentOrder: [AgentSource] = [.codex, .claude]
    /// The design's order, which differs from Settings'.
    public static let terminalOrder: [TerminalHost] = [.ghostty, .terminalApp, .iTerm2, .wezTerm, .rex, .herdrApp]
    public static let multiplexerOrder: [TerminalHost] = [.tmux, .zellij, .herdr]

    public private(set) var step = Step.welcome
    /// Nil for an agent until its detection lands.
    public private(set) var agents: [AgentSource: OnboardingAgent] = [:]
    /// Agents whose setup succeeded from this window.
    public private(set) var connected: Set<AgentSource> = []
    public private(set) var found: Set<TerminalHost>
    public private(set) var connecting = false
    /// A picker is open or its pick is being checked; Connect waits for it.
    public private(set) var choosing = false
    /// Picks that passed their checks (ADR 0028). They live only here until Connect saves them.
    public private(set) var picks: [TerminalHost: TerminalChoice] = [:]
    private var savedPicks: Set<TerminalHost> = []
    private var wrongPicks: Set<TerminalHost> = []
    private let home: String
    /// The start step's own state.
    public var start = SessionStartFlow()
    private var agentChoices: [AgentSource: Bool] = [:]
    private var failures: [AgentSource: String] = [:]
    /// Where the window's terminal switches stand.
    private var selected: Set<TerminalHost>
    /// The terminals actually switched on.
    private var applied: Set<TerminalHost> = []
    private var denied: Set<TerminalHost> = []
    private var hasConnected = false
    private var triedAgents: Set<AgentSource> = []
    private var triedTerminals: Set<TerminalHost> = []
    private var deniedThisTime = false
    private var lostPickThisTime = false

    /// Found terminals start on and the others off. `home` is shown as "~".
    public init(found: Set<TerminalHost>, home: String = NSHomeDirectory()) {
        self.found = found
        self.home = home
        selected = found
    }

    // MARK: Agents

    public mutating func detected(_ agent: AgentSource, _ value: OnboardingAgent) { agents[agent] = value }

    /// Set up from this window, or already set up, such as from Settings while this window was open.
    public func isConnected(_ agent: AgentSource) -> Bool {
        failures[agent] == nil && (connected.contains(agent) || agents[agent]?.row.hooksInstalled == true)
    }

    public func isOn(_ agent: AgentSource) -> Bool {
        isConnected(agent) || (canChange(agent) && agentChoices[agent] ?? true)
    }

    /// Undo stays in Settings, so a connected agent's switch no longer moves here.
    public func canChange(_ agent: AgentSource) -> Bool {
        !isConnected(agent) && agents[agent]?.row.canTurnOn == true
    }

    public mutating func set(_ agent: AgentSource, on: Bool) {
        guard canChange(agent) else { return }
        agentChoices[agent] = on
        if !on { failures[agent] = nil }
    }

    /// The dim text before the switch.
    public func status(_ agent: AgentSource) -> String? {
        guard let value = agents[agent] else { return "Checking" }
        return value.installed ? value.row.badge == nil ? "Checking" : nil : "Not installed"
    }

    /// The lines under the row: a failed setup's message, then why setup can't run.
    public func problems(_ agent: AgentSource) -> [String] {
        let reasons = agents[agent]?.reasons ?? []
        guard let failure = failures[agent] else { return reasons }
        return [failure] + reasons.filter { $0 != failure }
    }

    /// The agents Connect would set up now.
    public var agentsToConnect: [AgentSource] { Self.agentOrder.filter { isOn($0) && !isConnected($0) } }

    /// What Connect would write for the agents that are on.
    public var changes: [OnboardingFileChange] { agentsToConnect.flatMap { agents[$0]?.changes ?? [] } }

    // MARK: Terminals

    public func isOn(_ host: TerminalHost) -> Bool { selected.contains(host) }

    public mutating func set(_ host: TerminalHost, on: Bool) {
        if on { selected.insert(host) } else { selected.remove(host) }
        denied.remove(host)
        wrongPicks.remove(host)
    }

    /// False when nothing can be chosen now.
    public mutating func beginChoosing(_ host: TerminalHost) -> Bool {
        guard host.choiceKind != nil, step == .terminals, !connecting, !choosing else { return false }
        choosing = true
        return true
    }

    /// How a pick ended. Cancel changes nothing; a wrong one keeps an earlier good one.
    public enum Pick: Equatable, Sendable {
        case cancelled
        case wrong
        case right(TerminalChoice)
    }

    public mutating func chose(_ host: TerminalHost, _ pick: Pick) {
        guard choosing else { return }
        choosing = false
        switch pick {
        case .cancelled: break
        case .wrong: wrongPicks.insert(host)
        case .right(let choice):
            wrongPicks.remove(host)
            picks[host] = choice
            savedPicks.remove(host)
        }
    }

    /// The picks Connect would save: only those of terminals that are on.
    private var picksToSave: [TerminalHost] {
        (Self.terminalOrder + Self.multiplexerOrder).filter { isOn($0) && picks[$0] != nil && !savedPicks.contains($0) }
    }

    public enum TerminalProblem: Equatable, Sendable {
        case notFound(TerminalHost)
        case wrongChoice(TerminalHost)
        case notAllowed(TerminalHost)

        public var message: String {
            switch self {
            case .notFound(let host): host.notFoundLine
            case .wrongChoice(let host): host.wrongChoiceLine
            case .notAllowed(let host): "Herdly isn't allowed to control \(host.displayName)."
            }
        }
    }

    /// The dim text before the switch: a pick's folder, or that there is nothing to use.
    public func status(_ host: TerminalHost) -> String? {
        if let pick = picks[host] { return TerminalLocationRow.folder(of: pick.path, home: home) }
        return found.contains(host) || isOn(host) ? nil : "Not found"
    }

    public func problem(_ host: TerminalHost) -> TerminalProblem? {
        if denied.contains(host) { return .notAllowed(host) }
        guard isOn(host) else { return nil }
        if wrongPicks.contains(host) { return .wrongChoice(host) }
        return found.contains(host) || picks[host] != nil ? nil : .notFound(host)
    }

    // MARK: Steps

    /// Whether the terminals step still has something to apply; otherwise its button reads Continue.
    public var needsConnect: Bool { !hasConnected || !agentsToConnect.isEmpty || selected != applied || !picksToSave.isEmpty }

    public var primaryTitle: String {
        switch step {
        case .welcome: "Get Started"
        case .agents: "Continue"
        case .terminals: needsConnect || connecting ? "Connect" : "Continue"
        case .start: start.primaryTitle
        case .changes, .ready: "Done"
        }
    }

    public var secondaryTitle: String {
        switch step {
        case .welcome: "Set Up Later"
        case .agents, .terminals: "Back"
        case .changes: "Show Full Text"
        case .start: "Skip"
        case .ready: "Open Settings"
        }
    }

    /// Continue waits for both detections, so Connect never skips an agent that was still being checked.
    public var primaryEnabled: Bool {
        guard !connecting, !choosing else { return false }
        if step == .start { return start.primaryEnabled }
        return step != .agents || Self.agentOrder.allSatisfy { agents[$0]?.row.badge != nil }
    }

    public var secondaryEnabled: Bool { !connecting && !choosing }

    /// Moves on from a step whose button only navigates. Connect goes through `beginConnect`, and Done on
    /// the last step closes the window.
    public mutating func goForward() {
        guard primaryEnabled else { return }
        switch step {
        case .welcome, .changes: step = .agents
        case .agents: step = .terminals
        case .terminals: if !needsConnect { step = stepAfterConnect }
        case .start: if start.leavesOnPrimary { step = .ready }
        case .ready: break
        }
    }

    public mutating func goBack() {
        guard secondaryEnabled else { return }
        switch step {
        case .agents: step = .welcome
        case .changes: step = .agents
        case .terminals: step = .agents
        case .welcome, .start, .ready: break
        }
    }

    public mutating func showChanges() {
        if step == .agents, !changes.isEmpty { step = .changes }
    }

    /// Where a finished Connect leads: with no agent connected there is nothing to start.
    var stepAfterConnect: Step { connectedAgents.isEmpty ? .ready : .start }

    /// The agents the start step lists.
    public var connectedAgents: [AgentSource] { Self.agentOrder.filter(isConnected) }

    /// Skip, or a start step with nothing left to do or to offer.
    public mutating func leaveStart() {
        if step == .start { step = .ready }
    }

    // MARK: Connect

    /// `applied` is the terminals switched on now. False when there is nothing to start.
    public mutating func beginConnect(applied: Set<TerminalHost>) -> Bool {
        guard step == .terminals, !connecting, !choosing, needsConnect else { return false }
        self.applied = applied
        for agent in agentsToConnect { failures[agent] = nil }
        triedAgents = []
        triedTerminals = []
        deniedThisTime = false
        lostPickThisTime = false
        hasConnected = true
        connecting = true
        return true
    }

    /// The next action, or nil once Connect is done, which also moves to the step that follows. Agents
    /// come first. Then come the running apps macOS may ask about, one at a time in the window's order;
    /// the rest follow, so an app that isn't running is switched on without asking and is asked when it
    /// next opens. A pick is saved just before its terminal's switch, so closing the window during a prompt
    /// saves no more. Switches are read as they stand now; one moved later needs another Connect.
    public mutating func nextAction(isRunning: (TerminalHost) -> Bool) -> OnboardingAction? {
        guard connecting else { return nil }
        if let agent = agentsToConnect.first(where: { !triedAgents.contains($0) }) {
            triedAgents.insert(agent)
            return .configure(agent)
        }
        let toSave = picksToSave
        let waiting = (Self.terminalOrder + Self.multiplexerOrder).filter {
            !triedTerminals.contains($0) && (selected.contains($0) != applied.contains($0) || toSave.contains($0))
        }
        if let host = waiting.first(where: { isOn($0) && $0.needsAutomationAccess && isRunning($0) }) ?? waiting.first {
            if toSave.contains(host), let pick = picks[host] { return .saveChoice(host, pick) }
            triedTerminals.insert(host)
            return .setTerminal(host, on: isOn(host))
        }
        connecting = false
        if triedAgents.contains(where: { failures[$0] != nil }) {
            step = .agents
        } else if !deniedThisTime, !lostPickThisTime, !needsConnect {
            step = stepAfterConnect
        }
        return nil
    }

    /// Records one agent's setup; `failure` is its message, nil when it worked.
    public mutating func configured(_ agent: AgentSource, failure: String?) {
        failures[agent] = failure
        if failure == nil { connected.insert(agent) } else { connected.remove(agent) }
    }

    /// Records one pick's save. A pick that moved or changed since is dropped: its row goes back to "can't
    /// find", its switch isn't applied in this Connect, and the step stays open.
    public mutating func choiceSaved(_ host: TerminalHost, _ saved: Bool) {
        if saved {
            savedPicks.insert(host)
        } else {
            picks[host] = nil
            triedTerminals.insert(host)
            lostPickThisTime = true
        }
    }

    public mutating func terminalSet(_ host: TerminalHost, on: Bool, _ result: OnboardingTerminalResult) {
        switch result {
        case .applied:
            if on { applied.insert(host) } else { applied.remove(host) }
        case .denied:
            applied.remove(host)
            selected.remove(host)
            denied.insert(host)
            deniedThisTime = true
        }
    }
}
