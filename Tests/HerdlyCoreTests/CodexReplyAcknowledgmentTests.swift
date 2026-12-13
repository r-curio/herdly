import Foundation
import Testing
@testable import HerdlyCore

// Agreed 2026-10-08: a prompt in a Codex CLI session acknowledges that session's earlier completions,
// and an acknowledged Codex completion must leave both queues.

private let session = UUID(uuidString: "01A119C4-47AE-74E1-824E-B4FC99AB7938")!
private let otherSession = UUID(uuidString: "01A11611-0AE8-7042-9F19-FD36707AB5D6")!
private let firstTurn = UUID(uuidString: "01A119C6-0E39-7933-B3E1-7753FF1ED4CC")!
private let secondTurn = UUID(uuidString: "01A119C7-3649-75A0-AB35-0A6CB94F64A8")!
private let replyTurn = UUID(uuidString: "01A119CA-1AD9-7150-A77A-A5295618A40B")!

private func at(_ seconds: Double) -> String { RolloutTimestamp.format(1_791_430_000 + seconds) }
private func completion(_ turn: UUID, session: UUID = session, source: AttentionSource = .cli,
                        arrivedAt seconds: Double) -> AttentionCompletion {
    AttentionCompletion(source: source, session: session, turn: turn, arrivedAt: 1_791_430_000 + seconds)
}

@Test func codexReplyAcknowledgesTheSessionsEarlierCompletionsOnly() {
    let completions = [completion(firstTurn, arrivedAt: 10),
                       completion(secondTurn, arrivedAt: 20),
                       completion(replyTurn, arrivedAt: 40),
                       completion(firstTurn, session: otherSession, arrivedAt: 10),
                       completion(secondTurn, source: .desktop, arrivedAt: 10)]
    let events: [CLIEvent] = [.turnStarted(session: session, turn: secondTurn, receivedAt: at(15)),
                              .turnStarted(session: session, turn: replyTurn, receivedAt: at(30))]
    // The latest prompt (at 30) acknowledges both earlier turns, not its own turn's completion,
    // another session's completion, or a desktop completion.
    #expect(CodexReplyAcknowledgment.acknowledged(completions, events: events, cliSessions: [])
            == [completion(firstTurn, arrivedAt: 10).id, completion(secondTurn, arrivedAt: 20).id])
    // Events out of order still use the latest prompt.
    #expect(CodexReplyAcknowledgment.acknowledged(completions, events: events.reversed(), cliSessions: []).count == 2)
}

@Test func codexReplyKeepsCompletionsArrivingAtOrAfterThePrompt() {
    let completions = [completion(firstTurn, arrivedAt: 30), completion(secondTurn, arrivedAt: 31)]
    let events: [CLIEvent] = [.turnStarted(session: session, turn: replyTurn, receivedAt: at(30))]
    #expect(CodexReplyAcknowledgment.acknowledged(completions, events: events, cliSessions: []).isEmpty)
    // An unparsable prompt time or no prompt acknowledges nothing.
    #expect(CodexReplyAcknowledgment.acknowledged([completion(firstTurn, arrivedAt: 1)],
                                                  events: [.turnStarted(session: session, turn: replyTurn,
                                                                        receivedAt: "not a time")],
                                                  cliSessions: []).isEmpty)
    #expect(CodexReplyAcknowledgment.acknowledged([completion(firstTurn, arrivedAt: 1)],
                                                  events: [.sessionStarted(session: session, receivedAt: at(5))],
                                                  cliSessions: []).isEmpty)
}

@Test func codexCompletionOutcomeIDMatchesTheMirroredOutcome() {
    for source in [AttentionSource.cli, .desktop] {
        let item = completion(firstTurn, source: source, arrivedAt: 10)
        #expect(CodexAttentionAdapter.outcomeID(for: item.id) == CodexAttentionAdapter.outcome(from: item).id)
    }
}

// Why acknowledgment must dismiss both queues: the Codex sync keeps outcomes it no longer receives.
@Test func codexOutcomeSurvivesSyncUntilDismissedInTheSharedQueue() {
    let item = completion(firstTurn, arrivedAt: 10)
    var queue = AgentAttentionQueue()
    queue.apply(CodexAttentionAdapter.observations(completions: [item]), now: item.arrivedAt)
    let outcomeID = CodexAttentionAdapter.outcomeID(for: item.id)
    // The Codex queue dropped it; the sync reconciles with nothing to keep.
    queue.reconcile(source: .codex, sourceScope: CodexAttentionAdapter.sourceScope, keeping: [])
    #expect(queue.snapshot.outcomes.map(\.id) == [outcomeID])
    queue.dismiss(.outcome(outcomeID))
    #expect(queue.snapshot.outcomes.isEmpty)
    // A late re-observation does not bring it back.
    queue.apply(CodexAttentionAdapter.observations(completions: [item]), now: item.arrivedAt + 1)
    #expect(queue.snapshot.outcomes.isEmpty)
}

// Issue #359: a completion queued as desktop while its session was not yet (or no longer) known as
// CLI clears with that session's later prompt once the scan classifies it CLI again.
@Test func codexReplyAcknowledgesADesktopLabelledCompletionOfACLISession() {
    let completions = [completion(firstTurn, source: .desktop, arrivedAt: 10),
                       completion(replyTurn, source: .desktop, arrivedAt: 20),
                       completion(secondTurn, source: .desktop, arrivedAt: 40)]
    let events: [CLIEvent] = [.turnStarted(session: session, turn: replyTurn, receivedAt: at(30))]
    // Same timing rules as a CLI completion: strictly before the prompt, other turns only.
    #expect(CodexReplyAcknowledgment.acknowledged(completions, events: events, cliSessions: [session])
            == [completion(firstTurn, source: .desktop, arrivedAt: 10).id])
    // Not classified CLI in this scan: nothing.
    #expect(CodexReplyAcknowledgment.acknowledged(completions, events: events, cliSessions: [otherSession]).isEmpty)
}

