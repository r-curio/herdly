# Codex usage limits

Codex's ring on the strip shows how much of the chosen Codex account's limits is used: the outer ring is the weekly window, the inner ring the five-hour one, and the open panel prints the numbers beside it ("36/58%", or "58%" with the week alone).

## Switch, account, limits

Settings › General › Usage has a card for Codex while Codex is on under Settings › Agents, with the same controls and rules as [Claude's](claude-usage.md#the-ring-switch-account-limits): a switch that is off by default, then Account and Limits while it is on. The ring needs both switches, so a Codex that isn't set up never leaves a dash on the notch. If the chosen account can't be confirmed or read, the ring is an empty track and a dash, never another account's number (`AgentUsageLimits`).

Codex keeps one login per `CODEX_HOME`, shared by its app and command line. The menu lists the account `~/.codex` is signed in to and those signed in to from here.

## Signing in

Sign In and Add Account… ask Codex's app server for `account/login/start` in a new folder under `~/Library/Application Support/Herdly/usage-accounts/codex`, readable only by the user, where Codex keeps that login. `~/.codex` is untouched. Herdly opens the page Codex gives, only if it is on an OpenAI host, and waits for `account/login/completed`. The page returns to this Mac from any browser, so Copy Link needs no code. Sign Out and Uninstall send `account/logout` and delete the folder. The other rules are [Claude's](claude-usage.md#signing-in).

## Asking Codex

Herdly never reads the Codex login. For each folder it runs `codex app-server -c features.plugins=false` with `CODEX_HOME` set to that folder, sends `account/read` and `account/rateLimits/read`, closes its input and lets it exit (`CodexAccountUsageClient`): every 5 minutes, or every 10 while the chosen account has no reading. Codex may refresh its own login and writes its usual state files in that folder.

- Plugins are off because starting them begins a marketplace download that closing leaves half-finished in `.tmp/.staging`. With them off, an isolated run answered in about 0.15 seconds and left no staging files.
- Codex is started only in a folder that already holds `auth.json`, `config.toml` or `installation_id`; any other folder reads signed out and is left untouched.
- The program is the `codex` on the usual paths, or the one inside the Codex desktop app.

The account ID joins `userId` from `account/read` and `accountId` from `account/rateLimits/read`: one person can use two workspaces, and two people one workspace. Codex marks both as optional; without either, the limits can't be tied to an account and read unavailable. The menu shows the email, and the workspace's name when there is one. An API key login has no plan limits to show.

Only the plan's own limit counts: `rateLimitsByLimitId.codex`, or `rateLimits` when its `limitId` is `codex` or absent. Codex also reports per-model limits, whose windows are not the plan's. The weekly window is whichever of `primary` and `secondary` spans 10080 minutes and the five-hour window whichever spans 300. Some plans report no five-hour window; the 5-hour box is then disabled and no inner ring is drawn.

`CodexUsageReading.current` drops each window once its reset has passed, so the strip shows a dash instead of last week's number. The percent is Codex's figure, rounded and clamped to 0 to 100. Herdly never estimates usage itself.

Before 2026-12-10 the ring came from `token_count` events in the session rollouts. Those name no account, so they are no longer read for usage.

## On the strip

The ring is 18 points square: a dark-well track filled clockwise in Codex blue (D35; see [DESIGN.md](../DESIGN.md)). The strip's accessibility label speaks "Codex five-hour limit 40% used, Codex weekly limit 8% used", "Codex weekly limit 8% used", or "Codex weekly limit unknown" (`UsageStripReadout.spokenLabels`), and only the windows chosen. The wing right of the housing is 60 points collapsed, or 64 or more when a dash sits beside another ring; open it is sized to the rings' numbers (`UsageStripReadouts.wingWidth(_:expanded:)`). Preview runs seed 37% weekly and 40% five-hour.

## Verification

Automated: `CodexUsageTests.swift` covers both replies in either order, account identity, the plan's limit against a model's, weekly-only plans, missing IDs, API key and signed-out logins, the sign-in messages (`UsageSignInTests.swift`), and the client against a stand-in `codex` that answers, exits early, or never answers. `AgentUsageLimitsTests.swift` covers the switches and the account choice.

Live: on 2026-12-10 the bundled CLI 0.171.0-alpha.13.2 was asked in an empty, isolated `CODEX_HOME`; it answered both requests as signed out. Starting and cancelling a sign-in there worked too. A finished sign-in and a signed-in account's reading have not been seen live: the shapes above come from that version's generated schema.
