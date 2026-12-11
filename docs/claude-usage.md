# Claude usage

Claude's ring on the strip comes from the user's own Claude login and nothing else, because a login says
which account its limits belong to ([ADR 0029](adr/0029-read-usage-limits-only-from-a-signed-in-account.md)).
The status line bridge below is still installed, but its readings appear only in ⋯ Show Diagnostics….

## The ring: switch, account, limits

Settings › General › Usage has a card for Claude Code while any Claude folder is on under Settings ›
Agents. The card is one switch, off by default; turning it on shows Account and Limits and puts the ring
on the notch. The ring needs both switches. Off, in either place, reads no login, forgets the tokens and
readings, and keeps the choices. Someone who had turned on "Read usage with my Claude login"
(`claudeAccountUsage`), which this replaced, starts on.

- **Accounts.** The menu lists accounts by name and where they are used, never by folder: the one Claude
  Desktop uses, those the Claude folders on under Agents are signed in to ("Terminal"), and those signed in
  to from here. Add Account… signs in to another.
- **Claude Desktop's account.** Claude Desktop keeps its login to itself and Herdly never reads it. Its Code
  sessions are stored in folders named by account and organization, so the most recently changed session of
  the last 30 days says which account it uses (`ClaudeDesktopAccount`). The name comes from
  `~/.claude.json` when its IDs match, else it reads "Claude Desktop account" until signed in.
- **Keychain item.** The default folder's is `Claude Code-credentials`. Any other folder adds `-` and the
  first 8 hex digits of the SHA-256 of its path, as Claude Code 2.1.333 does for `CLAUDE_CONFIG_DIR`. A
  folder whose `CLAUDE_CONFIG_DIR` was spelled differently (a trailing slash, a symlink) reads signed out.
- **Matching.** `https://api.anthropic.com/api/oauth/profile` names the token's account, asked once per
  token. The ID joins `account.uuid` and `organization.uuid`, since limits belong to a person within an
  organization; the menu shows the organization's name, with the email when two names match.
- **Choice.** Turning usage on takes Claude Desktop's account, else the default folder's. After that only the
  user changes it. If that account can't be confirmed or read, the ring is an empty track and a dash, and a
  line under Account says why; another account's number is never shown (`AgentUsageLimits`).

## Signing in

Sign In appears under Account only when nothing Herdly can read is signed in to the chosen account. It runs
Claude Code's own `claude auth login --claudeai` in a new folder under
`~/Library/Application Support/Herdly/usage-accounts/claude`, readable only by the user, so the user's
terminal and Claude Desktop sign-ins never change (`UsageSignInService`, `UsageSignInProcess`).

- Claude Code opens the browser, and the page returns to this Mac by itself. Copy Link is for another
  browser or profile; that page ends in a code to paste into the card. The code goes straight to Claude Code.
- Herdly uses the Claude Code the user installed, else the copy Claude Desktop installs for its Code tab, and
  that one only with Anthropic's signature intact (`ClaudeDesktopCLI`). The same copy counts as Claude Code
  being installed under Agents, so someone with only Claude Desktop can turn it on.
- Approving another account than the chosen one keeps nothing and says so. Add Account… takes any.
- A sign-in waits 15 minutes. Cancelling it, turning usage off or quitting stops it.
- Claude Code's access lasts about 8 hours, and nothing else uses these sign-ins. When one has run out, Herdly
  runs Claude Code's `/usage` report in that folder, which asks no model and uses none of the plan, for Claude
  Code to renew it, then reads the login again. If it wasn't renewed the card asks to sign in again.
- Sign Out, in the Account menu, and Uninstall run `claude auth logout`, delete the Keychain item and then the
  folder. A newer sign-in to the same account replaces the older one the same way.

## Reading

While on, Herdly sends each login's access token, in the `Authorization` header only, to that address and
to `https://api.anthropic.com/api/oauth/usage`, with `anthropic-beta: oauth-2025-04-20`: every 5 minutes,
or every 10 while the chosen account has no reading (`ClaudeAccountUsageClient`, `AgentUsageModel`).

