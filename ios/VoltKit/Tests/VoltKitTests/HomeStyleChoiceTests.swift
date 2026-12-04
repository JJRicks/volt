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
}
