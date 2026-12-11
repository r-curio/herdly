import Foundation

/// The kind of display the notch sits on. Every kind shares one set of appearance choices; the kind
/// only decides what the camera housing hides, such as the center label.
public enum DisplayProfile: String, CaseIterable, Identifiable, Sendable {
    case macBookNotch
    case externalDisplay

    public var id: String { rawValue }

    public init(hasCameraHousing: Bool) {
        self = hasCameraHousing ? .macBookNotch : .externalDisplay
    }
}

/// What the strip's left wing shows.
public enum StripLeftWing: String, CaseIterable, Sendable {
    case spritesAndCount
    case countOnly
    case none
}

/// The one-line label between the wings. Only drawn where no camera housing covers that space.
public enum StripCenterLabel: String, CaseIterable, Sendable {
    case taskName
    case sessionName
    case off
}

/// Which of one agent's usage windows its strip ring shows (#488): the five-hour window, the weekly
/// (Claude: seven-day) window, both, or neither, which removes that agent's ring.
public struct UsageWindows: Equatable, Sendable, RawRepresentable {
    public var fiveHour: Bool
    public var weekly: Bool

    public static let both = UsageWindows(fiveHour: true, weekly: true)
    public static let none = UsageWindows(fiveHour: false, weekly: false)

    public init(fiveHour: Bool, weekly: Bool) {
        self.fiveHour = fiveHour
        self.weekly = weekly
    }

    /// Stored as "both", "fiveHour", "weekly" or "off"; anything else is unrecognised.
    public init?(rawValue: String) {
        switch rawValue {
        case "both": self = .both
        case "fiveHour": self.init(fiveHour: true, weekly: false)
        case "weekly": self.init(fiveHour: false, weekly: true)
        case "off": self.init(fiveHour: false, weekly: false)
        default: return nil
        }
    }

    public var rawValue: String {
        switch (fiveHour, weekly) {
        case (true, true): "both"
        case (true, false): "fiveHour"
        case (false, true): "weekly"
        case (false, false): "off"
        }
    }

    /// The windows the ring draws: the saved choice, without a five-hour window the agent's plan
    /// does not have. The choice itself is kept, so it returns once a reading reports the window.
    public func shown(fiveHourAvailable: Bool) -> UsageWindows {
        UsageWindows(fiveHour: fiveHour && fiveHourAvailable, weekly: weekly)
    }
}

public enum QueueSort: String, CaseIterable, Sendable {
    /// Queue priority, oldest arrival first within each group.
    case needsAttention
    /// Live approvals and waiting questions stay first; every other row is newest event first.
    case lastUpdate
}

/// What follows each name in the open queue (D21): the repo folder and branch, or one of them.
public enum QueueLabelFormat: String, CaseIterable, Sendable {
    case repoAtBranch
    case repoOnly
    case branchOnly
}

public enum QueueGrouping: String, CaseIterable, Sendable {
    case none
    case state
    case agent
    case project
}

/// How much wider the open panel is than the collapsed strip. Standard is the instrument in DESIGN.md.
public enum PanelWidth: String, CaseIterable, Sendable {
    case standard
    case wide
    case extraWide

    /// Width opening adds to the collapsed body.
    public var growth: CGFloat {
        switch self {
        case .standard: 60
        case .wide: 160
        case .extraWide: 260
        }
    }

    /// Narrowest body the open panel gets.
    public var minimumBody: CGFloat {
        switch self {
        case .standard: 380
        case .wide: 480
        case .extraWide: 580
        }
    }
}

/// How long an unacknowledged outcome stays current before it is listed under "Earlier".
/// Moving is presentation decay only; it never acknowledges.
public enum EarlierDelay: String, CaseIterable, Sendable {
    case twoMinutes
    case fiveMinutes
    case tenMinutes
    case twentyMinutes
    case never