Herdly reads the login by running `/usr/bin/security find-generic-password -s "<item>" -w`, not with a direct Keychain call. Claude Code saves its login with that tool and rewrites the item
every time it refreshes its token; the rewritten item's access list trusts `/usr/bin/security` and
nothing else. A direct read therefore asked for the login keychain password after each refresh (and
after each ad-hoc-signed rebuild), even after "Always Allow". Through the tool the read is silent,
which was checked on 2026-11-30 with the item's access list showing `/usr/bin/security`. This relies on
how Claude Code saves its login and may change.

The access token is kept in memory, never the refresh token, and the Keychain is read again only when
there is none, it has expired, or Claude answers 401/403 (then Herdly reads once more and retries only if
the saved token changed). If the read is refused, cancelled, fails, or takes more than 2 minutes (left for
a prompt the user hasn't answered), the card says so with a Try Again button and that folder is not polled
again: no background poll repeats a Keychain prompt. Try Again, or turning the switch off and on, reads again.

Anthropic documents neither address, and their shapes are taken from what they return and from what Claude
Code reads. They may change or stop answering. Herdly never refreshes a token itself, since that would rotate
the login Claude Code depends on: the user's own expired login reads unavailable until they use Claude Code. A
missing login, a 401/403, any other status, an unreadable reply, or a network failure reads unavailable
with the reason on the card, and keeps nothing from an earlier success. No token or reading is stored on
disk by Herdly; the switch, and the ID, name, email and folder of the chosen account and of each sign-in, are
(`usageLimits.claude`).
Preview, smoke and probe launches never read the Keychain.

Automated coverage is in `ClaudeAccountUsageTests.swift`, `AgentUsageLimitsTests.swift` and
`UsageSignInTests.swift`. The requests are
checked only by the opt-in `HERDLY_LIVE_USAGE=1 swift test --filter liveClaudeAccount`, which reads this
Mac's default login. On 2026-12-10 it returned an account named by its organization and a weekly window. On
the same day a sign-in in a separate folder, made in a terminal with Claude Desktop's copy (2.1.335), read the
same weekly number as Claude Desktop; without a terminal the same command gave its link and read a code from a
pipe. A sign-in started
from the card then finished, chose Claude Desktop's account and drew its ring, and left the terminal's login as it
was. On 2026-12-11 Claude Code 2.1.333's `/usage` report renewed a run-out login in a test folder for another
8 hours, at no cost and with no model call; the sign-in's own end date did not move, so it still needs signing in
again about monthly. The installed app (0.1.0+657) then renewed its own sign-in about 12 minutes after the access
ran out. What the ring showed during that gap was not observed.

## The status line bridge

The bridge is a per configuration root status line integration, on for every root Herdly configures
(#481, Paper "Agents tab like Terminals", A4). Earlier versions made it an opt-in; that choice is
ignored. A root Herdly set up with it off gets the bridge on its own at the next setup check, with no
Configure click: only while the root has Herdly's install record and a connected or restart-awaiting
setup, the status line is still the one Herdly recorded, `settings.json` is unchanged since the
check read it, and an existing command passes the compatibility probe. It changes only `statusLine`,
backs up the settings as Configure does, writes atomically, and keeps the original status line in
the install record, so Undo Setup restores it byte for byte. Otherwise nothing is written and usage
reads unavailable (`ClaudeSetupInstaller.upgradeUsage`). A write that fails is rolled back and the
folder's row says usage couldn't be added; if the rollback fails too, the row reads Needs attention
with the reason, since the settings may be half-written. That failure is recorded in Herdly's own
state for the root (`usage-rollback-incomplete` beside its install record, never in the Claude folder),
so it survives later checks and Review Again, and no further automatic upgrade runs for that root until
Configure or Undo Setup succeeds there, which clears it. Configure, Undo Setup, the helper refresh
and this upgrade take turns on one queue (`ClaudeSetupWrites`), so a switch flipped mid-upgrade
waits for it, and each re-reads the folder's files when its turn comes.
Herdly does not merge roots, estimate usage, or substitute gateway spend limits for subscription
usage. The bridge does not read credentials.

## Bridge behavior

When Herdly configures a root, it previews the selected root's existing `statusLine` command and runs a bounded
compatibility probe before composing it. The probe exercises normal completion and cancellation. A
command that does not exit within the probe bound, including one that leaves a descendant alive, is
left unchanged. An incompatible, malformed, or policy-shadowed status line leaves the core Claude
hooks connected and reports Claude usage as unavailable.

The packaged `HerdlyHook` streams Claude's status-line stdin through the existing shell command and
keeps only a bounded prefix for the optional sanitized record. Oversized input is forwarded intact
but produces no usage record; capture-store and pipe-closure errors leave the existing command to
finish and preserve its output and exit status. The bridge preserves stdin bytes, stdout, stderr,
working directory, environment, arguments, and exit status for a normal command. It stores one
atomic `herdly-latest.json` snapshot per selected root, and lookup reads only that fixed owned path.
Repair and undo validate that path's filename, regular-file identity, and Herdly source marker before
removing it, leaving unrelated files untouched. They compare the exact Herdly-owned status-line value
and report a conflict before changing a later user edit.

## Reading contract

Each record is qualified by the selected configuration root and a canonical Claude session UUID.
Records with a missing or noncanonical session ID are unavailable. Herdly shows the five-hour and
seven-day subscription windows independently when each object is finite, in the range 0–100, and
its reset is still in the future on Herdly's clock. A missing, malformed, expired, or unproved window
is unavailable. A newer malformed record does not resurrect an older reading. The `spend_limit`
object is ignored.

The ring draws the chosen account's current five-hour and seven-day windows as one orange ring (inner ring five-hour, outer ring seven-day) ahead of Codex's blue ring, and the open panel prints the numbers beside it ("61/18%"). Limits on the card picks the five-hour window, the weekly window, both or neither (`UsageWindows`, #488); when the reading reports no five-hour window the 5-hour box is disabled and unchecked, and the saved choice is kept.

The expanded notch does not list Claude usage beyond the ring's numbers. In Settings ›
Agents, a folder says nothing about a missing bridge, only about a failed write to its settings, and
⋯ Show Diagnostics… prints a "Usage limits:" line with the current reading or why there is none
(`AgentDiagnostics`); a window that is simply not reported is not a problem. Readings are
not proof that Claude made a fresh server request. A root with no accepted record remains unavailable;
Herdly does not claim live delivery for roots that have not supplied a valid session record.

## Verification boundary

Automated coverage is in `Tests/HerdlyCoreTests/ClaudeUsageTests.swift`. It covers independent window
decoding and expiry, missing windows, spend-limit exclusion, malformed newest records, separate roots,
required session identity, oversized records, repeated-refresh retention, unrelated over-cap siblings,
forged owned filenames, undo after many refreshes, status-line quoting, slow-command rejection,
reversible setup, and status-line conflict handling. Packaged helper checks also cover exact large
stdin forwarding, a command that exits without reading stdin, output preservation, and exit status.

These automated checks run only against temporary configuration and support directories, with
expiry judged on a supplied clock. A packaged helper check also proved termination of a spawned
descendant when the bridge received cancellation, and exit status 7 passed through unchanged.

An earlier compatibility and status-line coexistence proof, at commit `9b4f835`, was a disposable
prototype against one first-party Max root; it did not read or change the real Claude settings,
credentials or transcripts. Live delivery through this product bridge has not been verified on a
shipped artifact: no consenting live root has been run through the packaged bridge, so these checks
do not claim live Claude delivery or live usage windows, and unproved roots and windows remain
unavailable. This check is optional; no live proof is claimed here.
