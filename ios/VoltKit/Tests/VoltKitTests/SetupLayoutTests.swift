import XCTest
@testable import VoltKit

/// The setup guide's sizes and rules (SetupLayout) against OnboardingScreen.java's: scaffold() and header() (step
/// numbers, Skip/Cancel, the seven segments), option() (the path cards), Hero.onDraw, features(), connectScooter's
/// updater and done(). Each expectation is the Java's own expression, evaluated by hand at the stated inputs.
final class SetupLayoutTests: XCTestCase {
    // number(step): PATH 0, IMPORT/IDENTITY 5, NEARBY 6 (no iPhone page), CONNECT 7, WELCOME/DONE 0.
    func testStepNumbersAsNumber() {
        XCTAssertEqual(SetupLayout.number(.path), 0)
        for page in [SetupLayout.Page.qr, .identity, .newKey, .ownerFile] { XCTAssertEqual(SetupLayout.number(page), 5, "\(page)") }
        XCTAssertEqual(SetupLayout.number(.connect), 7)
        XCTAssertEqual(SetupLayout.number(.welcome), 0)
        XCTAssertEqual(SetupLayout.number(.done), 0)
        // welcome() and done() call scaffold(false); every other step scaffold(true).
        XCTAssertFalse(SetupLayout.hasHeader(.welcome)); XCTAssertFalse(SetupLayout.hasHeader(.done))
        for page in [SetupLayout.Page.path, .qr, .identity, .newKey, .ownerFile, .connect] { XCTAssertTrue(SetupLayout.hasHeader(page)) }
    }

    // header(): the path page ends with Skip (first run) or Cancel (KEY_RERUN), other steps with "n/7" when n > 0.
    func testHeaderEnd() {
        XCTAssertEqual(SetupLayout.end(.path, rerun: false), .skip)
        XCTAssertEqual(SetupLayout.end(.path, rerun: true), .cancel)
        XCTAssertEqual(SetupLayout.end(.identity, rerun: true), .counter(5))
        XCTAssertEqual(SetupLayout.end(.connect, rerun: false), .counter(7))
        XCTAssertEqual(SetupLayout.end(.done, rerun: false), .none)
        XCTAssertEqual(TextCatalog.string("onboarding_step_counter", 5), "5/7")
        XCTAssertEqual(SetupLayout.backSide, 48); XCTAssertEqual(SetupLayout.backIcon, 20)
        XCTAssertEqual(SetupLayout.barHeight, 24); XCTAssertEqual(SetupLayout.barGap, 12)
        XCTAssertEqual(SetupLayout.endMinWidth, 34); XCTAssertEqual(SetupLayout.counterSize, 12.5)
    }

    // Progress.onDraw: k < current accent, k == current half, else raised; w = (width - gap * 6) / 7.
    func testProgressSegments() {
        XCTAssertEqual(SetupLayout.segments(current: 0), Array(repeating: .empty, count: 7))
        XCTAssertEqual(SetupLayout.segments(current: 5), [.full, .full, .full, .full, .half, .empty, .empty])
        XCTAssertEqual(SetupLayout.segments(current: 7), [.full, .full, .full, .full, .full, .full, .half])
        // At 393 pt: 393 - 2 * 20 (page sides) - 48 (back) - 2 * 12 - 34 (counter's least) = 247 for the bar.
        XCTAssertEqual(SetupLayout.segmentWidth(247), (247 - 4 * 6) / 7)
        XCTAssertEqual(SetupLayout.segmentHeight, 5); XCTAssertEqual(SetupLayout.segmentGap, 4)
    }

    func testScaffold() {
        XCTAssertEqual(SetupLayout.maxWidth, 560)
        XCTAssertEqual([SetupLayout.pageSide, SetupLayout.pageTop, SetupLayout.pageBottom], [20, 8, 14])
        XCTAssertEqual(SetupLayout.contentTop(header: true), 16); XCTAssertEqual(SetupLayout.contentTop(header: false), 8)
        XCTAssertEqual(SetupLayout.contentBottom, 16); XCTAssertEqual(SetupLayout.footerTop, 4)
        XCTAssertEqual(SetupLayout.headingSize(big: true), 32); XCTAssertEqual(SetupLayout.headingSize(big: false), 26)
        XCTAssertEqual(SetupLayout.paragraphSize, 14.5); XCTAssertEqual(SetupLayout.paragraphTop, 12)
        XCTAssertEqual(SetupLayout.fineSize, 12); XCTAssertEqual(SetupLayout.fineTop, 14)
        XCTAssertEqual(SetupLayout.primaryText, 16); XCTAssertEqual(SetupLayout.primaryMinHeight, 56)
        XCTAssertEqual(SetupLayout.linkText, 14.5); XCTAssertEqual(SetupLayout.linkMinHeight, 48)
    }

