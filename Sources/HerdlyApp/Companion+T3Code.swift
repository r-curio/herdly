import AppKit
import HerdlyCore

// T3 Code sessions (ADR 0030; HerdlyCore's T3Code.swift). Claude Code and Codex sessions T3 Code runs
// arrive through the same hooks as any other, with no terminal. Open re-reads where the session runs and
// which thread shows it, then follows T3 Code's link to that exact thread. A result clears when T3
// Code's own read marker covers it, never because an Open or an activation happened.

/// What the last reads said about T3 Code sessions. Held by `Companion`, main-actor only.
struct T3CodeState {
    /// Claude sessions the registry last listed as T3 Code's.
    var claudeSessions: Set<AgentSessionIdentity> = []
    /// Codex sessions whose rollout names T3 Code.
    var codexSessions: Set<UUID> = []
    /// Sessions, by lowercased id, whose thread T3 Code's state named in the latest read. A finished
    /// Claude session has usually left the registry, because T3 Code stops idle agents, so this is what
    /// still says where it opens.
    var threaded: Set<String> = []
}

/// Scheduling for the read-marker check; kept apart from `T3CodeState` so a check redraws nothing.
struct T3CodeCheck {
    var checking = false
    var nextScan: Double = 0
}

extension Companion {
    /// Whether T3 Code shows this session. A Claude session another app's process holds is that app's,
    /// even when a T3 Code thread started it.
    func isT3CodeSession(_ identity: AgentSessionIdentity) -> Bool {
        switch identity.source {
        case .codex:
            guard let session = codexSession(identity) else { return false }
            return t3Code.codexSessions.contains(session) && !isCodexTerminalSession(identity)
        case .claude:
            return isEndedT3CodeSession(identity)
                || (t3Code.claudeSessions.contains(identity) && claudeInventoryPresence(identity) != .absent)
        }
    }

    /// A Claude session no process holds, whose T3 Code thread is known: it still opens.
    func isEndedT3CodeSession(_ identity: AgentSessionIdentity) -> Bool {
        identity.source == .claude && identity.surface == .cli
            && t3Code.threaded.contains(identity.session.lowercased())
            && claudeInventoryPresence(identity) == .absent
    }

    // MARK: - Open

    func openClaudeInT3Code(_ identity: AgentSessionIdentity, request: ClaudeOpenRequest?) {
        let roots = configuredClaudeNavigationRoots()
        openInT3Code(session: identity.session, holder: { [weak self] in
            let inventories = await Task.detached {
                roots.map { ClaudeSetupDetection.activeSessionInventory(root: $0.root, capabilities: $0.capabilities) }
            }.value
            guard let self else { return .elsewhereOrUnknown }
            let scopes = Set(self.configuredClaudeNavigationRoots().map { $0.root.path })
            let complete = !inventories.isEmpty && Set(inventories.map(\.sourceScope)) == scopes
                && inventories.allSatisfy(\.available)
            let holders = inventories.flatMap(\.sessions).filter { $0.kind == .interactive && $0.sessionID == identity.session }
            let t3Holder = inventories.first { $0.sourceScope == identity.sourceScope }?.sessions.contains {
                $0.kind == .interactive && $0.sessionID == identity.session && $0.host == .t3Code
            } ?? false
            return .claude(complete: complete, holders: holders.count, t3Holder: t3Holder,
                           listedAnywhere: inventories.contains { $0.listedSessionIDs.contains(identity.session) })
        }, finish: { [weak self] result in
            guard let self else { return }
            self.recordOpen(result.recorded, claude: identity)
            // ADR 0015, #411: T3 Code shows its own prompt once the request is handed back.
            if result.handsBackRequest { self.handBackClaudeRequest(request) }
        })
    }

    /// Opens a Codex session outside any terminal: in T3 Code when its rollout says T3 Code runs it,
    /// otherwise in the Codex desktop app.
    func openCodexOutsideTerminal(_ session: UUID) {
        guard t3Code.codexSessions.contains(session) else {
            openDesktop(session)
            return
        }
        openInT3Code(session: session.uuidString, holder: { .t3Code }, finish: { _ in })
    }

