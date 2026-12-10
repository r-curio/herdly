import AppKit
import Combine
import HerdlyCore
import SwiftUI

/// The first-launch window (#516; Paper "Herdly · First-run onboarding", page "Onboarding v3 · simple
/// lists"). It uses the Settings window's materials. Its rules are `OnboardingFlow` in HerdlyCore; what
/// its buttons do to the Mac comes in as `OnboardingActions`, so tests and renders touch nothing.

/// Everything the window can do outside itself. The defaults do nothing.
struct OnboardingActions {
    /// Connect, Set Up Later or the close button: remember it, and let the launch's held work start.
    var answer: @MainActor () -> Void = {}
    var switchedOn: @MainActor () -> Set<TerminalHost> = { [] }
    var isRunning: @MainActor (TerminalHost) -> Bool = { _ in false }
    /// Runs the agent's setup; returns its failure message, nil when it worked.
    var configure: @MainActor (AgentSource) async -> String? = { _ in nil }
    /// The picker for a terminal Herdly can't find; nil for Cancel.
    var pickTerminal: @MainActor (TerminalHost) async -> URL? = { _ in nil }
    /// Checks a pick and writes nothing; nil when it isn't that terminal.
    var checkChoice: @MainActor (TerminalHost, URL) async -> TerminalChoice? = { _, _ in nil }
    /// Checks a pick again and remembers it; false when it has changed. Called by Connect alone.
    var saveChoice: @MainActor (TerminalHost, TerminalChoice) async -> Bool = { _, _ in true }
    /// Moves a terminal's switch and returns once macOS's prompt, if any, is answered.
    var setTerminal: @MainActor (TerminalHost, Bool) async -> OnboardingTerminalResult = { _, _ in .applied }
    var fullText: @MainActor ([AgentSource]) -> SetupPreview? = { _ in nil }
    var setLaunchAtLogin: @MainActor (Bool) -> Void = { _ in }
    var openLoginItems: @MainActor () -> Void = {}
    var openAutomationSettings: @MainActor () -> Void = {}
    var openSettings: @MainActor () -> Void = {}
    var start = SessionStartActions()
}

/// What the last step shows.
struct OnboardingReady {
    var launchAtLogin = LaunchAtLoginState()
    var hotkey = NotchHotkeySetting.standard
    var hotkeyStatus = NotchHotkeyStatus.registered
}

@MainActor
final class OnboardingModel: ObservableObject {
    /// Changed here and by the start step (`OnboardingStart.swift`).
    @Published var flow: OnboardingFlow {
        didSet { if flow.step != oldValue.step { stepChanged() } }
    }
    @Published var ready = OnboardingReady()
    @Published var preview: SetupPreview?
    let actions: OnboardingActions
    /// Set by the window.
    var close: () -> Void = {}
    private(set) var closed = false
    /// The start step's launches and its watch for their events.
    var startTask: Task<Void, Never>?
    private var observations: [AnyCancellable] = []

    init(found: Set<TerminalHost>, actions: OnboardingActions) {
        flow = OnboardingFlow(found: found)
        self.actions = actions
    }

    func observe(_ observation: AnyCancellable) { observations.append(observation) }

    func detected(_ agent: AgentSource, _ value: OnboardingAgent) {
        if flow.agents[agent] != value { flow.detected(agent, value) }
    }

    func binding(_ agent: AgentSource) -> Binding<Bool> {
        Binding(get: { self.flow.isOn(agent) }, set: { self.flow.set(agent, on: $0) })
    }

    func binding(_ host: TerminalHost) -> Binding<Bool> {
        Binding(get: { self.flow.isOn(host) }, set: { self.flow.set(host, on: $0) })
    }

    func showChanges() { flow.showChanges() }

    /// Choose App… or Choose File…. A good pick is only held here until Connect; closing drops it.
    @discardableResult
    func choose(_ host: TerminalHost) -> Task<Void, Never>? {
        guard !closed, flow.beginChoosing(host) else { return nil }
        return Task {
            guard let url = await actions.pickTerminal(host), !closed else { return flow.chose(host, .cancelled) }
            let choice = await actions.checkChoice(host, url)
            flow.chose(host, closed ? .cancelled : choice.map { .right($0) } ?? .wrong)
        }
    }

    /// The step's blue button. Returns Connect's task, which ends once every result has landed.
    @discardableResult
    func primary() -> Task<Void, Never>? {
        guard flow.primaryEnabled else { return nil }
        switch flow.step {
        case .terminals where flow.needsConnect: return connect()
        case .start where !flow.start.leavesOnPrimary: return startSessions()
        case .ready: close()
        default: flow.goForward()
        }
        return nil
    }

