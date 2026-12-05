import SwiftUI
import UIKit
import VoltKit
import XCTest
@testable import Volt

/// iPhone Duo P2: VoltPage keeps a capped page to PageColumn's 640 pt column on a wide window (the Duo open is 951 pt
/// wide), centred; Home, Data, All rides and Maintenance keep the window; a phone-width window is untouched.
@MainActor
final class PageColumnAppTests: XCTestCase {
    private final class Box { var width: CGFloat = -1; var minX: CGFloat = -1 }
    private var savedFactor: CGFloat = 1

    // Volt's Text size and Dynamic Type pinned at 1x (the page under test sets .large), so a simulator with a larger
    // saved text size can't move the column.
    override func setUp() {
        super.setUp()
        savedFactor = VoltTextScale.factor
        VoltTextScale.factor = 1
    }

    override func tearDown() {
        VoltTextScale.factor = savedFactor
        super.tearDown()
    }

    /// The width and left edge (in the window) a full-width row gets on a VoltPage for `page` in a window `width` wide.
    /// (Pages are given as routed ids, as AreaRegistry gives them: a `page` argument also shows the connection line,
    /// which needs the app's model.)
    private func row(routed: String?, window width: CGFloat, typeSize: DynamicTypeSize = .large) -> (width: CGFloat, minX: CGFloat) {
        let box = Box()
        let probe = Color.clear.frame(maxWidth: .infinity, minHeight: 10, maxHeight: 10)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.width = $0.width; box.minX = $0.minX }
        let page = VoltPage(title: "Page") { probe }.environment(\.searchPage, routed).environment(\.dynamicTypeSize, typeSize)
        host(page, width: width) { box.width >= 0 }
        return (box.width, box.minX)
    }

    private func host<V: View>(_ view: V, width: CGFloat, until ready: () -> Bool) {
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 700))
        w.rootViewController = UIHostingController(rootView: view)
        w.makeKeyAndVisible()
        for _ in 0..<50 where !ready() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        w.isHidden = true
    }

    private let side = VoltMetrics.pageSide

    func testCappedPageKeepsToTheColumnOnTheOpenDuo() {
        let r = row(routed: HubPages.battery, window: 951)
        XCTAssertEqual(r.width, 640 - 2 * side, accuracy: 0.5, "a 640 pt column, its own side padding included")
        XCTAssertEqual(r.minX, (951 - 640) / 2 + side, accuracy: 1, "centred")
    }

    func testRoutedPageIdCountsToo() {
        // Settings' pages pass no `page`; AreaRegistry gives every routed page its id (\.searchPage).
        XCTAssertEqual(row(routed: HubPages.settings, window: 951).width, 640 - 2 * side, accuracy: 0.5)
    }

    func testUncappedPagesKeepTheWindow() {
        XCTAssertEqual(row(routed: HubPages.data, window: 951).width, 951 - 2 * side, accuracy: 0.5, "Data has panes of its own")
        XCTAssertEqual(row(routed: HubPages.rideRides, window: 951).width, 951 - 2 * side, accuracy: 0.5)
        XCTAssertEqual(row(routed: nil, window: 951).width, 951 - 2 * side, accuracy: 0.5, "no page: no cap")
    }

    func testPhoneWidthsAreUntouched() {
        for width: CGFloat in [402, 466, 640] {
            XCTAssertEqual(row(routed: HubPages.battery, window: width).width, width - 2 * side, accuracy: 0.5, "\(width) pt")
        }
    }

    func testTheColumnGrowsWithTheTextScale() {
        VoltTextScale.factor = 1.4
        XCTAssertEqual(row(routed: HubPages.battery, window: 951).width, 896 - 2 * side, accuracy: 0.5, "640 x 1.4")
    }

    /// #944 F03: the page (its scroll view and background) keeps the window; only the content keeps to the column, so a
    /// swipe in a gutter scrolls the page and the background has no white margins.
    func testThePageAroundTheColumnKeepsTheWindow() {
        final class Frame { var width: CGFloat = -1 }
        let outer = Frame()
        let page = VoltPage(title: "Page") { Color.clear.frame(height: 10) }
            .environment(\.searchPage, HubPages.battery)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { outer.width = $0 }
        host(page, width: 951) { outer.width >= 0 }
        XCTAssertEqual(outer.width, 951, accuracy: 0.5)
        // And the modifier itself: the content capped, its frame the window.
        let inner = Frame(), around = Frame()
        let probe = Color.clear.frame(maxWidth: .infinity, maxHeight: 10)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { inner.width = $0 }
            .pageColumn(640)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { around.width = $0 }
        host(ScrollView { probe }, width: 951) { inner.width >= 0 && around.width >= 0 }
        XCTAssertEqual(inner.width, 640, accuracy: 0.5)
        XCTAssertEqual(around.width, 951, accuracy: 0.5, "the scroll view's content, so the scroll view, keeps the window")
    }

    func testSearchIsCappedAndHomeIsNot() {
        XCTAssertEqual(VoltPageColumn.maxWidth(page: HubPages.search, typeSize: .large), 640)
        XCTAssertNil(VoltPageColumn.maxWidth(page: HubPages.home, typeSize: .large))
    }
}