    /// Seconds after arrival, or nil when outcomes never move.
    public var seconds: Double? {
        switch self {
        case .twoMinutes: 2 * 60
        case .fiveMinutes: 5 * 60
        case .tenMinutes: 10 * 60
        case .twentyMinutes: 20 * 60
        case .never: nil
        }
    }
}

/// The strip and queue choices, shared by every display. The standard value is the instrument described in
/// DESIGN.md, so a user who changes nothing sees no difference.
public struct NotchAppearance: Equatable, Sendable {
    public var leftWing: StripLeftWing
    public var centerLabel: StripCenterLabel
    /// Which windows Claude Code's usage ring shows; both by default.
    public var claudeUsage: UsageWindows
    /// Which windows Codex's usage ring shows; both by default.
    public var codexUsage: UsageWindows
    public var sprite: SpriteKind
    public var sort: QueueSort
    public var grouping: QueueGrouping
    public var earlier: EarlierDelay
    public var panelWidth: PanelWidth
    /// What follows each name in the open queue. The Settings menu for it is #324.
    public var labelFormat: QueueLabelFormat

    public static let standard = NotchAppearance(leftWing: .spritesAndCount, centerLabel: .taskName,
                                                 claudeUsage: .both, codexUsage: .both,
                                                 sprite: .sheep, sort: .needsAttention, grouping: .none,
                                                 earlier: .fiveMinutes, panelWidth: .standard, labelFormat: .repoAtBranch)

    public init(leftWing: StripLeftWing, centerLabel: StripCenterLabel,
                claudeUsage: UsageWindows = .both, codexUsage: UsageWindows = .both,
                sprite: SpriteKind, sort: QueueSort, grouping: QueueGrouping, earlier: EarlierDelay,
                panelWidth: PanelWidth = .standard, labelFormat: QueueLabelFormat = .repoAtBranch) {
        self.leftWing = leftWing
        self.centerLabel = centerLabel
        self.claudeUsage = claudeUsage
        self.codexUsage = codexUsage
        self.sprite = sprite
        self.sort = sort
        self.grouping = grouping
        self.earlier = earlier
        self.panelWidth = panelWidth
        self.labelFormat = labelFormat
    }

    /// The camera housing covers the centre of the strip, so the label is never drawn there.
    public func effectiveCenterLabel(on profile: DisplayProfile) -> StripCenterLabel {
        profile == .macBookNotch ? .off : centerLabel
    }

    /// Reads the shared choices through `value(key)`. Every display kind uses the same choices.
    /// A field saved before the choices were shared (`appearance.<profile>.<field>`) is read from
    /// `legacyProfile`, the kind the notch is on at launch, until the shared value is saved. A missing
    /// or unrecognised value keeps the standard choice. The retired `indicator` key (Sprite, Dot, Bar,
    /// Tint) is not read, so an appearance saved with it shows the standard Sheep until the user
    /// picks another sprite.
    public static func load(legacyProfile: DisplayProfile, value: (String) -> String?) -> NotchAppearance {
        func read<T: RawRepresentable>(_ field: String, _ fallback: T) -> T where T.RawValue == String {
            value(key(field)).flatMap(T.init(rawValue:))
                ?? value(legacyKey(legacyProfile, field)).flatMap(T.init(rawValue:))
                ?? fallback
        }
        let standard = NotchAppearance.standard
        return NotchAppearance(leftWing: read("leftWing", standard.leftWing),
                               centerLabel: read("centerLabel", standard.centerLabel),
                               claudeUsage: read("claudeUsage", standard.claudeUsage),
                               codexUsage: read("codexUsage", standard.codexUsage),
                               sprite: read("sprite", standard.sprite),
                               sort: read("sort", standard.sort),
                               grouping: read("grouping", standard.grouping),
                               earlier: read("earlier", standard.earlier),
                               panelWidth: read("panelWidth", standard.panelWidth),
                               labelFormat: read("labelFormat", standard.labelFormat))
    }