    func secondary() {
        guard flow.secondaryEnabled else { return }
        switch flow.step {
        case .welcome: close()
        case .agents, .terminals: flow.goBack()
        case .changes: preview = actions.fullText(flow.agentsToConnect)
        case .start: flow.leaveStart()
        case .ready:
            close()
            actions.openSettings()
        }
    }

    private func connect() -> Task<Void, Never>? {
        actions.answer()
        guard flow.beginConnect(applied: actions.switchedOn()) else { return nil }
        return Task {
            // A closed window asks for nothing more; what was already started finishes by itself.
            while !closed, let action = flow.nextAction(isRunning: { actions.isRunning($0) }) {
                switch action {
                case .configure(let agent):
                    let failure = await actions.configure(agent)
                    flow.configured(agent, failure: failure)
                case let .saveChoice(host, choice):
                    let saved = await actions.saveChoice(host, choice)
                    flow.choiceSaved(host, saved)
                case let .setTerminal(host, on):
                    let result = await actions.setTerminal(host, on)
                    flow.terminalSet(host, on: on, result)
                }
            }
        }
    }

    /// The window closed, from any step and by any button.
    func didClose() {
        guard !closed else { return }
        closed = true
        observations = []
        stopWatchingStarts()
        actions.answer()
    }
}

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let model: OnboardingModel
    private let closed: () -> Void

    init(model: OnboardingModel, closed: @escaping () -> Void) {
        self.model = model
        self.closed = closed
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: OnboardingStyle.width, height: 370),
                          styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "Welcome to Herdly"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = SettingsStyle.windowBackground
        // An empty compact toolbar sets the window buttons lower, centered beside the content's top margin.
        window.toolbar = NSToolbar(identifier: "HerdlyOnboarding")
        window.toolbarStyle = .unifiedCompact
        window.isReleasedWhenClosed = false
        window.delegate = self
        let hosting = NSHostingController(rootView: OnboardingView(model: model))
        hosting.sizingOptions = .preferredContentSize
        // The content draws under the title bar and leaves its own room for it.
        hosting.safeAreaRegions = []
        window.contentViewController = hosting
        window.center()
        model.close = { [weak self] in self?.close() }
    }

    var isOpen: Bool { window.isVisible }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func close() { window.close() }

    func windowWillClose(_ notification: Notification) {
        model.didClose()
        closed()
    }

    /// A taller step grows downward; keep its buttons on the screen.
    func windowDidResize(_ notification: Notification) {
        guard let visible = window.screen?.visibleFrame, window.frame.minY < visible.minY else { return }
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: min(visible.minY, visible.maxY - window.frame.height)))
    }
}

enum OnboardingStyle {
    static let width: CGFloat = 540
    static let titleBar: CGFloat = 44
    static let footer: CGFloat = 60
    static let rowInset: CGFloat = 14
    static let hairline = Color.primary.opacity(0.08)
    static let link = Color(nsColor: SettingsStyle.dynamic(dark: NSColor(srgbRed: 0.369, green: 0.663, blue: 1, alpha: 1),
                                                           light: .linkColor))
}

struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel
    @AccessibilityFocusState private var titleFocused: Bool

    private var title: String {
        switch model.flow.step {
        case .welcome: "All your agents, in one notch"
        case .agents: "Agents"
        case .changes: "What changes"
        case .terminals: "Terminals"
        case .start: "Start your first sessions"
        case .ready: "Herdly is ready"
        }
    }

    /// Every row of the terminals step can carry a line, which is taller than a small display.
    private var bodyLimit: CGFloat {
        (NSScreen.main?.visibleFrame.height ?? 800) - OnboardingStyle.titleBar - OnboardingStyle.footer
    }

    var body: some View {
        VStack(spacing: 0) {
            CappedHeight(limit: bodyLimit) {
                ViewThatFits(in: .vertical) {
                    page
                    ScrollView { page }
                }
            }
            .padding(.top, OnboardingStyle.titleBar)
            footer
        }
        .frame(width: OnboardingStyle.width)
        .background(SettingsStyle.pageBackground)
        .sheet(item: $model.preview) { SetupPreviewSheet(preview: $0) }
        .onChange(of: model.flow.step) { titleFocused = true }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title)
                .font(.system(size: 22, weight: .semibold))
                .frame(height: 28)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($titleFocused)
            switch model.flow.step {
            case .welcome: OnboardingSample()
            case .agents: OnboardingAgents(model: model)
            case .changes: OnboardingChanges(changes: model.flow.changes)
            case .terminals: OnboardingTerminalLists(model: model)
            case .start: OnboardingStartStep(model: model)
            case .ready: OnboardingReadyRows(model: model)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 32)
        .padding(.top, 8)
        .padding(.bottom, 28)
    }

    private var footer: some View {
        HStack {
            if model.flow.step != .start || model.flow.start.showsSkip {
                Button(model.flow.secondaryTitle) { model.secondary() }
                    .buttonStyle(OnboardingButtonStyle(prominent: false))
                    .disabled(!model.flow.secondaryEnabled)
                    .keyboardShortcut(secondaryShortcut)
            }
            Spacer()
            Button(model.flow.primaryTitle) { model.primary() }
                .buttonStyle(OnboardingButtonStyle(prominent: true))
                .disabled(!model.flow.primaryEnabled)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .frame(height: OnboardingStyle.footer)
        .overlay(alignment: .top) { OnboardingStyle.hairline.frame(height: 1) }
        .background {
            // Herdly has no menu bar to carry ⌘W. Return already presses Done on What changes; Esc does too.
            Group {
                Button("Close") { model.close() }.keyboardShortcut("w", modifiers: .command)
                if model.flow.step == .changes {
                    Button("Done") { model.primary() }.keyboardShortcut(.cancelAction)
                }
            }
            .opacity(0).focusable(false).accessibilityHidden(true)
        }
    }

    /// Esc puts setup off on the first step; ⌘[ goes back, as in other Mac apps.
    private var secondaryShortcut: KeyboardShortcut? {
        switch model.flow.step {
        case .welcome: .cancelAction
        case .agents, .terminals: KeyboardShortcut("[", modifiers: .command)
        case .changes, .start, .ready: nil
        }
    }
}

/// Its content's own height, up to `limit`.
private struct CappedHeight: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) else { return .zero }
        return CGSize(width: size.width, height: min(size.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The small button that ends a row's orange line.
struct OnboardingFixButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(Color.primary.opacity(configuration.isPressed ? 0.2 : 0.12), in: .rect(cornerRadius: 6, style: .continuous))
            .contentShape(.rect(cornerRadius: 6, style: .continuous))
    }
}

/// The footer's 28pt buttons with 7pt corners.
private struct OnboardingButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(prominent ? Color.white : Color.primary.opacity(0.9))
            .padding(.horizontal, prominent ? 16 : 14)
            .frame(height: 28)
            .background(prominent ? Color.accentColor : Color.primary.opacity(0.1), in: .rect(cornerRadius: 7, style: .continuous))
            .contentShape(.rect(cornerRadius: 7, style: .continuous))
            .brightness(configuration.isPressed ? -0.08 : 0)
            .opacity(isEnabled ? 1 : 0.4)
    }
}

// MARK: - Rows

struct OnboardingCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(SettingsStyle.sectionFill, in: .rect(cornerRadius: 12, style: .continuous))
    }
}

struct OnboardingDivider: View {
    var leading = OnboardingStyle.rowInset
    var trailing = OnboardingStyle.rowInset

    var body: some View {
        OnboardingStyle.hairline.frame(height: 1).padding(.leading, leading).padding(.trailing, trailing)
    }
}

/// A row's name, dim status and switch. VoiceOver reads them as one switch: the name, then the status.
struct OnboardingSwitchRow<Icon: View>: View {
    let name: String
    let status: String?
    var dimmed = false
    var enabled = true
    let height: CGFloat
    let isOn: Binding<Bool>
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 12) {
            icon
            Text(name).font(.system(size: 13)).foregroundStyle(dimmed ? .secondary : .primary)
                .fixedSize()
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            if let status {
                // A chosen terminal's folder can be long.
                Text(status).font(.system(size: 12)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(status)
                    .accessibilityHidden(true)
            }
            Toggle(name, isOn: isOn)
                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                .disabled(!enabled)
                .accessibilityLabel(status.map { "\(name), \($0)" } ?? name)
        }
        .frame(height: height)
    }
}

/// An orange line under a row, with its fix at the trailing edge.
struct OnboardingProblem<Fix: View>: View {
    let text: String
    @ViewBuilder var fix: Fix

    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(.system(size: 12)).foregroundStyle(SettingsStyle.attentionText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            fix
        }
        .frame(minHeight: 22)
    }
}

// MARK: - Steps

/// Four sample sessions in the notch's own look. Display only.
private struct OnboardingSample: View {
    private struct Session: Hashable {
        let title: String
        let place: String
        let state: String
        let tone: WorkStatusTone
        let body: UInt32
        let light: UInt32
    }

