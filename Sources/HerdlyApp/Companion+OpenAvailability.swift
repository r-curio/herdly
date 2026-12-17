import AppKit
import HerdlyCore

// The Open line on terminal session cards (#267; product.md, Notch, "Open unavailable"). A scan every
// three seconds, while a Codex or Claude CLI card outside herdr that shows Open is queued,
// picks each card's Open route on `CodexTabReads` of the hosts Herdly may contact (HerdlyCore's
// `TerminalOpenScan`, which lists what it shares with a click) and resolves a miss with ADR 0015's
// fallback rules. A card whose Open is unavailable shows the reason's line in place of
// Open; a fallback shows nothing. A click's own recheck records its result too, so an Open the scan
// offered but the click found unavailable shows the same line on that card until the next scan. herdr
// sessions keep their own presentation (Companion+HerdrPresentation.swift).

/// The availability scan's scheduling. Main-actor only; memory only.
@MainActor
final class OpenAvailabilityScanState {
    var scanning = false
    var nextScan: Double = 0
}

/// The sessions one scan classifies, read on the main actor.
private struct OpenAvailabilityTargets: Sendable {
    var codex: [String: UUID] = [:]
    var claude: [String: (identity: AgentSessionIdentity, rows: [ClaudeInventorySession], records: [HerdrHookPaneRecord])] = [:]

    var isEmpty: Bool { codex.isEmpty && claude.isEmpty }
}

/// What the scan read off the main actor: each session's route, and the walks and tty times its
/// fallback needs. Availability is resolved back on the main actor, where `TerminalApps.isRunning` reads.
private struct OpenAvailabilityObservations: Sendable {
    var routes: [String: (route: OpenScanRoute, agent: AgentSource)] = [:]
    var walks: [Int32: TerminalAppWalk] = [:]
    var ttyWrittenAt: [String: Double] = [:]
    /// The terminal app each Claude card's verified registry process walked to (#280).
    var claudeHosts: [String: TerminalHost] = [:]
}

extension Companion {
    /// The key of a card's Open line, nil for a card that has none (a desktop session).
    func openLineKey(_ identity: AgentSessionIdentity) -> String? {
        switch identity.source {
        case .codex:
            guard isCodexTerminalSession(identity), let session = codexSession(identity) else { return nil }
            return openLineKey(codex: session)
        case .claude:
            guard identity.surface == .cli else { return nil }
            return "claude:\(identity.sourceScope):\(identity.session)"
        }
    }

    func openLineKey(codex session: UUID) -> String { "codex:\(session.uuidString.lowercased())" }

    /// Whether a terminal card offers Open: the latest scan did not find it unavailable.
    func offersTerminalOpen(_ identity: AgentSessionIdentity) -> Bool {
        openLineKey(identity).map(openLines.offersOpen) ?? true
    }

    /// The reason whose line a terminal card shows, from the scan or a click; nil for none.
    func terminalOpenLine(_ identity: AgentSessionIdentity) -> OpenUnavailableReason? {
        openLineKey(identity).flatMap(openLines.line(for:))
    }

    /// Records a Codex Open's result on its card (product.md: a click-time unavailable cause shows the
    /// same line as the navigation message, on that card).
    func recordOpen(_ result: TerminalOpenResult, codex session: UUID) {
        updateOpenLines { $0.recordOpen(result, for: openLineKey(codex: session), at: Date().timeIntervalSince1970) }
    }

    func recordOpen(_ result: TerminalOpenResult, claude identity: AgentSessionIdentity) {
        guard let key = openLineKey(identity) else { return }
        updateOpenLines { $0.recordOpen(result, for: key, at: Date().timeIntervalSince1970) }
    }

    /// Publishes only a change, so the 0.2 s refresh does not redraw the notch for nothing.
    private func updateOpenLines(_ change: (inout OpenUnavailableLines<String>) -> Void) {
        var lines = openLines
        change(&lines)
        if lines != openLines { openLines = lines }
    }

