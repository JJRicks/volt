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
}
