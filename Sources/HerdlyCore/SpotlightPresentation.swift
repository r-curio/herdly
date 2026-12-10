import Foundation

/// The one valid presentation the notch body can have. A live spotlight outranks passive hover;
/// only an explicit header activation replaces it with the complete queue. A clicked card is the
/// one approval or question the user opened from the queue (docs/product.md, D5/D18).
public enum NotchPresentationMode: Equatable, Sendable {
    case collapsed
    case spotlight(AttentionItemID)
    case agentSpotlight(AgentAttentionID)
    case clickedCard(AgentAttentionID)
    /// One to-check item as its card in the keyboard walk (#440), under the "‹ 3 of 4 to check ›" header.
    case walkCard(AgentAttentionID)
    /// The walk's last item was done: "All checked", then the panel folds (#440).
    case allChecked
    case queue

    public static func resolve(spotlight: AttentionItemID?, manualOpen: Bool,
                               interacting: Bool, legacyPopup: Bool = false) -> Self {
        if manualOpen { return .queue }
        if let spotlight { return .spotlight(spotlight) }
        if interacting || legacyPopup { return .queue }
        return .collapsed
    }

    public var expanded: Bool { self != .collapsed }
    public var showsAll: Bool { self == .queue }
    /// The one item a spotlight or clicked card shows; nil for the queue and the collapsed strip.
    public var singleCard: AgentAttentionID? {
        switch self {
        case let .agentSpotlight(id), let .clickedCard(id), let .walkCard(id): return id
        case .collapsed, .spotlight, .allChecked, .queue: return nil
        }
    }
    public var showsSingleCard: Bool { singleCard != nil }
    /// A card the user opened from the queue: a clicked card, or the to-check walk's card (#440), which
    /// takes the same question keys and labels. Nil for a spotlight, the queue, or "All checked".
    public var openedCard: AgentAttentionID? {
        switch self {
        case let .clickedCard(id), let .walkCard(id): return id
        case .collapsed, .spotlight, .agentSpotlight, .allChecked, .queue: return nil
        }
    }
    /// True when the notch shows a card that opened by itself and its item has left the queue (a
    /// question just answered on it, an approval decided). The panel then closes outright, even under
    /// the pointer, rather than falling back to the queue. A clicked card returns to the queue (D10).
    public func spotlightItemLeft(queued: Set<AgentAttentionID>) -> Bool {
        guard case let .agentSpotlight(id) = self else { return false }
        return !queued.contains(id)
    }
    public var clickedCard: AgentAttentionID? {
        if case let .clickedCard(id) = self { return id }
        return nil
    }
}

/// Chooses among fresh source-aware cards after each card class has applied its own
/// presentation policy. Queue order is the product priority order.
public enum AgentPresentationSelection {
    /// The fresh item to spotlight, by the pre-#314 priority rule: highest-priority kind, then oldest
    /// arrival, then identity. It ignores list order, so the queue's soonest-deadline order for live
    /// approvals (D12) never changes which request opens on arrival.
    public static func highestPriority(in items: [AgentAttentionItem],
                                       candidates: Set<AgentAttentionID>) -> AgentAttentionID? {
        items.filter { candidates.contains($0.id) }.min {
            if $0.kind.rawValue != $1.kind.rawValue { return $0.kind.rawValue < $1.kind.rawValue }
            if $0.arrivedAt != $1.arrivedAt { return $0.arrivedAt < $1.arrivedAt }
            return AgentAttentionQueue.sortKey($0.id) < AgentAttentionQueue.sortKey($1.id)
        }?.id
    }
}

/// Claude has no verified foreground target in the current integration. Its fresh
/// cards may present while Codex is foreground; Codex keeps the existing foreground gate.
public enum AgentPresentationEligibility {
    public static func foregroundGate(source: AgentSource, codexForeground: Bool?) -> Bool? {
        source == .claude ? false : codexForeground
    }
}

/// What one Escape did: a clicked card steps back to the queue; a walk card leaves the walk for the
/// queue with its own row selected (#440); anything else collapses (D6). None dismisses an item.
public enum NotchEscape: Equatable, Sendable {
    case backToQueue
    case walkToQueue(selecting: AgentAttentionID)
    case collapse
}

