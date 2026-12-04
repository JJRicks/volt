// tests/HubNavTest.java's retention() and awayClock(), ported: a long time away closes sub-pages back to their subject.
import XCTest
@testable import VoltKit

final class HubNavTests: XCTestCase {
    private let home = HubPages.home

    func testSubPagesCloseToTheirSubject() {
        XCTAssertEqual(HubNav.closeSubPages([home, HubPages.settings, HubPages.settingsScooters]), [home, HubPages.settings],
                       "Sub-page closes to its subject")
        XCTAssertNil(HubNav.closeSubPages([home, HubPages.settings]), "A subject stays")
        XCTAssertNil(HubNav.closeSubPages([home]), "Home is never forced")
        XCTAssertEqual(HubNav.closeSubPages([home, HubPages.battery, HubPages.data, HubPages.dataStorage]), [home, HubPages.data],
                       "Pages opened through other subjects close too")
    }

    func testTheClockRules() {
        let minute = HubNav.retentionMs
        XCTAssertEqual(minute, 60_000, "One minute, as More's submenu kept")
        XCTAssertFalse(HubNav.awayExpired(awayAt: -1, awayBoot: 3, now: 999_999, boot: 3), "Never away")
        XCTAssertFalse(HubNav.awayExpired(awayAt: 1_000, awayBoot: 3, now: 1_000 + minute - 1, boot: 3), "A short return keeps the stack")
        XCTAssertTrue(HubNav.awayExpired(awayAt: 1_000, awayBoot: 3, now: 1_000 + minute, boot: 3), "A minute closes sub-pages")
        XCTAssertTrue(HubNav.awayExpired(awayAt: 1_000, awayBoot: 3, now: 500, boot: 3), "A clock that went backwards closes them")
        XCTAssertTrue(HubNav.awayExpired(awayAt: 1_000, awayBoot: 3, now: 1_001, boot: 4), "A reboot closes them")
    }

    private func starts(_ open: Bool, _ setup: Bool, _ dialog: Bool, _ launchedAt: Int64, _ now: Int64) -> Bool {
        HubNav.awayClockStarts(subPagesOpen: open, setupShowing: setup, ownDialogShowing: dialog, launchedAt: launchedAt, now: now)
    }

    func testWhenLeavingStartsTheClock() {
        XCTAssertTrue(starts(true, false, false, -1, 50_000), "Plain leave: the clock starts")
        XCTAssertFalse(starts(true, false, true, -1, 50_000), "Leaving with Volt's own dialog showing: the stack is kept")
        XCTAssertFalse(starts(true, false, true, 40_000, 50_000), "A dialog showing and an old launch: kept")
        XCTAssertFalse(starts(true, false, false, 49_500, 50_000), "A page opened another app 0.5 s before: kept")
        XCTAssertFalse(starts(true, false, false, 50_000 - HubNav.launchGraceMs, 50_000), "Opened another app at the grace's end: kept")
        XCTAssertTrue(starts(true, false, false, 40_000, 50_000), "An app opened long before leaving: the clock starts")
        XCTAssertTrue(starts(true, false, false, 60_000, 50_000), "A launch on a clock that went backwards: the clock starts")
        XCTAssertFalse(starts(false, false, false, -1, 50_000), "Nothing a minute away would close: no clock")
        XCTAssertFalse(starts(true, true, false, -1, 50_000), "Setup fills the window: no clock")
        XCTAssertFalse(starts(false, true, false, -1, 50_000), "First-run setup over Home: no clock")
        XCTAssertFalse(starts(false, false, true, -1, 50_000) || starts(false, false, false, 49_500, 50_000),
                       "No sub-page, with a dialog or a launch: still no clock")
    }

    /// subPagesOpen, which feeds awayClockStarts, is true exactly where closeSubPages would change the stack.
    func testAwayClock() {
        XCTAssertFalse(HubNav.subPagesOpen([home]), "Home: nothing to close, no clock")
        XCTAssertFalse(HubNav.subPagesOpen([home, HubPages.battery]), "A subject's own page: nothing to close, no clock")
        XCTAssertFalse(HubNav.subPagesOpen([home, HubPages.settings]), "Settings' own page: no clock")
        XCTAssertFalse(HubNav.subPagesOpen([home, HubPages.search]), "Search: no clock")
        XCTAssertFalse(HubNav.subPagesOpen([home, HubPages.data]), "Data's own page: no clock")
        XCTAssertTrue(HubNav.subPagesOpen([home, HubPages.data, HubPages.dataStorage]), "A sub-page: the clock starts")
        XCTAssertTrue(HubNav.subPagesOpen([home, HubPages.settings, HubPages.settingsScooters]), "A Settings page: the clock starts")
        XCTAssertTrue(HubNav.subPagesOpen([home, HubPages.battery, HubPages.data]), "A subject opened through another subject")
        let fromResult = [home, HubPages.search, HubPages.serviceMaintenance]
        XCTAssertTrue(HubNav.subPagesOpen(fromResult), "A sub-page opened from a search result: the clock starts")
        XCTAssertEqual(HubNav.closeSubPages(fromResult), [home, HubPages.service], "An expired return lands on its subject")
        let subjectFromResult = [home, HubPages.search, HubPages.battery]
        XCTAssertTrue(HubNav.subPagesOpen(subjectFromResult), "A subject opened from a search result (Search is under it)")
        XCTAssertEqual(HubNav.closeSubPages(subjectFromResult), [home, HubPages.battery], "keeps that subject")
        let stacks: [[String]] = [
            [home], [home, HubPages.battery], [home, HubPages.search],
            [home, HubPages.settings, HubPages.settingsAbout], [home, HubPages.data, HubPages.dataStorage],
            [home, HubPages.service, HubPages.serviceMaintenance]]
        for pages in stacks {
            let open = HubNav.subPagesOpen(pages)
            let closed = HubNav.closeSubPages(pages)
            XCTAssertEqual(open, closed != nil, "Clock and close agree: \(pages)")
            XCTAssertFalse(HubNav.subPagesOpen(closed ?? pages), "closed: nothing left to close: \(pages)")
            XCTAssertEqual(open, pages.count > 2, "Only a page above its subject has something to close: \(pages)")
        }
    }

    /// The iPhone's own page ids belong to the HubPages page they extend.
    func testIPhonePagesBelongToTheirHubPage() {
        XCTAssertEqual(HubNav.hubPage("ride.rides.detail"), HubPages.rideRides)
        XCTAssertEqual(HubNav.hubPage("settings.scooters.add.key"), HubPages.settingsScooters)
        XCTAssertEqual(HubNav.hubPage(HubPages.batteryHistory), HubPages.batteryHistory)
        XCTAssertEqual(HubNav.hubPage("setup.path"), HubPages.home)
        XCTAssertEqual(HubNav.hubPage(""), HubPages.home)
    }
}
