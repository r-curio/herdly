# Use a chosen terminal only when the fixed locations have none

The behavior was agreed with the user on 2026-12-10 ([issue #517](https://github.com/r-curio/herdly/issues/517)). The exact checks below were set while building it and still need the user's review. This amends the fixed-location rule of [ADR 0009](0009-talk-to-herdr-over-its-socket-and-poll-snapshots.md) (herdr) and [ADR 0014](0014-bind-multiplexer-panes-and-join-their-client-to-a-host-tab.md) (tmux and Zellij), and the same rule for WezTerm, Rex and the Herdr app.

Herdly ran these six only from fixed folders, so one installed elsewhere could not be used. The user can now point to it in the standard macOS picker. Herdly still never searches `PATH`, Spotlight or any other folder.

## Order

1. The fixed locations, in their existing order and with their existing checks. If one has the tool, the choice is neither used nor checked.
2. The user's choice, if it passes the checks below now.
3. Otherwise the tool is not found, and nothing runs.

## Apps: WezTerm, Rex, the Herdr app

The name and folder prove nothing. A choice is accepted when all of these hold:

- **Path:** the path with symlinks resolved is an `.app` folder. WezTerm's socket check and ADR 0015's process walk recognize only `X.app/Contents/MacOS/…`.
- **Executable:** the one file Herdly runs is a regular, executable file at its known place inside the bundle, reached through no symlink.
- **Permissions:** that file and every folder from it up to the bundle pass the permission rule below. Folders above the bundle are not checked, because a bundle swapped from above must pass the signature check again.
- **Signature:** Security.framework validates the bundle, its nested code and all architectures (strict, no network) against an explicit requirement: the exact bundle identifier, Apple's anchor, and a Developer ID Application certificate. The bundle identifier in the signed `Info.plist` must match too.
- **Same signer:** the executable Herdly runs validates separately against a Developer ID certificate of the same team.

**Team ID.** The Herdr app is pinned to `2W9652Q7QR`, read from an installed, validly signed copy on 2026-12-10. WezTerm's and Rex's Team IDs could not be read from this repository or an installed copy, so none is written down. For them any Developer ID team is accepted when the user chooses, and that team is stored with the choice; a later copy from another team is refused. The remaining risk is a user who picks an app that another Developer ID holder deliberately signed with WezTerm's or Rex's identifier. Pin each team once it has been read from a real copy.

An ad-hoc or locally built copy is refused. It still works from the fixed locations.

An app may update in place: new contents from the same team pass.

## Command-line files: tmux, Zellij, herdr

These are usually ad-hoc signed, so a signature proves nothing. When the user chooses, in this order:

1. **Path:** symlinks are resolved and the resolved path is stored. Its last component must be exactly `tmux`, `zellij` or `herdr`, because the nesting and client checks of ADR 0014 recognize those process names.
2. **Permissions:** it is a regular file the user can execute, without setuid or setgid, and it and every folder up to `/` pass the permission rule.
3. **Contents:** it is a Mach-O file of at most 512 MiB. Scripts are refused: a wrapper or version-manager shim runs something Herdly did not check, often by searching `PATH`. Its SHA-256 is taken.
4. **What it reports:** only now is it run, once, as `tmux -V`, `zellij --version` or `herdr --version`, with a two-second limit, 1 KiB of output, no stdin, and an environment of only `HOME`, `PATH=/usr/bin:/bin` and `LANG`. The reply must begin with the tool's own name and a version.
5. The file must be unchanged since step 3. The path and SHA-256 are stored.

Running a file to ask what it is does execute a file the user picked. The earlier steps limit that to a binary only the user or an administrator could have put there, and it happens only in answer to the pick. Herdly never runs it to find out again: **later checks compare the contents and run nothing.** An upgraded or replaced file is therefore "can't find" until the user chooses it again. `herdr --version`'s wording has not been checked against a real herdr.

## Onboarding holds the pick until Connect

Onboarding promises that nothing changes before Connect ([First launch](../product.md#first-launch)), so a pick made there is checked at once but kept only in the window. That check includes the one version call above: running the file the user just picked is the user's own act, and it starts no integration and scans nothing.

Connect saves a pick only if its terminal is on, just before that terminal's switch is applied. It first repeats every check except the version call and requires the same path and team or SHA-256. If that fails, nothing is saved, that switch is not applied, the row goes back to "can't find", and onboarding stays on the Terminals step. Set Up Later and closing the window discard every unsaved pick. In Settings a correct pick is saved at once.

## Permission rule

The owner is the user or root. Nobody else may write: no write bit for others, and none for the group unless it is `wheel` or `admin`, whose members can already become root (Homebrew and `/Applications` use `admin`). A folder with the sticky bit passes, because others cannot replace an entry they don't own.

## Before every use

Every read, Open and send resolves the tool again through this rule. A choice that has moved, gone through a new symlink, lost its permissions, or changed identity is not found, and nothing runs. The stored choice is kept, so putting the same thing back restores it.

Reads run every two seconds, so full checks are cached in memory. Each use always repeats the path and permission checks (`lstat` and `realpath`). The signature or hash is reused only while the device, inode, size, mode, owner, modification time and status-change time are all unchanged for the file or, for an app, for the bundle, `Contents`, `Info.plist`, `CodeResources` and the executable. Writing to a file moves its status-change time, which ordinary calls cannot set back. Failures are cached the same way. Nothing cached survives a launch.

## What remains

- **Check, then run:** macOS cannot execute an already open file, so a swap between the check and the launch is possible for an instant. Only someone who can write there could do it: the user, an administrator or, for an app, whoever can write to the folder above the bundle.
- **Access control lists** are not read. A writer allowed only by an ACL is caught by the signature or hash, except in that same instant.
- **Nested app files** outside the list above can change without a new signature check until Herdly restarts or a listed file changes. The permission rule on the bundle limits who can do that.
- **Libraries** a command-line file loads are not checked, as for the fixed locations.
- **Revocation** is not looked up, because the check makes no network request.

## Existing checks outside the fixed folders

From source inspection, none depends on the folder:

| Tool | Checks that still apply |
| --- | --- |
| WezTerm | The socket's pid must run an app with WezTerm's bundle identifier, read from that process's own bundle, plus the socket's owner and mode. |
| Rex | Socket owner and mode; the process walk matches bundle identifiers. |
| Herdr app | Both sockets' owner and mode, and the peer's user; the process walk matches bundle identifiers. |
| tmux, Zellij | Socket or directory owner and mode, and the peer's user; process names. |
| herdr | Socket owner and mode, the peer's user, and the protocol allowlist. |

**No picker:** Ghostty, iTerm2 and Terminal.app. Herdly reaches them by bundle identifier through macOS, wherever they are, and runs no file of theirs, so a chosen path would have no use.

## Considered options

- **Trust the bundle identifier alone:** anyone can write one into an `Info.plist`.
- **Guess the missing Team IDs:** a wrong one refuses the real app, and an unverified one is not evidence.
- **Keep the symlink and follow upgrades:** it would run a file the user never chose in order to ask what it is.
- **Full checks on every read:** hashing or validating tens of megabytes every two seconds.
- **Search `PATH` or ask Spotlight:** either can return a file the user never pointed to.