/// How long a fresh agent card stays open on its own (Settings › General › Keep new cards open).
/// Interaction holds any card open and its time starts over once the interaction ends; Until I act
/// holds it until the user interacts.
/// None of these touch an approval's 30-second handoff deadline.
public enum CardOpenDuration: String, CaseIterable, Sendable {
    case threeSeconds = "3s"
    case fiveSeconds = "5s"
    case tenSeconds = "10s"
    case untilIAct

    public static let standard = Self.threeSeconds

    public var title: String {
        switch self {
        case .threeSeconds: "3 seconds"
        case .fiveSeconds: "5 seconds"
        case .tenSeconds: "10 seconds"
        case .untilIAct: "Until I act"
        }
    }

    /// The saved choice, migrating the old on/off "Keep new cards open until I act" switch: a
    /// readable saved duration wins; otherwise a saved `true` becomes Until I act, and `false`, no
    /// value, or an unreadable duration becomes the 3-second default.
    public static func resolve(saved: String?, legacyKeepCardsOpen: Bool?) -> Self {
        if let saved = saved.flatMap(Self.init(rawValue:)) { return saved }
        return legacyKeepCardsOpen == true ? .untilIAct : .standard
    }

    /// The timed close, or nil for Until I act.
    public var seconds: Double? {
        switch self {
        // The default shares the legacy spotlight's constant so 3 seconds is defined once.
        case .threeSeconds: Spotlight.duration
        case .fiveSeconds: 5
        case .tenSeconds: 10
        case .untilIAct: nil
        }
    }
}

/// Owns the causal transition between automatic spotlighting, an explicit queue open, and a card
/// the user clicked open from the queue.
public struct NotchPresentationController: Equatable, Sendable {
    private var spotlight = Spotlight()
    private var agentSpotlight = AgentSpotlight()
    private var manualOpen = false
    /// The queue was opened by the notch hotkey (#427): it stays open while the panel keeps that
    /// keyboard focus, as a draft holds a card, and folds once focus goes. A clicked queue never
    /// holds on focus alone (#376).
    private var keyboardOpen = false
    /// Uptime until which a queue Herdly opened itself stays open (`showQueue`).
    private var shownUntil: Double?
    /// The exact approval or question the user clicked open. It has no timed close and never
    /// touches its request's deadline; it ends on Escape, ‹ Queue, an action, the end of
    /// interaction, or its item leaving the queue.
    private var clicked: AgentAttentionID?
    /// The to-check walk (#440), entered only from the hotkey's queue and held, as that queue is, by
    /// keyboard focus. It never touches a deadline and acknowledges nothing.
    public private(set) var walk: ToCheckWalk?

