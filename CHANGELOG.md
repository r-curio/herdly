# Changelog

What changed for people using Herdly, newest version first. Each version's section is also the release notes that Herdly shows before it updates.

## Unreleased

- **T3 Code:** Claude Code and Codex sessions running in T3 Code open their exact thread, and a finished result clears once you have read it there.

## 0.1.0 (2026-12-14)

The first public release. Herdly needs macOS 14 or later and a Mac with Apple silicon.

- **One notch for your local sessions:** Codex desktop, Codex CLI, Claude Code in a terminal, and Claude Code in Claude Desktop's Code tab. It shows what is working, what needs you and what has finished.
- **Approvals:** allow once or deny Codex CLI and Claude Code requests from the notch. Herdly never decides for you; after 30 seconds the request goes back to the agent. Codex desktop approvals stay in Codex.
- **Questions and replies:** answer an agent's question or send a follow-up from the notch where the session's terminal allows it.
- **Open:** go back to the exact tab or pane in Ghostty, iTerm2, Terminal.app, WezTerm and Rex, including tmux and Zellij inside them. The Herdr app and herdr panes work too but haven't had a full acceptance run yet. When Herdly can't reach the exact one, it brings the terminal app forward instead.
- **Usage limits:** your Codex and Claude plan limits on the strip.
- **Setup you can see and undo:** the first launch shows every change before making it, and Uninstall removes what Herdly added.
- **Install your way:** the disk image from getherdly.app, or `brew install --cask r-curio/tap/herdly`.
- **Updates:** Herdly checks for a new version once a day and installs it only when you say so. You can turn the check off in Settings › General.
- **Send Feedback:** write to the maintainer from the menu. You can read the app details and diagnostics before you send them.