    /// Writes every field under the shared keys, so the legacy per-profile values are no longer read.
    public func save(write: (String, String) -> Void) {
        write(Self.key("leftWing"), leftWing.rawValue)
        write(Self.key("centerLabel"), centerLabel.rawValue)
        write(Self.key("claudeUsage"), claudeUsage.rawValue)
        write(Self.key("codexUsage"), codexUsage.rawValue)
        write(Self.key("sprite"), sprite.rawValue)
        write(Self.key("sort"), sort.rawValue)
        write(Self.key("grouping"), grouping.rawValue)
        write(Self.key("earlier"), earlier.rawValue)
        write(Self.key("panelWidth"), panelWidth.rawValue)
        write(Self.key("labelFormat"), labelFormat.rawValue)
    }

    static func key(_ field: String) -> String {
        "appearance.\(field)"
    }

    static func legacyKey(_ profile: DisplayProfile, _ field: String) -> String {
        "appearance.\(profile.rawValue).\(field)"
    }
}

/// A run of queue rows under one optional heading.
public struct QueueGroup: Equatable, Sendable {
    public let heading: String?
    /// The rows on screen; a folded section leaves out its later rows.
    public let items: [AgentAttentionItem]
    /// The kind section this group is, when the queue is split by kind (D13).
    public let section: QueueKindSection?
    /// Every row in the group, folded ones included; a kind section's heading shows it.
    public let count: Int
    /// Every Earlier result in the group, folded ones included, in queue order. The "Earlier"
    /// heading counts these and its "Dismiss all" dismisses exactly these.
    public let earlierIDs: [AgentAttentionID]
    /// Whether the group's Earlier results sit folded behind their heading (D34). They stay in
    /// `items`, so the heading keeps its place, but `shownItems` leaves them out.
    public let earlierFolded: Bool
    /// Rows behind the group's "+N more" pill; zero when nothing is folded. Earlier rows folded
    /// behind their heading are not behind the pill.
    public var folded: Int { count - items.count }
    /// The rows drawn on screen: `items` without the Earlier rows of a folded Earlier.
    public var shownItems: [AgentAttentionItem] {
        items.filter { !EarlierFold.hides($0, folded: earlierFolded) }
    }
    /// The arrow stop that stands for this group's folded Earlier heading: its first Earlier
    /// result's ID. Nil while Earlier shows open, when its rows are the stops.
    public var earlierHeadingStop: AgentAttentionID? { earlierFolded ? earlierIDs.first : nil }

    /// One line of the group as drawn, below its heading.
    public enum Line: Equatable, Sendable {
        case row(AgentAttentionItem)
        /// The "Earlier N" heading, before its run of Earlier rows; `stop` while folded.
        case earlierHeading(stop: AgentAttentionID?)
        /// The kind section's "+N more" pill (`folded` rows).
        case moreRows
    }

    /// The group's lines in reading order: each run of Earlier rows under its heading (only the
    /// heading while folded), and a kind section's "+N more" right after the last row shown outside
    /// Earlier, so it never reads as Earlier's; at the end when no such row is shown.
    public var lines: [Line] {
        var lines: [Line] = []
        var lastOutsideEarlier: Int?
        var previous: AgentAttentionItem?
        for item in items {
            if item.kind == .earlierOutcome, previous?.kind != .earlierOutcome {
                // Earlier rows form one run in queue order (they sort together under either sort),
                // so a group has at most one heading; its drawn identity relies on that.
                assert(!lines.contains { if case .earlierHeading = $0 { true } else { false } },
                       "A group's Earlier rows must form one run")
                lines.append(.earlierHeading(stop: earlierHeadingStop))
            }
            previous = item
            guard !EarlierFold.hides(item, folded: earlierFolded) else { continue }
            lines.append(.row(item))
            if item.kind != .earlierOutcome { lastOutsideEarlier = lines.count }
        }
        if section != nil, folded > 0 { lines.insert(.moreRows, at: lastOutsideEarlier ?? lines.count) }
        return lines
    }