    private static let sessions = [
        Session(title: "Fix flaky tests", place: "herdly @ main", state: "Needs approval", tone: .amber, body: 0x3B82F6, light: 0x93C5FD),
        Session(title: "Which config format?", place: "api @ schema", state: "Asked a question", tone: .amber, body: 0xD97757, light: 0xF0B79E),
        Session(title: "Package the DMG", place: "herdly @ release", state: "Done · 2m", tone: .green, body: 0x22C55E, light: 0x4CDC80),
        Session(title: "Refactor matcher", place: "core @ main", state: "Working", tone: .gray, body: 0xA855F7, light: 0xD8B4FE)
    ]
    private static let shape = UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18, style: .continuous)

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text("4 sessions").font(QuestionCardStyle.font(12, .regular)).foregroundStyle(NotchStyle.text)
                Spacer()
                Text("3 to check").font(QuestionCardStyle.font(11, .medium)).foregroundStyle(NotchStyle.ink)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(NotchStyle.well, in: .rect(cornerRadius: 4, style: .continuous))
            }
            .frame(height: 36)
            ForEach(Self.sessions, id: \.self) { session in
                HStack(spacing: 10) {
                    sprite(session)
                    Text("\(Text(session.title).foregroundStyle(NotchStyle.ink)) \(Text("· \(session.place)").foregroundStyle(NotchStyle.dim))")
                        .font(QuestionCardStyle.font(12, .regular))
                    Spacer(minLength: 0)
                    Text(session.state).font(QuestionCardStyle.font(11, .regular)).foregroundStyle(NotchStyle.stateColor(session.tone))
                }
                .frame(height: 30)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 17).padding(.top, 5).padding(.bottom, 13)
        .background(NotchStyle.ground, in: Self.shape)
        .overlay(Self.shape.strokeBorder(Color.white.opacity(0.06)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sample notch: 4 sessions, 3 to check")
    }

    /// The design's sample figure, 8x6 cells of 2pt.
    private func sprite(_ session: Session) -> some View {
        Canvas { context, _ in
            func fill(_ cells: [CGRect], _ hex: UInt32) {
                let color = Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
                for cell in cells { context.fill(Path(cell.applying(CGAffineTransform(scaleX: 2, y: 2))), with: .color(color)) }
            }
            fill([CGRect(x: 1, y: 0, width: 5, height: 4), CGRect(x: 0, y: 1, width: 7, height: 2),
                  CGRect(x: 1, y: 4, width: 1, height: 2), CGRect(x: 5, y: 4, width: 1, height: 2)], session.body)
            fill([CGRect(x: 6, y: 1, width: 2, height: 2)], session.light)
        }
        .frame(width: 16, height: 12)
    }
}

private struct OnboardingAgents: View {
    @ObservedObject var model: OnboardingModel

    private static let iconSize: CGFloat = 28
    private static var textInset: CGFloat { OnboardingStyle.rowInset + iconSize + 12 }

    var body: some View {
        OnboardingCard {
            ForEach(OnboardingFlow.agentOrder, id: \.self) { agent in
                if agent != OnboardingFlow.agentOrder.first { OnboardingDivider(leading: Self.textInset, trailing: 0) }
                row(agent)
            }
        }
        Button("See what changes…") { model.showChanges() }
            .buttonStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(OnboardingStyle.link)
            .frame(height: 16)
            .disabled(model.flow.changes.isEmpty)
    }