    func testPathCards() {
        XCTAssertEqual(SetupLayout.optionPadding, 14); XCTAssertEqual(SetupLayout.optionMinHeight, 76)
        XCTAssertEqual(SetupLayout.optionRadius, 20); XCTAssertEqual(SetupLayout.optionStroke, 1.5)
        XCTAssertEqual(SetupLayout.optionSquare, 46); XCTAssertEqual(SetupLayout.optionSquareRadius, 13)
        XCTAssertEqual(SetupLayout.optionIcon, 22); XCTAssertEqual(SetupLayout.optionTitle, 16)
        XCTAssertEqual(SetupLayout.optionDetail, 12.5); XCTAssertEqual(SetupLayout.optionDetailTop, 4)
        XCTAssertEqual(SetupLayout.optionWordsLead, 14); XCTAssertEqual(SetupLayout.optionWordsTrail, 10)
        XCTAssertEqual(SetupLayout.optionRadio, 22); XCTAssertEqual(SetupLayout.optionGap, 10); XCTAssertEqual(SetupLayout.optionsTop, 16)
        XCTAssertEqual(SetupLayout.chipText, 11.5); XCTAssertEqual(SetupLayout.chipPaddingH, 9)
        XCTAssertEqual(SetupLayout.chipPaddingV, 3); XCTAssertEqual(SetupLayout.chipBelow, 6)
        XCTAssertEqual(SetupLayout.optionBlend(dark: true), 0.09); XCTAssertEqual(SetupLayout.optionBlend(dark: false), 0.06)
        // blend(): Math.round(c * (1 - a) + o * a) per channel, on Ui's surface and accent.
        XCTAssertEqual(SetupLayout.blend(0xFFFFFF, 0xD3252A, 0.06), 0xFCF2F2)
        XCTAssertEqual(SetupLayout.blend(0x1F201E, 0xE32B2F, 0.09), 0x312120)
        XCTAssertEqual(SetupLayout.blend(0x000000, 0xFFFFFF, 0.5), 0x808080, "127.5 rounds up")
        // Only the first route carries "Recommended" (WEBADB's chip; the iPhone's QR code holds its slot).
        XCTAssertEqual(SetupFlow.paths().filter(SetupLayout.recommended), [.qr])
        XCTAssertEqual(TextCatalog.string("onboarding_path_recommended"), "Recommended")
    }

    // done(): a made key's hero is min(250, screenHeightDp / 3) (integer division); otherwise 250.
    func testHeroHeight() {
        XCTAssertEqual(SetupLayout.heroHeight(madeKey: false, screenHeight: 600), 250)
        XCTAssertEqual(SetupLayout.heroHeight(madeKey: true, screenHeight: 932), 250)
        XCTAssertEqual(SetupLayout.heroHeight(madeKey: true, screenHeight: 667), 222, "667 / 3 = 222 in Java's ints")
        XCTAssertEqual(SetupLayout.heroHeight(madeKey: true, screenHeight: 500), 166)
        XCTAssertEqual(SetupLayout.heroGap, 18)
    }

    // Hero.onDraw at 353 x 250 dp (393 pt less the 20 dp sides) with the UT5 MAX photo's 3:4 aspect.
    func testHeroGeometry() {
        let w = 353.0, h = 250.0, aspect = 0.75
        let g = SetupLayout.hero(width: w, height: h, photoAspect: aspect)
        XCTAssertEqual(g.glowX, w / 2); XCTAssertEqual(g.glowY, h - 30); XCTAssertEqual(g.glowRadius, min(w * 0.36, 150))
        let height = h - 12, width = height * aspect
        XCTAssertEqual(g.photo, SetupLayout.Rect(x: w / 2 - width / 2, y: h - 4 - height, width: width, height: height))
        XCTAssertEqual(g.badgeRadius, 24)
        XCTAssertEqual(g.badgeX, min(w - 24 - 8, (w / 2 + width / 2) - 24 * 0.6))
        XCTAssertEqual(g.badgeY, (h - 4 - height) + 24 + 18)
        // A photo wider than the view is fitted to its width.
        let wide = SetupLayout.hero(width: 200, height: 250, photoAspect: 2)
        XCTAssertEqual(wide.photo?.width, 200); XCTAssertEqual(wide.photo?.height, 100)
        // No photo: the badge sits by the centre (imageRight = cx + 60, imageTop = 8).
        let none = SetupLayout.hero(width: w, height: h, photoAspect: nil)
        XCTAssertNil(none.photo)
        XCTAssertEqual(none.badgeX, min(w - 32, w / 2 + 60 - 14.4)); XCTAssertEqual(none.badgeY, 8 + 24 + 18)
        XCTAssertEqual(SetupLayout.glowAlpha(dark: true), 150); XCTAssertEqual(SetupLayout.glowAlpha(dark: false), 95)
    }