    public init() {}
    public mutating func present(_ item: AttentionItemID, now: Double) { spotlight.present(item, now: now) }
    /// A timed card closes `duration.seconds` after it opens, or after the user's last interaction
    /// with it, whichever is later.
    /// Until I act keeps it open until the user interacts with it, then closes it once that
    /// interaction ends. Approval deadlines are separate and never move.
    public mutating func present(_ item: AgentAttentionID, now: Double, duration: CardOpenDuration = .standard) {
        guard clicked == nil, walk == nil else { return }
        agentSpotlight.present(item, now: now, duration: duration)
    }
    public func agentSpotlightIsActive(interacting: Bool, now: Double) -> Bool {
        agentSpotlight.isActive(interacting: interacting, now: now)
    }
    /// Whether a fresh card may take the spotlight now. Never while one is active or a clicked card
    /// is open, and never while the user has unsent text in a field on screen, which a new card
    /// would take away. A spotlight the keyboard is in (`keyboardFocus`, #428) is active however long
    /// the user takes, so an arrival waits behind it with its own deadline running, until the card
    /// hands back (`keyboardHoldEnded`).
    public func acceptsAgentSpotlight(interacting: Bool, draftInProgress: Bool, keyboardFocus: Bool = false,
                                      keyboardHoldEnded: Bool = false, now: Double) -> Bool {
        clicked == nil && walk == nil && !draftInProgress
            && !agentSpotlight.isActive(interacting: interacting || (keyboardFocus && !keyboardHoldEnded), now: now)
    }
    /// The header's explicit open: the whole queue, leaving any clicked card. It also ends the
    /// spotlight, whose time would otherwise start over and show it again once the user leaves.
    public mutating func openQueue() { shownUntil = nil; manualOpen = true; clicked = nil; walk = nil; spotlight.clear(); agentSpotlight.clear() }
    /// Onboarding's open (#518): the whole queue for `duration` seconds without the pointer or the keyboard.
    /// The user's first interaction ends that time, and the queue then folds as any other. It is not
    /// interaction, so no countdown pauses for it (ADR 0020).
    public mutating func showQueue(now: Double, for duration: Double) {
        guard clicked == nil, walk == nil else { return }
        openQueue()
        shownUntil = now + duration
    }
    /// The hotkey's open (#427): the whole queue, held while `update`'s `keyboardFocus` stays true.
    public mutating func openQueueForKeyboard() { openQueue(); keyboardOpen = true }
    /// Opens one approval or question as its own card in place of the queue. Other rows (results,
    /// running work) are not cards here and return false.
    @discardableResult
    public mutating func openCard(_ item: AgentAttentionID) -> Bool {
        guard item.isRequest else { return false }
        clicked = item
        walk = nil
        manualOpen = true
        agentSpotlight.clear()
        spotlight.clear()
        return true
    }
    /// ‹ Queue, or an action taken on the card: back to the queue. Nothing is dismissed.
    public mutating func backToQueue() {
        guard clicked != nil else { return }
        clicked = nil
        manualOpen = true
    }
    /// Approve, Deny, or Send taken on the clicked card `item` (D10): back to the queue, where the
    /// row note shows. A decision on any other request leaves the open card alone. Returns whether
    /// it left.
    @discardableResult
    public mutating func leaveCard(after item: AgentAttentionID) -> Bool {
        guard clicked == item else { return false }
        backToQueue()
        return true
    }
    /// → in the hotkey's queue (#440): the first to-check item opens as its card. False outside the
    /// hotkey's queue, or with nothing to check, so the key goes on.
    @discardableResult
    public mutating func enterWalk(items: [AgentAttentionItem]) -> Bool {
        guard keyboardHoldsQueue, clicked == nil, let walk = ToCheckWalk(items: items) else { return false }
        self.walk = walk
        agentSpotlight.clear()
        spotlight.clear()
        return true
    }

    /// ← or → in the walk (`ToCheckWalk.step`). `.stop` when there is no walk.
    @discardableResult
    public mutating func stepWalk(_ direction: ToCheckWalk.Direction, items: [AgentAttentionItem],
                                  question: ToCheckWalk.QuestionPosition? = nil, now: Double) -> ToCheckWalk.Step {
        walk?.step(direction, items: items, question: question, now: now) ?? .stop
    }

    /// "All checked" has shown for its hold: the caller folds the panel through its hand-back path.
    public func walkFoldDue(now: Double) -> Bool {
        walk?.foldDue(now: now) ?? false
    }

