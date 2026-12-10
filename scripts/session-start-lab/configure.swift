// Runs Herdly's real Claude or Codex setup against lab folders only, and prints the connection status.
// Build: see lab.py (compiled as one module with Sources/HerdlyCore).
//   configure <claude|codex> <install|status> <lab folder> <HerdlyHook binary> <agent version> [title] [statusline]
// <lab folder>/config is the agent's configuration root, /helper Herdly's support folder, /events its records.
import Foundation

@main struct Configure {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 6 else { fatalError("usage: configure <claude|codex> <install|status> <lab> <helper> <version> [title]") }
        let lab = URL(fileURLWithPath: args[3], isDirectory: true)
        // Never a real root: only folders a lab run made.
        guard lab.path.contains("/herdly-probe-") else { fatalError("not a herdly-probe- folder") }
        let root = lab.appendingPathComponent("config", isDirectory: true)
        let support = lab.appendingPathComponent("helper", isDirectory: true)
        let events = lab.appendingPathComponent("events", isDirectory: true)
        let helper = try Data(contentsOf: URL(fileURLWithPath: args[4]))
        if args[1] == "claude" {
            let roots = ClaudeSetupRoots(configDirectory: root, helperDirectory: support, eventsDirectory: events)
            let capabilities = ClaudeCapabilities(installed: true, supported: true, version: args[5])
            let policy = ClaudeSetupPolicy(titleSettingRequired: args.contains("title"))
            if args[2] == "install" {
                let current = try? Data(contentsOf: roots.settingsURL)
                let plan = ClaudeSetupPlanner.plan(
                    capabilities: capabilities, settings: current ?? Data("{}".utf8), helperPath: roots.helperURL,
                    eventsPath: events, sourceScope: root, policy: policy, usageEnabled: true,
                    settingsExisted: current != nil, installRecordPresent: false,
                    // The lab's own status line is a plain echo, so the compatibility probe is not run.
                    statusLineCompatible: args.contains("statusline") ? true : nil)
                _ = try ClaudeSetupInstaller().install(plan, roots: roots, helper: helper, capabilities: capabilities)
            }
            print(ClaudeSetupInstaller().status(roots: roots, capabilities: capabilities,
                                                titleSettingRequired: policy.titleSettingRequired))
        } else {
            let roots = CodexSetupRoots(configDirectory: root, helperDirectory: support, eventsDirectory: events)
            let capabilities = CodexCapabilities(cli: true, desktop: false, ghostty: false, supported: true, cliVersion: args[5])
            if args[2] == "install" {
                let config = (try? String(contentsOf: roots.configURL, encoding: .utf8)) ?? ""
                let hooks = (try? Data(contentsOf: roots.hooksURL)) ?? Data("{}".utf8)
                let plan = CodexSetupPlanner.plan(capabilities: capabilities, config: config, hooks: hooks,
                                                  helperPath: roots.helperURL, eventsPath: events, hooksPath: roots.hooksURL)
                _ = try CodexSetupInstaller().install(plan, roots: roots, helper: helper, capabilities: capabilities)
            }
            print(CodexSetupInstaller().status(roots: roots, capabilities: capabilities))
        }
    }
}
