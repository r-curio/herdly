import Foundation
import Testing
@testable import HerdlyApp
@testable import HerdlyCore

private let work = UsageAccount(id: "1/work", name: "Acme Studio", email: "sam@example.com")
private let personal = UsageAccount(id: "1/personal", name: "Personal", email: "sam@example.com")
private typealias Limits = AgentUsageLimits<Int>

private func limits(_ folders: [String] = ["/a"], choice: UsageLimitsSettings.Choice? = nil) -> Limits {
    Limits(settings: UsageLimitsSettings(isOn: true, choice: choice), ownFolders: folders)
}

@Test func usageStartsOffAndReadsNothingUntilTurnedOn() {
    var usage = Limits(settings: UsageLimitsSettings(), ownFolders: ["/a"])
    usage.apply(.reading(work, 84), folder: "/a")
    #expect(usage.reading == nil && usage.settings.choice == nil && usage.notice == nil)
}

@Test func turningOnTakesTheDefaultFoldersAccountAndNeverSwitchesByItself() {
    var usage = limits(["/a", "/b"])
    #expect(usage.notice == .checking)
    // Another folder's account is offered but not taken.
    usage.apply(.reading(personal, 5), folder: "/b")
    #expect(usage.settings.choice == nil && usage.reading == nil && usage.accounts == [personal])
    usage.apply(.reading(work, 84), folder: "/a")
    #expect(usage.settings.choice?.account == work && usage.reading == 84)
    #expect(usage.accounts == [work, personal])
    // The default folder signs in to the other account: unknown, never the other account's number.
    usage.apply(.reading(personal, 5), folder: "/a")
    #expect(usage.reading == nil && usage.settings.choice?.account == work)
    #expect(usage.notice == .otherAccount(chosen: "Acme Studio", current: "Personal"))
    #expect(usage.accounts == [personal, work])
    usage.choose(accountID: personal.id)
    #expect(usage.reading == 5 && usage.notice == nil)
}

@Test func theChosenAccountIsFollowedToAnotherFolderByItsID() {
    var usage = limits(["/a", "/b"], choice: .init(account: work, folder: "/a"))
    usage.apply(.failed(.signedOut), folder: "/a")
    usage.apply(.failed(.signedOut), folder: "/b")
    #expect(usage.notice == .signIn)
    // Same name, another ID: not the chosen account.
    usage.apply(.reading(UsageAccount(id: "2/work", name: "Acme Studio", email: "kim@example.com"), 12), folder: "/b")
    #expect(usage.reading == nil)
    #expect(usage.accounts.map(usage.label) == ["Acme Studio · kim@example.com", "Acme Studio · sam@example.com"])
    let renamed = UsageAccount(id: work.id, name: "Acme", email: work.email)
    usage.apply(.reading(renamed, 84), folder: "/b")
    #expect(usage.reading == 84 && usage.settings.choice == .init(account: renamed, folder: "/b"))
}

@Test func aFailedReadKeepsNothingFromTheLastOne() {
    var usage = limits()
    usage.apply(.reading(work, 84), folder: "/a")
    #expect(usage.nextPoll == 300)
    usage.apply(.unread(work, .other("Busy")), folder: "/a")
    #expect(usage.reading == nil && usage.notice == .problem("Busy") && usage.nextPoll == 600)
}

@Test func aRefusedKeychainReadWaitsForTheUser() {
    var usage = limits(["/a", "/b"])
    usage.apply(.failed(.refused), folder: "/a")
    #expect(usage.pollableFolders == ["/b"] && usage.nextPoll == 600)
    usage.apply(.failed(.refused), folder: "/b")
    #expect(usage.nextPoll == nil)
    usage.clearRefusals()
    #expect(usage.pollableFolders == ["/a", "/b"])
}

@Test func turningOffForgetsReadingsAndKeepsTheChoices() {
    var usage = limits()
    usage.apply(.reading(work, 84), folder: "/a")
    let choice = usage.settings.choice
    usage.setOn(false)
    #expect(usage.reading == nil && usage.reads.isEmpty && usage.settings.choice == choice)
}

@Test func theDesktopAppsAccountIsChosenFirstAndAsksForASignIn() {
    // The terminal is signed in to another account: its number must not stand in for Claude Desktop's.
    var usage = Limits(settings: UsageLimitsSettings(isOn: true), ownFolders: ["/a"])
    usage.setDesktopAccount(work)
    #expect(usage.settings.choice == .init(account: work, folder: nil) && usage.notice == .checking)
    usage.apply(.reading(personal, 5), folder: "/a")
    #expect(usage.reading == nil && usage.notice == .signIn && usage.accounts == [work, personal])
    #expect(usage.isOwn(personal.id) && !usage.isOwn(work.id))

    let replaced = usage.signedIn(work, folder: "/mine", read: .reading(work, 84))
    #expect(replaced.isEmpty && usage.reading == 84 && usage.notice == nil && usage.folders == ["/a", "/mine"])
    // Both stay in the menu, each with its own number.
    usage.choose(accountID: personal.id)
    #expect(usage.reading == 5)
    // Claude Desktop moving to another account later changes nothing the user chose.
    usage.setDesktopAccount(UsageAccount(id: "3", name: "Other"))
    #expect(usage.settings.choice?.account == personal && usage.accounts.count == 3)
}