    /// `items` are the rows shown; `all`, when the group folds, is every row it holds.
    public init(heading: String?, items: [AgentAttentionItem], section: QueueKindSection? = nil,
                all: [AgentAttentionItem]? = nil, earlierFolded: Bool = false) {
        let all = all ?? items
        self.heading = heading
        self.items = items
        self.section = section
        self.count = max(items.count, all.count)
        self.earlierIDs = all.filter { $0.kind == .earlierOutcome }.map(\.id)
        self.earlierFolded = earlierFolded && !earlierIDs.isEmpty
    }
}

/// When the open queue folds its Earlier results behind their heading (D34, agreed 2026-10-22,
/// #347). By default Earlier folds while any other row needs the user (a recent result, approval,
/// question, handed-back request, Claude waiting or status-unknown row) and shows open when nothing
/// else does; running rows do not count. Once the user opens or folds it from its heading, that
/// choice holds until the panel collapses. Presentation only: the counts, the badge, and what
/// "Dismiss all" clears do not change.
public enum EarlierFold {
    public enum Choice: Equatable, Sendable {
        /// The user has not touched the heading since the panel opened: the default rule decides.
        case automatic
        case opened
        case folded
    }

    /// Whether `item` sits hidden behind a folded Earlier heading: the one fold filter.
    public static func hides(_ item: AgentAttentionItem, folded: Bool) -> Bool {
        folded && item.kind == .earlierOutcome
    }

    public static func isFolded(_ items: [AgentAttentionItem], choice: Choice) -> Bool {
        guard items.contains(where: { $0.kind == .earlierOutcome }) else { return false }
        switch choice {
        case .opened: return false
        case .folded: return true
        case .automatic: return items.contains { $0.kind != .earlierOutcome && $0.kind != .running }
        }
    }
}

/// The open queue's kind sections when it is not grouped (D13): live approvals, waiting questions,
/// and everything else that needs the user. Each heading says the kind, so rows carry no kind word.
/// `working` heads the running rows only when nothing needs the user (#319, F1); otherwise they sit
/// behind the "N working" fold, which names them. It never folds behind "+N more".
public enum QueueKindSection: String, CaseIterable, Hashable, Sendable {
    case approve
    case answer
    case check
    case working

    public var heading: String {
        switch self {
        case .approve: "Approve"
        case .answer: "Answer"
        case .check: "Check"
        case .working: "Working"
        }
    }

    /// The section a row that needs the user belongs in, or nil for a running row, which sits in the
    /// working fold or, with nothing above it, the Working section.
    public init?(_ kind: AgentAttentionKind) {
        switch kind {
        case .actionableApproval: self = .approve
        case .question: self = .answer
        case .handedBackApproval, .waiting, .outcome, .earlierOutcome, .statusUnavailable: self = .check
        case .running: return nil
        }
    }
}

/// How many rows each kind section shows before its "+N more" pill (D13). The open queue has a
/// budget of `lineBudget` lines below the strip; every live approval spends one and never folds.
/// When the remaining rows all fit, nothing folds. Otherwise each later section, in order, shows at
/// most `rowsBeforeFold` rows and spends one line on its pill, while leaving each section after it
/// room for one row and a pill; the last section takes what budget is left. Every section keeps at
/// least one row, and a section never folds a single row. Headings are not counted. Presentation
/// only: no count, deadline, or order changes.
public enum QueueFold {
    public static let lineBudget = 11
    public static let rowsBeforeFold = 3

    /// Rows shown per section, for sections of `sections` rows following `approvals` live approvals.
    public static func shownRows(approvals: Int, sections: [Int], budget: Int = lineBudget) -> [Int] {
        var linesLeft = budget - approvals
        guard sections.reduce(0, +) > linesLeft else { return sections }
        // The fewest lines a section can take: all of one or two rows, or one row and its pill.
        func fewest(_ rows: Int) -> Int { min(rows, 2) }
        return sections.indices.map { index in
            let rows = sections[index]
            let isLast = index == sections.count - 1
            let reservedForLater = sections[(index + 1)...].map(fewest).reduce(0, +)
            let allowed = max(fewest(rows), linesLeft - reservedForLater)
            let cap = isLast ? rows : rowsBeforeFold
            var shown = rows
            if rows > min(cap, allowed) {
                shown = max(1, min(cap, allowed - 1))
                if rows - shown == 1 { shown = rows }
            }
            linesLeft -= shown + (shown < rows ? 1 : 0)
            return shown
        }
    }
}

