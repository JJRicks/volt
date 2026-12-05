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

    /// Riding brightness goes to the display Volt's scene is on.
    func testBrightnessUsesTheScenesDisplay() {
        let phone = UIKitRidingPhone()
        XCTAssertNotNil(phone.screen())
        XCTAssertTrue(phone.screen() === VoltScene.front()?.screen)
        // A stand-in display is the one read and written.
        var asked = 0
        phone.screen = { asked += 1; return VoltScene.front()?.screen }
        _ = phone.brightness
        XCTAssertEqual(asked, 1)
    }
}
