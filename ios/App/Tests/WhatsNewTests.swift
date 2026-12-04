// Home's one-time What's new sheet (Areas/WhatsNewArea.swift): the bundled release notes file holds no version's notes
// (so the sheet never shows), a first install records its version without showing, an update with notes shows them
// once on a clear Home, and the person's answer records them so they never show twice.
import SwiftUI
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class WhatsNewTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var host: WhatsNewHost!
    private let file = "# Volt for iPhone: release notes\n\n## 0.3.0 — 2027-02-01\n\n- **New.** A point.\n"

    override func setUp() {
        suite = "volt-whats-new-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        host = WhatsNewHost()
        host.settings = settings
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private var seen: String? { settings.string(forKey: PhoneWhatsNew.seenKey) }

    func testTheBundledFileHasNoNotesSoTheSheetNeverShows() throws {
        let bundled = try XCTUnwrap(WhatsNewHost.bundledNotes(), "RELEASE-NOTES.md is in the app")
        XCTAssertTrue(bundled.hasPrefix("# Volt for iPhone: release notes"))
        XCTAssertFalse(bundled.components(separatedBy: .newlines).contains { WhatsNewNotes.headingVersion($0) != nil },
                       "no version's section yet")
        host.installed = AppVersionName.name
        settings.set("0.0.1", forKey: PhoneWhatsNew.seenKey)
        host.check(clearHome: true)
        XCTAssertNil(host.shown, "an update to this build shows nothing")
        XCTAssertEqual(seen, AppVersionName.name, "and records it")
    }

    func testNeverOnAFirstInstall() {
        host.releaseNotes = { self.file }
        host.installed = "0.3.0"
        host.check(clearHome: true)
        XCTAssertNil(host.shown, "a first install, with notes and a clear Home: nothing")
        XCTAssertEqual(seen, "0.3.0")
        host.check(clearHome: true)
        XCTAssertNil(host.shown)
    }

    func testAnUpdateShowsItsNotesOnceOnAClearHome() {
        host.releaseNotes = { self.file }
        host.installed = "0.3.0"
        settings.set("0.2.0", forKey: PhoneWhatsNew.seenKey)
        host.check(clearHome: false)
        XCTAssertNil(host.shown, "not on a page, a sheet, setup or riding mode")
        XCTAssertEqual(seen, "0.2.0", "nothing recorded while it waits")
        host.check(clearHome: true)
        XCTAssertEqual(host.shown?.version, "0.3.0")
        XCTAssertEqual(host.shown?.items.map(\.plain), ["New. A point."])
        XCTAssertEqual(seen, "0.2.0", "shown is not answered: a launch that ends now shows it again")
        host.answered()
        XCTAssertNil(host.shown)
        XCTAssertEqual(seen, "0.3.0", "the person's answer records it")
        host.check(clearHome: true)
        XCTAssertNil(host.shown, "never twice for one version")
    }
}
