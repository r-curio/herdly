# Herdly deleted without disconnecting

Recorded 2026-12-10 for [#422](https://github.com/r-curio/herdly/issues/422). What Codex and Claude Code do when Herdly's hooks are still configured but Herdly is gone. Lab: [missing_helper_lab.py](../../scripts/session-start-lab/missing_helper_lab.py).

## Answer

Neither agent is blocked. Turns finish, commands run, and an approval is asked in the agent's own prompt. With the support folder gone, both show hook errors until the entries are removed, and a Claude status line that Herdly had wrapped stops showing.

| | Codex CLI 0.171.0-alpha.13.2 | Claude Code 2.1.333 |
| --- | --- | --- |
| **App deleted, support folder kept** | No error shown. The approval prompt came later: 5.5, 5.5 and 15.5 s, against 1.3 to 1.4 s without Herdly | No error shown. Approval prompt in 0.9, 1.0, 1.4 and 4.4 s, against 0.9 to 1.0 s; the user's status line still shows |
| **Support folder deleted too** | `Hook failed`, `hook exited with code 127`, again for each hook that runs | `<event> hook failed` with `/bin/sh: …/HerdlyHook: No such file or directory`, for each hook that runs |
| Plain turn and a command, folder deleted | Both finished | Both finished |
| Approval, folder deleted | Native prompt in 1.3 s; nothing ran without it | Native prompt in 1.0 s; nothing ran without it |
| Existing status line, folder deleted | Not affected: Herdly doesn't change Codex's | **Not shown**: its command runs through Herdly's helper |

Each Codex wait includes the helper's five-second wait for an app that isn't there (`ApprovalTiming.connectionTimeout`). The 15.5 s Codex run and the 4.4 s Claude run were not explained; the machine was busy.

## Setup and limits

- macOS 27.2. Each run used a new folder with its own `CODEX_HOME` or `CLAUDE_CONFIG_DIR`, the local stand-in model API and a dummy token. No real configuration or account was used.
- Herdly's own installers wrote the setup, with this checkout's `HerdlyHook`. Then the support folder was kept (with no app running) or deleted. Both were in place before the session started.
- One session per run on a pty: a plain turn, `echo lab`, then `touch lab-asked`, which needs approval. No approval was answered.
- Timed runs: folder kept, three for Codex and four for Claude; folder deleted, three each; no Herdly, two each.
- **Not tested:** the Codex desktop app, Claude Desktop's Code tab, deleting the folder while a session runs, other agent versions, and questions, file or web approvals.

## Setup on configurations Herdly did not write

Checked the same day by running the planner's output through `codex features list` in an empty `CODEX_HOME`. Before #422, setup accepted four valid spellings and wrote a `config.toml` that Codex then refused to load ("duplicate key"):

| Already in `config.toml` | Now |
| --- | --- |
| `tui.theme = "dark"` at the top level | Setup adds `tui.terminal_title` beside it, and Codex loads the result |
| `[ tui ]` | Refused, file unchanged |
| A quoted key, `"terminal_title" = …` | Refused, file unchanged |
| Windows line endings after a first-line comment | Refused, file unchanged |

Setup also refuses some TOML that Codex accepts and that Herdly would not need to touch, such as `env = { A = "b" }` in an MCP server. That changes nothing in the file, but Codex can't be connected while it is there.
