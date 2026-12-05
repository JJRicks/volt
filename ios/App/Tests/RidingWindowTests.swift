import SwiftUI
import UIKit
import VoltKit
import XCTest
@testable import Volt

/// iPhone Duo P3: riding mode lays out by the window's shape (RidingScreen's RidingFocus.sideBySide on the window's
/// width and height), never by size class. The Duo's open inner display is regular by regular in both poses, so the old
/// `verticalSizeClass == .compact` kept it stacked when landscape. "Short" comes from the same window, not from
/// UIScreen.main, which is always the outer display on the Duo.
@MainActor
final class RidingWindowTests: XCTestCase {
    private var savedFactor: CGFloat = 1

    // Volt's Text size pinned at 100%: a simulator with a larger saved size can't move "large text".
    override func setUp() {
        super.setUp()
        savedFactor = VoltTextScale.factor
        VoltTextScale.factor = 1
    }

    override func tearDown() {
        VoltTextScale.factor = savedFactor
        super.tearDown()
    }

    private func side(_ w: Int, _ h: Int, _ t: DynamicTypeSize = .large) -> Bool {
        RidingWindow.side(CGSize(width: w, height: h), typeSize: t)
    }

    func testTheDuosFourPoses() {
        XCTAssertTrue(side(951, 669), "inner display open, landscape: side by side (stacked before)")
        XCTAssertTrue(side(678, 466), "outer display sideways: side by side")
        XCTAssertFalse(side(669, 951), "inner display upright: stacked")
        XCTAssertFalse(side(466, 678), "outer display upright: stacked")
    }

    func testLargeTextInATallWindowStaysStacked() {
        XCTAssertTrue(RidingWindow.largeText(.xxxLarge))
        XCTAssertFalse(RidingWindow.largeText(.xxLarge))
        // #947 F03: Volt's own Text size counts too (Android's textScale × fontScale).
        VoltTextScale.factor = 1.3
        XCTAssertTrue(RidingWindow.largeText(.large), "130% in Volt at the iPhone's default text")
        VoltTextScale.factor = 1.15
        XCTAssertTrue(RidingWindow.largeText(.xxLarge), "115% × the iPhone's xxLarge (21/17) is past 1.3")
        XCTAssertFalse(RidingWindow.largeText(.large), "115% alone is under it")
        VoltTextScale.factor = 1
        XCTAssertFalse(side(669, 951, .accessibility5), "upright stays stacked")
        XCTAssertFalse(side(951, 669, .xxxLarge), "landscape but 669 tall (560 or more): stacked at large text, as Android")
        XCTAssertTrue(side(951, 669, .xxLarge), "under large text it's side by side")
        XCTAssertTrue(side(678, 466, .accessibility5), "a short sideways window stays side by side at any text size")
    }

    /// The iPhone's text size is the body font's size against its default, exactly (Android's fontScale): scaledValue(for: 1)
    /// rounded to pixels and read 1.0 at xLarge and 1.33 at xxLarge, which put xxLarge in large text.
    func testTheTextScaleIsTheBodyFontsRatio() {
        XCTAssertEqual(VoltPageColumn.textScale(.large), 1, accuracy: 0.0001)
        XCTAssertEqual(VoltPageColumn.textScale(.xLarge), 19.0 / 17, accuracy: 0.0001)
        XCTAssertEqual(VoltPageColumn.textScale(.xxLarge), 21.0 / 17, accuracy: 0.0001)
        XCTAssertEqual(VoltPageColumn.textScale(.xxxLarge), 23.0 / 17, accuracy: 0.0001)
        // The Widgets grid, Clean Home's top area and the lock bar read the same scale (text-scale PR).
        for t: DynamicTypeSize in [.large, .xLarge, .xxLarge, .xxxLarge] {
            XCTAssertEqual(WidgetsGrid.textScale(t), VoltPageColumn.systemScale(t) * VoltTextScale.factor(for: .body), accuracy: 0.0001)
        }
        XCTAssertEqual(WidgetsGrid.textScale(.xxLarge), 21.0 / 17, accuracy: 0.0001, "not the pixel-rounded 1.33")
    }

    func testEveryIPhoneKeepsItsOldShape() {
        // What the size class gave on a phone that isn't a Duo: compact height (landscape) side by side, else stacked.
        for (w, h) in [(852, 393), (932, 430), (667, 375), (956, 440)] {
            XCTAssertTrue(side(w, h), "\(w)x\(h) landscape")
            XCTAssertTrue(side(w, h, .accessibility5), "\(w)x\(h) landscape, large text (under 560 tall)")
            XCTAssertFalse(side(h, w), "\(h)x\(w) portrait")
        }
    }

    func testShortIsTheWindowsHeight() {
        XCTAssertTrue(RidingWindow.short(CGSize(width: 852, height: 393)))
        XCTAssertTrue(RidingWindow.short(CGSize(width: 956, height: 419)))
        XCTAssertFalse(RidingWindow.short(CGSize(width: 956, height: 420)), "RidingFocus.SHORT_HEIGHT_DP is not short")
        XCTAssertFalse(RidingWindow.short(CGSize(width: 678, height: 466)), "outer display sideways")
        XCTAssertFalse(RidingWindow.short(CGSize(width: 951, height: 669)), "inner display landscape")
    }

    // MARK: the reader in a window

    private final class Box { var size: CGSize = .zero }

    private func settle() {
        for _ in 0..<40 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    /// The reader in a hosted window with safe-area insets, read at `first`, then after the window turns to `then`.
    private func read(first: CGSize, then: CGSize, insets: UIEdgeInsets) -> (CGSize, CGSize) {
        let box = Box()
        // Its content measures itself wider than any window, as a laid-out page can: the reader must not follow it.
        let root = RidingWindowReader { size in
            Color.clear.frame(width: 2000, height: 2000).onAppear { box.size = size }.onChange(of: size) { _, s in box.size = s }
        }
        let w = UIWindow(frame: CGRect(origin: .zero, size: first))
        let host = UIHostingController(rootView: root)
        host.additionalSafeAreaInsets = insets
        w.rootViewController = host
        w.makeKeyAndVisible()
        settle()
        let a = box.size
        w.frame = CGRect(origin: .zero, size: then)
        host.view.frame = w.bounds
        settle()
        let b = box.size
        w.isHidden = true
        return (a, b)
    }

    func testTheReaderGivesTheWholeWindowAndFollowsALiveTurn() {
        let insets = UIEdgeInsets(top: 20, left: 12, bottom: 30, right: 44)
        let (open, upright) = read(first: CGSize(width: 951, height: 669), then: CGSize(width: 669, height: 951), insets: insets)
        XCTAssertEqual(open.width, 951, accuracy: 0.5, "the insets added back: the whole window")
        XCTAssertEqual(open.height, 669, accuracy: 0.5)
        XCTAssertEqual(upright.width, 669, accuracy: 0.5, "a live turn upright is read at once")
        XCTAssertEqual(upright.height, 951, accuracy: 0.5)
        XCTAssertTrue(RidingWindow.side(open, typeSize: .large))
        XCTAssertFalse(RidingWindow.side(upright, typeSize: .large))
    }
}
