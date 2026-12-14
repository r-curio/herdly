# Starting sessions, and hooks in running Claude sessions

Recorded 2026-12-10 for [#515](https://github.com/r-curio/herdly/issues/515), which blocks #518 (start the first sessions) and #519 (count a running Claude session as connected). Nothing in Herdly changed and Herdly was not launched. Lab scripts: [scripts/session-start-lab](../../scripts/session-start-lab).

## Answers

| Question | Answer |
| --- | --- |
| Terminals the start step can offer | **Terminal.app** and **the Herdr app** passed. |
| Terminals to leave out for now | **Ghostty, iTerm2, WezTerm and Rex**: not tested, because none is installed here. None is shown to be unsafe. |
| First prompt | `Reply with the single word ready. Do not use any tools.` |
| Wait before "Didn't start" | **30 seconds** from the click. Keep listening afterwards: an unanswered trust prompt delays the first event without limit. |
| Codex desktop link | Pass for a link sent to the running app: folder and prompt filled in, nothing submitted. Not shown for a closed app. |
| Claude Desktop link | Link accepted and no session started. The filled-in text was not observed on this version. |
| Running Claude Code terminal session picks up Herdly's hooks | **Pass**, user scope, whether or not `settings.json` existed before. Prompts 1.0 s after the write were missed; later ones (from 1.5 s, or 2.5 s with no file before) were seen. |
| Running session in Claude Desktop's Code tab | **Not tested.** Its bundled Claude Code passed outside the app. |

## Setup and limits

- macOS 27.2.1 (26B131); Terminal 2.15 (488.9); Herdr.app 0.1.18 with herdr-core 0.1.22; Claude Code 2.1.333; Codex CLI 0.171.0-alpha.13.2, the one inside ChatGPT.app 26.1120.50957; Claude.app 18.35363.2, bundling Claude Code 2.1.335.
- **Isolation:** each run had a disposable folder and its own `CLAUDE_CONFIG_DIR` or `CODEX_HOME`. The model API was a local stand-in with a dummy token, so no account was used. Hook times do not include a real model's reply.
- **Hooks:** Herdly's own `ClaudeSetupInstaller` and `CodexSetupInstaller` wrote them into the isolated roots, with this checkout's `HerdlyHook`.
- **Trust:** where a case needed a trusted folder, trust was seeded in the isolated root. No trust prompt in a terminal session was answered. One `echo` was approved by hand in the isolated `env` runs.
- **Folder:** ``it's a "test"; $HOME `id` & (x) \ é`` in every terminal start.
- **Load:** the machine was busy (load average 24 to 46), so slow times are closer to a bad case than a typical one.
- **Not a real user's setup:** no plugins, MCP servers or other hooks, which can slow a real start.

## 1. Starting a session in a terminal

### Terminal.app and the Herdr app (live)

Each row was run with Claude and with Codex, two starts one after the other.

| Check | Terminal.app | Herdr app |
| --- | --- | --- |
| Call, already open | Pass: `open -a Terminal <start.command>`, or `do script "exec '<start.command>'"` | Pass: `Herdr do tab.new '{"folder":…,"argv":[…],"focus":false}'` |
| Call, closed | Pass: the same calls launch it. `do script` was run closed with Claude only | Pass, in two steps: `do` exits 2 with "no Herdr window", so open the app, wait for its socket (0.8 to 1.0 s), then `space.new`, as there was no space yet |
| Permission | The `open` call sends no Apple event. `do script` needs Automation, which this lab's parent app already had | None: the app's own command line |
| Awkward folder | Pass: the folder each agent recorded was exact | Pass |
| Two in a row | Pass: two windows | Pass: a space, then a tab |
| Claude tied to its start | Pass: `claude --session-id <uuid>` makes the hook's `session_id` the one chosen | Pass: the same, and the hook's `hc_terminal_id` equals the `terminal` in the reply |
| Codex tied to its start | Pass: the started tab's title is the new session's id | Pass: the returned terminal's title is the new session's id |

- **Folder as data:** `start.command` is fixed text. It reads the folder, program and prompt from a JSON file beside it, then calls `chdir` and `execve`. The only shell text is a path the lab named. It keeps its pid through `execve` and records its tty, which names the tab without Automation.
- **Codex environment ids are wrong.** The second Codex start's hook carried the *first* start's `term_session_id` or `hc_terminal_id`, in both apps. Codex runs hooks in a shared daemon with the first session's environment ([earlier evidence](herdr-daemon-hook-env.md)). Tie Codex by title on the started tty, never by these fields.
- **Terminal restores old windows** when it launches: three existing windows came back. Never take "the only window" or "the front window" as the new one.
- **One window with tabs (2026-12-14, Terminal 2.15 on macOS 27.2).** Terminal.app has no Apple event for a new tab, and a hand-written window-group `.terminal` file opened an empty window with no tabs. Launching Terminal with `-ApplePersistenceIgnoreState YES -AppleWindowTabbingMode always` (`NSWorkspace.OpenConfiguration.arguments`, which apply only when that call launches the app) restored none of its saved windows, and two `.command` files opened one after the other, each with its own awaited `open` call, became two tabs of one window. Both commands ran on their own ttys, and each tab still lists as a window with one tab to AppleScript, so the title check is unchanged. The arguments last for that Terminal process; an already running Terminal was not changed and opens each file in its own window. Not shown: the onboarding window driving this, and whether Terminal later restores the windows it skipped.
- **Herdr runs `argv` under zsh.** Claude was a child of `/bin/zsh`, not the terminal's own process. The fixed prompt arrived exactly; an `argv` with shell characters was not tried.
- **Herdr isolation:** the runs used a separate window home and a separate core. The user's window, with saved spaces and the core already running, was not opened.

### Not tested: the other terminals (documentation only)

| Terminal | Candidate call | To prove first |
| --- | --- | --- |
| Ghostty | AppleScript, 1.3.0 or later: `new window` or `new tab` with a surface configuration that has `initial working directory`, `command` and `environment variables` ([docs](https://ghostty.org/docs/features/applescript)) | How `command` is parsed; tying the new tab before `tty` exists (1.4) |
| iTerm2 | `create window with default profile command "…"`, or `create tab …` ([docs](https://iterm2.com/documentation-scripting.html)). No folder parameter is documented, so it needs the `start.command` approach | How `command` is parsed; the new session's `tty` |
| WezTerm | `wezterm cli spawn --cwd <folder> -- <program> <args>`, which prints the new pane id ([docs](https://wezterm.org/cli/cli/spawn.html)) | The closed case, which that page does not describe |
| Rex | None identified. [Our CLI investigation](../rex-cli-investigation.md) covers reading, focusing and writing to blocks, not creating one | Whether a create call exists |

For all four, every check in the table above is **not tested**.

### Folder trust and the first event (live, on a pty)

| Case | First hook event |
| --- | --- |
| Claude, trusted | `SessionStart` at 0.3 to 1.6 s, then `UserPromptSubmit` within 0.4 s |
| Claude, not trusted | None while the prompt waited: 30 s in a plain folder, 10 s in a git repository. "No, exit" is preselected, so a bare Return quits |
| Codex, first start in a new `CODEX_HOME` | `SessionStart` at 3.3 to 18.0 s (15 starts) |
| Codex, second start in the same home | `SessionStart` at 0.5 to 4.4 s (5 starts) |
| Codex, not trusted, plain folder | No prompt; events arrived normally |
| Codex, not trusted, git repository | None in 30 s. "Trust and continue" is preselected |

What happens after a person answers was not tested. Through the two terminal apps, Claude's first event came 0.3 to 1.8 s after the call and Codex's 0.4 to 4.2 s.

**Why 30 seconds:** the slowest start was 18.0 s, a first Codex start on a loaded machine, and launching Terminal added about a second. 30 s leaves roughly half as much again. It is a judgment from these samples, not a measured limit.

**The wait cannot tell a failed start from a waiting trust prompt.** A late event from the same start should still turn the row to started, and the "Didn't start" text should send the user to look at the new window before Try Again opens another.

**The prompt** is harmless, short and free of shell characters. It reached the hook record unchanged from both agents. A real model's answer to it was not tested.

## 2. Prefilled desktop sessions

| Check | Codex (ChatGPT.app) | Claude Desktop |
| --- | --- | --- |
| Link | `codex://new?prompt=…&path=…` | `claude://code/new?folder=…&q=…` |
| App running | Pass: the composer held the exact prompt, with the awkward folder selected | Link accepted; composer not observed |
| App closed | Not shown: the window's page was still blank after 45 s in a new profile opened in the background. With an untrusted folder, the closed app did show its trust dialog for the exact path | Not tested: it was in use |
| Waits for Return | Pass: no hook event and no model request | No session file or process appeared within 8 s |
| Signed out | Shows sign-in, with the trust dialog for the link's folder | Not tested |

- **Codex** ran as a separate, signed-out instance with its own profile and `CODEX_HOME`, and a local model provider that needs no sign-in. Its page was read through the app's debugging port. A normal signed-in profile was not tested.
- **Claude Desktop** was the user's own running app, sent one link. Two seconds later its log recorded `saveTrust` for the link's folder, and `~/.claude.json` now marks that folder trusted. Whether the app did this by itself or someone clicked a prompt is unknown. #518 therefore leaves `folder` out of the link ([below](#claude-desktops-link-and-folder-trust-source-inspection)).
- **Documentation:** OpenAI says the `codex://new` link fills the composer and does not send the prompt ([commands](https://learn.chatgpt.com/docs/reference/commands)). The Claude link is undocumented.
- **Source inspection:** Claude.app's handler reads `q` (or `prompt`) and `folder`, and opens a draft. [Our earlier evidence](claude-desktop-sessions.md) needed a Return to submit, on version 5.11492.5.

### Claude Desktop's link and folder trust (source inspection)

Read for #518 on 2026-12-10 from Claude.app 18.35363.2's bundled JavaScript. Nothing was run and no link was opened.

- The `claude://code/new` handler opens a draft with the prompt and folder. No trust write was seen in the handler itself.
- Trust is saved by a call the app's page makes (`saveTrust`). The main process saves it without asking anyone, so any question to the user is the page's job.
- In the bundled pages, the uses that were read follow the user accepting a trust dialog. Whether a signed-in app runs those bundled pages or newer ones from the web was not established.
- Some other paths in the main process save trust without a dialog, for imported CLI sessions and dispatched tasks.

So the code doesn't show that the user is always asked, and the cause of the `saveTrust` above is still unknown. Herdly's link carries only the prompt (`claude://code/new?q=…`), and the user chooses the folder in Claude. **That shorter link has not been opened.**

## 3. Hooks in a Claude session that is already running

Claude Code 2.1.333 ran interactively on a pty in an isolated `CLAUDE_CONFIG_DIR`, so the file that changed was that root's **user-scope** `settings.json`, the scope Herdly writes. The session finished a turn with no hooks, Herdly's setup ran, and the same process carried on.

| Check | `settings.json` existed without hooks | `settings.json` did not exist |
| --- | --- | --- |
| Hooks picked up | Pass | Pass |
| Prompt sent up to 1.0 s after the write | No events | No events |
| First prompt that worked | 1.5 s after the write: `UserPromptSubmit`, `Stop` | 2.5 s after the write: `UserPromptSubmit`, `Stop` (nothing between 1.0 and 2.5 s was sampled) |
| `env` reloads | Pass: the new value reached hooks and Bash commands | Pass |
| `statusLine` reloads | Pass: ran 1.1 s after the write, while idle | Pass, 1.1 s |

- **Events that arrived:** `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolBatch`, `PermissionRequest`, `Notification`, `Stop`, `SessionEnd`, and `SessionStart` with source `clear` after `/clear`.
- **Events that did not:** none while the session sat idle for 3 s, and never `SessionStart` with source `startup`.
- **Not exercised:** `PostToolUseFailure`, `StopFailure`, `SubagentStart`, `SubagentStop`, and the `AskUserQuestion`, file and web matchers.
- **Title setting:** `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1` added to a running session did not stop Claude's own titles, though other `env` values reloaded. With no `startup` event either, a Ghostty that needs title binding (before 1.4) still needs a new session for exact Open.

### What `ClaudeSetup.validEvent` would see

The installation id is an argument in each hook command, not an environment value, so it arrives with the hook. Every record from the running sessions had the right `source` and `installation_id`, a session id, and a `captured_at` after installation. They failed only the two checks that #519 then relaxed: `hook_event_name == "SessionStart"` and `session_start_source == "startup"`. Before #519, Herdly's status stayed `configuredAwaitingRestart` throughout.

### With #519's rule (2026-12-10)

`reload_lab.py connect`, Claude Code 2.1.333, same isolation and stand-in API, with #519's `ClaudeSetupInstaller` and `HerdlyHook`. One Claude process ran from before setup to the end.

| Moment | `settings.json` existed | `settings.json` did not exist |
| --- | --- | --- |
| Right after setup | `configuredAwaitingRestart` | `configuredAwaitingRestart` |
| Idle for 3 s | `configuredAwaitingRestart`, no events | `configuredAwaitingRestart`, no events |
| After its next prompt (`UserPromptSubmit`, `Stop`) | `connected` | `connected` |

This proves the status check that the Settings row reads, not the row itself: Herdly was not launched, and its five-second re-check did not run. Claude Desktop's Code tab was not part of it.

### Claude Desktop's Code tab

Not tested: the app uses the real `~/.claude`, which already has Herdly's hooks, and testing would mean changing it. As a partial check, its bundled Claude Code 2.1.335 was run directly over stream-json pipes with `--setting-sources=user,project,local`. It picked up the hooks in the same process in both cases. That covers the binary, not how the app runs it.

## 4. Herdly's own start code (#518)

Recorded 2026-12-10 with the versions above. A temporary test, not committed, ran the app's `SessionStarter` with this branch's debug build of `HerdlyHook` as launcher, and section 1's isolation: isolated agent roots, seeded trust, the stand-in API, and the awkward folder. Each terminal got four starts in a row: Codex, Claude, Codex, Claude. Herdly itself was not launched.

| Check | Terminal.app | Herdr app |
| --- | --- | --- |
| App before the first start | Closed; the start launched it | Separate window already open, no space yet |
| Starts proven by Herdly's own check | 4 of 4 | 4 of 4 |
| Click to proof, Codex | 4.8 s, then 0.8 s | 6.4 s, then 0.6 s |
| Click to proof, Claude | 1.2 s, then 0.6 s | 1.2 s, then 0.6 s |
| Folder and arguments | Exact | Exact |
| Files after the start | Only the launcher's note, then none | The same |

- **Launcher:** Terminal.app opens a fixed `/bin/sh` file that runs `HerdlyHook --start-session`; the Herdr app runs the helper directly through `space.new`. The support path had a space in it. No Python is needed.
- **Permission:** opening the file sends no Apple event. Reading Terminal's titles for Codex used Automation access this lab's parent app already had.
- **Environment:** both agents saw the `PATH` of the user's login shell. A lab wrapper stood in for each agent's program, to point it at the isolated root, and then became the real one.

**Not shown:** the onboarding window or the notch driving this; a packaged or notarized build; the user's own accounts and settings; a real trust prompt; Terminal.app without Automation access; Herdly opening a closed Herdr window, which can't be kept apart from the user's own; and starting through the desktop apps.

## Effect on the blocked tickets

- **#518:** offer Terminal.app and the Herdr app; add another terminal only after its own live run. Choose Claude's session id; tie Codex by title on the started tty. Treat "Didn't start" as provisional. The Claude Desktop trust question is unresolved, so its link carries no folder.
- **#519:** the condition to build it is met for Claude Code in a terminal. An idle session proves nothing until it is next used, so the row turns Ready on the first prompt after setup, not at once. Claude Desktop's Code tab still needs its own result.

## Rerunning

```sh
swift build --product HerdlyHook
cd scripts/session-start-lab
python3 reload_lab.py herdly       # also: full, connect, extras, stream
python3 start_lab.py claude trusted    # or codex; or untrusted
python3 terminal_lab.py terminal claude    # or script, core, herdr; or codex
```

`terminal` and `script` open real Terminal windows and close them through Automation. `herdr` opens a separate Herdr window.
