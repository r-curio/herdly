# Preserve the existing Codex workflow

The product is a companion to the Codex desktop app and CLI: users continue launching and using both normally, without needing to work through the companion. Codex must remain usable when the companion is closed or unavailable; integration choices must preserve that independence rather than make the companion responsible for starting or supervising Codex. This keeps the existing workflow intact, at the cost of relying on the events and integration points those existing surfaces expose.

Initial support is Codex only. Additional agents are a possible future change, not a requirement to build a general plugin system now.

Amended 2026-09-20 ([issue #80](https://github.com/r-curio/herdly/issues/80)): Claude Code joined as a second agent, configured reversibly per root ([Claude setup](../claude-setup.md)). The same rule applies to it: Claude Code stays usable when the companion is closed, and adding it did not introduce a general plugin system. The current list of supported agents and surfaces is in [product notes](../product.md#initial-supported-surfaces).

Amended 2026-12-10 ([issue #518](https://github.com/r-curio/herdly/issues/518)): Herdly may start sessions from one place, onboarding's "Start your first sessions" step, and only on the user's click there. It opens a new window or space in Terminal.app or the Herdr app, launching that app if it is closed, or opens an agent's desktop app with the first message filled in. It adds no permission, approval or sandbox option, never types into an existing tab, and never answers a trust prompt. Once started, a session is the user's own: Herdly never supervises, stops or restarts it, and closing Herdly does not affect it. Everywhere else Herdly still launches no terminal and no agent.

Agreed visibility and interaction behavior is recorded in [product notes](../product.md). Event transport remains undecided; the native macOS technology choice is recorded in [ADR 0003](0003-use-native-macos-ui.md).
