# Open T3 Code sessions through its own link and clear them by its read marker

Accepted on 2026-12-17, at the user's request to support T3 Code. T3 Code is a desktop app that runs Claude Code and Codex itself, with the user's hooks loaded, so its sessions already reach Herdly's intake: lifecycle, questions, approvals and results ([evidence](../evidence/t3-code-sessions.md)). They have no terminal. Claude rows ended in "Herdly can't tell which terminal this session is in", and Codex rows opened the Codex desktop app, which does not show them.

## Decision

- **Which sessions.** A Claude session is T3 Code's while the session registry lists it with `entrypoint: "t3-code"`. A Codex session is T3 Code's when its rollout header's `originator` is `T3 Code`; its `source` is `vscode`, the Codex desktop app's value. Identities are unchanged, as in [ADR 0026](0026-open-claude-desktop-sessions-through-its-own-link.md).
- **Exact target.** T3 Code's state, `~/.t3/userdata/statev2.sqlite`, names the thread of each agent session (`nativeThreadRef.nativeId`), and `environment-id` beside it names this Mac's environment. Together they make `t3code://threads/<environment>/<thread>`, a link T3 Code registers. A session no thread names, or two threads name, has no target.
- **Ended sessions still open.** T3 Code stops idle agents and keeps their threads, so most finished results belong to a session no process holds. When complete inventories list a Claude session nowhere and T3 Code's state names its thread, the row keeps Open. A session another app now holds, such as one resumed in a terminal, is that app's.
- **Open.** At click time Herdly re-reads every configured root's registry and T3 Code's state, sends the link to the running T3 Code, and waits up to 5 s for that thread's `openedAt` to reach the click. A thread that was already the last one opened counts at once, because T3 Code records nothing new while it stays selected. Otherwise Herdly brings T3 Code forward and the card reads "Herdly couldn't find this session in T3 Code, so it brought T3 Code forward." Herdly never launches T3 Code.
- **Acknowledgment.** T3 Code's own read marker, as the Codex desktop app's is used ([desktop read state](../desktop-read-state.md)). `lastVisitedAt` advances only while the thread is shown in a visible, focused T3 Code window, or when the user marks it read. A result clears when the thread's latest run has completed and the marker has reached that completion. Neither Open nor activation clears anything by itself.
- **Approvals and questions.** Claude's answer from the notch through the existing helper, and T3 Code withdraws its own prompt. Codex's stay native, as for every Codex session outside a terminal.
- **Bounds.** The database is opened read-only, off the main actor, only while T3 Code runs, and only when a result it might show is queued (at most every two seconds) or on a click. Only thread ids and times are selected, never titles or messages. Any error means no target and no acknowledgment.

## Alternatives weighed

- **`T3CODE_THREAD_ID` from the agent's environment.** It names the thread without reading T3 Code's state, but is gone once the process ends, when most results are opened, and gives no read evidence.
- **ADR 0016's visits and dwell, as for Claude Desktop.** Frontmost and the last opened thread would be a guess beside a marker T3 Code already keeps.
- **T3 Code's local server or CLI.** Both need a credential Herdly has no reason to hold.

## Consequences

- The database, its columns and the link are T3 Code internals. A release that changes them degrades Open to raising T3 Code and leaves results queued until dismissed.
- The marker is shared by every client of that T3 Code, so a thread read in its web or phone app clears here too.
- A `T3CODE_HOME` other than `~/.t3` is not followed, and neither is T3 Code's development build.
- Sessions of T3 Code's delegated tasks appear as rows of their own, as their agents are separate sessions.
- Remote environments linked to T3 Code, and agents other than Claude Code and Codex, are out of scope.