    /// The terminal cards whose Open takes a terminal route this scan can follow: Codex terminal sessions
    /// and live Claude CLI sessions with Open, neither routed through herdr (as `openCLI` and
    /// `openClaude` decide).
    private var openAvailabilityTargets: OpenAvailabilityTargets {
        var targets = OpenAvailabilityTargets()
        for item in orderedAgentAttentionItems {
            let identity = item.session
            guard let key = openLineKey(identity) else { continue }
            switch identity.source {
            case .codex:
                guard cliTerminalHostOn, let session = codexSession(identity) else { continue }
                let herdrRoute = herdrBinding(for: HerdrSessionKey(agent: .codex, sessionID: session.uuidString))
                if herdrRoute != .notInHerdr, ghosttyEnabled || herdrRoute != .unavailable(.ghosttyControlsOff) { continue }
                targets.codex[key] = session
            case .claude:
                // A Claude Desktop or T3 Code session has no terminal route to scan; its Open rechecks at
                // click time (#471, ADR 0030).
                guard !isBackgroundClaudeSession(identity), !isClaudeDesktopSession(identity), !isT3CodeSession(identity),
                      canOpenClaude(identity) else { continue }
                let herdrRoute = herdrBinding(for: HerdrSessionKey(agent: .claude, sessionID: identity.session))
                if herdrRoute != .notInHerdr, herdrRoute != .unavailable(.ghosttyControlsOff) { continue }
                let rows = (claudeInventories[identity.sourceScope]?.sessions ?? [])
                    .filter { $0.kind == .interactive && $0.sessionID == identity.session }
                targets.claude[key] = (identity, rows, newestHookRecords(forClaudeSession: identity.session))
            }
        }
        return targets
    }

    /// Seconds between availability scans.
    static let openAvailabilityInterval: Double = 3
    /// The oldest Ghostty inventory, in seconds, the scan reuses while Ghostty is the only host on
    /// (Ghostty's own scan runs every two seconds).
    static let openAvailabilityGhosttyMaxAge: Double = 6

