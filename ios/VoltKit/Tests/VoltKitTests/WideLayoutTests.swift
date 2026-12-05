import XCTest
@testable import VoltKit

/// WideLayout and PageColumn: tests/WideLayoutTest.java and tests/PageColumnTest.java, case for case, then the iPhone
/// Duo's windows (work/ios-port/IPHONE-DUO-RESEARCH.md) and TextScale.combined.
final class WideLayoutTests: XCTestCase {
    private func wide(_ w: Int, _ s: Float) -> Bool { WideLayout.wide(widthDp: w, textScale: s) }

    // MARK: WideLayoutTest.java

    func testReleaseSweepWideSize() {
        XCTAssertTrue(wide(725, 1.0), "725 dp at 1.0x keeps the wide layout")
        XCTAssertFalse(wide(725, 1.15), "725 dp at 1.15x (630 text-dp) uses the phone layout")
        XCTAssertFalse(wide(725, 1.3), "725 dp at 1.3x (558 text-dp) uses the phone layout")
        XCTAssertFalse(wide(725, 1.4), "725 dp at 1.4x (518 text-dp) uses the phone layout")
        XCTAssertTrue(wide(725, 1.0 * 1.0) && !wide(725, 1.4 * 1.0) && !wide(725, 1.0 * 1.4),
                      "Text size and system font scale count alike")
    }

    func testThresholdEdges() {
        XCTAssertTrue(wide(650, 1.0), "650 dp at 1.0x is exactly the threshold: wide")
        XCTAssertFalse(wide(649, 1.0), "649 dp at 1.0x: phone")
        XCTAssertTrue(wide(910, 1.4), "910 dp at 1.4x is exactly 650 text-dp: wide")
        XCTAssertFalse(wide(909, 1.4), "909 dp at 1.4x: phone")
        XCTAssertTrue(wide(748, 1.15) && !wide(747, 1.15), "1.15x edge sits at 747.5 dp")
    }

    func testPhoneWidthsAndSmallText() {
        for scale: Float in [0.75, 0.8, 1.0, 1.4, 1.8] {
            XCTAssertFalse(wide(411, scale), "411 dp phone at \(scale)x stays phone")
        }
        XCTAssertFalse(wide(600, 0.8), "Small text never turns a 600 dp window wide")
        XCTAssertTrue(wide(650, 0.75), "Small text never takes the wide layout away")
    }

    func testBadInput() {
        XCTAssertTrue(wide(725, .nan) && !wide(0, 1), "Invalid scale counts as 1x")
        XCTAssertTrue(wide(725, .infinity), "An infinite scale counts as 1x too (not finite)")
    }

    // MARK: PageColumnTest.java

    private func side(_ w: Int, _ s: Float) -> Int { PageColumn.sideDp(widthDp: w, textScale: s) }

    func testColumnSides() {
        XCTAssertEqual(side(344, 1), 0, "344 dp, 1x: the phone's page is untouched")
        XCTAssertEqual(side(344, 1.4), 0, "344 dp, 1.4x: untouched")
        XCTAssertEqual(side(725, 1), 42, "725 dp, 1x: a 640 dp column, 42 dp a side")
        XCTAssertEqual(side(725, 1.4), 0, "725 dp, 1.4x: the column grows with the text, so the page keeps the window")
        XCTAssertEqual(side(850, 1), 105, "850 dp, 1x: 105 dp a side")
        XCTAssertEqual(side(1280, 1), 320, "1280 dp: 320 dp a side")
        XCTAssertEqual(side(910, 1.4), 7, "910 dp at 1.4x: an 896 dp column")
        XCTAssertTrue(side(640, 1) == 0 && side(641, 1) == 0 && side(642, 1) == 1, "the edge")
        XCTAssertTrue(side(0, 1) == 0 && side(-5, 1) == 0, "no window, no space")
    }