    // features(): lock, tune, battery, rides; their words from the catalog.
    func testWelcomeTiles() {
        XCTAssertEqual(SetupLayout.tiles.map(\.icon), ["lock", "tune", "battery", "rides"])
        XCTAssertEqual(SetupLayout.tiles.map { TextCatalog.string($0.key) }, ["Lock", "Settings", "Battery", "Rides"])
        XCTAssertEqual(SetupLayout.tileGap, 8); XCTAssertEqual(SetupLayout.tilesTop, 16)
        XCTAssertEqual([SetupLayout.tilePaddingH, SetupLayout.tilePaddingTop, SetupLayout.tilePaddingBottom], [4, 12, 10])
        XCTAssertEqual(SetupLayout.tileRadius, 16); XCTAssertEqual(SetupLayout.tileIcon, 22)
        XCTAssertEqual(SetupLayout.tileLabel, 12.5); XCTAssertEqual(SetupLayout.tileLabelTop, 6)
        XCTAssertEqual(SetupLayout.restoreTop, 8)
    }

    // connectScooter's updater: title, Connect/Try again, Cancel, Set up another way.
    func testConnectStep() {
        XCTAssertFalse(SetupLayout.connectRetitled(progress: 0, hasScooter: true))
        XCTAssertTrue(SetupLayout.connectRetitled(progress: 1, hasScooter: true))
        XCTAssertFalse(SetupLayout.connectRetitled(progress: 3, hasScooter: false))
        let trying = SetupLayout.connectFooter(busy: true, tried: true, refusedMadeKey: false)
        XCTAssertEqual(trying, .init(connect: false, tryAgain: true, cancel: true, otherWay: false))
        let stopped = SetupLayout.connectFooter(busy: false, tried: true, refusedMadeKey: false)
        XCTAssertEqual(stopped, .init(connect: true, tryAgain: true, cancel: false, otherWay: false))
        let refused = SetupLayout.connectFooter(busy: false, tried: true, refusedMadeKey: true)
        XCTAssertEqual(refused, .init(connect: true, tryAgain: true, cancel: false, otherWay: true))
        // otherWay waits until the attempt is over, as Motion.reveal(otherWay, !busy && ... && refusedNewKey).
        XCTAssertFalse(SetupLayout.connectFooter(busy: true, tried: true, refusedMadeKey: true).otherWay)
        XCTAssertFalse(SetupLayout.connectFooter(busy: false, tried: false, refusedMadeKey: false).tryAgain)
        XCTAssertEqual(SetupLayout.checklistTop, 18); XCTAssertEqual(SetupLayout.checklistRowMin, 56)
        XCTAssertEqual(SetupLayout.checklistDot, 22); XCTAssertEqual(SetupLayout.checklistLabel, 15)
        XCTAssertEqual(SetupLayout.statusSize, 12); XCTAssertEqual(SetupLayout.statusTop, 14)
        XCTAssertEqual(TextCatalog.string("onboarding_connect_connecting", "Commuter"), "Connecting to Commuter…")
        XCTAssertEqual(TextCatalog.string("common_try_again"), "Try again")
    }

    // done(): Back up Volt pinned above Go to Home for a made key, in the page for another set-up scooter.
    func testBackupPlace() {
        XCTAssertEqual(SetupLayout.backupPlace(madeKey: true, configured: true), .footer)
        XCTAssertEqual(SetupLayout.backupPlace(madeKey: false, configured: true), .content)
        XCTAssertEqual(SetupLayout.backupPlace(madeKey: false, configured: false), .none)
        XCTAssertEqual(SetupLayout.backupMinHeight, 54); XCTAssertEqual(SetupLayout.backupGroupTop, 18)
        XCTAssertEqual(SetupLayout.madeNoteSize, 13); XCTAssertEqual(SetupLayout.madeNoteTop, 6); XCTAssertEqual(SetupLayout.madeNoteBelow, 12)
        XCTAssertEqual(TextCatalog.string("onboarding_done_backup"), "Back up Volt")
        XCTAssertEqual(SetupLayout.keyTitleSize, 21)
    }
}
