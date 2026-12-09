import Foundation
import Testing
@testable import HerdlyCore

// Bundle identifier rename (#420): settings saved under dev.rcurio.herdly.prototype carry over
// once, and never replace a value already set under the new identifier.

@Test func carryOverCopiesEveryFormerSettingAndMarksItDone() throws {
    let former: [String: Any] = ["muted": true, "approvalEventsPath": "/tmp/events", "sort": "newest"]
    let values = try #require(PreferenceCarryOver.values(former: former, current: [:]))
    #expect(values["muted"] as? Bool == true)
    #expect(values["approvalEventsPath"] as? String == "/tmp/events")
    #expect(values["sort"] as? String == "newest")
    #expect(values[PreferenceCarryOver.completedKey] as? Bool == true)
    #expect(values.count == 4)
}

@Test func carryOverNeverOverwritesAValueAlreadySetUnderTheNewIdentifier() throws {
    let former: [String: Any] = ["muted": true, "completionSound": "Glass"]
    let current: [String: Any] = ["muted": false]
    let values = try #require(PreferenceCarryOver.values(former: former, current: current))
    #expect(values["muted"] == nil)
    #expect(values["completionSound"] as? String == "Glass")
}

@Test func carryOverRunsOnlyOnce() {
    let former: [String: Any] = ["muted": true, "completionSound": "Glass"]
    let current: [String: Any] = [PreferenceCarryOver.completedKey: true]
    #expect(PreferenceCarryOver.values(former: former, current: current) == nil)
}

@Test func carryOverAfterApplyingItsOwnResultDoesNothing() throws {
    let former: [String: Any] = ["muted": true]
    var current: [String: Any] = [:]
    let first = try #require(PreferenceCarryOver.values(former: former, current: current))
    current.merge(first) { _, new in new }
    // The user changes a setting after the carry-over; a later launch must not restore the old one.
    current["muted"] = false
    #expect(PreferenceCarryOver.values(former: former, current: current) == nil)
    #expect(current["muted"] as? Bool == false)
}

@Test func freshInstallWithNoFormerDomainOnlyMarksTheCarryOverDone() throws {
    for former in [nil, [:]] as [[String: Any]?] {
        let values = try #require(PreferenceCarryOver.values(former: former, current: [:]))
        #expect(values.count == 1)
        #expect(values[PreferenceCarryOver.completedKey] as? Bool == true)
    }
}

@Test func aFormerDomainCannotPresetTheCompletedMarker() throws {
    let former: [String: Any] = [PreferenceCarryOver.completedKey: false, "muted": true]
    let values = try #require(PreferenceCarryOver.values(former: former, current: [:]))
    #expect(values[PreferenceCarryOver.completedKey] as? Bool == true)
    #expect(values["muted"] as? Bool == true)
}