    func testColumnWidths() {
        XCTAssertTrue(PageColumn.maxDp(textScale: 1) == 640 && PageColumn.maxDp(textScale: 1.4) == 896, "1.4x text: a 1.4 times wider column")
        XCTAssertEqual(PageColumn.maxDp(textScale: 0.85), 640, "smaller text never narrows it")
        XCTAssertTrue(PageColumn.maxDp(textScale: .nan) == 640 && PageColumn.maxDp(textScale: 9) == 1280, "odd scales stay sane")
    }

    func testCappedPages() {
        for page in [HubPages.settings, HubPages.settingsHome, HubPages.battery, HubPages.controls, HubPages.lights,
                     HubPages.security, HubPages.service, HubPages.ride, HubPages.rideRecording, HubPages.search] {
            XCTAssertTrue(PageColumn.capped(page), "\(page) keeps to the column")
        }
        for page in [HubPages.home, HubPages.data, HubPages.rideRides, HubPages.serviceMaintenance] as [String?] + [nil] {
            XCTAssertFalse(PageColumn.capped(page), "\(page ?? "nil") keeps the window")
        }
    }

    // MARK: The iPhone Duo (simulator, Dec 5 2026: outer 466 × 678, open 951 × 669, open upright 669 × 951)

    func testDuoWindows() {
        XCTAssertFalse(wide(466, 1), "folded: always the phone layout")
        XCTAssertFalse(wide(466, 0.75), "folded, small text: still phone")
        XCTAssertTrue(wide(669, 1), "open upright at default text: wide (669 ≥ 650)")
        XCTAssertTrue(wide(669, 1.029), "open upright: wide up to 1.029x (669 / 650 = 1.0292)")
        XCTAssertFalse(wide(669, 1.03), "open upright: one step of larger text keeps the phone layout")
        XCTAssertTrue(wide(951, 1.46), "open sideways: wide up to 1.46x")
        XCTAssertFalse(wide(951, 1.47), "open sideways at 1.47x: phone")
        XCTAssertEqual(side(951, 1), 155, "open sideways: a 640 column, 155 a side")
        XCTAssertEqual(side(669, 1), 14, "open upright: a 640 column, 14 a side")
        XCTAssertEqual(side(466, 1), 0, "folded: the window")
    }

    // MARK: TextScale.combined (Ui.wideLayout's textScale * fontScale)

    func testCombinedScale() {
        XCTAssertEqual(TextScale.combined(voltTextSize: 1, systemScale: 1), 1)
        XCTAssertEqual(TextScale.combined(voltTextSize: 1.4, systemScale: 1), 1.4, accuracy: 1e-6)
        XCTAssertEqual(TextScale.combined(voltTextSize: 1, systemScale: 1.4), 1.4, accuracy: 1e-6)
        XCTAssertEqual(TextScale.combined(voltTextSize: 1.2, systemScale: 1.25), 1.5, accuracy: 1e-6)
        XCTAssertEqual(TextScale.combined(voltTextSize: 3, systemScale: 1), 1.8, accuracy: 1e-6, "Volt's Text size clamps to 1.8 (Ui)")
        XCTAssertEqual(TextScale.combined(voltTextSize: 0.5, systemScale: 1), 0.75, accuracy: 1e-6, "and to 0.75")
        XCTAssertEqual(TextScale.combined(voltTextSize: .nan, systemScale: 1), TextSize.fallback, "an unreadable Text size draws at 1")
        XCTAssertEqual(TextScale.combined(voltTextSize: 1, systemScale: .nan), 1, "an unreadable system scale counts as 1")
        XCTAssertEqual(TextScale.combined(voltTextSize: 1, systemScale: 0), 1, "and so does zero")
        // The combined scale feeds the rules as Android's does: 725 dp at Text size 1.15 is the phone layout.
        XCTAssertFalse(wide(725, TextScale.combined(voltTextSize: 1.15, systemScale: 1)))
        XCTAssertTrue(wide(725, TextScale.combined(voltTextSize: 0.75, systemScale: 1)))
    }
}
