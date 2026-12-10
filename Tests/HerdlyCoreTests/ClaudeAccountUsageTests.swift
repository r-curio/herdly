import Foundation
import Testing
@testable import HerdlyCore

private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

@Test func accountCredentialReadsTheSavedAccessTokenUntilItExpires() {
    let saved = json(["claudeAiOauth": ["accessToken": "token-a", "refreshToken": "refresh", "expiresAt": 2_000_000]])
    let tokenA = ClaudeAccountUsage.AccessToken(value: "token-a", expiresAt: 2_000)
    #expect(ClaudeAccountUsage.credential(saved, now: 1_999) == .token(tokenA))
    #expect(ClaudeAccountUsage.credential(saved, now: 2_000) == .expired)
    let noExpiry = json(["claudeAiOauth": ["accessToken": "token-b"]])
    #expect(ClaudeAccountUsage.credential(noExpiry, now: 9_999_999)
        == .token(.init(value: "token-b", expiresAt: nil)))
}

@Test func keptAccessTokenIsReusedOnlyUntilItExpires() {
    let token = ClaudeAccountUsage.AccessToken(value: "token-a", expiresAt: 2_000)
    #expect(token.isUsable(now: 1_999.9))
    #expect(!token.isUsable(now: 2_000))
    #expect(ClaudeAccountUsage.AccessToken(value: "token-b", expiresAt: nil).isUsable(now: .greatestFiniteMagnitude))
}

@Test func securityToolOutcomeMapsToALoginRead() {
    let saved = Data("{\"claudeAiOauth\":{}}".utf8)
    #expect(ClaudeAccountUsage.loginRead(exitStatus: 0, output: saved + Data("\n".utf8)) == .saved(saved))
    #expect(ClaudeAccountUsage.loginRead(exitStatus: 0, output: saved) == .saved(saved))
    #expect(ClaudeAccountUsage.loginRead(exitStatus: 44, output: Data()) == .missing)
    // Denied, cancelled (`errSecUserCanceled`), auth failure or anything else stops reading.
    for status: Int32 in [1, 36, 51, 128, 255] {
        #expect(ClaudeAccountUsage.loginRead(exitStatus: status, output: saved) == .refused)
    }
    #expect(ClaudeAccountUsage.securityArguments(service: "Claude Code-credentials")
        == ["find-generic-password", "-s", "Claude Code-credentials", "-w"])
}

@Test func eachClaudeFolderHasItsOwnKeychainItem() {
    func service(_ folder: String) -> String { ClaudeAccountUsage.keychainService(folder: folder, defaultFolder: "/Users/sam/.claude") }
    #expect(service("/Users/sam/.claude") == "Claude Code-credentials")
    // `printf %s /Users/sam/.claude-work | shasum -a 256`
    #expect(service("/Users/sam/.claude-work") == "Claude Code-credentials-6b58ea1b")
    // The path is hashed as NFC, however the file system spells it.
    #expect(service("/Users/sam/cafe\u{301}") == service("/Users/sam/caf\u{e9}"))
}

@Test func accountIsThePersonWithinTheOrganization() throws {
    let person = "11111111-1111-4111-8111-111111111111", team = "22222222-2222-4222-8222-222222222222"
    let body = json(["account": ["uuid": person, "email": "sam@example.com"], "organization": ["uuid": team, "name": "Acme\nStudio"]])
    #expect(ClaudeAccountUsage.account(body) == UsageAccount(id: "\(person)/\(team)", name: "Acme Studio", email: "sam@example.com"))
    let unnamed = json(["account": ["uuid": person, "email": "sam@example.com"], "organization": ["uuid": team, "name": ""]])
    #expect(ClaudeAccountUsage.account(unnamed)?.name == "sam@example.com")
    // Without both IDs the limits can't be tied to an account.
    for body in [json(["account": ["uuid": person]]), json(["organization": ["uuid": team, "name": "Acme"]]),
                 json(["account": ["uuid": "x"], "organization": ["uuid": team]]), Data("no".utf8)] {
        #expect(ClaudeAccountUsage.account(body) == nil)
    }
}

@Test func accountCredentialRejectsMalformedLogins() {
    for data in [Data("not json".utf8), json(["other": [:]]), json(["claudeAiOauth": ["accessToken": ""]]),
                 json(["claudeAiOauth": ["accessToken": "two words"]]), json(["claudeAiOauth": ["accessToken": 7]]),
                 Data(count: ClaudeAccountUsage.maximumCredentialBytes + 1)] {
        #expect(ClaudeAccountUsage.credential(data, now: 0) == .malformed)
    }
}

@Test func accountReadingKeepsEachWindowAndItsReset() throws {
    let body = json(["five_hour": ["utilization": 23.0, "resets_at": "2026-11-30T21:00:00.123456+00:00"],
                     "seven_day": ["utilization": 41, "resets_at": "2026-12-04T08:00:00Z"],
                     "seven_day_opus": NSNull()])
    let reading = try #require(ClaudeAccountUsage.reading(body, observedAt: 100))
    #expect(reading.sourceScope == ClaudeAccountUsage.sourceScope)
    #expect(reading.fiveHour?.usedPercentage == 23)
    #expect(reading.sevenDay?.usedPercentage == 41)
    let fiveReset = try #require(reading.fiveHour?.resetsAt)
    #expect(abs(fiveReset - 1_796_072_400.123) < 0.01)
    #expect(reading.sevenDay?.resetsAt == 1_796_371_200)
    // The account reading passes the same currency check as a status-line one.
    #expect(reading.current(now: 1_796_000_000) == reading)
}

@Test func accountReadingLeavesOutMissingOrMalformedWindows() throws {
    let noFive = json(["five_hour": NSNull(), "seven_day": ["utilization": 5, "resets_at": "2026-12-04T08:00:00Z"]])
    let reading = try #require(ClaudeAccountUsage.reading(noFive, observedAt: 0))
    #expect(reading.fiveHour == nil)
    #expect(ClaudeUsageReading.hasFiveHourLimit(reading) == false)

    let bad = json(["five_hour": ["utilization": 140, "resets_at": "2026-12-04T08:00:00Z"],
                    "seven_day": ["utilization": 5, "resets_at": "next week"]])
    #expect(ClaudeAccountUsage.reading(bad, observedAt: 0) == nil)
    #expect(ClaudeAccountUsage.reading(json([1, 2]), observedAt: 0) == nil)
    #expect(ClaudeAccountUsage.reading(Data(count: ClaudeAccountUsage.maximumResponseBytes + 1), observedAt: 0) == nil)
}
