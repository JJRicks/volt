// Home's one-time What's new sheet (Areas/WhatsNewArea.swift): the bundled release notes file holds no version's notes
// (so the sheet never shows), a first install records its version without showing, an update with notes shows them
// once on a clear Home, and the person's answer records them so they never show twice. A restore's background-recording
// notice (HomeStyle.RESTORED_NOTICE_KEY) shows first, above the notes or alone, only while Record rides automatically is
// on; otherwise it is cleared unseen.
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
        XCTAssertEqual(host.shown?.notes?.items.map(\.plain), ["New. A point."])
        XCTAssertEqual(host.shown?.notice, false, "no restore, no notice")
        XCTAssertEqual(seen, "0.2.0", "shown is not answered: a launch that ends now shows it again")
        host.answered()
        XCTAssertNil(host.shown)
        XCTAssertEqual(seen, "0.3.0", "the person's answer records it")
        host.check(clearHome: true)
        XCTAssertNil(host.shown, "never twice for one version")
    }

    private var restored: Bool { settings.bool(forKey: PhoneWhatsNew.restoredNoticeKey) }

    private func restore(autoRecord: Bool) {
        settings.set(true, forKey: PhoneWhatsNew.restoredNoticeKey)
        settings.set(autoRecord, forKey: PrefsRegistry.App.autoRecordRides.name)
    }

    func testARestoresNoticeShowsAloneWhenNoNotesAreDue() {
        host.releaseNotes = { self.file }
        host.installed = "0.3.0"
        settings.set("0.3.0", forKey: PhoneWhatsNew.seenKey)
        restore(autoRecord: true)
        host.check(clearHome: false)
        XCTAssertNil(host.shown, "it waits for a clear Home too")
        host.check(clearHome: true)
        XCTAssertEqual(host.shown, WhatsNewHost.Sheet(notice: true, notes: nil, version: "0.3.0"), "the notice alone, under this version's title")
        XCTAssertTrue(restored, "shown is not answered")
        host.answered()
        XCTAssertFalse(restored, "the answer tells it")
        host.check(clearHome: true)
        XCTAssertNil(host.shown, "once")
    }

    func testOnAFirstInstallTheNoticeStillShows() {
        // A restore at setup (council's second review of part 9, finding 1): the first install's record, then the notice.
        host.releaseNotes = { self.file }
        host.installed = "0.3.0"
        restore(autoRecord: true)
        host.check(clearHome: true)
        XCTAssertEqual(seen, "0.3.0")
        XCTAssertEqual(host.shown, WhatsNewHost.Sheet(notice: true, notes: nil, version: "0.3.0"), "no notes on a first install")
    }

    func testTheNoticeGoesAboveAnUpdatesNotes() {
        host.releaseNotes = { self.file }
        host.installed = "0.3.0"
        settings.set("0.2.0", forKey: PhoneWhatsNew.seenKey)
        restore(autoRecord: true)
        host.check(clearHome: true)
        XCTAssertEqual(host.shown?.notice, true)
        XCTAssertEqual(host.shown?.notes?.version, "0.3.0")
        host.answered()
        XCTAssertEqual(seen, "0.3.0")
        XCTAssertFalse(restored)
    }

    func testWithRecordRidesAutomaticallyOffTheNoticeIsClearedUnseen() {
        host.releaseNotes = { self.file }
        host.installed = "0.3.0"
        settings.set("0.3.0", forKey: PhoneWhatsNew.seenKey)
        restore(autoRecord: false)
        host.check(clearHome: false)
        XCTAssertNil(host.shown)
        XCTAssertFalse(restored, "nothing to tell (HomeStyle.whatsNewSettled): cleared even before a clear Home")
        settings.set(true, forKey: PrefsRegistry.App.autoRecordRides.name)
        host.check(clearHome: true)
        XCTAssertNil(host.shown, "turning it on later brings nothing back")
    }

    func testTheSwitchAnswersTheSheetWhichStaysOpen() {
        host.releaseNotes = { self.file }
        host.installed = "0.3.0"
        settings.set("0.3.0", forKey: PhoneWhatsNew.seenKey)
        restore(autoRecord: true)
        host.check(clearHome: true)
        host.record()
        XCTAssertNotNil(host.shown, "acting in it doesn't close it")
        XCTAssertFalse(restored, "but answers it: a launch that ends now won't show it again")
    }
}