public enum QueueGroups {
    /// Splits already-ordered rows into headed groups. Groups appear in the order of their first row,
    /// so the group holding the highest-priority item leads, and rows keep their order inside a group.
    /// `project` returns a session's working folder when known; `earlierFolded` folds each group's
    /// Earlier results behind their heading (D34).
    public static func make(_ items: [AgentAttentionItem], grouping: QueueGrouping,
                            project: (AgentAttentionItem) -> String?, earlierFolded: Bool = false) -> [QueueGroup] {
        guard grouping != .none else {
            return items.isEmpty ? [] : [QueueGroup(heading: nil, items: items, earlierFolded: earlierFolded)]
        }
        var order: [String] = []
        var members: [String: [AgentAttentionItem]] = [:]
        for item in items {
            let heading = heading(for: item, grouping: grouping, project: project)
            if members[heading] == nil { order.append(heading) }
            members[heading, default: []].append(item)
        }
        return order.map { QueueGroup(heading: $0, items: members[$0] ?? [], earlierFolded: earlierFolded) }
    }

    private static func heading(for item: AgentAttentionItem, grouping: QueueGrouping,
                                project: (AgentAttentionItem) -> String?) -> String {
        switch grouping {
        case .none:
            return ""
        case .state:
            switch item.kind {
            case .outcome, .earlierOutcome: return "Done"
            case .running: return "Working"
            case .actionableApproval, .question, .handedBackApproval, .waiting, .statusUnavailable: return "Needs you"
            }
        case .agent:
            return item.session.source == .codex ? "Codex" : "Claude"
        case .project:
            guard let folder = project(item)?.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                  let name = folder.split(separator: "/").last, !name.isEmpty else { return "Other" }
            return String(name)
        }
    }
}

/// The open queue split for reading: rows that need the user first, then the working rows. While
/// anything needs the user, the working rows sit behind one "N working" fold so they cannot crowd
/// out a request. The split follows the to-check badge: every row except a running one needs the
/// user. It changes presentation only, never the order inside either part, a count, or a deadline.
public struct QueueSections: Equatable, Sendable {
    public let attention: [QueueGroup]
    public let working: [QueueGroup]
    public let workingCount: Int

    /// Working rows fold only when something above them needs the user; otherwise they are the queue.
    public var foldsWorking: Bool { !attention.isEmpty && workingCount > 0 }
    /// No rows at all.
    public var isEmpty: Bool { attention.isEmpty && working.isEmpty }

    /// The stops the keyboard selection steps through, in reading order. Rows in a closed working
    /// fold are not on screen and are skipped. A folded Earlier (D34) is one stop, its heading,
    /// held by its first Earlier result's ID (`earlierHeadingStops`); the rows behind it are skipped.
    public func selectableRows(workingOpen: Bool) -> [AgentAttentionID] {
        shownGroups(workingOpen: workingOpen).flatMap(\.lines).compactMap { line in
            switch line {
            case .row(let item): item.id
            case .earlierHeading(let stop): stop
            case .moreRows: nil
            }
        }
    }

    /// The on-screen rows themselves, in reading order: `selectableRows` without the folded Earlier
    /// headings' stops, which are headings, not rows.
    public func selectableItems(workingOpen: Bool) -> [AgentAttentionItem] {
        shownGroups(workingOpen: workingOpen).flatMap(\.shownItems)
    }

    /// The IDs that stand for a folded Earlier heading in `selectableRows`: Return or → on one opens
    /// the fold rather than its row. Empty while Earlier shows open.
    public var earlierHeadingStops: [AgentAttentionID] {
        attention.compactMap(\.earlierHeadingStop)
    }

