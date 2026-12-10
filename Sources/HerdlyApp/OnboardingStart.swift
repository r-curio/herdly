import HerdlyCore
import SwiftUI

/// Onboarding's "Start your first sessions" step (#518; Paper frames aWC, a1MF and a1NU). Its rules are
/// `SessionStartFlow` in HerdlyCore; what it does to the Mac comes in as `SessionStartActions`.
struct SessionStartActions {
    var options: @MainActor () -> SessionStartOptions = { SessionStartOptions() }
    /// Recent project folders of the sessions Herdly knows, newest first.
    var folders: @MainActor () -> [String] = { [] }
    var chooseFolder: @MainActor () async -> String? = { nil }
    /// Hands one start to its terminal or app; false when nothing was opened.
    var launch: @MainActor (SessionStartAttempt, SessionStartOptions) async -> Bool = { _, _ in false }
    /// What the hook events show for each attempt now.
    var proofs: @MainActor ([SessionStartAttempt]) async -> [UUID: SessionStartProof] = { _ in [:] }
    /// The step is over: clear what finished launches left.
    var finish: @MainActor () -> Void = {}
    /// Ready: opens the notch, without the keyboard.
    var showNotch: @MainActor () -> Void = {}
    var now: @MainActor () -> Double = { Date().timeIntervalSince1970 }
    /// Waits between two looks at the events.
    var pause: @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(1)) }
}

extension OnboardingModel {
    func stepChanged() {
        switch flow.step {
        case .start:
            flow.start = SessionStartFlow(agents: flow.connectedAgents, options: actions.start.options(),
                                          folders: actions.start.folders())
            guard !flow.start.places.isEmpty else { return flow.leaveStart() }
            startTask = Task { [weak self] in
                while !Task.isCancelled, let pause = self?.actions.start.pause {
                    await pause()
                    guard !Task.isCancelled else { return }
                    await self?.checkStarts()
                }
            }
        case .ready:
            stopWatchingStarts()
            actions.start.showNotch()
        case .welcome, .agents, .changes, .terminals: break
        }
    }

    /// Nothing more is started or watched. The agents already started are the user's own.
    func stopWatchingStarts() {
        guard let task = startTask else { return }
        task.cancel()
        startTask = nil
        actions.start.finish()
    }

    private var onStartStep: Bool { !closed && flow.step == .start }

    /// One look at the events; a step whose sessions have all started shows that until the next look.
    func checkStarts() async {
        guard onStartStep else { return }
        if flow.start.finished { return flow.leaveStart() }
        if !flow.start.hasStarted { flow.start.offer(actions.start.folders()) }
        let watched = flow.start.watched
        guard !watched.isEmpty else { return }
        let proofs = await actions.start.proofs(watched)
        guard onStartStep else { return }
        let before = flow.start
        flow.start.observed(proofs, at: actions.start.now())
        announceChanges(since: before)
    }

    /// The blue button. Returns the launches' task.
    func startSessions() -> Task<Void, Never>? {
        guard placeStillOffered() else { return nil }
        return launch(flow.start.start(at: actions.start.now()))
    }

    @discardableResult
    func tryAgain(_ agent: AgentSource) -> Task<Void, Never>? {
        guard onStartStep, placeStillOffered() else { return nil }
        return launch([flow.start.tryAgain(agent, at: actions.start.now())].compactMap { $0 })
    }

    /// Reads the options again; false when the place the user saw can't be used any more. The menu then
    /// shows another one, which needs its own click.
    private func placeStillOffered() -> Bool {
        let place = flow.start.place
        flow.start.update(actions.start.options())
        return place != nil && flow.start.place == place
    }

    private func launch(_ attempts: [SessionStartAttempt]) -> Task<Void, Never>? {
        guard !attempts.isEmpty else { return nil }
        let options = flow.start.options
        return Task {
            for attempt in attempts {
                // Closing the window or Skip starts nothing more.
                guard onStartStep else { return }
                let accepted = await actions.start.launch(attempt, options)
                let before = flow.start
                flow.start.launched(attempt, accepted)
                announceChanges(since: before)
            }
        }
    }

    func chooseStartFolder() {
        Task {
            guard let path = await actions.start.chooseFolder(), onStartStep else { return }
            flow.start.choose(folder: path)
        }
    }

    private func announceChanges(since before: SessionStartFlow) {
        for agent in flow.start.offered where flow.start.row(agent) != before.row(agent) {
            guard let status = flow.start.row(agent).status else { continue }
            AccessibilityNotification.Announcement("\(agent.onboardingName), \(status)").post()
        }
    }
}

extension AgentSource {
    var onboardingName: String { self == .codex ? "Codex" : "Claude Code" }
}

struct OnboardingStartStep: View {
    @ObservedObject var model: OnboardingModel

