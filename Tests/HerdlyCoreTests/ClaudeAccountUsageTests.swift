import Foundation
import Testing
@testable import HerdlyCore

private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

@Test func accountCredentialReadsTheSavedAccessTokenUntilItExpires() {
    let saved = json(["claudeAiOauth": ["accessToken": "token-a", "refreshToken": "refresh", "expiresAt": 2_000_000]])
    #expect(ClaudeAccountUsage.credential(saved, now: 1_999) == .token("token-a"))
    #expect(ClaudeAccountUsage.credential(saved, now: 2_000) == .expired)
    let noExpiry = json(["claudeAiOauth": ["accessToken": "token-b"]])
    #expect(ClaudeAccountUsage.credential(noExpiry, now: 9_999_999) == .token("token-b"))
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
    #expect(ClaudeUsageReading.newest([reading], now: 1_796_000_000) == reading)
}

@Test func accountReadingLeavesOutMissingOrMalformedWindows() throws {
    let noFive = json(["five_hour": NSNull(), "seven_day": ["utilization": 5, "resets_at": "2026-12-04T08:00:00Z"]])
    let reading = try #require(ClaudeAccountUsage.reading(noFive, observedAt: 0))
    #expect(reading.fiveHour == nil)
    #expect(ClaudeUsageReading.hasFiveHourLimit([reading]) == false)

    let bad = json(["five_hour": ["utilization": 140, "resets_at": "2026-12-04T08:00:00Z"],
                    "seven_day": ["utilization": 5, "resets_at": "next week"]])
    #expect(ClaudeAccountUsage.reading(bad, observedAt: 0) == nil)
    #expect(ClaudeAccountUsage.reading(json([1, 2]), observedAt: 0) == nil)
    #expect(ClaudeAccountUsage.reading(Data(count: ClaudeAccountUsage.maximumResponseBytes + 1), observedAt: 0) == nil)
}

@Test func accountStatusNeverTurnsAFailureIntoAReading() throws {
    let reading = try #require(ClaudeAccountUsage.reading(
        json(["seven_day": ["utilization": 5, "resets_at": "2026-12-04T08:00:00Z"]]), observedAt: 0))
    #expect(ClaudeAccountUsage.status(httpStatus: 200, reading: reading) == .ready(reading))
    #expect(ClaudeAccountUsage.status(httpStatus: 200, reading: nil).reading == nil)
    #expect(ClaudeAccountUsage.status(httpStatus: 401, reading: reading).reading == nil)
    #expect(ClaudeAccountUsage.status(httpStatus: 500, reading: reading).reading == nil)
    #expect(ClaudeAccountUsage.Status.off.detail == nil)
}
