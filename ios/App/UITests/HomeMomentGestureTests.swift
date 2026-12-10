// Home's moment cards under a real finger (parity C06, #1061 r1): the Just back and Recording cards show Android's press
// look through a tap plus a simultaneous long press that fails once the finger moves 10 pt (VoltPressArea). These check,
// through XCUITest's synthesized touches, that a vertical drag STARTING on a card still scrolls Home (the press doesn't
// take the scroll's touches), that it opens nothing, and that the card's own tap and buttons still work.
//
// Not part of VoltTests (each test launches Volt, so the class takes about a minute): run by hand with the VoltUITests
// scheme, e.g. `xcodebuild -project Volt.xcodeproj -scheme VoltUITests -destination id=<sim> test`. The cards come from
// the DEBUG render scenes (-voltRender home-just-back / home-recording: a simulated scooter, in-memory storage).

import XCTest

final class HomeMomentGestureTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// `scene` at a larger text size (XXXL, not an accessibility size), so Home is taller than the screen and scrolls:
    /// at the default size the moment and what follows it fit an iPhone 17 Pro's screen, and nothing would move.
    private func launch(_ scene: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-voltRender", scene, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// A slow vertical drag from `start` by `dy` points (slow enough not to fling; held at the end so nothing coasts).
    private func drag(_ start: XCUICoordinate, by dy: CGFloat) {
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy)), withVelocity: 600, thenHoldForDuration: 0.3)
        sleep(1)
    }

    /// A drag up from the middle of `card` moves `card` up with Home's scroll, and opens nothing; first proved possible
    /// with the same drag started below the card (Home scrolls at all), then scrolled back.
    private func checkDragFromCardScrolls(_ app: XCUIApplication, _ card: XCUIElement) {
        let top = card.frame.minY
        let below = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: min(card.frame.maxY + 40, app.frame.maxY - 60)))
        drag(below, by: -200)
        XCTAssertLessThan(card.frame.minY, top - 80, "control: Home scrolls with a drag that starts below the card (\(top) -> \(card.frame.minY))")
        drag(app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)), by: 400)
        XCTAssertEqual(card.frame.minY, top, accuracy: 2, "Home scrolled back to the top")
        // From the card's upper part (the ended line and the distance) and its middle (Just back's route map, the
        // recording's ribbon), each from the top again.
        for (i, y) in [0.2, 0.5].enumerated() {
            if i > 0 {
                drag(app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)), by: 400)
                XCTAssertEqual(card.frame.minY, top, accuracy: 2, "Home scrolled back to the top")
            }
            drag(card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)), by: -200)
            XCTAssertLessThan(card.frame.minY, top - 80, "Home scrolled with a drag that started on the card at \(y) (\(top) -> \(card.frame.minY))")
            XCTAssertFalse(element(app, "ride-detail").exists, "the drag opened nothing")
        }
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    // MARK: Just back

    func testADragFromJustBackScrollsHome() {
        let app = launch("home-just-back")
        let card = element(app, "home-just-back")
        XCTAssertTrue(card.waitForExistence(timeout: 20), "Home's Just back card is up")
        sleep(2) // the route and tiles settle
        checkDragFromCardScrolls(app, card)
    }

    func testATapOnJustBackOpensTheRide() {
        let app = launch("home-just-back")
        let card = element(app, "home-just-back")
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        sleep(2)
        // The ended line's row, left of the X (the route map's credit corner keeps its own taps).
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.02)).withOffset(CGVector(dx: 0, dy: 20)).tap()
        XCTAssertTrue(element(app, "ride-detail").waitForExistence(timeout: 10), "the card's tap opens the ride")
    }

    func testJustBacksCloseButtonStillCloses() {
        let app = launch("home-just-back")
        let close = element(app, "home-just-back-close")
        XCTAssertTrue(close.waitForExistence(timeout: 20))
        sleep(2)
        // A touch at the X itself: XCUITest's own hit test meets the card's spoken overlay (drawn over the X for VoiceOver,
        // touches pass through it) and calls the X not hittable, so the tap goes to the X's point instead.
        close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitUntil(10) { !self.element(app, "home-just-back").exists },
                      "the X closes the card")
        XCTAssertFalse(element(app, "ride-detail").exists, "the X doesn't open the ride")
    }

    // MARK: Recording

    func testADragFromTheRecordingCardScrollsHome() {
        let app = launch("home-recording")
        let card = element(app, "home-recording")
        XCTAssertTrue(card.waitForExistence(timeout: 20), "Home's recording moment is up")
        sleep(2)
        checkDragFromCardScrolls(app, card)
        XCTAssertTrue(card.exists && card.frame.height > 0, "the drag opened nothing (Home still shows the card)")
    }

    func testTheRecordingCardsRidingButtonStillWorks() {
        let app = launch("home-recording")
        let riding = element(app, "home-recording-riding")
        XCTAssertTrue(riding.waitForExistence(timeout: 20))
        sleep(2)
        XCTAssertTrue(riding.isHittable)
        riding.tap()
        // Riding mode covers Home.
        XCTAssertTrue(waitUntil(10) { !riding.isHittable }, "Riding mode opened over Home")
    }
}
