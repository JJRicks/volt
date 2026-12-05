// Battery & charging's charge invite on the iPhone (ChargeInviteViews; MainActivity.chargeInviteBanner,
// ChargeInviteSheet.java, MoreScreen.openHeld): the sheet's points name the controls they point to, the card's chart
// tile gives way before a word would break, and the sheet's Record this charge asks the row's question only when a
// recording can start, saying why not otherwise. No real time.

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class ChargeInviteTests: XCTestCase {
    func testTheSheetsPointsNameTheirControls() {
        let steps = L.chargeInviteSteps
        XCTAssertEqual(steps.count, 5, "HubText.chargeInviteSteps' five points")
        XCTAssertTrue(steps[0].contains(L.recordThisCharge) && steps[0].contains(L.autoRecord), steps[0])
        XCTAssertTrue(steps[2].contains("100%") && !steps[2].contains("%%"), steps[2])
        // Charge history & recordings' Email to Volt, as Android's (#780 r2).
        XCTAssertTrue(steps[4].contains(L.chargeHistoryPageTitle) && steps[4].contains(L.chargeSendRow), steps[4])
        XCTAssertEqual(L.chargeSendRow, TextCatalog.string("compat_email"))
        for step in steps { XCTAssertFalse(step.contains("%1$") || step.contains("%2$"), step) }
        XCTAssertFalse(L.chargeInviteTitle.isEmpty)
        XCTAssertFalse(L.chargeInviteHide.isEmpty)
    }

    func testTheChartTileGivesWayBeforeAWordBreaks() {
        // Unmeasured, or a phone's width at the default size: the tile shows.
        XCTAssertTrue(ChargeInviteBanner.tileFits(width: 0, title: L.chargeInviteTitle, body: L.chargeInviteBody, typeSize: .large))
        XCTAssertTrue(ChargeInviteBanner.tileFits(width: 343, title: L.chargeInviteTitle, body: L.chargeInviteBody, typeSize: .large))
        // A word wider than the room beside the tile and the X: the tile goes.
        let long = String(repeating: "W", count: 40)
        XCTAssertFalse(ChargeInviteBanner.tileFits(width: 343, title: long, body: L.chargeInviteBody, typeSize: .large))
        XCTAssertFalse(ChargeInviteBanner.tileFits(width: 343, title: L.chargeInviteTitle, body: long, typeSize: .large))
        // The room is the card less its padding (14 + 4), the tile (36 + 12) and the X (48).
        let font = VoltType.inviteTitle.uiFont(.large)
        let word = ChargeInviteBanner.widestWord("charge", font)
        XCTAssertGreaterThan(word, 0)
        XCTAssertTrue(ChargeInviteBanner.tileFits(width: word + 114, title: "charge", body: "", typeSize: .large))
        XCTAssertFalse(ChargeInviteBanner.tileFits(width: word + 113, title: "charge", body: "", typeSize: .large))
        // Larger text needs more room for the same words.
        XCTAssertGreaterThan(ChargeInviteBanner.widestWord("charge", VoltType.inviteTitle.uiFont(.accessibility3)), word)
    }

    func testRecordThisChargeAsksOnlyWhenARecordingCanStart() {
        let can = ChargeHistoryPage.recordOnOpen(recording: false, unavailable: nil, scooterChosen: true)
        XCTAssertTrue(can.ask)
        XCTAssertNil(can.message)
        // Refused: the reason now, no question.
        let refused = ChargeHistoryPage.recordOnOpen(recording: false, unavailable: "Connect your scooter", scooterChosen: true)
        XCTAssertFalse(refused.ask)
        XCTAssertEqual(refused.message, "Connect your scooter")
        // Already recording: nothing (the row flashes; its status line is the recording's).
        let recording = ChargeHistoryPage.recordOnOpen(recording: true, unavailable: "anything", scooterChosen: true)
        XCTAssertFalse(recording.ask)
        XCTAssertNil(recording.message)
        // No scooter: the row's own answer.
        let none = ChargeHistoryPage.recordOnOpen(recording: false, unavailable: nil, scooterChosen: false)
        XCTAssertFalse(none.ask)
        XCTAssertEqual(none.message, L.chooseScooterFirst)
    }

    /// #812 r F01: the invite's Record this charge asks once per opening of its page, held by the router, so a rebuilt
    /// page stack (Settings › Text size or Language) never asks again; opening it again later asks again.
    func testRecordThisChargeAsksOncePerOpening() {
        let router = Router()
        XCTAssertFalse(router.once(.batteryHistoryRecord), "not in the stack")
        router.path = [.batteryHistoryRecord]
        XCTAssertTrue(router.once(.batteryHistoryRecord), "the first appearance asks")
        XCTAssertFalse(router.once(.batteryHistoryRecord), "a rebuilt page doesn't")
        router.path = router.path
        XCTAssertFalse(router.once(.batteryHistoryRecord), "the same stack set again doesn't either")
        router.path = []
        router.path = [.batteryHistoryRecord]
        XCTAssertTrue(router.once(.batteryHistoryRecord), "a new opening asks again")
    }

    /// #825 r1: Record this charge's question is the router's, over the whole app, so a rebuilt page stack (the phone's
    /// text size, Language) keeps it open; it counts as a sheet up for the away rule and What's new.
    func testRecordThisChargesQuestionIsTheRouters() {
        let router = Router()
        XCTAssertFalse(router.chargeRecordAsking)
        router.chargeRecordAsking = true
        XCTAssertTrue(router.chargeRecordAsking)
        XCTAssertFalse(router.sheets.isEmpty)
        router.path = [.batteryHistory]
        router.path = [.batteryHistory]
        XCTAssertTrue(router.chargeRecordAsking, "the page stack set again keeps it")
        router.chargeRecordAsking = false
        XCTAssertTrue(router.sheets.isEmpty)
    }

    /// #835 r1: the question over the whole app says a refused or failed start on the app's message line, as Home's
    /// does, since Charge history's status line may be gone or off screen by then.
    @MainActor func testRecordThisChargesRootQuestionSaysARefusalOnTheMessageLine() {
        let suite = "charge-question-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer { settings.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        ChargeRecordRootSheet.refused(model)("Connect your scooter")
        XCTAssertEqual(model.rides.message?.text, "Connect your scooter")
    }

    /// #853 r1: Home's estimate tip opens the same question over the whole app (the router's), so a notice's route
    /// closes it too; Charge history follows the tip as before.
    func testHomesTipOpensTheQuestionOverTheWholeApp() {
        let router = Router()
        var hidden: [ChargeEstimateTip.Tip] = []
        EstimateTipAfter.record.follow(router: router) { hidden.append($0) }
        XCTAssertTrue(router.chargeRecordAsking)
        XCTAssertEqual(router.path, [])
        router.chargeRecordAsking = false
        EstimateTipAfter.history.follow(router: router) { hidden.append($0) }
        XCTAssertEqual(router.path, [.batteryHistory])
        XCTAssertFalse(router.chargeRecordAsking)
        XCTAssertTrue(hidden.isEmpty)
    }

    /// #853 r1: Start with another scooter (or none) than when the question opened says so, as MoreScreen's
    /// moreDevScooterChanged toast does, and starts nothing.
    func testTheQuestionSaysTheScooterChanged() {
        XCTAssertFalse(RecordChargeSheet.scooterChanged(opened: "a", active: "a"))
        XCTAssertTrue(RecordChargeSheet.scooterChanged(opened: "a", active: "b"))
        XCTAssertTrue(RecordChargeSheet.scooterChanged(opened: "a", active: nil))
        XCTAssertTrue(RecordChargeSheet.scooterChanged(opened: nil, active: "a"))
        XCTAssertEqual(L.scooterChangedReopen, TextCatalog.string("more_dev_scooter_changed"))
    }
}