@Test func oneSignInWhoseLoginIsTheDesktopAppsNeedsNoOther() {
    var usage = Limits(settings: UsageLimitsSettings(isOn: true), ownFolders: ["/a"])
    usage.setDesktopAccount(UsageAccount(id: work.id, name: ClaudeDesktopAccount.unnamed))
    usage.apply(.reading(work, 84), folder: "/a")
    // The read name replaces the stand-in one.
    #expect(usage.reading == 84 && usage.accounts == [work] && usage.settings.choice == .init(account: work, folder: "/a"))
}

@Test func anExpiredSignInSaysWhoseItIsAndANewOneReplacesIt() {
    var usage = limits()
    usage.apply(.failed(.expired), folder: "/a")
    #expect(usage.notice == .ownLoginExpired)
    _ = usage.signedIn(work, folder: "/old", read: .reading(work, 84))
    usage.apply(.failed(.expired), folder: "/old")
    #expect(usage.reading == nil && usage.notice == .signInExpired("Acme Studio"))
    let replaced = usage.signedIn(work, folder: "/new", read: .reading(work, 85))
    #expect(replaced == ["/old"] && usage.folders == ["/a", "/new"] && usage.reading == 85)
}

@Test func signingOutForgetsOnlyHerdlysSignIn() {
    var usage = limits()
    usage.apply(.reading(personal, 5), folder: "/a")
    _ = usage.signedIn(work, folder: "/mine", read: .reading(work, 84))
    let removed = usage.signOut(accountID: work.id)
    #expect(removed == ["/mine"] && usage.accounts == [personal] && usage.reading == 5)
    // An account still used in Claude Desktop stays chosen and asks for a sign-in again.
    usage.setDesktopAccount(work)
    _ = usage.signedIn(work, folder: "/again", read: .reading(work, 84))
    _ = usage.signOut(accountID: work.id)
    #expect(usage.settings.choice?.account == work && usage.reading == nil && usage.notice == .signIn)
    // The user's own login is not Herdly's to sign out of.
    let own = usage.signOut(accountID: personal.id)
    #expect(own.isEmpty && usage.accounts.contains(personal))
}

private actor Calls {
    private(set) var folders: [String] = []
    func add(_ folder: String) { folders.append(folder) }
}

@MainActor private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor @Test func theRingNeedsTheAgentAndItsUsageSwitch() async {
    let calls = Calls()
    var saved: UsageLimitsSettings?
    let model = AgentUsageModel<Int>(save: { saved = $0 }, makeReader: {
        { folder in await calls.add(folder); return .reading(work, 84) }
    })
    model.setOn(true)
    #expect(!model.isShown) // On under Usage, off under Agents.
    model.setOn(false)
    model.agentChanged(folders: ["/a"])
    #expect(!model.isShown) // On under Agents, off under Usage.
    try? await Task.sleep(for: .milliseconds(50))
    #expect(await calls.folders.isEmpty) // Neither reads a login.

    model.setOn(true)
    #expect(model.isShown)
    await waitUntil { model.limits.reading != nil }
    #expect(model.limits.reading == 84 && saved?.choice?.account == work)

    // Off under Agents hides it and drops the reading, and keeps the choice for when it is back.
    model.agentChanged(folders: [])
    #expect(!model.isShown && model.limits.reading == nil)
    #expect(saved?.isOn == true && saved?.choice?.account == work)
    model.agentChanged(folders: ["/a"])
    await waitUntil { model.limits.reading != nil }
    #expect(model.isShown && model.limits.reading == 84)
    model.setOn(false)
}

/// A sign-in service whose outcome the test decides.
private final class SignIns: @unchecked Sendable {
    // `@unchecked Sendable`: used only under `lock`.
    private let lock = NSLock()
    private var made = 0
    private var out: [String] = []
    private var ending: UsageSignInProcess.Outcome?
    var signedOut: [String] { lock.withLock { out } }
    func end(_ outcome: UsageSignInProcess.Outcome) { lock.withLock { ending = outcome } }

