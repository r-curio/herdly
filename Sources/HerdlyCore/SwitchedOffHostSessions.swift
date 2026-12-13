import Foundation

/// product.md, "Problem lines": "A switched-off app holding sessions: once Herdly sees a live Claude
/// session whose process ancestry reaches an installed app that is switched off, its row says sessions
/// were seen there and offers to turn it on. Ancestry needs no Automation access." (#248)
///
/// The walk is a kernel read of the Claude session's own registered process (`ClaudeLastSeenHost`), so
/// it never scans or contacts the switched-off app. A card line only: it never binds, opens or vetoes.
public enum SwitchedOffHostSessions {
    /// The line on the switched-off app's row. product.md agrees the behavior but not exact text; this
    /// is this build's wording, after the ticket's "sessions seen here".
    public static let line = "Sessions seen here."
    /// The row's offer to turn the app on.
    public static let turnOnTitle = "Turn On"

    /// VoiceOver name of the offer, naming the app it turns on.
    public static func turnOnLabel(_ host: TerminalHost) -> String { "Turn On \(host.displayName)" }

    /// The apps whose row shows `line`: each is a terminal app (multiplexers have no app a walk can
    /// reach), switched off, installed, and the app at least one live Claude session's process walked
    /// to. Everything else, a switched-on app, one that isn't installed, or one no live session reaches,
    /// shows nothing.
    /// - Parameters:
    ///   - liveSessionHosts: for each live Claude session whose verified registered process walked to a
    ///     terminal app, that app. Sessions no longer live must already be left out.
    ///   - switches: the current switches.
    ///   - installed: whether the app is installed, as its card reads it.
    public static func hosts<Hosts: Sequence>(liveSessionHosts: Hosts, switches: TerminalHostSwitches,
                                              installed: (TerminalHost) -> Bool) -> Set<TerminalHost>
        where Hosts.Element == TerminalHost {
        Set(liveSessionHosts.filter { host in
            host.kind == .terminal && host.showsCard && !switches.isOn(host) && installed(host)
        })
    }
}