// Issue #273: a daemon-held session drops out of the scan's CLI classification when the daemon's
// loaded-thread list and every host inventory miss it, so its reply's UserPromptSubmit reaches only the
// hook reader. The reply's own prompt record, at or after the Send, acknowledges whatever the scan says.
private func sentReply(to item: AttentionCompletion, pressedAt seconds: Double) -> SessionReplyProgress {
    SessionReplyProgress(completion: item.id).startingSend(text: "next", at: 1_791_430_000 + seconds)
        .recordingSent(at: 1_791_430_000 + seconds + 0.4)
}

@Test func aSentRepliesPromptRecordAcknowledgesWithoutCLIClassification() {
    let replied = completion(firstTurn, arrivedAt: 10)
    let completions = [replied,
                       completion(secondTurn, arrivedAt: 20),
                       completion(secondTurn, session: otherSession, arrivedAt: 10),
                       completion(secondTurn, arrivedAt: 50)]
    let reply = sentReply(to: replied, pressedAt: 30.6)
    // Only the hook reader saw the prompt: no CLI events at all. Dated to the whole second of the press.
    let hook: [DesktopEvent] = [.promptSubmitted(session: session, turn: replyTurn, prompt: "next", receivedAt: at(30))]
    #expect(CodexReplyAcknowledgment.acknowledged(completions, events: [], cliSessions: []).isEmpty)
    // The replied card and the session's other earlier result go; another session's result and one that
    // arrived after the prompt stay.
    #expect(CodexReplyAcknowledgment.acknowledged(completions, replies: [reply], cliEvents: [], hookEvents: hook)
            == [replied.id, completion(secondTurn, arrivedAt: 20).id])
    // A hook turn start counts the same as the prompt record, and so does a CLI event.
    let started: [DesktopEvent] = [.turnStarted(session: session, turn: replyTurn, receivedAt: at(31))]
    #expect(CodexReplyAcknowledgment.acknowledged(completions, replies: [reply], cliEvents: [], hookEvents: started)
            .contains(replied.id))
    #expect(CodexReplyAcknowledgment.acknowledged(completions, replies: [reply],
                                                  cliEvents: [.turnStarted(session: session, turn: replyTurn, receivedAt: at(31))],
                                                  hookEvents: []).contains(replied.id))
}

@Test func aPromptBeforeTheSendOrFromAnotherSessionAcknowledgesNothing() {
    let replied = completion(firstTurn, arrivedAt: 10)
    let reply = sentReply(to: replied, pressedAt: 30.6)
    let none: Set<CompletionIdentity> = []
    // A prompt in an earlier second than the press is not the reply's.
    #expect(CodexReplyAcknowledgment.acknowledged([replied], replies: [reply], cliEvents: [], hookEvents: [
        .promptSubmitted(session: session, turn: replyTurn, prompt: nil, receivedAt: at(29))]) == none)
    // Another session's prompt after the press is not this session's evidence.
    #expect(CodexReplyAcknowledgment.acknowledged([replied], replies: [reply], cliEvents: [], hookEvents: [
        .promptSubmitted(session: otherSession, turn: replyTurn, prompt: nil, receivedAt: at(40))]) == none)
    // An unparseable time, or a record that starts no turn, is no evidence.
    #expect(CodexReplyAcknowledgment.acknowledged([replied], replies: [reply], cliEvents: [], hookEvents: [
        .promptSubmitted(session: session, turn: replyTurn, prompt: nil, receivedAt: "not a time")]) == none)
    #expect(CodexReplyAcknowledgment.acknowledged([replied], replies: [reply], cliEvents: [], hookEvents: []) == none)
    // A reply still sending or one that failed has no prompt of its own, and no reply means nothing.
    let hook: [DesktopEvent] = [.promptSubmitted(session: session, turn: replyTurn, prompt: nil, receivedAt: at(31))]
    let sending = SessionReplyProgress(completion: replied.id).startingSend(text: "next", at: 1_791_430_030.6)
    #expect(CodexReplyAcknowledgment.acknowledged([replied], replies: [sending], cliEvents: [], hookEvents: hook) == none)
    #expect(CodexReplyAcknowledgment.acknowledged([replied], replies: [sending.recordingFailure("no")],
                                                  cliEvents: [], hookEvents: hook) == none)
    #expect(CodexReplyAcknowledgment.acknowledged([replied], replies: [], cliEvents: [], hookEvents: hook) == none)
    // A reply whose card already left the queue acknowledges nothing else of its session.
    let other = completion(secondTurn, arrivedAt: 20)
    #expect(CodexReplyAcknowledgment.acknowledged([other], replies: [reply], cliEvents: [], hookEvents: hook) == none)
    // A desktop-labelled result keeps the desktop read-state rule; this path never clears it.
    #expect(CodexReplyAcknowledgment.acknowledged([replied, completion(secondTurn, source: .desktop, arrivedAt: 20)],
                                                  replies: [reply], cliEvents: [], hookEvents: hook) == [replied.id])
}
