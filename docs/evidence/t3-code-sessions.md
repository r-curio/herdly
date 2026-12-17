# T3 Code sessions through Herdly's hooks

Recorded 2026-12-17 against T3 Code (Beta) 0.1.16 (`com.t3tools.t3code`), Claude Code 2.1.346 and Codex CLI 0.178.0, with the user's Herdly hooks unchanged. Only ids, statuses and times were taken from T3 Code's state.

## Source inspection

| Question | Finding |
| --- | --- |
| How Claude runs | A child of T3 Code over stdio (`--permission-prompt-tool=stdio`), no tty. `~/.claude/sessions/<pid>.json` has `entrypoint: "t3-code"`, `kind: "interactive"` |
| Link | The app accepts `t3code://threads/<environment>/<thread>` and routes to that thread with no prompt |
| Read marker | The window sends a visit only while the document is visible and focused. `lastVisitedAt` then takes the thread's latest update time; `opens.openedAt` is set when the thread is opened. Marking unread sets `lastVisitedAt` 1 ms before the completion |

## Live readings

| Case | Observed | Result |
| --- | --- | --- |
| Hooks | `SessionStart`, `UserPromptSubmit`, tool, subagent, `PermissionRequest`, `Stop` and `SessionEnd` records from T3 Code sessions | Pass |
| Ended sessions | 49 of the 50 sessions with a recorded Stop had ended since and left the registry, though their threads remained | Open must not need a live process |
| Link to a thread not open | T3 Code came forward from Chrome; `openedAt` 190 ms after the click | Pass |
| Link to a delegated task, whose id holds `:` and `%3A` | That thread's `openedAt` 187 ms after the click | Pass |
| Stop and completion | In 278 turns Claude's Stop hook preceded T3 Code's completion, by 0.03 to 50 s (median 0.19 s) | |
| Result time | Herdly dates a Claude result by the scan that saw it idle: 0.04 to 2.5 s after the completion in 5 queued results | The rule compares the marker with the completion, not with Herdly's clock |
| Read rule on the user's queue (dry run) | 5 queued results: the 3 in viewed threads read, the 2 unviewed ones not. One became read after the delegated link test opened it | Pass |
| Lookup cost | 6 ms for 53 sessions and 371 threads | |

## Isolated labs

- **Approvals:** Claude Code with T3 Code's transport flags, no user settings, and a stand-in hook that answers after 3 s. Claude Code asks the host and the hook together. `allow` ran the command and `deny` did not; both withdrew the host's prompt. With no decision the host's prompt stayed.
- **Codex:** `codex app-server` with an empty `CODEX_HOME` and T3 Code's client name wrote a rollout with `originator: "T3 Code"`, `source: "vscode"`.

## What this does not establish

- Nobody clicked Open, Allow or an answer for a T3 Code session in the notch of a build with this change.
- Codex in T3 Code end to end: the user's threads were all Claude's. Its hook records, results and Open rest on the rollout header above and on tests.
- T3 Code's web and phone apps, linked environments, and other T3 Code versions.