    /// Every `openAvailabilityInterval` seconds while a terminal card that shows Open is queued, running
    /// and waiting cards included; one scan at a time, none during an Open, and none before
    /// the first reminder scan has said which Codex sessions are live. Hosts Herdly may contact are read
    /// through `CodexTabReads.read`, as the iTerm2 Open's revalidation reads them; with Ghostty alone on,
    /// Ghostty's latest scan is reused and nothing is read.
    func checkOpenAvailability() {
        let uptime = ProcessInfo.processInfo.systemUptime
        guard previewMode == nil, !openAvailability.scanning, !openingTask, uptime >= openAvailability.nextScan else { return }
        let keys = Set(orderedAgentAttentionItems.compactMap { openLineKey($0.session) })
        updateOpenLines { $0.retain(keys) }
        refreshLiveClaudeSessionHosts()
        let targets = openAvailabilityTargets
        // A card the scan no longer covers loses its scan line on every tick, whether or not a scan runs.
        updateOpenLines { $0.retainScanned(Set(targets.codex.keys).union(targets.claude.keys)) }
        // Ghostty controls awaiting Automation are treated as off, as `otherTabHosts` reads them.
        let ghosttyVerified = ghosttyEnabled && ghosttyPermissionVerified
        // A host whose Automation consent is not settled is never read on a schedule, so no scan raises
        // macOS's prompt. A click still rechecks.
        func consentSettled(_ access: GhosttyAutomationAccess?) -> Bool {
            switch access {
            case nil, .consentRequired?: false
            default: true
            }
        }
        let consentPending = (hostSwitches.mayContact(.iTerm2) && (iTerm2.probing || !consentSettled(iTerm2.access)))
            || (terminalAppSwitchedOn && (terminalApp.probing || !consentSettled(terminalApp.access)))
        // A closed gate keeps the latest lines as they are (no flicker); cards that left are dropped above.
        guard !targets.isEmpty, cliLivenessRead, !consentPending else { return }
        let others = otherTabHosts
        let otherHostOn = others.iTerm2Running != nil || others.terminalAppOn || others.wezTermRunning != nil
            || others.tmuxOn || others.zellijOn || others.rexOn || others.herdrAppOn
        // Ghostty alone: its title route reads the inventory Ghostty's own two-second scan took.
        var ghosttySnapshot: GhosttySnapshot?
        var ghosttyRunning = others.ghosttyRunning
        if !otherHostOn {
            ghosttyRunning = ghosttyVerified && TerminalApps.isRunning(.ghostty)
            ghosttySnapshot = knownGhosttySnapshot
            let fresh = Date().timeIntervalSince1970 - ghosttyInventoryAt <= Self.openAvailabilityGhosttyMaxAge
            if ghosttyRunning, ghosttySnapshot == nil || !fresh {
                // Nothing current to follow the route on: the latest lines stay until Ghostty's scan catches up.
                return
            }
        }
        openAvailability.scanning = true
        openAvailability.nextScan = uptime + Self.openAvailabilityInterval
        let terminalAppRunning: Bool? = terminalAppSwitchedOn ? TerminalApps.isRunning(.terminalApp) : nil
        let titles = Set(targets.codex.values.map(GhosttyMatch.title))
        let observedSwitches = hostSwitches
        let observedGhostty = (ghosttyEnabled, ghosttyPermissionVerified)
        let switches: TerminalHostSwitches = {
            var effective = observedSwitches
            if !ghosttyVerified { effective.set(.ghostty, on: false) }
            return effective
        }()
        let ghosttyOn = ghosttyVerified
        let live = liveCLI
        let lastSeen = lastSeenHosts
        let liveClaude = liveClaudeSessions.values.flatMap { $0 }
        let snapshot = ghosttySnapshot
        let running = ghosttyRunning
        let startedAt = Date().timeIntervalSince1970
        Task { @MainActor in
            let observed = await Task.detached { () -> OpenAvailabilityObservations in
                let claudeProcesses = targets.claude.mapValues { ClaudeTabProcess.read($0.rows) }
                var reads = TerminalOpenScanReads(switches: switches, ghosttyOn: ghosttyOn, inventories: [:], processes: [:],
                                                  secondRead: [:], ghostty: snapshot, ghosttyRunning: running)
                if otherHostOn {
                    let taken = CodexTabReads.read(titles: titles, claudeTTYs: Set(claudeProcesses.values.compactMap(\.tty)),
                                                   ghosttyOn: others.ghosttyOn, ghosttyRunning: others.ghosttyRunning,
                                                   iTerm2Running: others.iTerm2Running, terminalAppRunning: terminalAppRunning,
                                                   wezTermRunning: others.wezTermRunning, tmuxOn: others.tmuxOn,
                                                   zellijOn: others.zellijOn, rexOn: others.rexOn,
                                                   herdrAppOn: others.herdrAppOn)
                    reads = TerminalOpenScanReads(switches: switches, ghosttyOn: ghosttyOn, inventories: taken.inventories,
                                                  processes: taken.processes, secondRead: taken.secondRead,
                                                  multiplexerClientTTYs: taken.multiplexerClientTTYs, tmux: taken.tmux,
                                                  zellij: taken.zellij, ghostty: taken.ghostty, ghosttyRunning: running)
                }
                var result = OpenAvailabilityObservations()
                for (key, session) in targets.codex {
                    let route = TerminalOpenScan.codex(session: session, liveSessions: live, reads: reads,
                                                       lastSeenHost: lastSeen[session])
                    result.routes[key] = (route, .codex)
                }
                for (key, target) in targets.claude {
                    let process = claudeProcesses[key] ?? ClaudeTabProcess(process: .unidentified, observed: nil)
                    let route = TerminalOpenScan.claude(sessionID: target.identity.session, process: process.process,
                                                        observed: process.observed, newestRecords: target.records,
                                                        liveSessionIDs: liveClaude, reads: reads)
                    result.routes[key] = (route, .claude)
                    if let pid = ClaudeLastSeenHost.pidToWalk(process: process.process, observed: process.observed),
                       let host = ClaudeLastSeenHost.host(from: TerminalApps.walk(from: pid)) {
                        result.claudeHosts[key] = host
                    }
                }
                for pid in Set(result.routes.values.flatMap(\.route.pidsToWalk)) { result.walks[pid] = TerminalApps.walk(from: pid) }
                for tty in Set(result.routes.values.flatMap(\.route.ttysToTime)) {
                    result.ttyWrittenAt[tty] = TerminalTTYReads.writtenAt(tty)
                }
                return result
            }.value
            openAvailability.scanning = false
            // A walk names the process's app whatever the switches, so it is kept even when the lines are not.
            lastSeenClaudeHosts.merge(observed.claudeHosts) { _, latest in latest }
            refreshLiveClaudeSessionHosts()
            // A switch that moved during the scan makes its reads apply to nothing.
            guard observedSwitches == hostSwitches, observedGhostty == (ghosttyEnabled, ghosttyPermissionVerified) else { return }
            let results = observed.routes.mapValues { entry in
                entry.route.availability(agent: entry.agent, switches: switches, walks: observed.walks,
                                         ttyWrittenAt: observed.ttyWrittenAt, isRunning: TerminalApps.isRunning)
            }
            let current = Set(orderedAgentAttentionItems.compactMap { openLineKey($0.session) })
            updateOpenLines { lines in
                lines.applyScan(results.filter { current.contains($0.key) }, startedAt: startedAt)
                lines.retain(current)
            }
        }
    }

