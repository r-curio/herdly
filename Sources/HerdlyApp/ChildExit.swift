import Darwin
import Foundation

/// Whether a `Process` child has exited, read from the kernel rather than from `Process`.
///
/// `Process.isRunning`, `terminationStatus` and `waitUntilExit` change only once `Process` has
/// handled the exit on one of GCD's global queues, which get no thread while every CPU is busy. On
/// a three-core machine under load that took over a minute, so a probe with a sub-second deadline
/// reported a trivial command as hung (#421). `WNOWAIT` leaves the child for `Process` to reap.
enum ChildExit {
    /// The child's status once it has exited (its exit code, or the signal that ended it, as
    /// `Process.terminationStatus` reports it); nil while it runs.
    static func status(of process: Process) -> Int32? {
        var info = siginfo_t()
        while true {
            if waitid(P_PID, id_t(process.processIdentifier), &info, WEXITED | WNOHANG | WNOWAIT) == 0 {
                return info.si_pid == process.processIdentifier ? info.si_status : nil
            }
            guard errno == EINTR else { break }
        }
        // ECHILD: `Process` has already reaped the child, so its own state is final once it says so.
        return process.isRunning ? nil : process.terminationStatus
    }
}
