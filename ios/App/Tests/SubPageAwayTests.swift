// Sub-pages close after a minute away (Android's markAway / expireAway with HubNav's rule), as the scene's phases drive
// it: a leave over a sub-page starts the clock, a return a minute or more later closes back to the subject, and the
// exceptions (setup, Volt's own sheets, a ride's details, a page that just opened another app) keep the stack.
import SwiftUI
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class SubPageAwayTests: XCTestCase {
    private var clock: Int64 = 100_000
    private var presenting = false
    private var away: SubPageAway!
    private var router: Router!

    override func setUp() {
        away = SubPageAway()
        away.now = { [unowned self] in self.clock }
        away.presenting = { [unowned self] in self.presenting }
        router = Router()
    }

    /// Volt leaves the screen (active → inactive → background), `seconds` pass, and it comes back.
    private func awayFor(_ ms: Int64) {
        away.phaseChanged(from: .active, to: .inactive, router: router)
        away.phaseChanged(from: .inactive, to: .background, router: router)
        clock += ms
        away.phaseChanged(from: .background, to: .inactive, router: router)
        away.phaseChanged(from: .inactive, to: .active, router: router)
    }

    func testAMinuteAwayClosesSubPagesToTheirSubject() {
        router.path = [.settings, .units]
        awayFor(59_999)
        XCTAssertEqual(router.path, [.settings, .units], "a short return keeps the stack")
        awayFor(60_000)
        XCTAssertEqual(router.path, [.settings], "a minute closes back to the subject")
        awayFor(600_000)
        XCTAssertEqual(router.path, [.settings], "a subject's own page stays")
        router.path = []
        awayFor(600_000)
        XCTAssertEqual(router.path, [], "Home is never forced")
    }

    /// #798 r1: Charge history is a page of the stack, opened by Battery's history card (its link's own value), so the
    /// minute counts it; its recordings and a recording's details are Android's ChargeHistoryDialog, which keeps the page.
    func testChargeHistoryOpensAsAPageTheMinuteCounts() {
        XCTAssertEqual(ChargeHistoryCardView.opens, Route(HubPages.batteryHistory))
        for page in [HubPages.batteryHistory, Route.chargeRecordingsPage, Route.chargeRecordingPage] {
            XCTAssertTrue(AreaRegistry.shared.hasPage(page), page)
        }
        router.path = [.battery, ChargeHistoryCardView.opens]
        awayFor(60_000)
        XCTAssertEqual(router.path, [.battery], "Charge history closes back to Battery & charging")
        router.path = [.battery, ChargeHistoryCardView.opens, .chargeRecordings("p")]
        awayFor(120_000)
        XCTAssertEqual(router.path, [.battery, ChargeHistoryCardView.opens, .chargeRecordings("p")], "the recordings list: a dialog on Android")
        XCTAssertEqual(SubPageAway.stack([.battery, ChargeHistoryCardView.opens, .chargeRecordings("p")]),
                       [HubPages.home, HubPages.battery, HubPages.batteryHistory, HubPages.batteryHistory])
    }

    /// The charge invite's two answers open Charge history through the router too (#798 round 2 P3), so the minute counts
    /// them; Record this charge is the same page, asking to record as it opens.
    func testTheChargeInviteOpensChargeHistoryAsAPageTheMinuteCounts() {
        XCTAssertEqual(ChargeInviteOpen.history.route, .batteryHistory)
        XCTAssertEqual(ChargeInviteOpen.record.route.page, HubPages.batteryHistory)
        XCTAssertNotEqual(ChargeInviteOpen.record.route, .batteryHistory, "it carries the ask to record")
        for open in [ChargeInviteOpen.history, .record] {
            router.path = [.battery, open.route]
            awayFor(60_000)
            XCTAssertEqual(router.path, [.battery], "Charge history closes back to Battery & charging")
        }
    }

    func testPagesOpenedThroughAnotherSubjectClose() {
        router.path = [.battery, .moreReadings, .dataStorage]
        awayFor(61_000)
        XCTAssertEqual(router.path, [.moreReadings], "Data's own page, its subject")
    }

    func testTheClockRunsFromTheFirstLeave() {
        router.path = [.service, .maintenance]
        away.phaseChanged(from: .active, to: .inactive, router: router)
        clock += 30_000
        away.phaseChanged(from: .inactive, to: .background, router: router)
        clock += 30_000
        away.phaseChanged(from: .background, to: .active, router: router)
        XCTAssertEqual(router.path, [.service], "the minute counts from leaving the screen")
        XCTAssertNil(away.awayAt, "the return stops the clock")
    }

    func testTheExceptionsKeepThePage() {
        router.path = [.ride, .rides, .rideDetail("r1")]
        awayFor(120_000)
        XCTAssertEqual(router.path, [.ride, .rides, .rideDetail("r1")], "a ride's details: Android's dialog over All rides")

        router.path = [.settings, .units]
        presenting = true
        awayFor(120_000)
        XCTAssertEqual(router.path, [.settings, .units], "Volt's own sheet or dialog showing (an editor's text)")
        presenting = false

        router.sheets["test"] = AnyHashable(1)
        awayFor(120_000)
        XCTAssertEqual(router.path, [.settings, .units], "an area's root sheet")
        router.sheets = [:]

        router.path = [.setup(.path)]
        awayFor(120_000)
        XCTAssertEqual(router.path, [.setup(.path)], "setup fills the window")
        router.path = [.settings, .scooters, .add]
        awayFor(120_000)
        XCTAssertEqual(router.path, [.settings, .scooters, .add], "Add a scooter is setup's flow")

        router.path = [.settings, .about]
        away.opened(URL(string: "volt-test-never-opened:")!)
        clock += 1_500
        awayFor(120_000)
        XCTAssertEqual(router.path, [.settings, .about], "a page that opened another app just before: kept for the return")
        clock += 5_000
        awayFor(120_000)
        XCTAssertEqual(router.path, [.settings], "the next plain leave: the clock runs again")
    }

    func testAClockThatWentBackwardsCloses() {
        router.path = [.settings, .developer]
        away.phaseChanged(from: .active, to: .background, router: router)
        clock -= 10
        away.phaseChanged(from: .background, to: .active, router: router)
        XCTAssertEqual(router.path, [.settings])
    }

    /// A restart opens Home: the iPhone keeps no page stack across launches (Android's fresh start, clearAway).
    func testARestartOpensHome() {
        XCTAssertEqual(Router().path, [])
        XCTAssertEqual(SubPageAway().awayAt, nil)
    }

    /// The iPhone's page ids map onto Android's stack.
    func testTheStackAsHubNavHoldsIt() {
        XCTAssertEqual(SubPageAway.stack([.ride, .rides, .rideDetail("r1")]),
                       [HubPages.home, HubPages.ride, HubPages.rideRides, HubPages.rideRides])
        XCTAssertTrue(SubPageAway.setupShowing([.settings, .scooters, .add]))
        XCTAssertFalse(SubPageAway.setupShowing([.settings, .scooters]))
    }
}
