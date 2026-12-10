import Darwin
import Foundation
import HerdlyCore

/// `HerdlyHook --start-session <folder>`: becomes the agent one start describes (#518). It runs in the new
/// terminal, in the user's own shell environment, and adds nothing to it. `execve` keeps this process's pid
/// and start time, which with the tty noted here tell Herdly which tab the agent is in.
func startSession(in folder: String) -> Never {
    let files = SessionStartFiles(folder: URL(fileURLWithPath: folder, isDirectory: true))
    guard let request = files.take() else { stopStart("This start from Herdly was already used.") }
    guard chdir(request.folder) == 0 else { stopStart("Herdly couldn't open \(request.folder): \(String(cString: strerror(errno)))") }
    setenv("PWD", request.folder, 1)
    files.record(SessionStartLaunch(pid: getpid(), processStart: processStart() ?? 0, tty: ttyname(STDIN_FILENO).map { String(cString: $0) }))
    var arguments: [UnsafeMutablePointer<CChar>?] = request.arguments.map { strdup($0) }
    arguments.append(nil)
    execv(request.arguments[0], arguments)
    stopStart("Herdly couldn't run \(request.arguments[0]): \(String(cString: strerror(errno)))")
}

private func stopStart(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

private func processStart() -> Double? {
    var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
    let started = info.kp_proc.p_un.__p_starttime
    return Double(started.tv_sec) + Double(started.tv_usec) / 1_000_000
}
