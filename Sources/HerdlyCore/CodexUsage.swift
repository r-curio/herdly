import Foundation

/// One of Codex's usage windows as Codex last reported it: how much of the window is used and when it
/// resets. `CodexAccountUsage` reads both windows from Codex itself. See docs/codex-usage.md.
public struct CodexUsageWindow: Equatable, Sendable {
    public static let weeklyMinutes = 10080
    public static let fiveHourMinutes = 300

    /// Share of the window used, 0 to 100, as Codex reported it.
    public let usedPercent: Double
    /// Unix time at which the window resets.
    public let resetsAt: Double

    public init(usedPercent: Double, resetsAt: Double) {
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }

    /// Whole percent for the strip: never above 100, never negative.
    public var percentText: String { UsageShare(usedPercent: usedPercent).percentText }

    /// Once the window has reset, the reading no longer describes the current period.
    public func isCurrent(now: Double) -> Bool { resetsAt > now }

    /// The window itself while it has not reset; nil after.
    public func ifCurrent(now: Double) -> CodexUsageWindow? { isCurrent(now: now) ? self : nil }
}

/// Codex's weekly and five-hour windows from one reply; either may be absent.
public struct CodexUsageReading: Equatable, Sendable {
    public let weekly: CodexUsageWindow?
    public let fiveHour: CodexUsageWindow?

    public init(weekly: CodexUsageWindow?, fiveHour: CodexUsageWindow?) {
        self.weekly = weekly
        self.fiveHour = fiveHour
    }

    /// The windows that have not yet reset; nil once neither describes the present, so the strip
    /// shows nothing stale.
    public func current(now: Double) -> CodexUsageReading? {
        let reading = CodexUsageReading(weekly: weekly?.ifCurrent(now: now), fiveHour: fiveHour?.ifCurrent(now: now))
        return reading.weekly == nil && reading.fiveHour == nil ? nil : reading
    }

    /// Whether the plan has a five-hour limit, judged from the latest reading as reported (not
    /// `current(now:)`, where a reset window would look missing): a reading with a weekly window
    /// and no five-hour one means the plan has none (#488). Without a reading, assume it does.
    public static func hasFiveHourLimit(_ latest: CodexUsageReading?) -> Bool {
        guard let latest else { return true }
        return latest.fiveHour != nil || latest.weekly == nil
    }
}
