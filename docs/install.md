# Install, permissions, and removal

Status: the packaging route below is reproducible from a clean checkout and is checked on every CI run. Whether the packaged app passes the integrated live workflow is recorded separately in [MVP acceptance](mvp-acceptance.md); nothing here claims that pass.

## Requirements

| Component | Tested with | Minimum Herdly accepts |
| --- | --- | --- |
| macOS | 27.2 and 26.5 (build hosts), 15 (CI runner, `macos-15`) | 14.0 (`LSMinimumSystemVersion`) |
| Toolchain | Local checks: Command Line Tools, Swift 6.4.2 with the macOS 26.5 SDK; earlier, Xcode 26.6, Swift 6.3.3. CI: Xcode 16.4, Swift 6.1.2 | Xcode 16 or later / Swift 6 (Swift 6.0 tools, `Package.swift`) |
| Codex desktop | 26.901.51231 (`/Applications/ChatGPT.app`, bundle `com.openai.codex`) | 26.901.51231 |
| Codex CLI | 0.145.0 (shell), 0.153.4 (bundled in desktop) | 0.145.0 |
| Claude Code | 2.1.273 | 2.1.273 (`ClaudeSetupRequirements`) |
| Ghostty | 1.3.1 | 1.3.1 |
| Zellij | 0.44.1 | 0.44.1 |