    /// The one Escape rule (D6): a clicked card returns to the queue, a walk card returns to it with
    /// its row selected (#440); otherwise the panel collapses.
    public mutating func escape() -> NotchEscape {
        if let walk, case let .card(id) = walk.screen {
            self.walk = nil
            manualOpen = true
            return .walkToQueue(selecting: id)
        }
        if clicked != nil {
            backToQueue()
            return .backToQueue
        }
        collapse()
        return .collapse
    }
    public mutating func collapse() {
        manualOpen = false; keyboardOpen = false; shownUntil = nil; clicked = nil; walk = nil; spotlight.clear(); agentSpotlight.clear()
    }
    /// `draftInProgress` (unsent text in a field on screen) keeps the current card open like
    /// interaction does, so a hover or focus gap cannot swap it for the queue mid-answer. It does
    /// not open anything by itself; Escape still ends the hold through `escape()`.
    /// `queued` is the queue's current identities: a clicked card whose item has left falls back to
    /// the queue and never shows another item, and a card that opened by itself ends. Nil leaves
    /// both unchecked.
    /// `keyboardFocus` is the panel's deliberate keyboard focus (the hotkey or a click). It holds a
    /// queue the hotkey opened, and a card opened from it; once it is false that hold ends for good.
    /// It also holds a spotlight card like hover does (#428): open however long the user takes, its
    /// card-open time starting over once focus leaves. It is not interaction: no countdown pauses
    /// for it (ADR 0020), and a clicked queue still folds when the pointer leaves (#376).
    /// `keyboardHoldEnded` is true once the focused card handed back (`SpotlightKeyboardCard`): from
    /// then on the card follows its normal open time, as if focus had just left.
    /// `walkItems` is the open queue's rows in its chosen sort: a walk follows it (`ToCheckWalk.observe`),
    /// so an arrival takes its place and a card whose item left hands over to its neighbour. The walk
    /// is held by the hotkey's keyboard focus (or the pointer, or unsent text) like a clicked card,
    /// and ends with the panel when that hold goes.
    public mutating func update(interacting: Bool, draftInProgress: Bool = false, keyboardFocus: Bool = false,
                                keyboardHoldEnded: Bool = false, now: Double, legacyPopup: Bool = false,
                                queued: Set<AgentAttentionID>? = nil,
                                walkItems: [AgentAttentionItem]? = nil) -> NotchPresentationMode {
        if !keyboardFocus { keyboardOpen = false }
        let keyboardHeld = keyboardHoldsQueue
        if var walk {
            if let walkItems { walk.observe(items: walkItems, now: now) }
            if interacting || draftInProgress || keyboardHeld {
                self.walk = walk
                switch walk.screen {
                case let .card(id): return .walkCard(id)
                case .allChecked: return .allChecked
                }
            }
            // The walk closes with the panel, as the queue it started from does.
            self.walk = nil
            manualOpen = false
        }
        if let card = clicked {
            if let queued, !queued.contains(card) {
                clicked = nil
            } else if interacting || draftInProgress || keyboardHeld {
                return .clickedCard(card)
            } else {
                // The card closes with the panel, as the queue it was opened from does.
                clicked = nil
                manualOpen = false
            }
        }
        if interacting || keyboardHeld || shownUntil.map({ now >= $0 }) == true { shownUntil = nil }
        if !interacting && !keyboardHeld && shownUntil == nil { manualOpen = false }
        // A card whose item has left the queue (a question just answered on it, an approval decided)
        // has nothing to show: it ends at once rather than holding an empty panel open on its timer.
        if let queued, let id = agentSpotlight.item, !queued.contains(id) { agentSpotlight.clear() }
        let spotlightFocus = keyboardFocus && !keyboardHoldEnded
        if let id = agentSpotlight.update(interacting: interacting || draftInProgress || spotlightFocus, now: now) {
            return manualOpen ? .queue : .agentSpotlight(id)
        }
        return NotchPresentationMode.resolve(spotlight: spotlight.update(interacting: interacting, now: now),
                                             manualOpen: manualOpen, interacting: interacting, legacyPopup: legacyPopup)
    }

    /// True while a queue the hotkey opened (or a card opened from it) is held by keyboard focus.
    public var keyboardHoldsQueue: Bool { keyboardOpen && manualOpen }
}

/// Keyboard selection over the open queue's rows (Up and Down arrows). The selection follows its
/// row's identity through reorders and goes when that row leaves; it never jumps to another row
/// by position.
public struct QueueRowSelection: Equatable, Sendable {
    public enum Direction: Sendable { case up, down }

    /// What a click on a row, or Return on the selected row (the same action), asks for: a request
    /// opens as its clicked card (D5, D18), a working row opens or closes in place (#319), and a
    /// result row opens its session (D20, #322) through the session's usual Open, which revalidates
    /// the exact target.
    public enum RowAction: Equatable, Sendable {
        case openCard(AgentAttentionID)
        case openInPlace(AgentAttentionID)
        case openSession(AgentSessionIdentity)
    }

    public private(set) var selected: AgentAttentionID?

    public init(selected: AgentAttentionID? = nil) { self.selected = selected }

