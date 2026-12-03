// Android's HomeStyle What's new rules (HomeStyleTest's whatsNew cases), and what they give on the iPhone: every
// installation's origin is "install", so only a restore's notice can make the sheet due.

import XCTest
@testable import VoltKit

final class WhatsNewRulesTests: XCTestCase {
    func testTheDecision() {
        XCTAssertTrue(WhatsNewRules.updateDue(origin: "update", shown: false))
        XCTAssertFalse(WhatsNewRules.updateDue(origin: "update", shown: true))
        XCTAssertFalse(WhatsNewRules.updateDue(origin: "install", shown: false), "a fresh installation never sees the update's sheet")
        XCTAssertFalse(WhatsNewRules.updateDue(origin: nil, shown: false))
        XCTAssertTrue(WhatsNewRules.shows(origin: "install", shown: true, restoredNotice: true, onboardingShowing: false, riding: false, onHome: true, resumed: true),
                      "a restore's notice, whatever the origin")
        for (onboarding, riding, home, resumed) in [(true, false, true, true), (false, true, true, true), (false, false, false, true), (false, false, true, false)] {
            XCTAssertFalse(WhatsNewRules.shows(origin: "update", shown: false, restoredNotice: true, onboardingShowing: onboarding, riding: riding,
                                               onHome: home, resumed: resumed))
        }
        XCTAssertFalse(WhatsNewRules.backgroundNotice(origin: "update", autoRecordOn: false, legacyNotice: nil, restoredNotice: true), "nothing to tell")
        XCTAssertTrue(WhatsNewRules.backgroundNotice(origin: "install", autoRecordOn: true, legacyNotice: nil, restoredNotice: true))
        XCTAssertTrue(WhatsNewRules.backgroundNotice(origin: "update", autoRecordOn: true, legacyNotice: "due", restoredNotice: false))
        XCTAssertFalse(WhatsNewRules.backgroundNotice(origin: "update", autoRecordOn: true, legacyNotice: "done", restoredNotice: false))
        XCTAssertFalse(WhatsNewRules.backgroundNotice(origin: "install", autoRecordOn: true, legacyNotice: nil, restoredNotice: false))
        XCTAssertTrue(WhatsNewRules.offerSwitch(chosen: false, storedStyleIsClean: false))
        XCTAssertFalse(WhatsNewRules.offerSwitch(chosen: true, storedStyleIsClean: false) || WhatsNewRules.offerSwitch(chosen: false, storedStyleIsClean: true))
        XCTAssertTrue(WhatsNewRules.showsSheet(chosen: true, offer: false, backgroundNotice: true, hasNotes: true))
        XCTAssertFalse(WhatsNewRules.showsSheet(chosen: true, offer: true, backgroundNotice: false, hasNotes: true), "a chosen style: the notice only")
        XCTAssertTrue(WhatsNewRules.showsSheet(chosen: false, offer: false, backgroundNotice: false, hasNotes: true))
        XCTAssertFalse(WhatsNewRules.showsSheet(chosen: false, offer: false, backgroundNotice: false, hasNotes: false), "a sheet holding nothing")
        XCTAssertTrue(WhatsNewRules.settled(chosen: true, backgroundNotice: false))
        XCTAssertFalse(WhatsNewRules.settled(chosen: true, backgroundNotice: true) || WhatsNewRules.settled(chosen: false, backgroundNotice: false))
        XCTAssertEqual(WhatsNewRules.sections(offer: true, backgroundNotice: true, hasNotes: true), ["notice", "offer", "notes"])
        XCTAssertEqual(WhatsNewRules.sections(offer: false, backgroundNotice: false, hasNotes: true), ["notes"])
        XCTAssertTrue(WhatsNewRules.answered(byPerson: true, acted: false) && WhatsNewRules.answered(byPerson: false, acted: true))
        XCTAssertFalse(WhatsNewRules.answered(byPerson: false, acted: false), "Volt's own dismissal records nothing")
        XCTAssertEqual(WhatsNewRules.restoredNoticeKey, HomeRestore.RESTORED_NOTICE_KEY, "the key the restore writes")
    }
}