    private static let iconSize: CGFloat = 28
    private static var textInset: CGFloat { OnboardingStyle.rowInset + iconSize + 12 }
    private static let startedText = Color(nsColor: SettingsStyle.dynamic(
        dark: NSColor(srgbRed: 0.290, green: 0.871, blue: 0.502, alpha: 1),
        light: NSColor(srgbRed: 0.14, green: 0.54, blue: 0.24, alpha: 1)))

    private var start: SessionStartFlow { model.flow.start }

    var body: some View {
        OnboardingCard {
            ForEach(start.offered, id: \.self) { agent in
                if agent != start.offered.first { OnboardingDivider(leading: Self.textInset, trailing: 0) }
                VStack(spacing: 0) {
                    row(agent)
                    if let problem = start.problem(agent) {
                        OnboardingProblem(text: problem) {
                            if start.needsAutomation(agent) {
                                Button("Open Settings…") { model.actions.openAutomationSettings() }
                                    .buttonStyle(OnboardingFixButtonStyle())
                                    .accessibilityHint("Opens Privacy & Security, Automation")
                            }
                        }
                        .padding(.leading, Self.textInset - OnboardingStyle.rowInset)
                        .padding(.bottom, 10)
                    }
                }
                .padding(.horizontal, OnboardingStyle.rowInset)
            }
        }
        OnboardingCard {
            menuRow("Open in", value: start.place?.title ?? "") {
                ForEach(start.places, id: \.self) { place in
                    choice(place.title, selected: place == start.place) { model.flow.start.choose(place) }
                }
            }
            if start.usesFolder {
                OnboardingDivider()
                menuRow("Folder", value: start.folder.map(shortened) ?? "Choose") {
                    ForEach(start.folders, id: \.self) { folder in
                        choice(shortened(folder), selected: folder == start.folder) { model.flow.start.choose(folder: folder) }
                    }
                    if !start.folders.isEmpty { Divider() }
                    Button("Choose Folder…") { model.chooseStartFolder() }
                }
            }
        }
        if let note = start.note {
            Text(note).font(.system(size: 13)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 18)
        }
    }

    @ViewBuilder
    private func row(_ agent: AgentSource) -> some View {
        let state = start.row(agent)
        if case .choice = state {
            OnboardingSwitchRow(name: agent.onboardingName, status: nil, enabled: !start.hasStarted, height: 52,
                                isOn: Binding(get: { start.row(agent) == .choice(on: true) },
                                              set: { model.flow.start.set(agent, on: $0) })) { icon(agent) }
        } else {
            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    icon(agent)
                    Text(agent.onboardingName).font(.system(size: 13))
                    Spacer(minLength: 0)
                    Text(state.status ?? "").font(.system(size: 12)).foregroundStyle(color(state))
                }
                .accessibilityElement(children: .combine)
                if state.canTryAgain {
                    Button("Try Again") { model.tryAgain(agent) }
                        .buttonStyle(OnboardingFixButtonStyle())
                        .accessibilityLabel("Try \(agent.onboardingName) Again")
                }
            }
            .frame(height: 52)
        }
    }

    private func icon(_ agent: AgentSource) -> some View {
        AgentAppIcon(agent: agent, cornerRadius: 7, bleed: agent == .claude ? 3 : 0)
            .frame(width: Self.iconSize, height: Self.iconSize)
            .accessibilityHidden(true)
    }

    private func color(_ row: SessionStartFlow.Row) -> Color {
        switch row {
        case .started: Self.startedText
        case .didNotStart, .didNotOpen, .unconfirmed: SettingsStyle.attentionText
        case .choice, .starting, .opened: .secondary
        }
    }

    private func shortened(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { selected }, set: { _ in action() }))
    }

    private func menuRow(_ name: String, value: String, @ViewBuilder items: () -> some View) -> some View {
        HStack(spacing: 24) {
            Text(name).font(.system(size: 13)).accessibilityHidden(true)
            Spacer(minLength: 0)
            Menu(content: items) {
                HStack(spacing: 8) {
                    Text(value).lineLimit(1).truncationMode(.middle)
                    MenuArrows()
                }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(OnboardingMenuStyle())
            .disabled(!start.canChange)
            .accessibilityLabel(name)
            .accessibilityValue(value)
        }
        .padding(.horizontal, OnboardingStyle.rowInset)
        .frame(height: 44)
    }
}

/// The 24pt menu button with 6pt corners.
private struct OnboardingMenuStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Color.primary.opacity(configuration.isPressed ? 0.18 : 0.1), in: .rect(cornerRadius: 6, style: .continuous))
            .contentShape(.rect(cornerRadius: 6, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

private struct MenuArrows: View {
    var body: some View {
        Path { path in
            path.addLines([CGPoint(x: 1, y: 4.5), CGPoint(x: 4, y: 1.5), CGPoint(x: 7, y: 4.5)])
            path.addLines([CGPoint(x: 1, y: 7.5), CGPoint(x: 4, y: 10.5), CGPoint(x: 7, y: 7.5)])
        }
        .stroke(.secondary, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        .frame(width: 8, height: 12)
        .accessibilityHidden(true)
    }
}
