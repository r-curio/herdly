# Claude observations

Herdly observes Claude Code through the per-root helper event directory. Each record is accepted only
when its source marker and installation id match the configured root, and every accepted observation
is bounded before it reaches the shared `AgentAttentionQueue`.

The helper retains event and session identity, source and installation markers, timestamps, a bounded
prompt fallback (240 characters), only the scalar command or path fields needed for a current
action, and on `Stop` a bounded last message (at most 20,000 characters and 32 KiB, described
below), kept like every record until the record is pruned. A longer prompt keeps its first 240 characters with an ellipsis and a `prompt_shortened`
mark instead of being dropped, so its working row still shows it; the row's disclosure then says the
text is shortened and the full prompt is in Claude. Helpers before 2026-10-08 dropped any prompt over
240 bytes, so a working row started under one has no prompt text.
Every record also keeps Claude's `agent_id` and `agent_type` when the hook supplies them
(`SubagentStart`, `SubagentStop`, and tool events fired inside a subagent; #395), each bounded like the
other identifiers (256 bytes, no line breaks or terminal controls); a longer or malformed value is
dropped from the record alone. Installed hook configuration is unchanged.
A `Stop` record also keeps Claude's `last_assistant_message` for the result card (#341): line breaks
and tabs kept, every other control character removed, trimmed, and past 20,000 characters or 32 KiB
cut to its start with a `last_assistant_message_shortened` mark. The reader re-applies the same bound,
and the card then says the full message is in Claude. A Stop input may be read up to 1 MiB so a long
reply does not drop the whole Stop; every other Claude hook input stays bounded at 64 KiB. The message
belongs only to the Stop's own session and prompt id. The turn's latest Stop decides it: a later Stop
without one, new tool activity in that turn, or `StopFailure` leaves the turn with no message, and a
missing or non-string field (older Claude Code) shows no message line. The message and prompt reach
the app as a memory-only `ClaudeTurnResult` per exact turn and are never written to the snapshot.
An `AskUserQuestion` record retains bounded question text and option labels so the notch can
show the same choices Claude is showing. The separate live request carries the helper invocation
identity, the normalized Claude configuration root, and the separate normalized event directory; its
helper-owned liveness marker is refreshed only while the hook waits, and a delivery acknowledgment
is written only after Claude's response is emitted. The helper waits 30 seconds from its publish,
longer only by a hover hold in `<request>.question-hold` that it re-reads every poll and bounds to 2
minutes from publish (ADR 0020); expiry emits nothing. Open on the card ends the wait early (#411): the
app writes `<request>.question-handback`, an exact-identity `ClaudeQuestionHandBack`, and the helper,
which checks it after the answer on every poll, returns at once and emits nothing. An answer already
written wins, and a mismatched or malformed record is ignored. A restart cannot turn its saved request record
into an answer capability. Declining Claude's question, or pressing Esc on it, ends the turn without a
`PostToolUse`, `PostToolUseFailure`, or `Stop` hook, so the hook record alone keeps the question open
(observed 2026-11-09: only `PreToolUse` and `Notification` were recorded). When the session registry
reads `idle` with a `statusUpdatedAt` later than the question's arrival, its prompt has closed and the
question leaves the queue; no answer is claimed or relayed. Only `idle` counts: the session stays
`busy` while the helper waits, and handing the question back to Claude's prompt changes the status to
`waiting` after arrival.

The reader recognizes session, prompt, tool, question, approval, and outcome events. Tool text is
kept only while a matching `PostToolUse`, `PostToolUseFailure`, or `PostToolBatch` has not cleared
the exact call, or while the bounded current tool state is still fresh. A mismatched or late post
event cannot clear a newer call. If Claude denies or interrupts a call without a post event, a later
`Stop` or `SessionEnd` clears the tool detail without inventing a finished outcome. `StopFailure`
records a failed outcome; `Stop` alone never records a terminal outcome.

**Subagents (#395).** The reader lists a session's running subagents on its current prompt's running
row (`AgentRunning.subagents`, `SubagentActivity`), oldest first and flat however deeply they nest. A
subagent starts with its `SubagentStart` (start time and `agent_type`) and leaves the list at once on its
own `SubagentStop` or on `SessionEnd`; a session that has ended lists none. A turn's `Stop` or
`StopFailure` does not remove it: a background subagent (`run_in_background`) keeps running after its
parent's turn ends, and its tool events keep the parent turn's prompt id until its own `SubagentStop`
(recorded 2026-11-10, #404). A subagent whose parent turn has ended (a `Stop` or `StopFailure` in its
session, or a submit of another prompt, after its start; a repeated submit of its own prompt is not
one; a start with no valid prompt id is bounded only by its parent's `Stop` or `StopFailure`, not by a
newer prompt), or that started in a prompt its own `Stop` or `StopFailure` had already ended (a background
subagent restarting after its parent's turn, #426), leaves the list 30 minutes after its `SubagentStart` (`maximumSubagentAge`, owner decision 2026-11-10), so a
lost stop cannot leave it listed forever. One inside a live turn has no age bound, since a
foreground subagent may run longer. Retention keeps a start by the same rule. Its name is its type;
two running subagents of one type are numbered by start order ("Explore", "Explore 2"), and a missing,
empty, or malformed type reads "Subagent". Its latest action is its newest uncompleted tool call, kept
until that call's `PostToolUse`, `PostToolUseFailure`, or `PostToolBatch` and bound by the same 30-second
freshness as the session's own action, shaped like the opened row's "now" line. No hook carries the
subagent's task, so it has no "asked" text. Attribution: a tool event carrying an `agent_id` belongs to
that subagent and never becomes the session's own current action; it still counts as the
turn's activity and stays a candidate for permission matching. A record whose `agent_id` is present but
malformed or oversized is still kept off the session's action but names no subagent, and a malformed
`SubagentStart` or `SubagentStop` changes nothing. A tool event for a subagent whose start Herdly never
saw (before launch, or out of the record window) lists nothing. Records without `agent_id` behave as
before. The list is live only: it is not written to the snapshot, and it never changes queue order,
counts, acknowledgment, notifications, or deadlines.

The list shows only in a working row, so a session holds that row while it lists running subagents
(owner decision 2026-11-10, #404, option A). After the parent's `Stop`, an idle registry reading neither
confirms the provisional Stop as Finished nor ends the row after `idleRunningGrace` while
`AgentRunning.subagents` is non-empty. Once the list is empty (each subagent's own stop, `SessionEnd`, or
`maximumSubagentAge`), the next idle reading confirms the Stop and the result card arrives. A subagent's tool
event (`PreToolUse`, `PostToolUse`, `PostToolUseFailure`, an all-subagent `PostToolBatch`) in a turn that
has already closed does not reopen it. The turn keeps its pending Stop, result message and outcome, its
update time is unchanged (so a result card is never withdrawn by the subagent's activity), and an older
turn never becomes a second working row after a new prompt. The call is still recorded for permission
matching, and a closed turn, whether older or ended by `StopFailure`, still emits that subagent's
approval (only one whose matched call ran inside a subagent; the session's own late call reopens its turn
as before). Whether a subagent's call has ended is decided by `ClaudeSubagentLifetimes`, which the
reader and retention share: a subagent's run starts at its `SubagentStart`, ends at its first
`SubagentStop` at or after that start or at its session's end (a later start of the same agent id is a
new run), and, once its parent turn has ended (or when it started in an already ended prompt), also ends
at `maximumSubagentAge`. The switcher list is
the runs this rule finds open. A call belongs to
the run whose span holds its capture time. A request from a call a run holds carries its `agent_id` as
`AgentApproval.subagentID`. Its parent turn's own end (its `Stop`, `StopFailure`, or a newer prompt) ends
only the session's own calls and request, never that one, and the queue does not let the turn's result
resolve it, so the `StopFailure` repeated on each scan cannot clear it; its deadline runs from the
request's own arrival. Its resolution evidence is its call's completion; that subagent's own
`PostToolBatch` captured after the request arrived (Claude's batch records name no calls, recorded
2026-12-04 across 2,857 records, but a subagent runs its batches in order and cannot finish one while a
call in it waits on a permission prompt, so a later batch means the prompt closed; which answer was given
is not claimed, and the call ends with the request); or the end of its run: that
subagent's own `SubagentStop` (a native "No" fires no hook, and a killed subagent sends no completion),
the session's end, or the age bound, which also end its other uncompleted calls. Another subagent's stop
and later prompts in the session leave it, and the session's own requests are untouched. A request whose `agent_id` is missing or malformed, or whose call no run
holds (its subagent's start never seen: pruned, before launch, or outside the record window; or a call
after its subagent's stop), has no `subagentID`: that subagent is treated as not running, and the
request is not shielded. It clears by the same evidence as
any request: its call's completion, a registry status change after its arrival, `SessionEnd`, or a turn
result whenever it is applied, whatever the request's arrival (a `StopFailure` is re-applied on each scan;
a confirmed `Stop` is applied once, so a request arriving after it is left to the other evidence). After a `StopFailure`, such a request is not
emitted at all and stays in Claude's own prompt: Herdly cannot tie it to a subagent it knows is running,
and Claude still asks (deliberate, review 2026-11-10). Retention keeps this evidence with the request: a
subagent's call stays exactly while its run is open, and the subagent's start and stop stay on disk
while one of its calls does (event-retention.md), so a relaunch cannot bring back a resolved request.
`StopFailure` is never held: its Failed card shows at once while subagents run. When a background subagent finishes, Claude starts a short turn
of its own right after the `SubagentStop`. That turn's result is the one carded; the held turn adds no
second card. A session that ends during the hold has no working row and no card, as when a `Stop` is
followed by `SessionEnd` before any idle reading. Codex is unaffected: its rows have no provisional Stop or
idle registry reading.

A subagent can also start, or start again, after the queue has already finished its parent's turn (#426):
the `Stop` came while no subagent was listed, the next idle reading confirmed it, and the user may have
acknowledged the result. The reader still reports that turn as running with the subagent listed, but
its update time stays at the `Stop`, so it is no newer than the turn's end. While such an observation
lists running subagents, `AgentAttentionQueue` gives the session's working row to it, in place of the
inventory placeholder (which has no prompt, action or subagents and reads "Unknown"), and holds it
through idle readings as above. It does not reopen the turn: the result card, if still there, stays
beside the row, the acknowledgment and the turn's end stay, and the `Stop` is not confirmed again. When
no subagent is listed any more, the row ends with no new result. A user's Remove keeps that row removed
until a subagent starts later than the ones it listed. The inventory placeholder is still used when no
hook evidence gives the session a working row.

Each `UserPromptSubmit` also yields reply evidence for its exact session and root, timed at the
prompt's earliest capture. The queue acknowledges that session's outcomes from other turns that
arrived strictly before it, whichever of the two is observed first, and records them as acknowledged
so rescans and restart recovery cannot restore them. Reply evidence never creates a row and never
touches another session, root, or source ([product](product.md), 2026-10-08).

After `Stop`, the reader keeps reporting the session's current prompt as running so the inventory
can confirm it. Once the user acknowledges that turn's outcome, those rescans no longer restore it as
a working row, whether the inventory still lists the session as idle or has dropped it (a parked
entry). Only hook activity in that turn newer than the acknowledged outcome reopens it; the
acknowledgment then no longer applies, so the turn's next confirmed completion is queued again.

An unmatched pre-tool action is considered fresh for 30 seconds from its captured timestamp. After
that bound, the reader falls back to the general running prompt until newer evidence supplies a
current action.

Permission observations require exactly one matching, uncompleted `PreToolUse` call in the same
session, prompt, root, and tool name. `Bash` creates a direct approval observation; when the request
records its command, only the uncompleted `Bash` call with that exact command counts, because parallel
subagents share the session and prompt and run their own Bash calls (observed 2026-11-10: a subagent's
request was dropped as ambiguous while another subagent's call was still running). Two uncompleted calls
with the same command stay ambiguous, and a request without a recorded command keeps the name-only rule. A file
request (`Edit`, `Write`, `NotebookEdit`, or `Read`) or web request (`WebFetch`, `WebSearch`) creates one
only when the helper accepted its exact proven input shape and attached bounded display details
(`ClaudeDirectApproval`), and only for the one uncompleted call of that tool on the same absolute path,
URL, or query. The helper
adds a bounded request token because `PermissionRequest` does not supply `tool_use_id`; Herdly
publishes a receipt only for that exact candidate while the helper's short-lived heartbeat is fresh,
and accepts one allow or deny before the request's 30-second deadline. The helper acknowledges a user decision only after emitting Claude's response;
missing acknowledgment leaves delivery uncertain and never claims that Bash executed. Ambiguous,
malformed, late, repeated, or cross-root records are ignored. A missing receipt, helper crash,
restart, interruption, expiry, or handoff emits no decision and leaves Claude's native prompt
available. Claude's native prompt stays open while the helper waits, and answering it there does not
stop the helper. A native No fires no hook at all. So when the session registry reports a
`statusUpdatedAt` later than the request's arrival, the prompt has closed and the request leaves the
queue, whether it was live or already handed back, with no claimed outcome; the session's running row
takes over (agreed with the user on 2026-11-06). Claude sets `waiting` before the request is captured and
changes it as soon as the prompt is answered, and it shows one prompt per session at a time
([evidence](evidence/claude-permission-transport.md)). `claude agents --json` reports no change time,
so it keeps the 30-second deadline. A root that cannot be read is unavailable for reconciliation, so it cannot clear another
root's attention. The root-scoped inventory (Claude's session registry,
`<CLAUDE_CONFIG_DIR>/sessions/<pid>.json`, read first, with `claude agents --json` as the
fallback; see [Claude setup](claude-setup.md)) is a weaker source: a valid interactive `busy`/`waiting` row may add only a generic running row; background
lifecycle rows alone do not create queue items. A registry `bg` row (a running background job, #393) only
makes its session live and supplies its name and directory: its status never adds a running row, confirms a Stop,
or closes an approval or question, and a background done, failed, or stopped state never creates an outcome.
It does not count toward Setup's restart count. A herdr pane bound to a job through its parking process
([ADR 0008](adr/0008-bind-herdr-panes-when-herdly-and-herdr-agree.md)) still offers Open, but visiting or opening
that pane acknowledges none of the job's outcomes. Idle and background terminal states remove
inventory-derived rows. As a fallback for a Stop that never ends the row (missed, pruned, or not
sent), an interactive `idle` reading also ends a hook-derived running row once that turn's hooks have
been quiet for two minutes; it creates no outcome, and only newer hook evidence reopens the row. A
session reading `busy` or `waiting` keeps its row however long it is quiet, because a long tool call
or answer fires no hooks.
An unavailable or duplicate inventory leaves both inventory and hook evidence untouched. A later
valid interactive `idle` observation confirms a previously observed provisional `Stop`. When that
turn's result was already acknowledged (dismissed, replied to, or acknowledged before a restart), the
confirmation creates no new result but still ends the turn's running row, and running evidence no
newer than the confirmation cannot reopen it; newer tool evidence for the same prompt still can. Inventory
alone never creates an outcome, tool label, question, approval, sound, or target. Duplicate
interactive resumes therefore remain one session identity with an explicit unavailable-control signal
and no unique direct target until a later poll is unique. Older per-root polls are ignored, so an
out-of-order empty snapshot cannot erase newer generic lifecycle state.

## Evidence status

- **Source inspection:** the Claude hook definitions, bounded helper records, reader, root-scoped
  intake, and queue reconciliation implement the rules above.
- **Automated checks:** `ClaudeObservationTests` covers exact post cleanup, late and ambiguous calls,
session-end uncertainty, installation/root isolation, and late outcomes. `ClaudeInventoryTests`
covers separate interactive/background lifecycle fields, duplicate and unavailable polls, root
isolation, weaker inventory evidence, provisional `Stop` confirmation, and an acknowledged turn
staying cleared across rescans unless newer activity reopens it. `ClaudeSubagentActivityTests`
covers a subagent's start, latest action and stop, numbering by start order, nested subagents, the
session's own action staying unchanged, approval matching inside a subagent, a background subagent
outliving its parent's `Stop` until its own stop, session end, the 30-minute bound on both sides (also
through the record cache, and for a start after its prompt's own `Stop` or `StopFailure`), no bound inside
a live turn, a subagent starting after its turn was finished, acknowledged or not, shown in the working
row with no new or revived result until its stop or the bound, Remove of that row and of a held row, the held working row through an idle reading
and past the idle grace with the card after the subagent's stop, one card for the finishing turn, no
revived older turn, approvals of a closed turn's subagent, release at the bound, `SessionEnd` during the
hold, sessions without subagents unchanged, `StopFailure` not held, a subagent's request after its
parent's failure staying queued across rescans, that request resolved by its own subagent's stop (handed
back, with no completion) or drop at the bound but not by another subagent's stop or later prompts, the session's own late request unchanged, and a session
the registry no longer lists offered for removal while held,
malformed agent ids, and records without one. The helper self-test also
checks bounded Claude metadata, `agent_id`/`agent_type`, and tool input. `ClaudeQuestionTests` covers unchanged `updatedInput`,
single-select, multi-select, typed answers, exact identity rejection, one-shot writes, and the
receipt/answer rendezvous. `ClaudeApprovalTests` covers the one-winner deadline,
atomic receipt/decision/delivery records, one-winner concurrency, helper crash handback, and Claude's exact allow/deny output shape. The app/helper build,
packaged smoke check, and helper self-test passed on the change's branch.
- **Live application proof:** not recorded. No run is recorded of restarting Herdly during a real
Claude session and observing its current state without replaying sound or fabricating a question,
of one live answer of each supported shape, or of the native fallback after the helper's timeout.
This document does not claim those scenarios passed.
