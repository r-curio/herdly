import Testing
@testable import HerdlyCore

// #248, product.md "Problem lines": a switched-off app holding sessions. The row says sessions were seen
// there only for a switched-off, installed terminal app that a live Claude session's process walked to.
// Walks, switches and installs are fixtures; nothing is contacted.

private func seen(_ live: [TerminalHost], on: Set<TerminalHost> = [],
                  installed: Set<TerminalHost> = Set(TerminalHost.terminals)) -> Set<TerminalHost> {
    SwitchedOffHostSessions.hosts(liveSessionHosts: live, switches: TerminalHostSwitches(enabled: on),
                                  installed: { installed.contains($0) })
}

@Test func aSwitchedOffInstalledAppALiveSessionReachesShowsTheLine() {
    #expect(seen([.iTerm2]) == [.iTerm2])
    #expect(seen([.wezTerm, .wezTerm, .ghostty], on: [.terminalApp]) == [.wezTerm, .ghostty])
}

@Test func aSwitchedOnAppShowsNoSeenHereLine() {
    #expect(seen([.iTerm2], on: [.iTerm2]).isEmpty)
    #expect(seen([.ghostty, .iTerm2], on: [.ghostty]) == [.iTerm2])
}

@Test func anAppThatIsNotInstalledShowsNoSeenHereLine() {
    #expect(seen([.rex], installed: [.iTerm2]).isEmpty)
    #expect(seen([.rex, .iTerm2], installed: [.iTerm2]) == [.iTerm2])
}

@Test func anAppNoLiveSessionReachesShowsNoSeenHereLine() {
    #expect(seen([]).isEmpty)
    // Every other app stays quiet while one session reaches Terminal.app.
    #expect(seen([.terminalApp]) == [.terminalApp])
}

@Test func multiplexersNeverShowTheSeenHereLine() {
    #expect(seen([.tmux, .zellij, .herdr], installed: Set(TerminalHost.allCases)).isEmpty)
}

@Test func onlyAWalkThatReachesATerminalAppCountsAsReachingIt() {
    // The App feeds the rule with `ClaudeLastSeenHost.host` of each live session's walk.
    let walks: [TerminalAppWalk] = [
        TerminalAppWalk(ancestorBundleIdentifiers: [nil, nil, "com.googlecode.iterm2"]),
        TerminalAppWalk(ancestorBundleIdentifiers: [nil, "com.example.editor", "com.mitchellh.ghostty"]),
        TerminalAppWalk(ancestorBundleIdentifiers: [nil, nil]),
    ]
    #expect(seen(walks.compactMap(ClaudeLastSeenHost.host(from:))) == [.iTerm2])
}

@Test func theSeenHereOfferNamesItsApp() {
    #expect(SwitchedOffHostSessions.line == "Sessions seen here.")
    #expect(SwitchedOffHostSessions.turnOnLabel(.wezTerm) == "Turn On WezTerm")
}
