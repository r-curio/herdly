import Combine
import Foundation
import HerdlyCore

/// Keeps Herdly's `DiagnosticLog`: the file beside the attention snapshot, and the agent and terminal
/// changes worth a line. Nothing is written before `start`, so previews, probes and tests leave no file.
@MainActor
final class DiagnosticsRecorder {
    private(set) var log = DiagnosticLog()
    private var file: URL?
    private var codex: DiagnosticConnection?
    private var claude: [DiagnosticConnection] = []
    private var terminals: [TerminalHost: Bool] = [:]
    private var subscriptions: Set<AnyCancellable> = []
    private let now: () -> Double

    init(now: @escaping () -> Double = { Date().timeIntervalSince1970 }) { self.now = now }

    func start(file: URL, version: String?, build: String?) {
        self.file = file
        log = DiagnosticLogStore.load(from: file)
        log.recordLaunch(version: version, build: build, at: now())
        save()
    }

    /// Ends writing for good, before an uninstall deletes the folder.
    func stop() {
        file = nil
        subscriptions = []
    }

    func record(_ event: DiagnosticEvent) {
        guard file != nil else { return }
        log.record(event, at: now())
        save()
    }

    func observe(_ companion: Companion) {
        // `@Published` sends before the property changes; the main queue delivers after.
        companion.$setupStatus.combineLatest(companion.$setupChecked).receive(on: DispatchQueue.main)
            .sink { [weak self] status, checked in if checked { self?.noteCodex(DiagnosticConnection(status)) } }
            .store(in: &subscriptions)
        companion.claude.$roots.combineLatest(companion.claude.$checked).receive(on: DispatchQueue.main)
            .sink { [weak self] roots, checked in if checked { self?.noteClaude(roots.map { DiagnosticConnection($0.status) }) } }
            .store(in: &subscriptions)
        companion.$hostSwitches.receive(on: DispatchQueue.main)
            .sink { [weak self] switches in self?.noteTerminals(switches) }
            .store(in: &subscriptions)
    }

    func noteCodex(_ state: DiagnosticConnection) {
        guard state != codex else { return }
        codex = state
        record(.codex(state))
    }

    func noteClaude(_ states: [DiagnosticConnection]) {
        for (index, state) in states.enumerated() where !claude.indices.contains(index) || claude[index] != state {
            record(.claude(folder: index + 1, state))
        }
        claude = states
    }

    /// Terminals start off, so a launch writes a line only for the ones that are on.
    func noteTerminals(_ switches: TerminalHostSwitches) {
        for host in TerminalHost.allCases where switches.isOn(host) != terminals[host, default: false] {
            terminals[host] = switches.isOn(host)
            record(.terminal(host, on: switches.isOn(host)))
        }
    }

    /// At most a few kilobytes and a handful of writes a day.
    private func save() {
        guard let file else { return }
        DiagnosticLogStore.save(log, to: file)
    }
}