    /// Moves one row, stopping at either end. With nothing selected, Down selects the first row
    /// and Up the last.
    public mutating func move(_ direction: Direction, in rows: [AgentAttentionID]) {
        guard !rows.isEmpty else { selected = nil; return }
        guard let selected, let index = rows.firstIndex(of: selected) else {
            self.selected = direction == .down ? rows.first : rows.last
            return
        }
        let next = direction == .down ? min(rows.count - 1, index + 1) : max(0, index - 1)
        self.selected = rows[next]
    }

    public mutating func reconcile(rows: [AgentAttentionID]) {
        if let selected, !rows.contains(selected) { self.selected = nil }
    }

    public mutating func clear() { selected = nil }

    /// Nil for a result row whose session is unreachable: its click and Return do nothing, and the
    /// key goes on unhandled. `target` is read only for result rows.
    public static func action(for row: AgentAttentionItem, target: ResultRowTarget) -> RowAction? {
        if row.id.isRequest { return .openCard(row.id) }
        if row.kind == .running { return .openInPlace(row.id) }
        guard row.kind.opensSession, target == .reachable else { return nil }
        return .openSession(row.session)
    }
}

private struct AgentSpotlight: Equatable, Sendable {
    private(set) var item: AgentAttentionID?
    private var until: Double = 0
    /// The timed close, or nil for Until I act.
    private var seconds: Double?

    mutating func present(_ item: AgentAttentionID, now: Double, duration: CardOpenDuration) {
        self.item = item
        seconds = duration.seconds
        until = seconds.map { now + $0 } ?? .infinity
    }

    mutating func update(interacting: Bool, now: Double) -> AgentAttentionID? {
        guard let item else { return nil }
        // The countdown runs only while the user is away: each interacting moment restarts the full
        // time, so it starts over once they leave. A held card ends with the interaction instead.
        if interacting { until = seconds.map { now + $0 } ?? now }
        if interacting || now < until { return item }
        clear()
        return nil
    }

    func isActive(interacting: Bool, now: Double) -> Bool {
        guard item != nil else { return false }
        return interacting || now < until
    }

    mutating func clear() {
        item = nil
        until = 0
        seconds = nil
    }
}

/// A bounded, transient excerpt from the exact turn's terminal record. It is deliberately not
/// Codable so it cannot accidentally become part of the persisted attention snapshot.
public struct CompletionPreview: Equatable, Sendable {
    public static let maximumCharacters = 600
    public static let maximumLines = 5
    /// The most of the message "Show all" keeps (#323); longer text is cut and the card says so.
    public static let maximumFullCharacters = 20_000
    /// How much of the message `text` shows, and what "Show all" has beyond it (#323). Transient like `text`.
    public enum Extent: Equatable, Sendable {
        /// `text` is the whole message: nothing more to show.
        case whole
        /// `text` was shortened; `full` is the whole message.
        case cut(full: String)
        /// `text` was shortened and the message was longer than `maximumFullCharacters`; `full` is its
        /// start, so the card says the rest is only in the agent.
        case cutAndCapped(full: String)

        /// What "Show all" shows: nil for a message `text` already shows whole.
        public var full: String? {
            switch self {
            case .whole: nil
            case let .cut(full), let .cutAndCapped(full): full
            }
        }
    }

    public let text: String
    public let extent: Extent
    public var truncated: Bool { extent != .whole }

    public init?(_ source: String) {
        self.init(source, sourceShortened: false)
    }

