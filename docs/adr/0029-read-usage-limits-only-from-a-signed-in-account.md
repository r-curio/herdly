# Read usage limits only from a signed-in account

Accepted on 2026-12-10 (agreed with the user; Paper "Usage per agent, with accounts (2026-12-10)"). The strip showed one Claude organization's limits while the user worked in another under the same email. Herdly merged readings from status lines and the saved login and showed the newest, with nothing saying whose limits they were. Codex's readings, from session rollouts, name no account either.

## Decision

- **One source per agent, with an account.** A ring shows only limits read with a login that names its account: Claude's usage service with Claude Code's saved login, and Codex's own app server. Status line and rollout readings no longer feed the rings.
- **Accounts, not folders.** The menu lists the account Claude Desktop uses, the ones the agents are signed in to, and any signed in to from Herdly. Claude Desktop keeps its login private, so its account needs one sign-in here before it has a number. Herdly offers it first, rather than the terminal's number, because that is where its user works.
- **The user's choice.** Each agent has the same card under Settings › General › Usage: a switch, off by default, then an account and its windows. Accounts are matched by ID, never by name or email. Herdly picks one only when there is none yet.
- **Two switches.** An agent appears under Usage only while it is on under Settings › Agents, and has a ring only while both are on.
- **Unknown, not wrong.** If the chosen account can't be confirmed or read, the ring is a dash and Settings says why.
- **Logins stay the user's.** Herdly never changes a login the user made. A sign-in from Settings is the agent's own, approved by the user in their browser, and kept in a folder of Herdly's; only those does Herdly have the agent renew or sign out. It reads Claude Code's access token; it never reads Codex's or Claude Desktop's.

## Alternatives weighed

- **Label the newest reading with its account.** Status lines and rollouts don't carry one.
- **Read Codex's `auth.json`.** It would put another app's credentials in Herdly's hands when Codex answers the same question itself.
- **Read Claude Desktop's own login.** It is encrypted for that app alone.
- **Let the user pick a signed-in folder.** Built first and rejected by the user: it needs a terminal and knowing that each folder has a login.
- **Switch accounts inside one folder.** Both agents keep one login per folder, so it would sign the user out.

## Consequences

- Usage needs a working login. People who relied on the status line or rollouts see no ring until they turn it on.
- Running `codex app-server` every few minutes depends on a protocol Codex marks experimental.
- The Claude status line bridge ([ADR 0027](0027-turn-on-claude-usage-for-set-up-folders-without-a-click.md)) now serves only diagnostics. Whether to retire it is open.
