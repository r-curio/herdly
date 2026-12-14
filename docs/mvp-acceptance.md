# MVP acceptance — issue #13

Status: **packaging complete, including a notarized build; live acceptance pass not yet run.** This page separates what has been proven by automated checks, what has been proven by earlier human walkthroughs on unpackaged builds, and what the operator still has to run against the packaged app before the MVP can be called verified. Nothing below is checked off on the strength of source inspection.

Install, permissions, supported versions and removal are in [install.md](install.md).

Launch-at-login installed checks are in [section 3g](#3g-launch-at-login) because they require changing the test account's Login Items state and signing out and back in.

## 1. Automated evidence (agent-run, 2026-09-14)

Recorded from a clean `main` checkout at the commit named in the manifest `scripts/package-app.sh` wrote (record not kept in the repo).

| Check | Result |
| --- | --- |
| `swift test` | 138 tests pass (host: macOS 26.5, Xcode 26.6, Swift 6.3.3). |
| `sh scripts/package-app.sh` (no identity) | Builds, lints `Info.plist`, `HerdlyHook --self-test` passes, ad-hoc signature verifies with `codesign --verify --deep --strict`, artifact `Herdly-0.1.0+<build>-unsigned-dev.zip` written with `.sha256` and manifest. |
| Issue #88 candidate package (clean source commit `63ce63e`) | `Herdly-0.1.0+400-unsigned-dev.zip`, SHA-256 `adf8ae1e4895d6fa7470afa7b9c0d4af5c54adfb5b703fa62a91bda861752f43`; full `swift test` (670 tests), packaged smoke, helper self-test, checksum, and signature verification passed. Full record not kept in the repo. |
| Round trip of the artifact | Zip extracted to a scratch directory; `shasum -a 256 -c` OK; extracted bundle's signature verifies; extracted helper self-test passes. |
| Identity signing path | Run once with an `Apple Development: … (<team id>)` identity. Signs with hardened runtime and the Apple Events entitlement and labels the result `dev-signed`. This is not a Developer ID identity, so Gatekeeper still rejects it and it is not a release artifact. |
| Notarization (2026-12-07) | `Herdly-0.1.0+643-notarized.zip`, SHA-256 `cf71fe41d661f2056eb85644bb3f2df0d7e80be66194e2e20a1ef4230e766be4`, signed with a Developer ID Application identity, accepted by notarytool and stapled. On the extracted bundle, `stapler validate` passes and `spctl -a -vv` reports `accepted`, `source=Notarized Developer ID`. Built from commit `b4d2bb6` with uncommitted changes, so it is not reproducible from a commit, and it carries the bundle identifier `dev.rcurio.herdly.prototype`. It is not a release candidate. |
| CI (`.github/workflows/macos.yml`, optional) | Not required for acceptance; local checks above are the gate. Runs test, package, `Herdly --smoke-test` on the packaged app, prints the checksum, uploads the zip, checksum and manifest as the `Herdly-unsigned-dev` artifact on a clean `macos-15` runner. First run on the packaging PR: [run 34806216904](https://github.com/r-curio/herdly/actions/runs/34806216904), all steps green on macOS 15.7.9, artifact `Herdly-0.1.0+94-unsigned-dev.zip` (built from the PR merge commit `1ed3034`), SHA-256 `a8e34afaec89f9524e22ade02678aaef847eff1b3f59c52166d45306c636e6d0`. |

Existing automated coverage that the packaged binary carries unchanged: desktop lifecycle replay, attention queue ordering, approval receipt binding and resolution, restart recovery from snapshot and hook records, notch placement geometry, user-input requests, thread names, desktop read state, and setup plan/undo (`Tests/HerdlyCoreTests`).

Isolated app-level labs recorded on earlier builds (raw JSON records not kept in the repo; summaries are in the linked integration docs): restart recovery (`restart_lab.py`, runs A–E), notch placement probe, CLI approval runtime and resolution, desktop turn start/complete replay, and a real desktop `request_user_input` recording.

## 2. Human evidence already on file (unpackaged builds)

These were reported by the user against `output/Herdly.app` builds of earlier tickets, not against the zip above. They establish that the behaviours exist; the packaged-app pass in section 3 re-runs each of them once.

- Desktop foreground withheld the completion popup and sound, other apps restored them, repeated switching did not replay sound, and dismissal survived restart (user-confirmed foreground walkthrough; record not kept). That walkthrough predates the agreed rule that the notch stays visible in every app ([product.md](product.md#agreed-visibility-behavior)).
- `codex://threads/<id>` returns to the exact desktop task from another app; a nonexistent id does nothing (manual desktop test; record not kept).
- CLI session in an unsplit Ghostty tab: automatic session-id title, completion appears in Herdly, exact tab/window navigation, direct-return acknowledgment ([cli-notch-integration.md](cli-notch-integration.md), "Final clean-run acceptance").
- Direct CLI approval: allow once, deny, 30-second handoff with the native prompt returning, and reconciliation of an answer given in Codex ([approval-reconciliation.md](approval-reconciliation.md), live evidence on CLI 0.145.0).

## 3. Operator pass against the packaged app

Run this on the packaged artifact after checking its checksum, and note its manifest's commit. Use a disposable Codex task and a disposable CLI session; the agent must not drive the Codex UI, so every line is the operator's report. Record each line as **pass**, **fail**, or **uncertain** with the date, and attach the manifest's `sha256`. Leave a line blank rather than inferring it. Lines marked *deferred* are known MVP exclusions and are listed so they are not silently assumed.

### 3a. Install and connect

| # | Step | Expected | Result |
| --- | --- | --- | --- |
| I1 | Download `Herdly-<version>.dmg` and `Herdly-<version>.sha256` from the release (or the draft), run `shasum -a 256 -c --ignore-missing Herdly-<version>.sha256`, open the image and drag Herdly to Applications, open it. | A `notarized` build opens without a Gatekeeper warning (an `unsigned-dev` build is refused once and needs Open Anyway) and launches as a menu-bar app that opens its onboarding window on a first launch with no setup. | |
| I1b | On a Mac or account without Herdly, after the release is published: `brew tap r-curio/tap && brew trust --cask r-curio/tap/herdly && brew install --cask herdly`, then open Herdly. | Homebrew verifies the checksum and installs `/Applications/Herdly.app`; it opens as in I1. `brew info --cask herdly` shows the version and the Uninstall caveat. | |
| I2 | Before Configure Codex, copy `~/.codex/config.toml` and `~/.codex/hooks.json` aside. In **Settings → Agents**, choose the Codex row's **⋯ → Show Setup Changes…**. | Preview lists the versions from the requirements table as supported and shows every line it would add. | |
| I3 | Turn on the Codex row's switch (runs Configure Codex). Diff both files against the copies. | Only the lines listed under "Connect Codex" in install.md were added; approval and sandbox settings unchanged. Helper present at `~/Library/Application Support/Herdly/HerdlyHook`. | |
| I4 | Start a new `codex` session in Ghostty and answer Codex's trust prompt. | Herdly shows connected; the session's row appears with a session-id title. | |
| I5 | Move `Herdly.app` to a different folder while connected, relaunch. | Still connected; no repair required (helper placement does not depend on the bundle). | |

### 3b. Desktop workflow

| # | Step | Expected | Result |
| --- | --- | --- | --- |
| D1 | With Codex desktop foreground, run a short turn in the disposable task. | The notch stays visible; the completion card does not pop open and no sound plays. | |
| D2 | Switch to another app. | The completion card opens for three seconds with the sound, then collapses to the strip with a **1** badge. | |
| D3 | Return to Codex, leave again, twice. | The notch stays visible throughout; no popup while Codex is in front; the item stays queued; sound does not replay. | |
| D4 | Hover the strip, click **Open Session**. | Codex comes forward on that task; the item stays queued (not acknowledged). | |
| D5 | Read the result in Codex, wait a few seconds, leave. | The item clears from Codex's own unread flag (always on since #492; there is no switch). If Codex's state file is missing or unreadable, the item stays until Dismiss. | |
| D6 | **Dismiss** an item; quit and relaunch Herdly. | Stays cleared. A new turn in the same task still notifies. | |
| D7 | *Deferred:* viewing thread B while A completes. | The notch stays visible in either case; exact desktop task focus is not claimed. | n/a |
| D8 | Trigger an approval in the desktop task. | Codex's native prompt appears; Herdly shows the request with only Open in Codex, never Approve/Deny (desktop approvals stay native). | |
| D9 | Have Codex ask a question (`request_user_input`) and leave the app. | "Codex needs an answer" card with the first question and numbered options; answer it in Codex and the item clears. | |

### 3c. Ghostty CLI workflow

| # | Step | Expected | Result |
| --- | --- | --- | --- |
| G1 | Turn on the **Ghostty** switch in Settings › Terminals; macOS asks for Automation access to Ghostty; allow. | Herdly reports the permission verified after the first navigation. | |
| G2 | Two unsplit tabs in the same project, one `codex` session each. Complete a turn in tab A while tab B is focused. | A's completion presents; B stays unaffected. | |
| G3 | **Open Session** on A's item. | Exactly tab A in its window is selected; the item is acknowledged by the verified Open (ADR 0016). | |
| G4 | Split a tab and run a session in one pane. | **Open Session** raises Ghostty without selecting a tab or pane (ADR 0015); nothing is acknowledged. | |
| G5 | Trigger a permission request in the CLI session and leave the tab. | Card with command, project and reason (when given), Approve, Deny, Open, and a 30-second countdown that stands still while the pointer is on the notch and hands back no later than 2 minutes after receipt (ADR 0020). | |
| G6 | Approve. | Codex runs that one command; the next request asks again. | |
| G7 | Deny. | Codex reports the denial; nothing runs. | |
| G8 | Let one expire. | At 30 s the row becomes Continue in Codex with only Open in Codex; Codex's native prompt is showing; nothing was approved. | |
| G9 | Answer an expired one in Codex. | The row clears on Codex's recorded answer, not before. | |
| G10 | While a request is pending in the notch, force-quit Herdly (`kill -9`). | Codex's native prompt appears within the helper's deadline; nothing approved. Relaunch: the request shows handed back with no buttons. | |

### 3d. Terminal host acceptance

Map [#197](https://github.com/r-curio/herdly/issues/197) adds iTerm2, Terminal.app, WezTerm, tmux and Zellij. These lines gate each host, not the MVP. Each host ships only after this table passes for it on a packaged build, recorded in `docs/evidence/<host>-acceptance.md` with the host's version, the artifact's `sha256` and its commit. The agent drives the run; the operator approves macOS permission prompts and confirms each Open and acknowledgment line by looking. tmux and Zellij run the table once inside each of iTerm2, Terminal.app and WezTerm. Rules: ADRs [0013](adr/0013-bind-cli-sessions-to-terminal-tabs-by-tty.md)–[0017](adr/0017-type-question-digits-and-replies-into-one-bound-pane.md) and [terminal host presentation](product.md#agreed-terminal-host-presentation).

| # | Step | Expected | Result |
| --- | --- | --- | --- |
| H1 | Turn the host's switch on in Settings › Terminals. | iTerm2 and Terminal.app ask for Automation access; the card's badge reads ready with no problem lines (it reads Not in use until a session has been seen there; [product.md's card rules](product.md#settings) govern). | |
| H2 | One Codex and one Claude session, each in its own unsplit tab or single-pane window, plus a decoy tab showing the Codex session's title without running `codex`. Put the decoy in a terminal tab, even for Zellij: a Zellij pane lists no tty to read, so a decoy in another Zellij pane still blocks the binding ([ADR 0013](adr/0013-bind-cli-sessions-to-terminal-tabs-by-tty.md)'s 2026-10-13 amendment). | Both sessions bind to their own tabs; the decoy binds nothing, and Open, visits and typed input for the Codex session ignore it. | |
| H3 | From another app, with a different tab showing, complete a turn in each session and press Open. | The exact tab (and pane) shows in front; the completion is acknowledged only after Herdly verifies it. | |
| H4 | With a completion queued, switch to its session's tab by hand, even briefly; then let a completion arrive while its tab is already in front. | The switch acknowledges the completions that arrived before it, however short, once a scan sees the tab in front after one that did not (ADR 0016's manual visit). A completion that arrives while its tab is in front clears after five seconds in front (dwell). Corrected 2026-10-13 (#243): the earlier "the short visit acknowledges nothing; the long one acknowledges" contradicted ADR 0016 and is superseded. | |
| H5 | Split the tab, or for a multiplexer add a second pane or attach a second client, then press Open. | The app is raised without selecting a tab or pane; nothing is acknowledged; typed input shows "Herdly can't reach this session's tab. Reply in the session." | |
| H6 | Make the host unreadable (deny Automation, or move the multiplexer's socket), then look at the card and Settings. | Card: "Herdly can't read <app>. Check Settings › Terminals."; Settings shows the matching problem line. Clarified 2026-10-13 (#243): for iTerm2, Terminal.app and Ghostty the line depends on what finds an Automation denial. A permission check (at Herdly's start, when the switch is turned on, or when the app launches) turns the switch back off ([product.md's Permission rule](product.md#settings)), so the card shows the switched-off line (Codex: "Herdly can't tell which terminal this session is in.", as in H8) and Settings shows the Permission badge Not allowed with Open Settings… and the denial's problem line (Terminal.app shows no problem line while its switch is off: its Off rule governs, decided 2026-10-14, #244). A denial met by a scan or an Open while the switch is on reads the app as unreadable and shows "Herdly can't read <app>. Check Settings › Terminals.", as do a scripting error and, for a multiplexer, a missing or untrusted socket. | |
| H7 | Quit the host app; then relaunch it and close a session's tab. | "<app> isn't running."; then "This session has ended." Herdly never launches the app. | |
| H8 | Turn the host's switch off with both sessions running, then press Open on each. | Claude: the app is raised silently and its card offers to turn the host back on. Codex: "Herdly can't tell which terminal this session is in." | |
| H9 | Typed input where ADR 0017 allows it: a Codex question option, then a reply to Codex and to Claude. | Each lands only in the bound pane and commits (Codex submits after a separate return); where ADR 0017 refuses input, the card shows its agreed line instead. | |

Host-specific lines, added to the same evidence file:

- **iTerm2:** no typed input at all (H9 shows "Herdly can't type into iTerm2. Reply in the session."). With iTerm2's own Claude Code integration turned on, Herdly's Claude hooks and binding still work and iTerm2's hook still runs. Build state (#238): Open, visits, the Automation flow and the card are built. Accepted 2026-10-13 (#243, [evidence](evidence/iterm2-acceptance.md)); the card is shown in Settings › Terminals from that change on. The run itself used builds with the card hidden, so H1 turned the switch on through its stored preference, not from Settings, and H6's Settings half was not run. H9's line replaces Codex question keys and the reply field's reason while an iTerm2 tab shows the session's title and the daemon does not hold it.
- **Terminal.app:** replies only; a Codex question shows "Answer this in Codex." Accepted 2026-10-14 (#244, [evidence](evidence/terminal-app-acceptance.md)); the card is shown in Settings › Terminals from that change on. H5, decided 2026-10-14: Terminal's split view and tab groups are invisible to its scripting (a split shows one session twice), so Open reaching the exact session, not a fallback, is Terminal.app's expected result. A Codex question the daemon holds keeps its answer buttons (ADR 0010's precedence); "Answer this in Codex." applies only while the daemon does not hold it.
- **WezTerm:** a session's tab in a window that isn't in front gets the fallback (H5's result), never a window switch. H6's unreadable case includes a socket in `~/.local/share/wezterm` that isn't owner-only. Accepted 2026-10-15 (#245, [evidence](evidence/wezterm-acceptance.md)), agent-run with no operator watching; the card is shown in Settings › Terminals and WezTerm's digit gate (`WezTermInput.questionDigitsProvenLive`) is on from that change, after a lone `send-text` digit committed a Codex answer. Herdly's own digit route was not reached: a Codex question exists only in a daemon-run session, and the daemon answers it first (ADR 0010). H7's closed tab read "can't tell which terminal" rather than "This session has ended." because no `SessionEnd` arrived ([#285](https://github.com/r-curio/herdly/issues/285), since closed), and daemon-run sessions' completions did not queue ([#284](https://github.com/r-curio/herdly/issues/284), since closed).
- **tmux:** a session on a socket other than the default is unreachable, with the card's socket line. Accepted 2026-10-25 (#246, [evidence](evidence/tmux-acceptance.md)) inside WezTerm, iTerm2 and Terminal.app, agent-run with no operator watching; the card is shown in Settings › Terminals and tmux's digit gate (`TmuxInput.questionDigitsProvenLive`) is on from that change, after a lone `send-keys` digit committed a Codex answer. Herdly's own digit route was not reached, as in WezTerm's run (ADR 0010). tmux types replies into the exact pane, so H5's second client still lets a reply land. Deviations accepted by the operator on 2026-10-25: with the host app quit or the client detached (H7), and for Claude with the host switch off (H8), rows read "Herdly can't tell which terminal this session is in.", because no client or no host ancestry is left; in iTerm2, H5 reads unreachable rather than raising iTerm2, because its reparented server hides it from ADR 0015's walk; a closed tmux pane without `SessionEnd` does not read "This session has ended." ([#285](https://github.com/r-curio/herdly/issues/285), since closed). iTerm2 was not quit for H7 (detaching stood in).
- **Zellij:** a second `zellij` client process, or a version older than 0.44.1, shows its problem line. Accepted 2026-10-25 (#247, [evidence](evidence/zellij-acceptance.md)) inside WezTerm, iTerm2 and Terminal.app, agent-run with no operator watching; the card is shown in Settings › Terminals and Zellij's digit gate (`ZellijInput.questionDigitsProvenLive`) is on from that change, after a lone `write-chars` digit committed a Codex answer and Herdly's own digit route recorded the option picked on the card. Open needs the host tab titled `<session> | `, which Zellij sets only after a focused pane prints a title, so an Open after an attach falls back (raises the host app) until then. A Zellij client that has not typed since it attached does not move on `focus-pane-id`. Deviations accepted by the operator on 2026-10-25: with the host app quit (H7) rows read "Herdly can't tell which terminal this session is in."; with the host switch off (H8) Open can move Zellij's focus without showing the pane; a closed Zellij pane without `SessionEnd` does not read "This session has ended." ([#285](https://github.com/r-curio/herdly/issues/285), since closed). iTerm2 was not quit for H7.
- **Once, across hosts:** the same Codex title in tabs of two different apps raises the app whose tab printed last, and is unavailable when both printed within the same second (ADR 0015 amendment).

### 3e. Sound, mute, restart, displays

| # | Step | Expected | Result |
| --- | --- | --- | --- |
| S1 | **Mute sound** in the menu, complete a turn while away. | Card opens silently; unmute and the next one sounds once. | |
| S2 | Quit Herdly, complete a turn while it is quit, relaunch, leave Codex. | The completion returns silently with "Queued before Herdly last started. You may already have seen this result; Herdly cannot verify it.", and offers **Open Session** and Dismiss. | |
| S3 | Kill Herdly with `kill -9` after a completion queued, relaunch. | Same item returns silently; dismissals made before the kill are kept. | |
| M1–M12 | Every line of the [operator walkthrough](notch-placement.md#operator-walkthrough-to-record-before-release) in notch-placement.md, numbered as there, including line 12, Pinned display. | As written there. | |

### 3f. Remove

| # | Step | Expected | Result |
| --- | --- | --- | --- |
Removal is **Settings › General › Uninstall…** (#527); [install.md](install.md#uninstall) says what it removes. Before R1, copy `~/.claude/settings.json` (and any other Claude folder you connected) aside as well, next to the Codex copies from I2, and turn on Launch at login.

| # | Step | Expected | Result |
| --- | --- | --- | --- |
| R1 | Turn off the Codex row's switch (runs Undo Setup), diff `config.toml` and `hooks.json` against the copies from I2, then turn it on again. | Identical to the copies, or differing only in lines Codex itself rewrote since. Turning it on again restores the connection. | |
| R2 | With a Claude session open, choose **Uninstall…** and confirm. | Herdly disconnects Codex and every Claude folder, then quits. The app is in the Trash; `~/Library/Application Support/Herdly`, `~/Library/Preferences/dev.rcurio.herdly.plist`, `~/Library/Caches/dev.rcurio.herdly` and `~/Library/HTTPStorages/dev.rcurio.herdly` are gone; Login Items no longer lists Herdly; System Settings › Privacy & Security › Automation lists no Herdly entry. | |
| R3 | Diff every agent file against its copy. | No line Herdly added is left; nothing else changed, apart from lines an agent rewrote itself. | |
| R4 | Start a new `codex` session and a new `claude` session, and trigger one approval in each. | Both run normally with no hook errors and ask in their own prompts; nothing references Herdly. | |
| R5 | Make an agent impossible to disconnect (for example, connect a Claude folder, then rename it), reinstall, and choose **Uninstall…**. | Herdly says which agent it couldn't disconnect and why, and stays installed with everything else untouched. Put the folder back and Uninstall again. | |
| R6 | Homebrew route: install as in I1b, connect one agent, choose **Uninstall…**, then `brew uninstall --zap --cask herdly`. | Uninstall behaves as in R2; brew reports the app already gone and removes only what is left of its caches and preferences. | |

### 3g. Launch at login

Issue: [Add a native launch-at-login setting](https://github.com/r-curio/herdly/issues/56). Automated checks cover state presentation and reconciliation without changing the user's login item: `LaunchAtLoginState` is tested with supplied registration observations, and those tests do not call `SMAppService.register()` or `unregister()`. The app adapter is the only code that mutates the real ServiceManagement registration, and it always reads `SMAppService.mainApp.status` again after an attempted change. The installed-app checks below need human interaction and remain unverified until a line records an artifact and observation. Record each line as **pass**, **fail**, or **uncertain** with the date and the packaged artifact manifest's SHA-256. Do not infer one line from another.

| # | Scenario | Expected | Result |
| --- | --- | --- | --- |
| L1 | Default off | A newly installed app reports **Off** with a usable switch (including when macOS reports the never-registered app as not found) and does not launch at the next sign-in. | |
| L2 | Enable | Turning the switch on results in **On**, or accurately reports **Approval required** with a working System Settings action. | |
| L3 | Login launch | After sign-out and sign-in, the registered app starts without opening its Settings window; the menu-bar item and notch remain available. | |
| L4 | Disable | Turning the switch off reports **Off**, and Herdly does not launch after the next sign-in. | |
| L5 | Replace in place | Replacing the installed bundle at the same path leaves the UI matching macOS's actual status; no automatic repair occurs. | |
| L6 | Relocate app | Moving between `/Applications` and `~/Applications` leaves the UI matching macOS's actual status and gives accurate recovery guidance if unavailable. | |

These observations establish installed behavior only for the recorded artifact and host. A package build or smoke test does not complete this table.

### 3h. Update

Issue: [#424](https://github.com/r-curio/herdly/issues/424). Automated checks cover when updates are allowed and what the diagnostics can contain. The update itself needs the two notarized builds and the test feed from [Releasing](releasing.md#test-an-update). **Not yet run.**

| # | Step | Expected | Result |
| --- | --- | --- | --- |
| U1 | Open a source build or an `unsigned-dev` package. | The menu has no Check for Updates and Settings › General has no Updates card. | |
| U2 | Install the old notarized build (0.0.9) in `/Applications` and open it. Connect Codex and Claude Code, and turn on one terminal. Copy `~/.codex/config.toml`, `~/.codex/hooks.json` and `~/.claude/settings.json` aside. Complete one turn in each agent. | Both completions arrive. The Updates card is there with **Check for updates daily** on. | |
| U3 | Quit Herdly, run `defaults delete dev.rcurio.herdly SULastCheckTime`, and open it again. | No window opens. Within a minute the menu item reads **Update to 0.1.0**, and Settings reads "Herdly 0.1.0 is available". | |
| U4 | Choose **Update to 0.1.0**. | Sparkle's window comes to the front with the changelog's notes. Nothing is downloaded yet. | |
| U5 | Install and relaunch. | Herdly reopens without a Gatekeeper warning. Settings › About shows 0.1.0 and the new build. | |
| U6 | Compare the three files with the copies. | No change from Herdly; lines an agent rewrote itself don't count. | |
| U7 | Without restarting the open sessions, complete a turn in each agent, then trigger and allow one Codex CLI or Claude Code request. | Both completions arrive and the request is allowed once. Hooks still deliver. | |
| U8 | Press Open on a session in the terminal from U2. | It opens without a new Automation prompt. | |
| U9 | Choose **Check for Updates**. | Sparkle says this is the newest version. | |
| U10 | Open **Send Feedback**, choose **Show what's sent** under Include diagnostics, turn it on and send a test note. | The lines are events, times and versions only, and the email has the same lines. Needs the updated relay. | |

## 4. What this does and does not establish

- The build and packaging route is reproducible and machine-checked; the artifact carries a checksum and a manifest naming the commit and toolchain. Reproducible means the same steps and version from the same commit, not byte-identical binaries: two local builds of unchanged app sources produced different `Contents/MacOS/Herdly` hashes while the helper's hash matched, so a checksum identifies one artifact rather than the commit.
- A Developer ID signed, notarized build has been produced, but not from a clean commit or with the final bundle identifier. The release candidate still has to be packaged from a clean commit and published.
- Desktop session detection, approval handoff, Ghostty navigation, and restart recovery each have earlier live human evidence on unpackaged builds and automated evidence in the tests and labs, but the integrated pass in section 3 has **not** been run on the packaged app. Until every non-deferred line there is recorded as pass, the MVP is packaged, not verified.
- Exact desktop task focus (D7) and split-pane targeting (G4 raises Ghostty instead) remain deferred by decision, not by omission.
- The terminal hosts in section 3d ship one at a time; a host whose table has not passed keeps its switch hidden.
