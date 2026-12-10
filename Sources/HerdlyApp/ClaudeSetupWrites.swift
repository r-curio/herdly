import Foundation

/// Every change Herdly makes to a Claude folder's files runs here, one at a time: Configure, Undo
/// Setup, the helper refresh, and detection's automatic usage upgrade (#481). A switch flipped while
/// detection adds usage therefore waits for it instead of interleaving with it. Each body reads the
/// files it changes when its turn comes, and the installer refuses settings that changed since its
/// plan was read, so a change queued behind another never writes from stale bytes. Bodies are
/// synchronous, so nothing else runs on this actor until one returns. They block on file I/O, so the
/// actor runs on its own serial queue rather than on the shared Swift concurrency pool (#421).
/// Codex's setup writes run here too, so an uninstall (#527) never interleaves with either agent's.
actor ClaudeSetupWrites {
    static let shared = ClaudeSetupWrites()

    private let queue = DispatchSerialQueue(label: "Herdly.ClaudeSetupWrites")

    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    func run<T: Sendable>(_ body: @Sendable () throws -> T) rethrows -> T {
        try body()
    }

    private var uninstalling = false

    func setUninstalling(_ value: Bool) { uninstalling = value }

    /// Configure. Refused during an uninstall, even when it was started before, because it would put
    /// back hooks whose helper is about to be deleted.
    func configure<T: Sendable>(_ body: @Sendable () throws -> T) throws -> T {
        guard !uninstalling else { throw Uninstalling() }
        return try body()
    }

    struct Uninstalling: LocalizedError {
        var errorDescription: String? { "Herdly is being uninstalled, so nothing was set up." }
    }
}