    private func openInT3Code(session: String, holder: @escaping @MainActor () async -> T3CodeOpen.Holder,
                              finish: @escaping @MainActor (T3CodeOpen.Result) -> Void) {
        guard !openingTask else { return }
        openingTask = true
        let clickedAt = Date().timeIntervalSince1970
        Task { @MainActor in
            let heldBy = await holder()
            let app = Self.runningT3Code
            let store = T3CodeStore()
            // T3 Code's state is read only while T3 Code runs.
            let target = app == nil ? nil : await Task.detached { () -> (link: URL, thread: String, wasLastOpened: Bool)? in
                guard let environment = store.environmentID(),
                      let thread = store.threads(for: [session])?[session.lowercased()]?.threadID,
                      let link = T3Code.threadURL(environmentID: environment, threadID: thread) else { return nil }
                return (link, thread, store.lastOpenedThread() == thread)
            }.value
            let result: T3CodeOpen.Result
            switch T3CodeOpen.plan(holder: heldBy, link: target?.link, running: app != nil) {
            case .unavailable(let reason):
                result = .unavailable(reason)
            case .raise:
                result = Self.raiseT3Code()
            case .exact(let link):
                if let app, let target, await Self.follow(link, in: app),
                   await Self.t3CodeOpened(target.thread, clickedAt: clickedAt, wasLastOpened: target.wasLastOpened, store: store) {
                    result = .opened
                } else {
                    result = Self.raiseT3Code()
                }
            }
            finish(result)
            endVisitIntervalsAfterOpen()
            openingTask = false
            refresh()
        }
    }

    /// T3 Code lets only one copy of itself run.
    static var runningT3Code: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: T3Code.bundleIdentifier).first
    }

    static var isT3CodeRunning: Bool { runningT3Code != nil }

    /// Sends the link to this copy of T3 Code, whichever app macOS would pick for the scheme.
    private static func follow(_ link: URL, in app: NSRunningApplication) async -> Bool {
        guard let bundle = app.bundleURL else { return false }
        return (try? await NSWorkspace.shared.open([link], withApplicationAt: bundle,
                                                   configuration: NSWorkspace.OpenConfiguration())) != nil
    }

    /// Brings T3 Code forward as a whole. Herdly never launches it.
    private static func raiseT3Code() -> T3CodeOpen.Result {
        guard let app = runningT3Code else { return .unavailable(.t3CodeNotRunning) }
        return app.activate() ? .raised : .unavailable(.t3CodeNotRaised)
    }

    private static func t3CodeOpened(_ thread: String, clickedAt: Double, wasLastOpened: Bool, store: T3CodeStore) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + T3CodeOpen.verificationTimeout
        repeat {
            let openedAt = wasLastOpened ? nil : await Task.detached { store.openedAt(threadID: thread) }.value
            if T3CodeOpen.verified(openedAt: openedAt, clickedAt: clickedAt, wasLastOpened: wasLastOpened) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        } while ProcessInfo.processInfo.systemUptime < deadline
        return false
    }

    // MARK: - Read marker

    /// Every two seconds while T3 Code runs and a result it might show is queued: finds those results'
    /// threads and clears the ones T3 Code counts as read. Nothing is read otherwise.
    func checkT3Code() {
        let uptime = ProcessInfo.processInfo.systemUptime
        guard previewMode == nil, !t3CodeCheck.checking, !openingTask, uptime >= t3CodeCheck.nextScan else { return }
        t3CodeCheck.nextScan = uptime + 2
        let wanted = Set(agentQueue.snapshot.outcomes.map(\.session).filter(mayBeT3CodeSession).map { $0.session.lowercased() })
        guard !wanted.isEmpty else {
            if !t3Code.threaded.isEmpty { t3Code.threaded = [] }
            return
        }
        guard Self.isT3CodeRunning else { return }
        t3CodeCheck.checking = true
        Task { @MainActor in
            let threads = await Task.detached { T3CodeStore().threads(for: wanted) }.value
            t3CodeCheck.checking = false
            // An unreadable state says nothing: what is known stays, and nothing clears.
            guard let threads else { return }
            let threaded = Set(threads.keys)
            if t3Code.threaded != threaded { t3Code.threaded = threaded }
            acknowledgeReadT3CodeResults(threads)
        }
    }

    /// Whether T3 Code's state is asked about this session: any but one that runs in another app.
    private func mayBeT3CodeSession(_ identity: AgentSessionIdentity) -> Bool {
        switch identity.source {
        case .codex: isT3CodeSession(identity)
        case .claude: identity.surface == .cli
            && (t3Code.claudeSessions.contains(identity) || claudeInventoryPresence(identity) == .absent)
        }
    }

    private func acknowledgeReadT3CodeResults(_ threads: [String: T3CodeThread]) {
        var acknowledged = false
        for outcome in agentQueue.snapshot.outcomes where isT3CodeSession(outcome.session) {
            guard let thread = threads[outcome.session.session.lowercased()],
                  T3CodeReadAcknowledgment.isRead(arrivedAt: outcome.arrivedAt, thread: thread) else { continue }
            if outcome.session.source == .codex {
                // Codex results are held in both queues (`acknowledgeCodexCompletions`).
                guard let completion = codexTurn(outcome.identity) else { continue }
                acknowledgeCodexCompletions([completion.id])
            } else {
                agentQueue.dismiss(.outcome(outcome.id))
            }
            acknowledged = true
        }
        if acknowledged {
            saveCompletions()
            refresh()
        }
    }
}
