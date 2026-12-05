import SwiftUI
import UIKit
import VoltKit
import XCTest
@testable import Volt

/// iPhone Duo P6: a view that measures its own width and sizes its parts from it must narrow when its window does while
/// Volt runs. On the Duo, turning the open phone upright takes the window from 951 to 669 points; Home and the Ride
/// page stayed at the old width, cut off at both sides, because each measured frame reported its parts' old width back
/// (`.frame(maxWidth: .infinity)` with no minimum takes its child's size when that's wider than what it's offered).
@MainActor
final class WidthLoopTests: XCTestCase {
    private final class Box { var width: CGFloat = -1 }

    /// The view's laid-out width in a window `from` wide narrowed to `to`, after each has settled.
    private func widthAfterNarrowing<V: View>(_ view: V, from: CGFloat = 951, to: CGFloat = 669) -> (wide: CGFloat, narrow: CGFloat) {
        let box = Box()
        let probed = view.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { box.width = $0 }
        let root = ScrollView { VStack(spacing: 0) { probed }.padding(.horizontal, 18) }
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: from, height: 700))
        w.rootViewController = UIHostingController(rootView: root)
        w.makeKeyAndVisible()
        settle()
        let wide = box.width
        w.frame = CGRect(x: 0, y: 0, width: to, height: 700)
        w.rootViewController?.view.frame = w.bounds
        settle()
        let narrow = box.width
        w.isHidden = true
        return (wide, narrow)
    }

    private func settle() {
        for _ in 0..<40 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    func testRideTotalsNarrowWithTheWindow() {
        let (wide, narrow) = widthAfterNarrowing(RideTotalsTiles(totals: nil, units: "mi"))
        XCTAssertEqual(wide, 951 - 36, accuracy: 1, "the tiles take the wide window")
        XCTAssertEqual(narrow, 669 - 36, accuracy: 1, "and narrow with it (they kept 915 before the fix)")
    }
    // Home's charging stage, quick actions, moments and the Widgets grid had the same loop; a hosted copy of them needs
    // a whole model, so the Duo renders in the pull request prove those (live turn upright, before and after).
}
