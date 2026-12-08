// #948: Home, Security and riding mode's stopped controls turn sideways now, and the lock bar judges a slide's release
// from the finger's place in the bar as it is at the lift. A turn, a fold or a half turn under a held finger must end
// that slide with nothing sent (LockSlideTouch, which LockBarView's slide goes through); riding mode's burn-in drift,
// which moves the bar every second, must not; and a new touch must slide as ever. The numbers are an iPhone 16e's: a
// 358 pt bar in a 390 × 844 window upright, 750 pt in 844 × 390 sideways.
import XCTest
import VoltKit
@testable import Volt

final class LockBarTurnTests: XCTestCase {
    private let upright: Float = 358
    private let sideways: Float = 750
    private static let portrait = LockSlideTouch.Place(window: CGSize(width: 390, height: 844), orientation: .portrait)
    private static let right = LockSlideTouch.Place(window: CGSize(width: 844, height: 390), orientation: .landscapeRight)
    private static let left = LockSlideTouch.Place(window: CGSize(width: 844, height: 390), orientation: .landscapeLeft)

    /// LockBarView's slide, as its callbacks run: the drag's events (onChanged), the bar measured again
    /// (onGeometryChange), the window measured again, and the lift (onEnded), whose side goes to the connection as the
    /// bar's toggle does.
    @MainActor private final class Bar {
        let connection: ScooterConnection
        let clock: ManualScheduler
        var touch = LockSlideTouch()
        var sent: [Bool] = []

        init() {
            clock = ManualScheduler()
            connection = ScooterConnection(scooterID: nil, title: L.simulatedScooter, transport: SimulatedTransport(scheduler: clock),
                                           scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
            connection.start()
            clock.advance(4_000)
        }

        /// A drag event in this window.
        func drag(in place: LockSlideTouch.Place) { touch.dragged(in: place) }

        /// The finger lifts after sliding dx to x on a bar this wide, in this window.
        func lift(dx: Float, x: Float, width: Float, in place: LockSlideTouch.Place) {
            guard let side = touch.lifted(connection.homeLockBar, dx: dx, dy: 0, x: x, width: width, in: place) else { return }
            sent.append(side)
            connection.homeLockTap(side)
        }

        /// A whole slide in one window: its drag events, then the lift.
        func slide(dx: Float, x: Float, width: Float, in place: LockSlideTouch.Place) {
            drag(in: place)
            drag(in: place)
            lift(dx: dx, x: x, width: width, in: place)
        }

        /// The scooter settles on a side (a tap from here if it isn't there yet).
        func settle(locked: Bool) {
            if connection.controls.lock.state != (locked ? .locked : .unlocked) { connection.homeLockTap(locked) }
            settleWrites()
        }

        func settleWrites() {
            for _ in 0..<20 where connection.homeLockBar.pending { clock.advance(500) }
            clock.advance(1_000)
        }
    }

    /// Round 1's case: locked, the knob slid 100 pt left (not past the middle), the phone turned, the finger lifted.
    /// Without the void, the turned bar reads the same finger as past the middle and Volt sends Unlock. Seen two ways,
    /// each enough by itself: the bar's width changes, and the lift's window differs from the slide's start.
    @MainActor func testATurnMidSlideSendsNothing() {
        let bar = Bar()
        XCTAssertEqual(bar.connection.phase, .ready)
        bar.settle(locked: true)
        XCTAssertEqual(bar.connection.controls.lock.state, .locked)
        let shown = bar.connection.homeLockBar
        XCTAssertEqual(shown.target, false, "a slide may ask to unlock")
        XCTAssertNil(LockBarGesture.dragEnd(shown, dx: -100, dy: 0, x: 230, width: upright),
                     "lifted upright, the slide hasn't crossed the middle and snaps back")
        XCTAssertEqual(LockBarGesture.dragEnd(shown, dx: -100, dy: 0, x: 300, width: sideways), false,
                       "the same finger judged in the turned bar reads as crossed: Unlock")

        // The bar's width changes mid-slide.
        bar.drag(in: Self.portrait)
        bar.touch.barChanged(from: .init(minX: 16, width: CGFloat(upright)), to: .init(minX: 47, width: CGFloat(sideways)), touching: true)
        XCTAssertTrue(bar.touch.voided, "the turn ends the slide; the knob shows its resting side")
        bar.lift(dx: -100, x: 300, width: sideways, in: Self.portrait)
        XCTAssertEqual(bar.sent, [], "its lift asks for nothing")
        XCTAssertFalse(bar.touch.voided, "the next touch starts fresh")

        // The window turns between the slide's drag events and its lift.
        bar.drag(in: Self.portrait)
        bar.lift(dx: -100, x: 300, width: sideways, in: Self.right)
        XCTAssertEqual(bar.sent, [], "a lift in a turned window asks for nothing")
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .locked, "the scooter stays locked")
        XCTAssertFalse(bar.connection.controls.lock.pending)