Use full Xcode to build. Command Line Tools alone on a newer SDK can fail with "plugin for module 'SwiftUIMacros' not found" or "plugin for module 'TestingMacros' not found"; [Contributing](../CONTRIBUTING.md#requirements) has the commands that work there.

The minimums are the versions the integrations were proven against; Herdly's setup preview reports an older install as unsupported rather than guessing. Newer versions are untested until recorded in a later evidence pass. The other terminal hosts (iTerm2, Terminal.app, WezTerm, Rex, the Herdr app, tmux and herdr) have no minimum version check in Herdly; acceptance runs that have taken place are recorded in [MVP acceptance](mvp-acceptance.md#3d-terminal-host-acceptance) and [evidence](evidence). Herdly runs only against Codex and Claude Code sessions on the local Mac; remote sessions, other agents, and terminals outside the [supported surfaces](product.md#initial-supported-surfaces) are out of scope.

## Build from a clean checkout

```sh
git clone https://github.com/r-curio/herdly.git
cd herdly
swift test
sh scripts/package-app.sh
```

`package-app.sh` builds `output/Herdly.app` with `scripts/build-app.sh`, lints its property list, runs the bundled helper's self-test, signs it, verifies the signature, then writes five files to `output/dist/`:

- `Herdly-<version>+<build>-<label>.zip`, the app bundle;
- `Herdly-<version>+<build>-<label>.dmg`, a disk image holding the app beside a link to `/Applications`, made by `scripts/make-dmg.sh`; it is signed and notarized with the same identity and profile as the app;
- `Herdly-<version>+<build>-<label>.zip.sha256` and `.dmg.sha256`, their checksums, checkable with `shasum -a 256 -c`;
- `Herdly-<version>+<build>-<label>.manifest.json`, the commit, toolchain, host macOS, signing mode, Gatekeeper result, per-executable hashes, and both checksums.

The build number is the commit count on the checked-out branch, so two people building the same commit get the same bundle version. The CI workflow ([.github/workflows/macos.yml](../.github/workflows/macos.yml)) runs the same script on a clean `macos-15` runner, smoke-tests the packaged app, prints the checksum, and uploads the zip, disk image, checksums and manifest as the `Herdly-unsigned-dev` artifact. CI is optional; a local clean-checkout package with its smoke check, helper self-test and checksum is the required evidence.

A mixed-source release-candidate package was built and passed these automated checks (raw lab record not kept in the repo). Integrated live behavior has not been checked on that artifact.

### Labels

The artifact name says what the signature is; the script never labels a build as more than it verified.

| Label | Meaning | Who can open it |
| --- | --- | --- |
| `unsigned-dev` | Ad-hoc signature, no identity. This is what CI and a plain `sh scripts/package-app.sh` produce. | The machine that built it, or any Mac after the Gatekeeper override below. Not for distribution. |
| `dev-signed` | Signed with a non-Developer ID identity (for example `Apple Development: …`). Hardened runtime and the Apple Events entitlement are applied. | Same as above. Confirms the signing path, not a release. |
| `signed` | Signed with `Developer ID Application: …`, hardened runtime, timestamped, not notarized. | Other Macs after a Gatekeeper warning. |
| `notarized` | Developer ID signature plus an accepted notarytool submission, stapled. | Other Macs without a warning. |

To sign with a Developer ID identity:

```sh
HERDLY_SIGNING_IDENTITY="Developer ID Application: Name (TEAMID)" sh scripts/package-app.sh
```

To notarize as well, store an App Store Connect API key or Apple ID once with `xcrun notarytool store-credentials <profile>` and pass it:

```sh
HERDLY_SIGNING_IDENTITY="Developer ID Application: Name (TEAMID)" HERDLY_NOTARY_PROFILE=<profile> sh scripts/package-app.sh
```

The script refuses to notarize with anything other than a Developer ID Application identity and fails, rather than relabels, when the submission is not accepted. A notarized package makes two submissions, the app and then the disk image, so it waits for Apple twice. The first `notarized` build, 0.1.0+643, was produced on 2026-12-07 and is recorded in [MVP acceptance](mvp-acceptance.md); it has not been published.

## Install

### Get a build

- **Download:** [getherdly.app/download](https://getherdly.app/download) starts the download of the newest notarized disk image, `Herdly-<version>.dmg`, from [GitHub Releases](https://github.com/r-curio/herdly/releases). Each release also carries the zip, a `Herdly-<version>.sha256` checksum file and the build manifest.
- **Homebrew:** `brew tap r-curio/tap && brew trust --cask r-curio/tap/herdly && brew install --cask herdly` installs the same disk image from the [tap](https://github.com/r-curio/homebrew-tap). Homebrew 7 refuses casks from a tap you haven't trusted, so the middle step trusts Herdly's cask only. Herdly then updates itself, so `brew upgrade` leaves it alone.
- Each CI run uploads the `Herdly-unsigned-dev` artifact (zip, disk image, checksums and manifest) to its run page. Downloading it requires signing in to GitHub.

### Install the app

1. Check the checksum: for a release, `shasum -a 256 -c --ignore-missing Herdly-<version>.sha256` in the folder you downloaded to; for a package you built, `shasum -a 256 -c Herdly-<version>+<build>-<label>.dmg.sha256` (or `.zip.sha256`). Homebrew checks it for you.
2. Open the disk image and drag `Herdly.app` onto the Applications link, or unzip the zip and move `Herdly.app` to `/Applications` or `~/Applications`. Herdly does not install itself or add a login item unless you explicitly turn on **Launch at login**. Connect Codex copies the helper out of the bundle (see below), so moving or replacing the app later does not break an existing Codex connection. macOS owns login-item registration separately; after moving or replacing the app, open Herdly's General settings and check the status macOS reports.
3. For an `unsigned-dev` or `dev-signed` build, the first open is refused by Gatekeeper. Open **System Settings › Privacy & Security**, scroll to the message about Herdly, and choose **Open Anyway**, or run `xattr -d com.apple.quarantine /Applications/Herdly.app` and open it again. A `notarized` build opens directly.
4. Herdly launches as a menu-bar app, its status item the Herdly mark, with no Dock icon, and opens its onboarding window because no setup exists yet.

### First launch

The onboarding window goes through **Agents** and **Terminals**, then **Connect**. Agents that are installed and can be set up start on, and so do the terminals Herdly finds. If it can't find one you use, turn it on and point to it with **Choose App…** or **Choose File…**. **See what changes…** lists the files setup edits, and **Show Full Text** shows the exact changes. Nothing is changed and macOS asks nothing until you choose **Connect**, which does what [Connect Codex](#connect-codex) and [Connect Claude Code](#connect-claude-code) describe for each agent that is on and turns on the chosen terminals.

Next, **Start your first sessions** can open a session for each connected agent in Terminal.app or the Herdr app, in a folder you choose. If Terminal.app isn't running, Herdly opens it without the windows it would restore, and the sessions open as tabs of one window. Nothing starts until you click, and **Skip** passes it. Each session's first message asks for a one-word reply, which uses a little of your Codex or Claude plan. If a row reads **Didn't start**, look at the new window before you try again: the agent may be asking whether you trust the folder, and Herdly never answers that for you. Without a terminal Herdly can use, the step opens the Codex and Claude desktop apps with the message filled in; choose Claude's folder in Claude, then press Return in each app.

The last step opens the notch, offers **Open at login**, off by default, and shows the notch's shortcut.

**Set Up Later** or the close button leaves everything off. The window doesn't open by itself again; use Settings instead. It also doesn't open when a setup or a terminal choice already exists, or when Herdly is a login item.

### Launch at login

**Launch at login** is off by default. Turn it on in Herdly's **General › Startup** settings if you want macOS to open Herdly when you sign in. The displayed status comes directly from macOS rather than from a saved Herdly preference.

If the setting says **Approval required**, choose **Open Login Items** and allow Herdly under **System Settings › General › Login Items & Extensions**. If it says **Unavailable** after the app was moved or replaced, use the same System Settings panel to remove any stale entry, then reopen Herdly and opt in again. Herdly never repairs or recreates a login item without your action.

### Connect Codex

Connecting is explicit and previewed. Do it in the [onboarding window](#first-launch), or later in **Settings → Agents**: review the preview from the Codex row's **⋯ → Show Setup Changes…**, then turn on the Codex row's switch, which runs Configure Codex. Herdly then:

- copies `Contents/Helpers/HerdlyHook` from the bundle to `~/Library/Application Support/Herdly/HerdlyHook` (mode 755) after running its self-test, and records the install in `~/Library/Application Support/Herdly/install.json`;
- adds to `~/.codex/hooks.json` one command hook per event for `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PermissionRequest`, `Stop` and `SessionEnd`, each running that helper with `--events-dir ~/Library/Application Support/Herdly/events --installation-id <uuid>`;
- adds to `~/.codex/config.toml` exactly three kinds of line: `hooks = true` under `[features]`, `terminal_title = ["session-id"]` under `[tui]`, and one `trusted_hash = "sha256:…"` per installed handler under `[hooks.state."<hooks.json path>:<event>:<group>:<handler>"]`;
- backs up the original `config.toml`, `hooks.json` and any previous helper under `~/Library/Application Support/Herdly/backups/<uuid>/`.

Nothing else in `~/.codex` is touched: approval policy, sandbox settings, model, profiles and every other table stay as they were, and the preview shows every line before it is written. If Codex already has hooks disabled, a different `tui.terminal_title`, or a second Herdly install, Herdly reports a conflict and writes nothing. It also writes nothing when `config.toml` or `hooks.json` is half-written, is a symbolic link, or uses a form Herdly can't edit safely, and says which file. A symbolic link to the whole `~/.codex` folder is fine.

Herdly keeps its installed helper in step with the running app. At launch and on each setup refresh, when the bundled helper passes its self-test and differs from the installed one, Herdly replaces the installed helper (mode 755, renamed into place) and updates its record in `install.json`, but only while the installed file is still exactly the one Herdly recorded. It never edits `config.toml` or `hooks.json` to do this. A helper that someone else changed is left alone and reported as a conflict. Hooks already running finish with the old helper; the next hook invocation uses the new one. The same applies to each configured Claude root's helper.

Codex loads hooks when a session starts, so sessions already running keep their old settings until restarted. Codex also asks once whether to trust the new hooks; Herdly records the trust entries, and a hook that Codex reports as changed shows in Herdly as **repair required** rather than being silently re-trusted.

Codex keeps working if Herdly is quit or crashes. Every hook either records metadata or, for `PermissionRequest`, waits at most its bounded deadline and returns no decision, after which Codex shows its own prompt. No companion process is required for normal Codex use.

### Connect Claude Code

Claude has its own switch in the [onboarding window](#first-launch), which sets up the default `~/.claude` folder, and on the **Claude Code** row in **Settings → Agents**. Herdly previews the default `~/.claude` root first; use that row's **⋯ → Add Another Claude Folder…** for a manually selected `CLAUDE_CONFIG_DIR` root, which then appears as its own row, "Claude Code · <path>", with its own switch. Each root has its own helper, events, install record, installation identity, and undo path. See [Claude setup](claude-setup.md) for ownership and state details.

Configure Claude adds only Herdly's exact hook entries to that root's `settings.json`, plus `env.CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1` when the installed Ghostty cannot report terminal ttys (before 1.4; see [Claude setup](claude-setup.md)), then installs the packaged helper under Herdly's Application Support directory. The `SessionStart` entry emits the full-session-ID Ghostty title through Claude's JSON `terminalSequence`, and `SessionEnd` requests a reset. Existing Claude sessions are not restarted; the row reads **Restart required** with "Run `claude` in a new terminal tab to finish setup" until a session sends an event from that root. A new session does so at once; a terminal session that was already open does so at its next prompt, with no restart. With Ghostty before 1.4, exact Open still needs a new session. Ghostty Automation readiness remains separate from this connection state.

The Claude usage bridge is part of every setup and has no switch of its own (#481). It is listed in the same preview; setup runs a bounded cancellation and descendant-exit probe before composing an existing `statusLine`; an incompatible command is left byte-identical, and the core hooks remain independent. The bridge records only sanitized five-hour and seven-day subscription windows for the selected root and is removed with the rest of the setup by the same reversible flow; see [Claude usage](claude-usage.md). Known managed policy, malformed files, a `settings.json` that is a symbolic link, duplicate installs, and changed owned values are reported without writing. The setup snapshot has no project context and cannot resolve arbitrary project or command-line `--settings` precedence, so the preview warns that arbitrary future overrides may win and connection still requires a fresh exact-root SessionStart. Ghostty title application, clean SessionEnd reset, and the live old-session restart-required observation remain deferred operator checks; abrupt-exit restoration remains an unproven operator limitation without a launcher.

### Update an outdated agent

When an installed agent is older than the minimum in [Requirements](#requirements), its row in **Settings → Agents** shows a problem line such as "Codex CLI: Update to 0.145.0 or later". Each such row has one small button that acts on that one app:

- **Claude Code → Update** runs the detected `claude` executable as `claude update`. Claude's own updater routes package-manager installs through their package manager, so the button is always offered.
- **Codex CLI → Update** runs `<prefix>/bin/brew upgrade --cask codex`, and only when the detected `codex`, with every symlink resolved, lives inside a Homebrew `<prefix>/Caskroom/codex/` folder. Any other or unknown install (npm, a manual copy) gets no button; the row says Herdly can't tell how Codex CLI was installed, and you update it the way you installed it, then choose **⋯ → Review Again**.
- **Codex desktop → Open Codex** opens the selected desktop app so it can update itself; Herdly never updates it. The row reads "Waiting for Codex to update itself" until a detection sees the minimum version (Herdly detects again when Codex relaunches).

An update runs off the main thread with empty input, a five-minute limit, and its output kept to itself; then setup detection reruns as Review Again does. While it runs, the row reads "Updating…" with its button disabled; other rows stay usable. It succeeds only when the command exits cleanly and detection then sees a version at or above the minimum: the line disappears, and the row reads **Restart required** with "Run `claude` in a new terminal tab to finish updating" (Codex: "Quit and reopen Codex, or run `codex` in a new terminal tab, to finish updating") until Herdly receives that agent's next `SessionStart` (Codex and Claude Code are tracked separately; a Claude `/clear` or compaction does not count). Restart required clears when you start a new session, or when Herdly relaunches, since Herdly keeps it in memory only. Otherwise the row reads "Couldn't update: <reason>" (took too long, `<tool>` not found, or the last error line the command printed) with **Try Again**; nothing retries automatically. Herdly never restarts sessions.

## Update Herdly

A `notarized` build checks for a new version once a day. When there is one, the menu item reads **Update to <version>**; choose it to read what changed and install. Nothing is downloaded or installed before that. To check yourself, choose **Check for Updates** in the menu. To stop the daily check, turn off **Settings › General › Updates › Check for updates daily**. Updating replaces only the app: your agents stay connected, and Herdly refreshes its own helper as described under [Connect Codex](#connect-codex).

Builds from source, CI artifacts and other labels never check; replace them by hand. A Homebrew install is a `notarized` build, so it updates itself the same way. The update feed, `https://getherdly.app/appcast.xml`, follows the newest published release; no release is published yet. How updates are hosted and signed is in [ADR 0029](adr/0029-update-herdly-through-sparkle.md), and the release steps are in [Releasing](releasing.md).

## Permissions macOS may ask for

| Prompt | When | If declined |
| --- | --- | --- |
| **"Herdly" wants access to control "Ghostty"**, **"iTerm2"** or **"Terminal"** (Automation) | After **Connect** in the onboarding window, one prompt at a time for each of the three that is on and running, or after turning one on under **Settings › Terminals**. If the app is not running, when it next opens. The usage string is in the bundle's `NSAppleEventsUsageDescription`; since #239 it is one app-wide sentence about selecting terminal tabs and typing replies in the terminals you turn on. | Herdly switches that terminal off and cannot select its tabs or type into them; everything else works. Per [ADR 0015](adr/0015-raise-the-terminal-app-when-open-cannot-reach-the-exact-target.md), Open on a Claude session in that terminal raises the terminal app, and Open on a Codex CLI session there is unavailable because Herdly cannot identify its app. Re-enable under **System Settings › Privacy & Security › Automation › Herdly** (Settings › Terminals has a button for it), then turn the terminal back on. |
| Gatekeeper "cannot be opened" | First launch of an `unsigned-dev`, `dev-signed`, or `signed` build. | See step 3 above. |
| Codex's own hook-trust prompt | The first Codex session after Configure Codex. This is Codex's prompt, not macOS's. | Codex ignores the untrusted hooks; Herdly shows repair required. |

Herdly does not request Accessibility, Screen Recording, Input Monitoring, notifications, or Full Disk Access, and does not read the Codex desktop app's window contents. Desktop visibility comes from `NSWorkspace` app-activation notifications, desktop read state from `~/.codex/.codex-global-state.json`, thread names from `~/.codex/session_index.jsonl`, and turn state from `~/.codex/sessions` rollouts and the hook records above.

## What Herdly stores

| Location | Contents |
| --- | --- |
| `~/Library/Application Support/Herdly/HerdlyHook` | The installed helper (a copy of the bundle's, kept in step with the running app while unchanged). |
| `~/Library/Application Support/Herdly/install.json` | What Configure Codex wrote, so undo can remove exactly that. |
| `~/Library/Application Support/Herdly/events/` | Codex hook records, approval receipts and decisions (see below for the text they keep). |
| `~/Library/Application Support/Herdly/claude/<key>/` | Per Claude folder: its installed helper, `install.json`, backups and usage bridge state. `<key>` is derived from the folder's path. |
| `~/Library/Application Support/Herdly/claude-events/<key>/` | Per Claude folder: its hook records, question and approval files, and Claude session names. |
| `~/Library/Application Support/Herdly/session-starts/` | While onboarding starts a session: its folder, command and first message, readable only by you. Each is used once and removed; anything left is cleared when Herdly next opens. |
| `~/Library/Application Support/Herdly/usage-accounts/<agent>/` | One folder for each account you signed in to under Usage, readable only by you. Codex keeps that login inside it; Claude Code keeps it in a login Keychain item named `Claude Code-credentials-` and 8 digits. Sign Out removes both. |
| `~/Library/Application Support/Herdly/backups/` | Originals of files Herdly changed. |
| `~/Library/Application Support/Herdly/diagnostics.json` | Herdly's last 200 events from at most 7 days: opening and quitting, agent connection states, terminal switches and update checks, with times and version numbers. Readable only by you, and sent only if you include it in Send Feedback. |
| `~/Library/Caches/dev.rcurio.herdly/` and `~/Library/HTTPStorages/dev.rcurio.herdly/` | Update downloads and web request caches that Sparkle and macOS keep. |
| `~/Library/Application Support/Herdly/attention-snapshot.json` (and `.previous`) | Undismissed completions and dismissal identities. |
| `~/Library/Preferences/dev.rcurio.herdly.plist` | Settings choices: mute and the completion sound (`muted`, `completionSound`), the events-folder choice (`approvalEventsPath`), added Claude folders (`claudeConfigRoots`), card open time and response length (`cardOpenDuration`, `resultResponseLength`, and the older `keepCardsOpen` and `showsFullResultMessage` they migrated from), the strip and queue options (`leftWing`, `centerLabel`, `codexUsage`, `claudeUsage`, `sprite`, `panelWidth`, `sort`, `labelFormat`, `grouping`, `earlier`), each agent's usage switch, chosen account and sign-ins (ID, name, email and folder; `usageLimits.claude`, `usageLimits.codex`, and the older `claudeAccountUsage`), the display pin (`notchDisplayPinID`, `notchDisplayPinName`, `notchDisplayPinModel`), the terminal switches (`ghosttyControlsEnabled`, `<host>HostEnabled`), the terminals you chose yourself (`<host>ChosenLocation`: the path, and the signing team or SHA-256), that onboarding was answered (`ghosttyFirstRunOffered`, the older Ghostty offer's key), the hotkey (`notchHotkey.*`), the notification pause and its choices (`notificationPause`, `pausedApprovals`, `pausedQuestions`), GitHub status (`workStatusEnabled`, `gitHubCLILastCheck`), phone alerts (`phoneAlertsEnabled`), the pre-snapshot acknowledgment lists that older builds wrote (`cliAcknowledgments`, `desktopAcknowledgments`, read only when no attention snapshot exists), the last Settings pane (`controlsSection`), the test notification (`testCompletion`), and Sparkle's update choices and last check (keys that start with `SU`). Launch-at-login state is not stored here. |
| Login Keychain item `dev.rcurio.herdly.phone-alerts` (account `ntfy-topic`) | The ntfy topic for phone alerts, created only when phone alerts are turned on. Current builds hide phone alerts and do not read it. |

Hook records keep some conversation text on disk until they are pruned ([event retention](event-retention.md); most records after 7 days): a Codex record keeps the submitted prompt (from hook input of at most 64 KiB) and a tool call's command or path; a Claude record keeps a prompt of at most 240 characters, a tool call's command, path or URL, and, on `Stop`, Claude's `last_assistant_message` up to 20,000 characters ([Claude observations](claude-observations.md)). Transcripts are not copied. Fresh notification spotlights may read bounded prompt and final-response excerpts into process memory; those excerpts disappear when Herdly quits and are excluded from the attention snapshot.

## What leaves your Mac

Your agents talk to their own services as usual. Herdly itself connects only for these:

| What | When | What is sent |
| --- | --- | --- |
| Update check | Once a day in a `notarized` build unless you turn it off, and when you choose Check for Updates | A download request to `getherdly.app`. The host sees your IP address and the Herdly and Sparkle versions. |
| Update download | When you choose Install | A download request to GitHub. |
| Send Feedback | When you press Send | Your note and screenshots, and the app details and diagnostics if their switches are on. The window shows the exact lines. See [Feedback relay](feedback-relay.md). |
| Claude usage with your Claude login | While that switch is on in Settings › General › Usage | Your Claude access token, to Anthropic only. See [Claude usage](claude-usage.md). |

Two features use your own tools and accounts: [session names](claude-setup.md#haiku-session-titles) ask Claude through Claude Code, and GitHub status runs the `gh` command. Phone alerts are turned off in current builds.

## Uninstall

In **Settings → General**, choose **Uninstall…** at the bottom and confirm. Herdly disconnects Codex and every Claude folder it set up, turns off launch at login, signs out of the accounts you added under Usage, deletes its support folder, preferences, update caches and any phone-alert Keychain item, asks macOS to reset its Automation permissions, moves itself to the Trash and quits. Agent settings lose only what Herdly added. If an agent can't be disconnected, Herdly says why and stays installed, so you can fix that and try again. That includes an agent folder on a drive that isn't connected: connect it first. A folder you renamed or moved since setup looks deleted, so put it back before uninstalling, or remove the entries that run `HerdlyHook` from its settings yourself. A request that was still waiting can leave an empty events folder behind in `~/Library/Application Support/Herdly`.

Dragging `Herdly.app` to the Trash removes only the app. The agents keep running Herdly's helper, and a reinstall skips onboarding.

Installed with Homebrew? Choose **Uninstall…** first, then run `brew uninstall --cask herdly`. On its own, `brew uninstall` is the same as dragging the app to the Trash. `brew uninstall --zap --cask herdly` also removes Herdly's preferences and update caches, but never its support folder, because your agents' hooks still run the helper kept there until you choose **Uninstall…**.

### If you deleted Herdly without disconnecting

Codex and Claude Code keep working either way, and ask for approvals in their own prompts ([what was observed](evidence/deleted-without-disconnecting.md)).

- **You deleted only the app.** No errors appear, but Codex's approval prompts come at least five seconds late. Install Herdly again and choose **Uninstall…**.
- **You also deleted `~/Library/Application Support/Herdly`.** Both agents report a failed hook each time one runs, and a Claude status line you had before Herdly no longer shows. Remove the entries [by hand](#recovery-when-undo-setup-is-unavailable). Installing Herdly again doesn't remove them, because the record of what it added is gone.

### Uninstall by hand

Use these steps when the button isn't available, such as in an older version:

1. In Herdly's General settings, turn off **Launch at login**. This unregisters only Herdly's main-app login item. If the control is unavailable, open **System Settings › General › Login Items & Extensions** and remove Herdly there.
2. In **Settings → Agents**, turn off the Codex row's switch, which runs Undo Setup at once. Herdly removes exactly the hooks and config lines it added, restores the original files byte for byte when they are unchanged since install, deletes its helper, its own event records and its backups, and leaves everything else in `~/.codex` alone. Skip this step if Herdly was never connected. Turn off each Claude Code row's switch the same way; each undoes that folder's setup in its `settings.json` (see [Claude setup](claude-setup.md#ownership-and-undo)).
3. Quit Herdly from its menu.
4. Delete `Herdly.app`.
5. Optionally remove the remaining local state: `~/Library/Application Support/Herdly` (the snapshot of dismissals and any remaining Claude records), `~/Library/Preferences/dev.rcurio.herdly.plist`, `~/Library/Caches/dev.rcurio.herdly`, `~/Library/HTTPStorages/dev.rcurio.herdly`, and, if phone alerts were ever turned on, the `dev.rcurio.herdly.phone-alerts` item in Keychain Access. None of these affects Codex or Claude Code or controls the login item.

Uninstalling in this order leaves Codex exactly as it was before Connect and removes Herdly's login-item registration. If you deleted the app first, see [above](#if-you-deleted-herdly-without-disconnecting). A stale Herdly entry can also remain in Login Items until you remove it in System Settings.

### Recovery when Undo setup is unavailable

If Herdly cannot run, `install.json` is gone, or Undo setup reports a conflict, the additions are all visible and removable by hand. If the message says the setup record has a format this version doesn't know, a newer Herdly wrote it: update Herdly instead. Otherwise quit the agent's sessions and keep a copy of each file first.

For Codex:

1. In `~/.codex/hooks.json`, remove every command entry whose `command` contains `Application Support/Herdly/HerdlyHook`. Leave hooks from anything else in place.
2. In `~/.codex/config.toml`, remove each `[hooks.state."…"]` table whose key names one of the hooks removed above, the `terminal_title = ["session-id"]` line under `[tui]` if it was Herdly's (an empty `[tui]` table can go too), and `hooks = true` under `[features]` only if nothing else needs hooks.
3. The originals Herdly saved are under `~/Library/Application Support/Herdly/backups/<uuid>/` as `config.toml` and `hooks.json`; copying them back is only correct if Codex has not rewritten those files since Connect, which Codex desktop does on its own, so prefer removing the lines.

For Claude Code, in `~/.claude/settings.json` and the `settings.json` of any other folder you connected:

1. Under `hooks`, remove every entry whose `command` contains `Application Support/Herdly/` and `HerdlyHook`. Leave hooks from anything else in place.
2. If the `statusLine` command contains `HerdlyHook`, your own command is the quoted text after `--existing-command`: put it back as the `command`, with each `'\\''` in it written as `'`. If that text is only `:`, you had no status line, so remove `statusLine`.
3. Remove `CLAUDE_CODE_DISABLE_TERMINAL_TITLE` from `env` if it was Herdly's.

When every agent is done, delete `~/Library/Application Support/Herdly`.

Herdly's status check reads these same files, so a reinstall afterwards starts from a clean preview.

## Upgrading from Steer

Herdly was called Steer until 2026-10-20. The rename is a clean break: Herdly has a new bundle identifier, a new folder (`~/Library/Application Support/Herdly`), new hook markers (`herdly-hook-v1`, `herdly-claude-hook-v1`) and a new Claude title prefix (`Herdly Claude `). It does not recognize, migrate or remove anything Steer installed, and Steer's hooks keep calling Steer's helper alongside Herdly's until they are removed.

Remove Steer before connecting Herdly:

1. In Steer, click **Undo setup** for Codex and for each connected Claude root, turn off **Launch at login**, then quit Steer and delete `Steer.app`.
2. If Steer can no longer run, follow [Recovery when Undo setup is unavailable](#recovery-when-undo-setup-is-unavailable) with Steer's names: hooks whose `command` contains `Application Support/Steer/SteerHook`, and the folder `~/Library/Application Support/Steer`.
3. Optionally delete `~/Library/Preferences/dev.rcurio.steer.prototype.plist` and remove any stale Steer entry in **System Settings › General › Login Items & Extensions**.

Herdly starts with default settings, an empty attention snapshot, and no Automation permission: macOS asks again for each terminal you turn on.

## Known limitations

- Exact Codex desktop task focus is deferred: a desktop completion clears only on Dismiss or on Codex's own unread flag clearing, never because the Codex app is in front.
- Codex desktop approvals stay in Codex's native prompt; Codex CLI and Claude Code approvals offer Approve (allow once) and Deny, with a 30-second handoff.
- Tab-based terminals (Ghostty, iTerm2, Terminal.app, WezTerm) target one session per unsplit tab; for a split tab, Open raises the terminal app without selecting a pane ([ADR 0015](adr/0015-raise-the-terminal-app-when-open-cannot-reach-the-exact-target.md)). Rex blocks and Herdr app terminals target exactly, split or not.
- Hook records and rollouts are scanned with fixed size caps every two seconds while a session is live or a row is held, and on a hook-folder change or every three seconds otherwise ([architecture](architecture.md)); very large histories are a known, deferred cost.