    private func row(_ agent: AgentSource) -> some View {
        let missing = model.flow.agents[agent]?.installed == false
        let problems = model.flow.problems(agent)
        return VStack(spacing: 0) {
            OnboardingSwitchRow(name: agent == .codex ? "Codex" : "Claude Code", status: model.flow.status(agent),
                                dimmed: missing, enabled: model.flow.canChange(agent), height: 52,
                                isOn: model.binding(agent)) {
                if missing {
                    Group {
                        if agent == .codex { PromptGlyph() } else { Image(systemName: "sparkle").font(.system(size: 12, weight: .medium)) }
                    }
                    .foregroundStyle(.secondary)
                    .frame(width: Self.iconSize, height: Self.iconSize)
                    .background(OnboardingStyle.hairline, in: .rect(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                } else {
                    AgentAppIcon(agent: agent, cornerRadius: 7, bleed: agent == .claude ? 3 : 0)
                        .frame(width: Self.iconSize, height: Self.iconSize)
                }
            }
            if !problems.isEmpty {
                VStack(spacing: 6) { ForEach(problems, id: \.self) { OnboardingProblem(text: $0) {} } }
                    .padding(.leading, Self.textInset - OnboardingStyle.rowInset)
                    .padding(.bottom, 10)
            }
        }
        .padding(.horizontal, OnboardingStyle.rowInset)
    }
}

/// The shell prompt, ">_", on a missing Codex's tile.
private struct PromptGlyph: View {
    var body: some View {
        Path { path in
            path.addLines([CGPoint(x: 0, y: 0), CGPoint(x: 4, y: 4), CGPoint(x: 0, y: 8)])
            path.move(to: CGPoint(x: 6, y: 9))
            path.addLine(to: CGPoint(x: 12, y: 9))
        }
        .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        .frame(width: 12, height: 9)
    }
}

private struct OnboardingChanges: View {
    let changes: [OnboardingFileChange]

    var body: some View {
        OnboardingCard {
            ForEach(changes, id: \.self) { change in
                if change != changes.first { OnboardingDivider() }
                HStack {
                    Text(change.path).font(QuestionCardStyle.font(12, .regular)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(change.adds).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, OnboardingStyle.rowInset)
                .frame(height: 40)
                .accessibilityElement(children: .combine)
            }
        }
        Text("Originals are backed up first.").font(.system(size: 13)).foregroundStyle(.secondary).frame(height: 16)
    }
}

private struct OnboardingTerminalLists: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        list(OnboardingFlow.terminalOrder)
        VStack(alignment: .leading, spacing: 8) {
            Text("Multiplexers").font(.system(size: 13, weight: .semibold)).frame(height: 16)
                .accessibilityAddTraits(.isHeader)
            list(OnboardingFlow.multiplexerOrder)
        }
    }

    private func list(_ hosts: [TerminalHost]) -> some View {
        OnboardingCard {
            ForEach(hosts, id: \.self) { host in
                if host != hosts.first { OnboardingDivider() }
                VStack(spacing: 0) {
                    OnboardingSwitchRow(name: host.displayName, status: model.flow.status(host), height: 38,
                                        isOn: model.binding(host)) {}
                    if let problem = model.flow.problem(host) {
                        OnboardingProblem(text: problem.message) { fix(problem) }.padding(.bottom, 10)
                    }
                }
                .padding(.horizontal, OnboardingStyle.rowInset)
            }
        }
    }

    /// The button that ends a terminal's line.
    @ViewBuilder
    private func fix(_ problem: OnboardingFlow.TerminalProblem) -> some View {
        switch problem {
        case .notAllowed(let host):
            Button("Open Settings…") { model.actions.openAutomationSettings() }
                .buttonStyle(OnboardingFixButtonStyle())
                .accessibilityLabel("Open Settings for \(host.displayName)")
                .accessibilityHint("Opens Privacy & Security, Automation")
        case .notFound(let host), .wrongChoice(let host):
            if let kind = host.choiceKind {
                ChooseTerminalButton(host: host, title: kind.buttonTitle) { model.choose(host) }
                    .buttonStyle(OnboardingFixButtonStyle())
                    .disabled(model.flow.connecting || model.flow.choosing)
            }
        }
    }
}

private struct OnboardingReadyRows: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        let launch = model.ready.launchAtLogin
        OnboardingCard {
            VStack(spacing: 0) {
                OnboardingSwitchRow(name: "Open at login", status: nil, enabled: launch.canChange, height: 44,
                                    isOn: Binding(get: { launch.isOn }, set: { model.actions.setLaunchAtLogin($0) })) {}
                if let status = launch.settingsActionStatusTitle {
                    OnboardingProblem(text: launch.operationError ?? "\(status). \(launch.detail)") {
                        Button("Open Login Items") { model.actions.openLoginItems() }.buttonStyle(OnboardingFixButtonStyle())
                    }
                    .padding(.bottom, 10)
                } else if let error = launch.operationError {
                    OnboardingProblem(text: error) {}.padding(.bottom, 10)
                }
            }
            .padding(.horizontal, OnboardingStyle.rowInset)
            OnboardingDivider()
            VStack(spacing: 0) {
                HStack {
                    Text("Open the notch")
                    Spacer()
                    Text(model.ready.hotkey.enabled ? model.ready.hotkey.hotkey.title : "Off").foregroundStyle(.primary.opacity(0.78))
                }
                .font(.system(size: 13))
                .frame(height: 44)
                .accessibilityElement(children: .combine)
                if model.ready.hotkey.enabled, let problem = model.ready.hotkeyStatus.problemLine {
                    OnboardingProblem(text: problem) {}.padding(.bottom, 10)
                }
            }
            .padding(.horizontal, OnboardingStyle.rowInset)
        }
    }
}
