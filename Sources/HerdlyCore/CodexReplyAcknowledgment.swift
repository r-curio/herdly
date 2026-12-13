import Foundation

/// Agreed with the user on 2026-10-08, matching the Claude rule in docs/product.md: a prompt submitted
/// in a Codex CLI session (its `UserPromptSubmit` turn start) acknowledges that session's completions
/// from other turns that arrived strictly before the prompt. A completion arriving at or after the
/// prompt, and completions of other sessions, stay queued. A prompt sent by a script or by Herdly's own
/// reply field starts a turn the same way and also acknowledges; Herdly cannot tell them apart.
///
/// A completion queued as desktop while its session was not known as CLI (#359) is acknowledged the
/// same way once the scan classifies the session CLI, unless the desktop app originated the thread:
/// those keep the desktop read-state rule (docs/desktop-read-state.md).
public enum CodexReplyAcknowledgment {
    /// The terminal completions acknowledged by each session's latest turn start in `events`. A turn
    /// start whose time does not parse acknowledges nothing. `cliSessions` are the sessions whose
    /// desktop-labelled completions count too: the scan's `acknowledgeableCLISessions`, which leaves
    /// out threads the desktop app originated.
    public static func acknowledged(_ completions: [AttentionCompletion], events: [CLIEvent],
                                    cliSessions: Set<UUID>) -> Set<CompletionIdentity> {
        var latest: [UUID: (turn: UUID, at: Double)] = [:]
        for case let .turnStarted(session, turn, receivedAt) in events {
            guard let at = RolloutTimestamp.parse(receivedAt), at.isFinite else { continue }
            if let current = latest[session], current.at >= at { continue }
            latest[session] = (turn, at)
        }
        return Set(completions.filter { completion in
            let terminal = completion.source == .cli
                || (completion.source == .desktop && cliSessions.contains(completion.session))
            guard terminal, let reply = latest[completion.session] else { return false }
            return completion.turn != reply.turn && completion.arrivedAt.isFinite && completion.arrivedAt < reply.at
        }.map(\.id))
    }

    /// The terminal completions a reply Herdly sent acknowledges by its own prompt record (#273): the
    /// replied session's latest turn start in either reader of the hook records, dated at or after the
    /// second the Send began (`ReplyProgress.isConfirmed(byTurnStartAt:)`), the same evidence that
    /// confirms the reply. Unlike `acknowledged(_:events:cliSessions:)` it does not depend on the scan
    /// classifying the session CLI, which a daemon-held session can drop out of between scans; the
    /// completions' own CLI label stands instead. It acknowledges the replied completion and that
    /// session's other CLI completions from other turns that arrived strictly before the prompt. Only
    /// the replied session's records count; a reply still sending, a failed one, an unparseable time,
    /// or a prompt from before the Send acknowledges nothing.
    public static func acknowledged(_ completions: [AttentionCompletion], replies: [SessionReplyProgress],
                                    cliEvents: [CLIEvent], hookEvents: [DesktopEvent]) -> Set<CompletionIdentity> {
        guard !replies.isEmpty else { return [] }
        var latest: [UUID: (turn: UUID, at: Double)] = [:]
        func record(_ session: UUID, _ turn: UUID, _ receivedAt: String) {
            guard let at = RolloutTimestamp.parse(receivedAt), at.isFinite else { return }
            if let current = latest[session], current.at >= at { return }
            latest[session] = (turn, at)
        }
        for case let .turnStarted(session, turn, receivedAt) in cliEvents { record(session, turn, receivedAt) }
        for event in hookEvents {
            switch event {
            case let .turnStarted(session, turn, receivedAt), let .promptSubmitted(session, turn, _, receivedAt):
                record(session, turn, receivedAt)
            default:
                break
            }
        }
        var result: Set<CompletionIdentity> = []
        for reply in replies {
            guard let replied = completions.first(where: { $0.id == reply.completion }), replied.source == .cli,
                  let prompt = latest[replied.session], reply.isConfirmed(byTurnStartAt: prompt.at) else { continue }
            for completion in completions where completion.source == .cli && completion.session == replied.session
                && completion.turn != prompt.turn {
                // The replied card's own result predates the Send by construction; a record dated to the
                // whole second may read earlier than its sub-second arrival, so it is not compared.
                if completion.id == replied.id
                    || (completion.arrivedAt.isFinite && completion.arrivedAt < prompt.at) {
                    result.insert(completion.id)
                }
            }
        }
        return result
    }
}
