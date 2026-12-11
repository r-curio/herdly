import Foundation
import Testing
@testable import HerdlyCore
@testable import HerdlyApp

// Herdly's own updates (#424, ADR 0029). Nothing here contacts a feed.

private let feed = "https://updates.test/appcast.xml"
private let key = Data(repeating: 7, count: 32).base64EncodedString()

private func block(interactive: Bool = true, notarized: Bool = true, feed: String? = feed, key: String? = key) -> UpdateBlock? {
    UpdatePolicy.block(interactive: interactive, notarized: notarized, feed: feed, publicKey: key)
}

@Test func onlyANotarizedCopyWithAFeedAndAKeyMayUpdate() {
    #expect(block() == nil)
    #expect(block(notarized: false) == .notNotarized)
    #expect(block(interactive: false) == .notInteractive)
}

@Test func aMissingOrUnsafeFeedKeepsUpdatesOff() {
    for value in [nil, "", "http://updates.test/appcast.xml", "file:///tmp/appcast.xml", "https://", "appcast.xml",
                  "https://user:secret@updates.test/appcast.xml"] {
        #expect(block(feed: value) == .noFeed, "\(value ?? "nil")")
    }
}

@Test func aMissingOrMalformedKeyKeepsUpdatesOff() {
    for value in [nil, "", "not base64!", Data(repeating: 7, count: 31).base64EncodedString()] {
        #expect(block(key: value) == .noKey, "\(value ?? "nil")")
    }
}

@Test func anAdHocOrUnsignedAppIsNotNotarized() throws {
    let app = FileManager.default.temporaryDirectory.appendingPathComponent("herdly-updates-\(UUID().uuidString)/Herdly.app")
    defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
    let macOS = app.appendingPathComponent("Contents/MacOS")
    try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
    try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: macOS.appendingPathComponent("Herdly").path)
    try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "dev.rcurio.herdly", "CFBundleExecutable": "Herdly"],
                                       format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
    #expect(!AppUpdater.isNotarized(app.path))
    let sign = Process()
    sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    sign.arguments = ["--force", "--sign", "-", app.path]
    sign.standardError = FileHandle.nullDevice
    try sign.run()
    sign.waitUntilExit()
    #expect(sign.terminationStatus == 0)
    // The signature itself is good, so it is the notarization rule that refuses it.
    #expect(TerminalSignature.valid(app.path, "identifier \"dev.rcurio.herdly\"") != nil)
    #expect(!AppUpdater.isNotarized(app.path))
}

@MainActor
@Test func aCopyThatMayNotUpdateNeverCreatesSparkle() async {
    let updater = AppUpdater(record: { _ in Issue.record("nothing to record") }, mayUpdate: { true })
    await updater.start(interactive: false)
    // The test runner is not a notarized Herdly.
    await updater.start(interactive: true)
    #expect(!updater.isOn && !updater.checksAutomatically)
    updater.check()
    #expect(!updater.isOn)
}

@Test func updateWordsNameTheVersionOrTheLastCheck() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
    let locale = Locale(identifier: "en_GB")
    let now = Date(timeIntervalSince1970: 1_796_911_200) // 2026-12-10 14:00 UTC
    func status(_ found: String?, _ checked: Date?) -> String {
        UpdatePresentation.status(found: found, lastChecked: checked, now: now, calendar: calendar, locale: locale)
    }
    #expect(UpdatePresentation.menuTitle(found: nil) == "Check for Updates")
    #expect(UpdatePresentation.menuTitle(found: "0.1.1") == "Update to 0.1.1")
    #expect(UpdatePresentation.buttonTitle(found: nil) == "Check Now")
    #expect(UpdatePresentation.buttonTitle(found: "0.1.1") == "Show Update")
    #expect(status(nil, nil) == "Never checked")
    #expect(status("0.1.1", now) == "Herdly 0.1.1 is available")
    #expect(status(nil, now.addingTimeInterval(-3600)).hasPrefix("Last checked today 13:00"))
    #expect(status(nil, now.addingTimeInterval(-86_400)).contains("9 Dec"))
}
