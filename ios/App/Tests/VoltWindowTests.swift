import SwiftUI
import UIKit
import XCTest
@testable import Volt

/// iPhone Duo P4: the rules that read the window or the display take Volt's own (the window scene's), never UIScreen.main,
/// which on the Duo is always the outer display, even while Volt is open on the inner one.
@MainActor
final class VoltWindowTests: XCTestCase {
    private final class Box { var size: CGSize = .zero }

    private func settle() {
        for _ in 0..<40 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    /// The reader at a root in a window with safe-area insets gives everything under it the whole window, and reads it
    /// again when the window turns.
    func testTheReaderGivesTheWholeWindowAndFollowsATurn() {
        struct Probe: View {
            let box: Box
            @Environment(\.voltWindow) private var window
            var body: some View {
                Color.clear.onAppear { box.size = window }.onChange(of: window) { _, now in box.size = now }
            }
        }
        let box = Box()
        let host = UIHostingController(rootView: Probe(box: box).modifier(VoltWindowReader()))
        host.additionalSafeAreaInsets = UIEdgeInsets(top: 20, left: 12, bottom: 30, right: 44)
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        w.rootViewController = host
        w.makeKeyAndVisible()
        settle()
        XCTAssertEqual(box.size.width, 951, accuracy: 0.5)
        XCTAssertEqual(box.size.height, 669, accuracy: 0.5)
        w.frame = CGRect(x: 0, y: 0, width: 669, height: 951)
        host.view.frame = w.bounds
        settle()
        XCTAssertEqual(box.size.width, 669, accuracy: 0.5, "a turn is read again")
        XCTAssertEqual(box.size.height, 951, accuracy: 0.5)
        w.isHidden = true
    }

    func testWithNothingMeasuredTheScenesWindowIsUsed() {
        XCTAssertEqual(VoltScene.window(CGSize(width: 951, height: 669)), CGSize(width: 951, height: 669))
        let scene = VoltScene.front()
        XCTAssertNotNil(scene, "the test host has a scene")
        XCTAssertEqual(VoltScene.window(.zero), VoltScene.windowSize())
        XCTAssertGreaterThan(VoltScene.windowSize().width, 0)
    }

    private final class StandIn: RidingBrightnessScreen { var brightness: CGFloat = 0.5 }

    /// #954 r1: riding brightness is UIScreen.main's (UIScreen.h: "Only supported by main screen"), and a level read on
    /// one display is written back there even when the scene's display changes in between (a fold), never left raised.
    func testBrightnessStaysOnTheScreenItWasReadFrom() {
        XCTAssertTrue(UIKitRidingPhone().screen() === UIScreen.main, "the main screen, never the scene's")
        let inner = StandIn(), outer = StandIn()
        inner.brightness = 0.3
        var now: RidingBrightnessScreen = inner
        let phone = UIKitRidingPhone()
        phone.screen = { now }
        let original = phone.brightness            // riding mode saves the level it found
        XCTAssertEqual(original, 0.3, accuracy: 0.0001)
        phone.brightness = 1                        // and raises it
        now = outer                                 // the phone folds: the scene moves to the other display
        phone.brightness = original                 // leaving riding mode puts it back
        XCTAssertEqual(inner.brightness, 0.3, accuracy: 0.0001, "put back on the display it was read from")
        XCTAssertEqual(outer.brightness, 0.5, accuracy: 0.0001, "the other display never touched")
    }
}
