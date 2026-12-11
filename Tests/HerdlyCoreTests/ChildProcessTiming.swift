import Foundation

/// Time limits for tests that start real processes. Starting one can stall for well over ten seconds on
/// a busy Mac (endpoint security software checks every exec, and other builds compete for it), so no
/// test may race a limit against a child's start (#421).
enum ChildProcessTiming {
    /// For a command expected to finish: it returns as soon as the command does, and only a hang gets here.
    static let patience: TimeInterval = 300
    /// How many seconds a command that must be stopped would sleep: longer than `patience`, so a run
    /// that ends within `patience` cannot have waited for it.
    static let outlasting = 900

    /// A clock for a runner whose limit is `patience`: real time until `file` has content, then a day
    /// later. The limit therefore passes exactly when the child has reported itself ready, however long
    /// it took to start. It keeps advancing, so the grace periods after the limit still end.
    static func clock(passingLimitsOnce file: URL) -> @Sendable () -> Date {
        {
            let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int
            return Date().addingTimeInterval((size ?? 0) > 0 ? 86_400 : 0)
        }
    }
}