    /// `sourceShortened`: the source kept only the start of the message (a Claude record, #341), so the
    /// card always offers "Show all" and says the full message is in the agent.
    public init?(_ source: String, sourceShortened: Bool) {
        // Relative indentation is kept: it carries code blocks and nested lists (`MessageMarkdown`).
        // Only the indent every line shares is removed.
        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \Character.isNewline)
            .map { String($0.reversed().drop(while: \.isWhitespace).reversed()) }
        let sharedIndent = lines.filter { !$0.isEmpty }.map { $0.prefix(while: \.isWhitespace).count }.min() ?? 0
        let normalized = lines.map { String($0.dropFirst(sharedIndent)) }
            .drop(while: \.isEmpty).reversed().drop(while: \.isEmpty).reversed()
            .joined(separator: "\n")
        guard !normalized.isEmpty else { return nil }
        let keptLines = Array(normalized.split(separator: "\n", omittingEmptySubsequences: false).prefix(Self.maximumLines))
        var value = keptLines.joined(separator: "\n")
        var wasTruncated = keptLines.count < normalized.split(separator: "\n", omittingEmptySubsequences: false).count
        if value.count > Self.maximumCharacters || (wasTruncated && value.count == Self.maximumCharacters) {
            value = String(value.prefix(Self.maximumCharacters - 1))
            wasTruncated = true
        }
        // A shortened source always ends in "…" and points to the agent for the rest.
        text = wasTruncated || sourceShortened
            ? value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) + "…" : value
        if !wasTruncated && !sourceShortened {
            extent = .whole
        } else if sourceShortened || normalized.count > Self.maximumFullCharacters {
            extent = .cutAndCapped(full: String(normalized.prefix(Self.maximumFullCharacters)))
        } else {
            extent = .cut(full: normalized)
        }
    }
}

public enum CompletionPreviewAvailability: Equatable, Sendable {
    case available(CompletionPreview)
    case unavailable(String)
}

/// Exact-turn rollout context for a spotlight notification. This is transient and intentionally
/// non-Codable, so prompts and working directories never enter the attention snapshot.
public struct SpotlightRecordContext: Equatable, Sendable {
    public let workingDirectory: String?
    public let prompt: String?

    public init(workingDirectory: String? = nil, prompt: String? = nil) {
        self.workingDirectory = workingDirectory
        self.prompt = prompt
    }
}

/// A working directory as the spotlight shows it: the home folder shortened to `~` for reading,
/// with the full path kept for hover, copy, and VoiceOver.
public struct SpotlightDirectory: Equatable, Sendable {
    public let display: String
    public let full: String

    init?(_ path: String?, home: String?) {
        guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else { return nil }
        full = path
        display = Self.abbreviate(path, home: home)
    }

    static func abbreviate(_ path: String, home: String?) -> String {
        guard let home, !home.isEmpty, home != "/" else { return path }
        let base = home.hasSuffix("/") ? String(home.dropLast()) : home
        if path == base { return "~" }
        return path.hasPrefix(base + "/") ? "~" + path.dropFirst(base.count) : path
    }
}

/// One approval request read the way the spotlight presents it: Codex's own ask, the action and
/// command it wants to run, where it runs, and its timing. Every value is one Codex supplied;
/// nothing is written on Codex's behalf.
public struct SpotlightRequest: Equatable, Sendable {
    /// Codex's reason, or failing that a top-level `description`/`justification` string from its tool input.
    public let ask: String?
    public let action: String?
    public let command: String?
    public let task: String?
    public let directory: SpotlightDirectory?
    /// The raw request, kept only when it carries something the card does not already show.
    public let fullRequest: String?
    public let arrivedAt: Double
    public let expiresAt: Double