    func service(desktop: UsageAccount? = nil) -> UsageSignInService {
        UsageSignInService(acceptsCode: true, signIn: { _, control, link in
            link(URL(string: "https://claude.ai/oauth/authorize?x")!)
            while !control.isCancelled {
                if let outcome = self.lock.withLock({ defer { self.ending = nil }; return self.ending }) { return outcome }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return .cancelled
        }, signOut: { folder in self.lock.withLock { self.out.append(folder) }; return true },
           makeFolder: { self.lock.withLock { self.made += 1; return "/mine\(self.made)" } }, desktopAccount: { desktop })
    }
}

@MainActor @Test func signingInKeepsTheAccountTheUserAskedForAndNoOther() async {
    let signIns = SignIns()
    let model = AgentUsageModel<Int>(service: signIns.service(desktop: work), makeReader: {
        { ["/a": .reading(personal, 5), "/mine1": .reading(personal, 5), "/mine2": .reading(work, 84)][$0] ?? .failed(.signedOut) }
    })
    model.agentChanged(folders: ["/a"])
    model.setOn(true)
    await waitUntil { model.limits.notice == .signIn }
    #expect(model.limits.settings.choice?.account == work)

    func approve() async {
        model.startSignIn()
        await waitUntil { if case .waiting? = model.signIn { true } else { false } }
        signIns.end(.succeeded)
    }
    await approve() // in the wrong account
    await waitUntil { signIns.signedOut == ["/mine1"] }
    #expect(model.signIn == .otherAccount(signedIn: "Personal", wanted: "Acme Studio"))
    #expect(model.limits.settings.signIns.isEmpty && model.limits.reading == nil)

    await approve()
    await waitUntil { model.limits.reading != nil }
    #expect(model.signIn == nil && model.limits.reading == 84)
    #expect(model.limits.settings.signIns == [.init(account: work, folder: "/mine2")])

    await model.signOut(accountID: work.id)
    #expect(signIns.signedOut == ["/mine1", "/mine2"] && model.limits.reading == nil)
    model.setOn(false)
}

@MainActor @Test func aSignInThatEndsEarlyLeavesNothing() async {
    let signIns = SignIns()
    let model = AgentUsageModel<Int>(service: signIns.service(), makeReader: { { _ in .reading(work, 84) } })
    model.startSignIn()
    #expect(model.signIn == nil) // Off: nothing to sign in for.
    model.agentChanged(folders: ["/a"])
    model.setOn(true)
    await waitUntil { model.limits.reading != nil }

    model.startSignIn(adding: true)
    await waitUntil { if case .waiting? = model.signIn { true } else { false } }
    #expect(!model.submit(code: "half") && model.codeIsIncomplete)
    let sent = model.submit(code: " first#second\n")
    #expect(sent && model.signIn == .finishing)
    signIns.end(.failed)
    await waitUntil { model.signIn != .finishing }
    #expect(model.signIn == .failed("That code wasn't accepted. Sign in again for a new one."))

    model.startSignIn(adding: true)
    model.setOn(false) // Turning usage off cancels it.
    #expect(model.signIn == nil)
    await waitUntil { signIns.signedOut.count == 2 }
    #expect(signIns.signedOut == ["/mine1", "/mine2"] && model.limits.settings.signIns.isEmpty)
}

@Test func onlySomeoneWhoUsedTheClaudeLoginSwitchStartsOn() throws {
    let name = "usage-limits-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(!UsageLimitsStore.load(UsageLimitsStore.claudeKey, from: defaults).isOn)
    defaults.set(true, forKey: UsageLimitsStore.claudeLoginKey)
    #expect(UsageLimitsStore.load(UsageLimitsStore.claudeKey, from: defaults).isOn)
    #expect(!UsageLimitsStore.load(UsageLimitsStore.codexKey, from: defaults).isOn)
    // Once saved, the new choice decides.
    let off = UsageLimitsSettings(isOn: false, choice: .init(account: work, folder: "/a"), signIns: [.init(account: personal, folder: "/b")])
    UsageLimitsStore.save(off, UsageLimitsStore.claudeKey, to: defaults)
    #expect(UsageLimitsStore.load(UsageLimitsStore.claudeKey, from: defaults) == off)
}

/// Reads this Mac's own Claude login, so it runs only when asked:
/// `HERDLY_LIVE_USAGE=1 swift test --filter liveClaudeAccount`. Prints no name, ID or token.
@Test(.enabled(if: ProcessInfo.processInfo.environment["HERDLY_LIVE_USAGE"] == "1"))
func liveClaudeAccountHasANameAndLimits() async {
    let client = ClaudeAccountUsageClient(defaultFolder: Companion.defaultClaudeFolder)
    let read = await client.read(folder: Companion.defaultClaudeFolder)
    print("live Claude: account \(read.account != nil), named by organization \(read.account.map { $0.name != $0.email } ?? false),",
          "weekly \(read.reading?.sevenDay?.percentText ?? "none"), five-hour \(read.reading?.fiveHour?.percentText ?? "none"),",
          "problem \(read.problem.map { "\($0)" } ?? "none")")
    #expect(read.account != nil)
}
