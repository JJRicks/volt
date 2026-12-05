// #948 r1 F02: Home, Security and riding mode's stopped controls turn sideways now, and the lock bar judges a slide's
// release from the finger's place in the bar as it is at the lift. A turn under a held finger must end that slide with
// nothing sent (LockSlideTouch, which LockBarView's slide goes through), and a new touch must slide as ever. The
// numbers are an iPhone 16e's: a 358 pt bar upright, 750 pt sideways.
import XCTest
import VoltKit
@testable import Volt

final class LockBarTurnTests: XCTestCase {
    private let upright: Float = 358
    private let sideways: Float = 750

    /// LockBarView's slide, as its callbacks run: a drag in progress, the bar's move (onGeometryChange), and the lift
    /// (onEnded), whose side goes to the connection as the bar's toggle does.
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

        /// The finger lifts after sliding dx to x on a bar this wide.
        func lift(dx: Float, x: Float, width: Float) {
            guard let side = touch.lifted(connection.homeLockBar, dx: dx, dy: 0, x: x, width: width) else { return }
            sent.append(side)
            connection.homeLockTap(side)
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

    /// The review's case: locked, the knob slid 100 pt left (not past the middle), the phone turned, the finger lifted.
    /// Without the void, the turned bar reads the same finger as past the middle and Volt sends Unlock.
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

        bar.touch.moved(touching: true)
        XCTAssertTrue(bar.touch.voided, "the turn ends the slide; the knob shows its resting side")
        bar.lift(dx: -100, x: 300, width: sideways)
        XCTAssertEqual(bar.sent, [], "its lift asks for nothing")
        XCTAssertFalse(bar.touch.voided, "the next touch starts fresh")
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .locked, "the scooter stays locked")
        XCTAssertFalse(bar.connection.controls.lock.pending)

        // The mirror case: unlocked, a short slide right, a turn back upright, then the lift: no Lock either.
        bar.settle(locked: false)
        XCTAssertEqual(bar.connection.controls.lock.state, .unlocked)
        XCTAssertEqual(LockBarGesture.dragEnd(bar.connection.homeLockBar, dx: 100, dy: 0, x: 200, width: upright), true,
                       "judged in the turned bar: Lock")
        bar.touch.moved(touching: true)
        bar.lift(dx: 100, x: 200, width: upright)
        XCTAssertEqual(bar.sent, [], "nothing asked")
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .unlocked, "the scooter stays unlocked")
    }

    /// A slide with no turn, and the touch after a voided one, each send exactly once; a move with no finger down, or a
    /// drag the system cancelled, voids nothing.
    @MainActor func testANormalSlideStillSendsExactlyOnce() {
        let bar = Bar()
        bar.settle(locked: true)
        // A plain slide upright past the middle: Unlock, once.
        bar.lift(dx: -250, x: 60, width: upright)
        XCTAssertEqual(bar.sent, [false])
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .unlocked)

        // The bar turns with no finger on it: nothing voided, and the next slide (sideways) asks for Lock, once.
        bar.touch.moved(touching: false)
        XCTAssertFalse(bar.touch.voided)
        bar.lift(dx: 500, x: 700, width: sideways)
        XCTAssertEqual(bar.sent, [false, true])
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .locked)

        // A voided touch, then a new touch: it slides as ever.
        bar.touch.moved(touching: true)
        bar.lift(dx: -500, x: 100, width: sideways)
        XCTAssertEqual(bar.sent, [false, true], "the voided touch sends nothing")
        bar.lift(dx: -500, x: 100, width: sideways)
        XCTAssertEqual(bar.sent, [false, true, false], "the next touch's slide sends once")
        bar.settleWrites()
        XCTAssertEqual(bar.connection.controls.lock.state, .unlocked)

        // A voided drag the system cancelled (no lift): the next touch isn't held to it.
        bar.touch.moved(touching: true)
        bar.touch.gone()
        bar.lift(dx: 500, x: 700, width: sideways)
        XCTAssertEqual(bar.sent, [false, true, false, true])
    }
}