    init(details: ApprovalDetails?, contextDirectory: String?, arrivedAt: Double, expiresAt: Double, home: String?) {
        let input = details?.longText.flatMap(Self.object(from:))
        let lifted = ["description", "justification"].lazy.compactMap { input?[$0] as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        let ask = details?.reason.flatMap(Self.nonEmpty) ?? lifted
        let command = details?.command.flatMap(Self.nonEmpty)
        self.ask = ask
        self.command = command
        action = details?.action.flatMap(Self.nonEmpty)
        task = details?.taskName.flatMap(Self.nonEmpty)
        directory = SpotlightDirectory(details?.project.flatMap(Self.nonEmpty) ?? contextDirectory, home: home)
        fullRequest = details?.longText.flatMap(Self.nonEmpty).flatMap { text in
            Self.addsDetail(input, ask: ask, command: command) ? text : nil
        }
        self.arrivedAt = arrivedAt
        self.expiresAt = expiresAt
    }

    /// The same card read from a source-neutral approval (#320): its own details, arrival, and
    /// deadline, so a Claude request reads top to bottom like a Codex one. `contextDirectory` places
    /// the card when the request names no project, such as a Claude session's own directory.
    public init(approval: AgentApproval, contextDirectory: String?, home: String?) {
        self.init(details: approval.details, contextDirectory: contextDirectory,
                  arrivedAt: approval.arrivedAt, expiresAt: approval.expiresAt, home: home)
    }

    /// What the card says where the command would be when the agent sent none (D9). Herdly never
    /// guesses the command.
    public static func missingCommand(from source: AgentSource) -> String {
        "\(source.displayName) didn't say which command."
    }

    /// True when the raw request holds anything beyond the command and ask the card already shows.
    /// Unparseable or non-object text is kept: Herdly cannot prove the card already shows it.
    private static func addsDetail(_ input: [String: Any]?, ask: String?, command: String?) -> Bool {
        guard let input else { return true }
        return input.contains { key, value in
            switch key {
            // A value that is not a string is never what the card shows, even when its field is empty.
            case "command":
                guard let value = value as? String else { return true }
                return value != command
            case "description", "justification":
                guard let value = value as? String else { return true }
                return value.trimmingCharacters(in: .whitespacesAndNewlines) != ask
            default: return true
            }
        }
    }

    private static func object(from text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    private static func nonEmpty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Codex's task name for the card's place line, or nil when there is none or the session's own
    /// name (which its label already shows) is exactly that task. A task that merely appears inside a
    /// longer name, or beside an unnamed session, is still shown.
    public func task(besidesSessionName name: String?) -> String? {
        guard let task else { return nil }
        return name == task ? nil : task
    }

    /// A compact elapsed time for a status line: "just now", "4m ago", "2h ago", "3d ago".
    public static func elapsed(since start: Double, now: Double) -> String {
        let seconds = max(0, now - start)
        if seconds < 60 { return "just now" }
        if seconds < 3_600 { return "\(Int(seconds / 60))m ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600))h ago" }
        return "\(Int(seconds / 86_400))d ago"
    }
}

/// The distilled single-item surface. Views render this projection; they do not rediscover
/// domain state from the queue's optional payloads.
public struct SpotlightDetails: Equatable, Sendable {
    public let request: SpotlightRequest?
    /// The exact turn's working directory for a card that is not a request.
    public let directory: SpotlightDirectory?
    public let originalPrompt: String?
    public let response: CompletionPreviewAvailability?

    public static func make(item: AttentionItem, context: SpotlightRecordContext?,
                            response: CompletionPreviewAvailability?, home: String? = nil) -> Self {
        let request = item.request.map { request in
            SpotlightRequest(details: request.details, contextDirectory: context?.workingDirectory,
                             arrivedAt: request.arrivedAt, expiresAt: request.expiresAt, home: home)
        }
        let directory = request == nil ? SpotlightDirectory(context?.workingDirectory, home: home) : nil
        let resolvedResponse: CompletionPreviewAvailability? = item.completion.map { completion in
            response ?? .unavailable(completion.uncertain ? "Response preview unavailable after restart."
                                                     : "Response preview is unavailable.")
        }
        return Self(request: request, directory: directory, originalPrompt: context?.prompt, response: resolvedResponse)
    }
}

/// Where a question card's "‹ question N of M ›" stepper sits (D19; #384, Paper "G · Claude: answer
/// several questions", panel 4). Only a request with two or more questions has one. The clicked card
/// keeps it in its "‹ Queue" bar; the spotlight card, which has no bar, gives it a slim row of its own
/// above the title. Approvals, the queue and the collapsed strip have none.
public enum QuestionStepperPlacement: Equatable, Sendable {
    case none
    case queueBar
    case ownRow

    public static func resolve(mode: NotchPresentationMode, card: AgentAttentionID, questionCount: Int) -> Self {
        guard case .question = card, questionCount > 1 else { return .none }
        switch mode {
        case let .clickedCard(id) where id == card: return .queueBar
        case let .agentSpotlight(id) where id == card: return .ownRow
        // The walk's header holds its place among items (#440); the card's own questions step below it.
        case let .walkCard(id) where id == card: return .ownRow
        default: return .none
        }
    }
}
