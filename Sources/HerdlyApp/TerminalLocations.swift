import AppKit
import HerdlyCore
import SwiftUI
import UniformTypeIdentifiers

/// Where each choosable host is, for the rows of Settings › Terminals and onboarding, and the picker that
/// changes it (ADR 0028). Display state only: every use of a tool asks `TerminalLocator` again.
@MainActor
final class TerminalLocations: ObservableObject {
    /// Empty until the first `refresh`.
    @Published private(set) var locations: [TerminalHost: TerminalLocation] = [:]
    /// Hosts whose latest pick was wrong.
    @Published private(set) var rejected: Set<TerminalHost> = []
    /// Called when a known location changed, so the host's integration starts over.
    var onChange: ((TerminalHost) -> Void)?

    private let locator: TerminalLocator
    private let pick: @MainActor (TerminalHost) async -> URL?
    private var choosing = false
    /// Bumped by every pick, so a refresh that began before it applies to nothing.
    private var generation = 0

    init(locator: TerminalLocator = .shared,
         pick: @escaping @MainActor (TerminalHost) async -> URL? = { await TerminalPicker.pick($0, over: NSApp.keyWindow) }) {
        self.locator = locator
        self.pick = pick
    }

    func row(_ host: TerminalHost, on: Bool, scanFoundNothing: Bool = false) -> TerminalLocationRow {
        TerminalLocationRow(host: host, on: on, location: locations[host], rejected: rejected.contains(host),
                            scanFoundNothing: scanFoundNothing, home: NSHomeDirectory())
    }

    /// Looks again, off the main actor. Runs no tool.
    func refresh() async {
        let locator = locator, started = generation
        let found = await Task.detached(priority: .userInitiated) {
            Dictionary(uniqueKeysWithValues: TerminalHost.choosable.map { ($0, locator.location($0)) })
        }.value
        // A pick landed meanwhile: what was read may predate it.
        guard started == generation else { return await refresh() }
        for (host, location) in found { apply(location, to: host) }
    }

    /// Opens the picker and checks the pick. Cancel changes nothing; a wrong pick keeps any earlier choice.
    func choose(_ host: TerminalHost) async {
        guard host.choiceKind != nil, !choosing else { return }
        choosing = true
        defer { choosing = false }
        guard let url = await pick(host) else { return }
        let locator = locator, path = url.path
        let (accepted, location) = await Task.detached(priority: .userInitiated) {
            (locator.choose(host, path: path), locator.location(host))
        }.value
        generation += 1
        if accepted { rejected.remove(host) } else { rejected.insert(host) }
        let known = locations[host] != nil
        apply(location, to: host)
        // `apply` is silent for a host not looked at before.
        if accepted, !known { onChange?(host) }
    }

    /// The host's switch moved: an earlier wrong pick is forgotten.
    func switchChanged(_ host: TerminalHost) {
        if rejected.contains(host) { rejected.remove(host) }
    }

    private func apply(_ location: TerminalLocation, to host: TerminalHost) {
        let before = locations[host]
        guard before != location else { return }
        locations[host] = location
        if before != nil { onChange?(host) }
    }
}

/// The standard macOS picker for a host's app or file, as a sheet on `window`.
enum TerminalPicker {
    @MainActor static func pick(_ host: TerminalHost, over window: NSWindow?) async -> URL? {
        guard let kind = host.choiceKind else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        // A sheet shows its message, not its title.
        panel.message = "Choose \(host.nameInSentence)"
        panel.prompt = "Choose"
        switch kind {
        case .app: panel.allowedContentTypes = [.applicationBundle]
        // Command-line tools often sit in hidden folders.
        case .file: panel.showsHiddenFiles = true
        }
        // A sheet or a window, not `runModal`, so the refresh timer and approval cards keep running.
        let response = if let window {
            await panel.beginSheetModal(for: window)
        } else {
            await panel.begin()
        }
        return response == .OK ? panel.url : nil
    }
}

/// Choose App… or Choose File… beside a row's location line.
struct ChooseTerminalButton: View {
    let host: TerminalHost
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .controlSize(.small)
            .accessibilityLabel("\(title) for \(host.displayName)")
    }
}

extension Companion {
    /// Looks at every choosable host again, for a view that shows their rows.
    func refreshTerminalLocations() async {
        guard previewMode == nil else { return }
        terminalLocations.onChange = { [weak self] in self?.terminalLocationChanged($0) }
        await terminalLocations.refresh()
    }

    /// Choose App… or Choose File… for `host`.
    func chooseTerminal(_ host: TerminalHost) {
        guard previewMode == nil else { return }
        Task { await terminalLocations.choose(host) }
    }

    /// Connect's save of a pick made in onboarding. False when it is no longer what was checked. A host whose
    /// switch is still off is started by its switch, which Connect moves next.
    func saveOnboardingChoice(_ host: TerminalHost, _ choice: TerminalChoice) async -> Bool {
        guard await Task.detached(priority: .userInitiated, operation: { TerminalLocator.shared.save(host, choice) }).value
        else { return false }
        if hostSwitches.isOn(host) { terminalLocationChanged(host) }
        // Settings may be open beside onboarding.
        if !terminalLocations.locations.isEmpty { await refreshTerminalLocations() }
        return true
    }

    /// A host was found, lost or chosen while Herdly runs: forget its last scan and look at it afresh.
    /// While onboarding waits for Connect nothing starts; `releaseOnboardingHold` starts what was held.
    func terminalLocationChanged(_ host: TerminalHost) {
        guard !onboardingHold else { return }
        let on = hostSwitches.isOn(host)
        switch host {
        case .wezTerm: wezTermSwitchChanged(on)
        case .rex: rexSwitchChanged(on)
        case .herdrApp: herdrAppSwitchChanged(on)
        case .tmux: tmuxSwitchChanged(on)
        case .zellij: zellijSwitchChanged(on)
        case .herdr: scanHerdr()
        case .ghostty, .iTerm2, .terminalApp: break
        }
    }
}
