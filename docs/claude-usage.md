# Claude usage

Claude usage is a per configuration root status line integration, on for every root Herdly configures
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
usage. Apart from the opt-in below, it does not read credentials.

## Reading with the Claude login (Claude Desktop)

Claude Desktop's Code tab runs no status line, so a user who works only there gets no reading from the
bridge. Settings › General › Usage has an opt-in under the Claude Code row, "Read usage with my Claude
login", off by default (UserDefaults `claudeAccountUsage`). While it is on, Herdly reads the login
Claude Code saved in the macOS Keychain (generic password, service `Claude Code-credentials`) and sends
its access token, in the `Authorization` header only, to `https://api.anthropic.com/api/oauth/usage`
with `anthropic-beta: oauth-2025-04-20`. It asks every 5 minutes, or every 10 after a failure
(`ClaudeAccountUsage`, `Companion+ClaudeAccountUsage.swift`).

Herdly reads the login by running `/usr/bin/security find-generic-password -s "Claude Code-credentials"
-w`, not with a direct Keychain call. Claude Code saves its login with that tool and rewrites the item
every time it refreshes its token; the rewritten item's access list trusts `/usr/bin/security` and
nothing else. A direct read therefore asked for the login keychain password after each refresh (and
after each ad-hoc-signed rebuild), even after "Always Allow". Through the tool the read is silent,
which was checked on 2026-11-30 with the item's access list showing `/usr/bin/security`. This relies on
how Claude Code saves its login and may change.

The access token is kept in the poll task's memory, never the refresh token, and the Keychain is read
again only when there is none, it has expired, or Claude answers 401/403 (then Herdly reads once more
and retries only if the saved token changed). If the read is refused, cancelled, fails, or takes more
than 2 minutes (left for a prompt the user hasn't answered), the row says so with a Try Again button and
polling stops: no background poll repeats a Keychain prompt. Try Again, or turning the switch off and
on, reads again.

This endpoint is the one Claude's own usage page uses; Anthropic does not document it, and its shape
(`five_hour` and `seven_day`, each `utilization` 0–100 and an ISO 8601 `resets_at`) is taken from what
it returns. It may change or stop answering. Herdly never refreshes the token, since that would rotate
the login Claude Code depends on: an expired token reads unavailable until Claude Code refreshes it.
A missing login, a 401/403, any other status, an unreadable reply, or a
network failure reads unavailable with the reason on the row, and keeps nothing from an earlier
success. Nothing is stored on disk; turning it off clears the reading at once. Preview, smoke and probe
launches never read the Keychain.

The account reading joins the folders' status-line readings under the scope `claude-account`, and
`ClaudeUsageReading.newest` picks the most recently observed current one, so a fresher terminal
reading still wins. Automated coverage is in `Tests/HerdlyCoreTests/ClaudeAccountUsageTests.swift`;
the request itself has no automated check.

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

The strip draws the current five-hour and seven-day windows as one orange ring (inner ring five-hour, outer ring seven-day) ahead of Codex's blue ring; a window that is not current draws no ring, and the open panel prints the numbers beside it ("61/18%"). With several roots it shows only the newest still-current reading (`ClaudeUsageReading.newest`; equal observation times go to the lexicographically smallest root path); a root whose windows have all reset never hides an older current one. Since #488, Settings › General › Usage has a 5-hour and a Weekly checkbox per agent, so Claude's ring shows the five-hour window, the weekly window, both or neither (`UsageWindows`); when the reading reports no five-hour window the 5-hour box is disabled and unchecked, and the saved choice is kept.

The expanded notch does not list Claude usage beyond the ring's numbers. In Settings › Agents, a folder whose
setup cannot read usage shows a "Usage limits" problem line with the reason (`AgentUsage.problem`), and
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
