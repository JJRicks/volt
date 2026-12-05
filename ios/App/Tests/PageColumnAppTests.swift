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

    /// The width and left edge (in the window) a full-width row gets on a VoltPage for `page` in a window `width` wide.
    /// (Pages are given as routed ids, as AreaRegistry gives them: a `page` argument also shows the connection line,
    /// which needs the app's model.)
    private func row(routed: String?, window width: CGFloat) -> (width: CGFloat, minX: CGFloat) {
        let box = Box()
        let probe = Color.clear.frame(maxWidth: .infinity, minHeight: 10, maxHeight: 10)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.width = $0.width; box.minX = $0.minX }
        let page = VoltPage(title: "Page") { probe }.environment(\.searchPage, routed)
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 700))
        w.rootViewController = UIHostingController(rootView: page)
        w.makeKeyAndVisible()
        for _ in 0..<50 where box.width < 0 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        w.isHidden = true
        return (box.width, box.minX)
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
}