    private func shownGroups(workingOpen: Bool) -> [QueueGroup] {
        attention + (foldsWorking && !workingOpen ? [] : working)
    }

    /// Splits already-ordered rows. With `kindSections` and no grouping (the open queue), rows that
    /// need the user sit under Approve, Answer, and Check headings with their counts, an empty section
    /// leaves no heading, and later sections fold behind "+N more" (`QueueFold`) unless named in
    /// `openSections`. With nothing needing the user, the running rows sit unfolded under a "Working"
    /// heading with their count (#319, F1). A card passes no `kindSections` and stays one unheaded row.
    /// Folded working rows drop the State grouping's "Working" heading, since the fold already names
    /// them; Agent and Project headings stay inside the fold. `earlier` is the user's choice on
    /// the Earlier heading, read by `EarlierFold` (D34); its default leaves Earlier open, as a card
    /// shows it.
    public static func make(_ items: [AgentAttentionItem], grouping: QueueGrouping,
                            project: (AgentAttentionItem) -> String?, kindSections: Bool = false,
                            openSections: Set<QueueKindSection> = [],
                            earlier: EarlierFold.Choice = .opened) -> QueueSections {
        let needsUser = items.filter { $0.kind != .running }
        let running = items.filter { $0.kind == .running }
        let folds = !needsUser.isEmpty && !running.isEmpty
        let earlierFolded = EarlierFold.isFolded(items, choice: earlier)
        let attention = kindSections && grouping == .none
            ? sectionsByKind(needsUser, open: openSections, earlierFolded: earlierFolded)
            : QueueGroups.make(needsUser, grouping: grouping, project: project, earlierFolded: earlierFolded)
        let workingGrouping: QueueGrouping = folds && grouping == .state ? .none : grouping
        let working = kindSections && grouping == .none && !folds && !running.isEmpty
            ? [QueueGroup(heading: QueueKindSection.working.heading, items: running, section: .working)]
            : QueueGroups.make(running, grouping: workingGrouping, project: project)
        return QueueSections(attention: attention, working: working, workingCount: running.count)
    }

    /// One kind section's rows before folding.
    private struct KindRows {
        let section: QueueKindSection
        let rows: [AgentAttentionItem]
    }

    /// A folded Earlier's rows take none of the "+N more" budget: they stay in the group's items,
    /// in place, and only the other rows are cut behind the pill.
    private static func sectionsByKind(_ items: [AgentAttentionItem], open: Set<QueueKindSection>,
                                       earlierFolded: Bool) -> [QueueGroup] {
        let sections = QueueKindSection.allCases
            .map { section in KindRows(section: section, rows: items.filter { QueueKindSection($0.kind) == section }) }
            .filter { !$0.rows.isEmpty }
        func budgeted(_ rows: [AgentAttentionItem]) -> [AgentAttentionItem] {
            rows.filter { !EarlierFold.hides($0, folded: earlierFolded) }
        }
        let approvalCount = sections.first { $0.section == .approve }?.rows.count ?? 0
        let foldable = sections.filter { $0.section != .approve }
        let shownPerFoldable = QueueFold.shownRows(approvals: approvalCount,
                                                   sections: foldable.map { budgeted($0.rows).count })
        return sections.map { kind in
            let foldableIndex = foldable.firstIndex { $0.section == kind.section }
            let rows = budgeted(kind.rows)
            let shown = kind.section == .approve || open.contains(kind.section)
                ? rows.count : foldableIndex.map { shownPerFoldable[$0] } ?? rows.count
            let kept = Set(rows.prefix(shown).map(\.id))
            let items = kind.rows.filter { kept.contains($0.id) || EarlierFold.hides($0, folded: earlierFolded) }
            return QueueGroup(heading: kind.section.heading, items: items, section: kind.section,
                              all: kind.rows, earlierFolded: earlierFolded)
        }
    }
}
