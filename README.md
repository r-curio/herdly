<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/herdly-wordmark-white.svg">
    <img src="docs/brand/herdly-wordmark.svg" alt="Herdly" height="56">
  </picture>
</h1>

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![macOS CI](https://github.com/r-curio/herdly/actions/workflows/macos.yml/badge.svg)](https://github.com/r-curio/herdly/actions/workflows/macos.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-lightgrey.svg)

A native macOS companion for local Codex and Claude Code sessions. Keep using your agents normally; Herdly shows activity and requests for attention in a compact notch while you work elsewhere.

<p align="center"><img src="docs/brand/notch-approval.gif" alt="Herdly's notch over a notes app: a Claude Code request to run a staging migration, with a 29-second countdown and Allow once, Deny and Open buttons" width="744"></p>

More clips (answering a question, opening a session, usage limits) are on [getherdly.app](https://getherdly.app).

## Status

Herdly is pre-release; the first release, 0.1.0, is being prepared. Release builds are signed with a Developer ID and notarized by Apple, so they open without a Gatekeeper warning, and they update themselves when you say so. Builds from source and CI are ad-hoc signed, and Gatekeeper refuses their first open until you allow it; see [Install](docs/install.md). What has been proven live, and what hasn't, is in [MVP acceptance](docs/mvp-acceptance.md).

## What it covers

The notch stays visible in every app, including Codex itself. Desktop completions stay queued until dismissed or until Codex records them read; exact Codex desktop conversation focus is deferred.

- **Agents:** the Codex desktop app, Codex CLI, Claude Code in a terminal, Claude Code sessions in Claude Desktop's Code tab, and Claude Code and Codex sessions in T3 Code, all local. Each agent has its own switch and reversible setup in Settings › Agents.
- **Terminals:** Ghostty, iTerm2, Terminal.app and WezTerm tabs, Rex blocks, and tmux and Zellij panes running inside them, each switched on in Settings › Terminals. Herdr app terminals and herdr panes are built but have no recorded acceptance run yet ([#128](https://github.com/r-curio/herdly/issues/128)). Open returns to the exact tab or pane; when it can't be reached exactly (a split, colliding titles), Open raises the terminal app instead and never picks an arbitrary tab.
- **Notch:** one notch on the active display, fused under the camera housing: a sprite per session that steps while it works, a to-check badge, each agent's usage limits for the account you choose (off until you turn them on per agent in Settings › General › Usage), and a prioritized queue on hover.
- **Approvals:** Codex CLI and Claude Code approvals use one receipt-bound allow-once or deny decision with a 30-second handoff and never decide on their own; Codex desktop approvals stay native until their transport and handoff policy are proven.
- **Questions:** answer Codex and Claude questions from the notch through a supported route, with a fresh check that the question is still pending.
- **Completions:** short completion notifications, a sound with mute, and acknowledgments preserved locally.
- **Fail-safe:** every agent remains usable if Herdly is unavailable. Unknown focus keeps notifications and leaves approvals in the agent.

## What Herdly reads and changes

- **No special permissions.** Herdly never asks for Accessibility, Screen Recording, Input Monitoring, notifications or Full Disk Access. macOS asks once per terminal you turn on (Ghostty, iTerm2, Terminal.app) for Automation, so Herdly can select that terminal's tabs and type replies you send.
- **Setup you can see and undo.** Connecting an agent adds Herdly's hook to `~/.codex` or a Claude folder's `settings.json`. The first launch shows each change before making it, keeps a backup, and leaves everything else in those files byte for byte. **Settings › General › Uninstall…** removes all of it.
- **It reads, locally:** your agents' hook records, Codex session files and thread names, Claude session lists, and which app is in front. Hook records keep some prompt and command text on disk for up to 7 days ([what is stored](docs/install.md#what-herdly-stores)).
- **What leaves your Mac:** a daily update check to `getherdly.app` (you can turn it off), the update download from GitHub, Send Feedback when you press Send, and, only if you turn on Claude usage with your Claude login, that token to Anthropic. Session names ask Claude through your own Claude Code, and GitHub status runs your own `gh`. Details in [What leaves your Mac](docs/install.md#what-leaves-your-mac).

## Limits

- **Local sessions only.** Remote and SSH sessions, other agents, and terminals or editors not listed above don't appear.
- **Split panes:** in Ghostty, iTerm2, Terminal.app and WezTerm, Open reaches one session per unsplit tab; for a split, it raises the terminal app without picking a pane. Rex blocks and Herdr app terminals are targeted exactly.
- **Codex desktop:** its approvals stay in Codex's own prompt, and opening a desktop task doesn't count as reading its result.
- **Mac:** macOS 14 or later on Apple silicon.

More in [Known limitations](docs/install.md#known-limitations).

## Project documents

- [Product behavior](docs/product.md)
- [Architecture draft](docs/architecture.md)
- [Domain glossary](CONTEXT.md)
- [Desktop read state](docs/desktop-read-state.md)
- [User-input requests](docs/user-input-requests.md)
- [Install, permissions, and removal](docs/install.md)
- [Changelog](CHANGELOG.md)
- [Releasing](docs/releasing.md)
- [MVP acceptance record and operator checklist](docs/mvp-acceptance.md)
- [MVP implementation issues](https://github.com/r-curio/herdly/issues?q=is%3Aissue+label%3Amvp)

## Install

- Download the disk image from [getherdly.app/download](https://getherdly.app/download) (or [GitHub Releases](https://github.com/r-curio/herdly/releases)), open it and drag Herdly to Applications; or
- with Homebrew: `brew tap r-curio/tap && brew trust --cask r-curio/tap/herdly && brew install --cask herdly`. Homebrew 7 only loads casks from taps you trust; this trusts just Herdly's.

Herdly opens a short setup the first time. It checks for updates once a day and installs one only when you choose to. To remove it, choose **Uninstall…** in Settings › General: it disconnects your agents first, then removes itself. Permissions, supported agent versions and removal by hand are in [docs/install.md](docs/install.md).

## Build from source

Requirements: macOS 14 or later, and Xcode 16 or later (Swift 6). [CONTRIBUTING.md](CONTRIBUTING.md#requirements) covers building with the Command Line Tools alone.

```sh
swift test
sh scripts/build-app.sh && open output/Herdly.app
```

`sh scripts/package-app.sh` produces the checksummed zip and disk image that CI builds; see [docs/install.md](docs/install.md#build-from-a-clean-checkout).

## Contributing and license

Contributions are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md) and report security issues as described in [SECURITY.md](SECURITY.md). Herdly is released under the [MIT License](LICENSE).

Herdly is an independent project and is not affiliated with or endorsed by OpenAI or Anthropic. Codex, ChatGPT, and Claude are trademarks of their respective owners.