    /// The terminal apps that live Claude CLI sessions' verified processes last walked to, whatever the
    /// switches (#248): a queued card the inventories list as live, with an app recorded under its key.
    /// A session that ended or left the queue drops out on the next tick. Publishes only a change.
    func refreshLiveClaudeSessionHosts() {
        var hosts: Set<TerminalHost> = []
        for item in orderedAgentAttentionItems {
            let identity = item.session
            guard identity.source == .claude, identity.surface == .cli,
                  claudeInventoryPresence(identity) == .live,
                  let key = openLineKey(identity), let host = lastSeenClaudeHosts[key] else { continue }
            hosts.insert(host)
        }
        if hosts != liveClaudeSessionHosts { liveClaudeSessionHosts = hosts }
    }

    /// The switched-off, installed terminal apps whose rows show "Sessions seen here." (#248).
    var switchedOffHostsWithSessions: Set<TerminalHost> {
        SwitchedOffHostSessions.hosts(liveSessionHosts: liveClaudeSessionHosts, switches: hostSwitches,
                                      installed: terminalHostInstalled)
    }

    /// Whether a terminal app is installed, as its Settings row reads it.
    func terminalHostInstalled(_ host: TerminalHost) -> Bool {
        switch host {
        case .ghostty: setupCapabilities.ghosttyInstalled
        case .iTerm2: iTerm2.installed
        case .terminalApp: terminalApp.version != nil
        case .wezTerm: wezTerm.installed
        case .rex: rex.installed
        case .herdrApp: herdrApp.installed
        case .tmux, .zellij, .herdr: false
        }
    }

    /// A row's Turn On while live Claude sessions were seen in its switched-off app; nil otherwise.
    func seenHereTurnOn(_ host: TerminalHost) -> (() -> Void)? {
        guard switchedOffHostsWithSessions.contains(host) else { return nil }
        return { [weak self] in self?.turnOnTerminalHost(host) }
    }

    /// The row's Turn On: the same as moving its switch on, Automation consent included.
    func turnOnTerminalHost(_ host: TerminalHost) {
        if host == .ghostty {
            ghosttyEnabled = true
            ghosttyChanged(true)
        } else {
            setHostSwitch(host, on: true)
        }
    }
}
