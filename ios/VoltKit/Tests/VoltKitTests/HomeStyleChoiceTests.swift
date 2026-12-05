import XCTest
@testable import VoltKit

/// Home style's choice under Android's keys (HomeStyle.of, pickedOrigin), with the iPhone's seed for an absent style.
final class HomeStyleChoiceTests: XCTestCase {
    func testAStoredStyleReadsAsAndroidReadsIt() {
        XCTAssertFalse(HomeStyleChoice.isWidgets(stored: "clean", origin: nil))
        XCTAssertTrue(HomeStyleChoice.isWidgets(stored: "widgets", origin: "install"))
        XCTAssertTrue(HomeStyleChoice.isWidgets(stored: "anything", origin: nil), "HomeStyle.of: only \"clean\" is Clean")
        XCTAssertTrue(HomeStyleChoice.isWidgets(stored: "", origin: nil))
    }

    func testAnAbsentStyleFollowsTheInstallationsOrigin() {
        XCTAssertFalse(HomeStyleChoice.isWidgets(stored: nil, origin: nil), "a new iPhone installation: Clean")
        XCTAssertFalse(HomeStyleChoice.isWidgets(stored: nil, origin: "install"))
        XCTAssertTrue(HomeStyleChoice.isWidgets(stored: nil, origin: "update"), "HomeStyle.reseed: an earlier owner keeps Widgets")
    }

    func testAPickRecordsTheOriginOnce() {
        XCTAssertEqual(HomeStyleChoice.pickedOrigin(nil, styleStored: false), "install")
        XCTAssertEqual(HomeStyleChoice.pickedOrigin(nil, styleStored: true), "update")
        XCTAssertEqual(HomeStyleChoice.pickedOrigin("install", styleStored: true), "install")
        XCTAssertEqual(HomeStyleChoice.pickedOrigin("update", styleStored: false), "update")
        let writes = HomeStyleChoice.pick(widgets: true, storedStyle: nil, storedOrigin: nil)
        XCTAssertEqual(writes.map { $0.0 }, ["home_style", "home_style_origin"])
        XCTAssertEqual(writes.map { $0.1 }, ["widgets", "install"])
    }

    /// The launch seed: a new installation stores Clean with origin install (Android's new phone, setup's style skipped),
    /// so a pre-Hub restore meets what Android's restore rules expect (preHubRestoreGivesWidgets: unchosen, stored).
    func testSeed() {
        func pairs(_ p: [(String, String)]) -> [String] { p.map { $0.0 + "=" + $0.1 } }
        XCTAssertEqual(pairs(HomeStyleChoice.seed(storedStyle: nil, storedOrigin: nil)), ["home_style=clean", "home_style_origin=install"])
        XCTAssertEqual(pairs(HomeStyleChoice.seed(storedStyle: nil, storedOrigin: "install")), ["home_style=clean", "home_style_origin=install"])
        XCTAssertEqual(pairs(HomeStyleChoice.seed(storedStyle: nil, storedOrigin: "update")), ["home_style=widgets"], "HomeStyle.reseed")
        XCTAssertEqual(pairs(HomeStyleChoice.seed(storedStyle: "widgets", storedOrigin: nil)), [], "a stored style is left")
        XCTAssertEqual(pairs(HomeStyleChoice.seed(storedStyle: "clean", storedOrigin: "update")), [])
    }

    /// HomeStyleTest.setup: what setup's last step preselects.
    func testSetupsLastStepPreselects() {
        func choice(_ pending: String?, _ rerun: Bool, _ stored: String?) -> String {
            HomeStyleChoice.setupChoice(pending: pending, rerun: rerun, stored: stored)
        }
        XCTAssertEqual(choice(nil, false, nil), "clean", "A new install's setup preselects Clean")
        XCTAssertEqual(choice(nil, false, "clean"), "clean", "the iPhone's launch seed stored Clean: still Clean")
        XCTAssertEqual(choice(nil, true, "widgets"), "widgets", "A rerun preselects the current style")
        XCTAssertEqual(choice(nil, true, "clean"), "clean", "including Clean")
        XCTAssertEqual(choice(nil, true, nil), "widgets", "A rerun with no stored style shows what Home shows: Widgets")
        XCTAssertEqual(choice(nil, false, "widgets"), "widgets", "An earlier owner's stored style is kept")
        XCTAssertEqual(choice("widgets", false, nil), "widgets", "A pick on the step wins")
        XCTAssertEqual(choice("clean", true, "widgets"), "clean", "also on a rerun")
        XCTAssertEqual(choice("bogus", false, nil), "clean", "An unknown pick is ignored")
    }

    /// HomeStyleTest.picker: side by side as the mock-up, stacked only where a half is too narrow or the text very large.
    func testThePickersCardsSideBySide() {
        XCTAssertTrue(HomeStyleChoice.pickerSideBySide(width: 344, textScale: 1))
        XCTAssertTrue(HomeStyleChoice.pickerSideBySide(width: 344, textScale: 1.4))
        XCTAssertTrue(HomeStyleChoice.pickerSideBySide(width: 725, textScale: 1.4))
        XCTAssertTrue(HomeStyleChoice.pickerSideBySide(width: 412, textScale: 1))
        XCTAssertFalse(HomeStyleChoice.pickerSideBySide(width: 280, textScale: 1), "A 280 pt window: stacked")
        XCTAssertFalse(HomeStyleChoice.pickerSideBySide(width: 344, textScale: 2), "Very large text: stacked")
        XCTAssertTrue(HomeStyleChoice.pickerSideBySide(width: 344, textScale: .nan), "An unreadable scale counts as 1x")
        XCTAssertTrue(HomeStyleChoice.pickerSideBySide(width: 375, textScale: 1), "an iPhone SE")
        XCTAssertTrue(HomeStyleChoice.pickerSideBySide(width: 298, textScale: 1), "the narrowest side by side: 128 + 128 + 42")
        XCTAssertFalse(HomeStyleChoice.pickerSideBySide(width: 297.9, textScale: 1))
    }

    /// HomeStylePreview's samples: 82%, 31 mi (50 km), 1,248 mi (2,008 km), 412 W, 31 °C (88 °F), 96%.
    func testThePreviewsSamples() {
        let miles = HomeStylePreviewSamples(units: "mi", temperature: "c")
        XCTAssertEqual([miles.charge, miles.range, miles.odometer, miles.power, miles.temperature, miles.health],
                       ["82%", "31 mi", "1,248 mi", "412 W", "31 °C", "96%"])
        let km = HomeStylePreviewSamples(units: "km", temperature: "f")
        XCTAssertEqual([km.range, km.odometer, km.temperature], ["50 km", "2,008 km", "88 °F"])
        XCTAssertEqual(HomeStylePreviewSamples(units: "dual", temperature: "c").range, "31 mi", "both units: miles, as Android's preview")
    }
}

