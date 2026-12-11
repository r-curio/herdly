import AppKit
import HerdlyCore
import Sparkle

/// Herdly's own updates through Sparkle (ADR 0029): the only file that uses it. Sparkle isn't created
/// until `UpdatePolicy` allows it, so a development build never contacts the feed. Sparkle checks daily
/// and shows its own window; nothing is downloaded or installed until the user chooses Install there.
@MainActor
final class AppUpdater: NSObject, ObservableObject {
    /// Nil while updates are off: the menu item and the Updates card are hidden.
    @Published private(set) var controller: SPUStandardUpdaterController?
    /// The version a daily check found and the user hasn't answered yet. No window opens for it.
    @Published private(set) var found: String?
    @Published private(set) var lastChecked: Date?

    private let record: (DiagnosticEvent) -> Void
    /// False once an uninstall has started: an update would put the app back.
    private let mayUpdate: () -> Bool

    init(record: @escaping (DiagnosticEvent) -> Void, mayUpdate: @escaping () -> Bool) {
        self.record = record
        self.mayUpdate = mayUpdate
    }

    var isOn: Bool { controller != nil }

    var checksAutomatically: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            objectWillChange.send()
            controller?.updater.automaticallyChecksForUpdates = newValue
        }
    }

    /// Starts Sparkle if this copy may update. The signature is read off the main thread, from disk only.
    func start(interactive: Bool, bundle: Bundle = .main) async {
        guard controller == nil else { return }
        let path = bundle.bundlePath
        // Nothing to look at in a probe or preview launch.
        let notarized = interactive ? await Task.detached(priority: .utility) { Self.isNotarized(path) }.value : false
        guard UpdatePolicy.block(interactive: interactive, notarized: notarized,
                                 feed: bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
                                 publicKey: bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String) == nil,
              controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        do {
            try controller.updater.start()
        } catch {
            record(.updateFailed(code: Self.code(error)))
            return
        }
        lastChecked = controller.updater.lastUpdateCheckDate
        self.controller = controller
    }

    /// The user's own check, or the update a daily check found. Sparkle's window comes to the front.
    func check() { controller?.checkForUpdates(nil) }

    nonisolated static func isNotarized(_ path: String) -> Bool {
        TerminalSignature.valid(path, UpdatePolicy.requirement) != nil
    }

    /// Sparkle's number only: an error's description can hold a path or an address.
    nonisolated static func code(_ error: any Error) -> Int {
        let error = error as NSError
        return error.domain == SUSparkleErrorDomain ? error.code : 0
    }
}

extension AppUpdater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard mayUpdate() else { throw CocoaError(.userCancelled) }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        record(.updateFound(DiagnosticVersion(item.displayVersionString)))
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        record(.installingUpdate(DiagnosticVersion(item.displayVersionString)))
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        lastChecked = updater.lastUpdateCheckDate
        guard let error else { return }
        switch Self.code(error) {
        case Int(SUError.noUpdateError.rawValue): record(.noUpdate)
        case Int(SUError.installationCanceledError.rawValue): break
        case let code: record(.updateFailed(code: code))
        }
    }
}

// Sparkle calls its user driver on the main thread but doesn't annotate this protocol, unlike
// SPUUpdaterDelegate; `@preconcurrency` checks that at run time.
extension AppUpdater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// A daily check never opens a window over the user's work: the menu item changes instead.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        lastChecked = controller?.updater.lastUpdateCheckDate
        if !handleShowingUpdate { found = update.displayVersionString }
    }

    func standardUserDriverWillFinishUpdateSession() { found = nil }
}
