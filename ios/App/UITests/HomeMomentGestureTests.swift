// Home's moment cards under a finger (parity C06, #1061 r1): the Just back and Recording cards show Android's press look
// while a finger is down (VoltPressArea: onLongPressGesture's pressing state, which ends once the finger moves 10 pt).
// These check, through XCUITest's synthesized touches, that a vertical drag STARTING on a card still scrolls Home (the
// press doesn't take the scroll's touches) and opens nothing, and that the card's own tap and buttons still work. The
// first version of the press (a LongPressGesture value) failed the drag checks: Home didn't move at all.
//
// Not part of VoltTests (each test launches Volt, so the class takes about two minutes): run by hand with the VoltUITests
// scheme, e.g. `xcodebuild -project Volt.xcodeproj -scheme VoltUITests -destination id=<sim> test`. The cards come from
// the DEBUG render scenes (-voltRender home-just-back / home-recording: a simulated scooter, in-memory storage).

import XCTest

final class HomeMomentGestureTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ scene: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-voltRender", scene]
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

    /// A drag up from the card at `y` (a fraction of its height) moves the card up with Home's scroll and opens
    /// nothing. First, on its own launch, the control: the same drag started on Home's subject rows near the foot (not
    /// on the lock bar under the card: its slide takes the finger) scrolls Home, so Home can scroll at all. Each drag
    /// gets a fresh launch, so each starts with Home at its top.
    private func checkDragFromCardScrolls(_ scene: String, _ id: String) {
        continueAfterFailure = true // every start point is tried and reported
        for start in [nil, 0.2, 0.5] as [CGFloat?] {
            let app = launch(scene)
            let card = element(app, id)
            XCTAssertTrue(card.waitForExistence(timeout: 20), "\(scene): the card is up")
            sleep(2) // the route and tiles settle
            let top = card.frame.minY
            let from = start.map { card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: $0)) }
                ?? app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
            shot("\(scene)-\(start.map { "\($0)" } ?? "rows")-before")
            drag(from, by: -200)
            shot("\(scene)-\(start.map { "\($0)" } ?? "rows")-after")
            let what = start.map { "a drag that started on the card at \($0) of its height" } ?? "control: a drag that started on the rows"
            XCTAssertLessThan(card.frame.minY, top - 80, "\(scene): Home scrolled with \(what) (\(top) -> \(card.frame.minY))")
            XCTAssertFalse(element(app, "ride-detail").exists, "\(scene): the drag opened nothing")
            app.terminate()
        }
    }

    /// With UI_SHOTS_DIR set (TEST_RUNNER_UI_SHOTS_DIR), the screen (or `image`) as <name>.png there.
    private func shot(_ name: String, _ image: UIImage? = nil) {
        guard let dir = ProcessInfo.processInfo.environment["UI_SHOTS_DIR"] else { return }
        let png = image?.pngData() ?? XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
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
        checkDragFromCardScrolls("home-just-back", "home-just-back")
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

    /// The press look shows while a finger rests on the card: a screen taken mid-press (from another thread, as the
    /// press blocks this one) is tinted where the card's plain background was, and not before.
    func testJustBackShowsThePressWhileHeld() throws {
        let app = launch("home-just-back")
        let card = element(app, "home-just-back")
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        sleep(2)
        let frame = card.frame
        // A plain spot inside the card: left of the ended line's centred text, under the X's row height.
        let spot = CGPoint(x: frame.minX + 12, y: frame.minY + 30)
        let before = XCUIScreen.main.screenshot().image
        final class Box: @unchecked Sendable { var image: UIImage? }
        let during = Box()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) { during.image = XCUIScreen.main.screenshot().image }
        card.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: spot.x - frame.minX, dy: spot.y - frame.minY))
            .press(forDuration: 2.5)
        let held = try XCTUnwrap(during.image, "a screen taken mid-press")
        shot("press-before", before)
        shot("press-during", held)
        let a = try XCTUnwrap(Self.rgb(before, at: spot)), b = try XCTUnwrap(Self.rgb(held, at: spot))
        let change = abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2)
        XCTAssertGreaterThan(change, 0.03, "the card is tinted while held: \(a) -> \(b)")
    }

    /// The colour (0...1) at a point (in points) of a screen image.
    private static func rgb(_ image: UIImage, at point: CGPoint) -> (CGFloat, CGFloat, CGFloat)? {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        let scale = CGFloat(cg.width) / image.size.width
        let x = Int(point.x * scale), y = Int(point.y * scale)
        let offset = y * cg.bytesPerRow + x * (cg.bitsPerPixel / 8)
        let bgra = cg.bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue == CGImageByteOrderInfo.order32Little.rawValue
        let r = CGFloat(bytes[offset + (bgra ? 2 : 0)]) / 255, g = CGFloat(bytes[offset + 1]) / 255, bl = CGFloat(bytes[offset + (bgra ? 0 : 2)]) / 255
        return (r, g, bl)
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
        checkDragFromCardScrolls("home-recording", "home-recording")
    }

    func testATapOnTheRecordingCardOpensTheRidePage() {
        let app = launch("home-recording")
        let card = element(app, "home-recording")
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        sleep(2)
        // The clock, under the card's head (the Riding mode button is at its foot).
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        XCTAssertTrue(waitUntil(10) { !card.exists || !card.isHittable }, "the card's tap opens the Ride page")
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