        // The mirror case: unlocked, a short slide right, a turn back upright, then the lift: no Lock either.
        bar.settle(locked: false)
        XCTAssertEqual(bar.connection.controls.lock.state, .unlocked)
        XCTAssertEqual(LockBarGesture.dragEnd(bar.connection.homeLockBar, dx: 100, dy: 0, x: 200, width: upright), true,
                       "judged in the turned bar: Lock")
        bar.drag(in: Self.right)
        bar.drag(in: Self.portrait)
        XCTAssertTrue(bar.touch.voided, "a drag event in another window voids the slide at once")
        XCTAssertFalse(bar.touch.follows(in: Self.portrait), "the knob no longer follows the finger")
        bar.lift(dx: 100, x: 200, width: upright, in: Self.portrait)
        XCTAssertEqual(bar.sent, [], "nothing asked")
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .unlocked, "the scooter stays unlocked")
    }

    /// r2 F01: riding mode offsets its whole screen by RidingBurnIn's drift, recomputed at every 1 s refresh, so the
    /// stopped lock bar's position in the window changes during an ordinary slide. Its width and the window don't, and
    /// the slide must still send.
    @MainActor func testRidingDriftMidSlideStillSends() {
        let bar = Bar()
        bar.settle(locked: true)
        bar.drag(in: Self.right)
        // Two refreshes during the slide: the drift moves the bar a fraction of a point each time, both ways.
        bar.touch.barChanged(from: .init(minX: 324, width: 300), to: .init(minX: 324.6, width: 300), touching: true)
        bar.drag(in: Self.right)
        bar.touch.barChanged(from: .init(minX: 324.6, width: 300), to: .init(minX: 323.8, width: 300), touching: true)
        // Measured at the drifted place, the width can come back a hair off (seen on the Duo's outer display, round 3's
        // real slide: 218 → 217.99999999999997 pt as the bar moved from x 76.33 to 76.67), and a third of a point under
        // pixel rounding.
        bar.drag(in: Self.right)
        bar.touch.barChanged(from: .init(minX: 76.33333333333333, width: 218), to: .init(minX: 76.66666666666666, width: 217.99999999999997),
                             touching: true)
        bar.touch.barChanged(from: .init(minX: 76.66666666666666, width: 217.99999999999997), to: .init(minX: 77, width: 218 + 1.0 / 3),
                             touching: true)
        XCTAssertFalse(bar.touch.voided, "the drift isn't a turn")
        XCTAssertTrue(bar.touch.follows(in: Self.right), "the knob keeps following the finger")
        bar.lift(dx: -250, x: 40, width: 300, in: Self.right)
        XCTAssertEqual(bar.sent, [false], "the slide past the middle sends Unlock, once")
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .unlocked)
    }

    /// r2 F01/F03: the window changing size (a fold, the measured window) or the interface orientation changing with no
    /// size change (a half turn, sideways to sideways: the finger's place in the bar is mirrored) both void the slide.
    @MainActor func testAWindowChangeAndAHalfTurnBothVoid() {
        let bar = Bar()
        bar.settle(locked: true)
        // A half turn: same window size, same bar width, the other sideways orientation.
        XCTAssertEqual(LockBarGesture.dragEnd(bar.connection.homeLockBar, dx: -100, dy: 0, x: 750 - 650, width: sideways), false,
                       "a slide at 650 of 750 pt, mirrored by the half turn, reads as crossed: Unlock")
        bar.drag(in: Self.right)
        bar.drag(in: Self.left)
        XCTAssertTrue(bar.touch.voided, "the half turn voids it")
        bar.lift(dx: -100, x: 100, width: sideways, in: Self.left)
        XCTAssertEqual(bar.sent, [], "nothing asked after a half turn")

        // A half turn with no drag event after it, only the lift.
        bar.drag(in: Self.right)
        bar.lift(dx: -100, x: 100, width: sideways, in: Self.left)
        XCTAssertEqual(bar.sent, [], "nothing asked when the lift comes in the flipped window")

        // The measured window changes (the Duo folding, where the 640 pt column keeps the bar's width).
        bar.drag(in: Self.right)
        bar.touch.windowChanged(touching: true)
        XCTAssertTrue(bar.touch.voided)
        bar.lift(dx: -400, x: 100, width: sideways, in: Self.right)
        XCTAssertEqual(bar.sent, [], "nothing asked after the window changed")
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .locked, "the scooter stays locked")
    }

    /// A slide with no turn, and the touch after a voided one, each send exactly once; a turn with no finger down, or a
    /// drag the system cancelled, voids nothing.
    @MainActor func testANormalSlideStillSendsExactlyOnce() {
        let bar = Bar()
        bar.settle(locked: true)
        // A plain slide upright past the middle: Unlock, once.
        bar.slide(dx: -250, x: 60, width: upright, in: Self.portrait)
        XCTAssertEqual(bar.sent, [false])
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .unlocked)

        // The bar turns with no finger on it: nothing voided, and the next slide (sideways) asks for Lock, once.
        bar.touch.barChanged(from: .init(minX: 16, width: CGFloat(upright)), to: .init(minX: 47, width: CGFloat(sideways)), touching: false)
        bar.touch.windowChanged(touching: false)
        XCTAssertFalse(bar.touch.voided)
        bar.slide(dx: 500, x: 700, width: sideways, in: Self.right)
        XCTAssertEqual(bar.sent, [false, true])
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .locked)

        // A voided touch, then a new touch in the turned window: it slides as ever.
        bar.drag(in: Self.right)
        bar.touch.windowChanged(touching: true)
        bar.lift(dx: -500, x: 100, width: sideways, in: Self.right)
        XCTAssertEqual(bar.sent, [false, true], "the voided touch sends nothing")
        bar.slide(dx: -500, x: 100, width: sideways, in: Self.left)
        XCTAssertEqual(bar.sent, [false, true, false], "the next touch's slide sends once, in its own window")
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .unlocked)

        // A voided drag the system cancelled (no lift): the next touch isn't held to it or to its window.
        bar.drag(in: Self.left)
        bar.touch.windowChanged(touching: true)
        bar.touch.gone()
        bar.slide(dx: 500, x: 700, width: sideways, in: Self.right)
        XCTAssertEqual(bar.sent, [false, true, false, true])
    }
}
