// DockSheetMotion: DragSheet.java's state table for Widgets Home's All sheet, on a scripted clock. Each case is a row of
// the table (DockSheetMotion's header): a pull from the dock, the sheet's own drag, a catch while it closes, the owner
// letting go, Reduce Motion, a new travel mid-settle, and the tokens that keep an old touch or a late action from moving a
// sheet that has moved on.

import XCTest
@testable import VoltKit

final class DockSheetMotionTests: XCTestCase {
    private let travel = 600.0

    /// A sheet whose travel is known, pulled from the dock: the pull's token.
    private func pulledSheet(_ distance: Double = 0) -> (DockSheetMotion, Int) {
        let s = DockSheetMotion()
        let pull = s.pull()
        s.measured(travel: travel, at: 0)
        s.follow(pull, distance: distance)
        return (s, pull)
    }

    /// Runs the settle frame by frame (60 a second) from start until it ends; the offsets it passed through.
    @discardableResult
    private func run(_ s: DockSheetMotion, from start: Double = 0, frames: Int = 120) -> [Double] {
        var seen: [Double] = []
        for i in 1...frames {
            guard s.settling else { break }
            s.tick(now: start + Double(i) / 60)
            seen.append(s.offset)
        }
        return seen
    }

    func testAPullFollowsTheFingerOneToOne() {
        let (s, pull) = pulledSheet()
        XCTAssertEqual(s.state, .pulled)
        XCTAssertTrue(s.showing, "shown from the swipe's recognition: the dock hands over in that frame")
        XCTAssertEqual(s.offset, travel, "its first frame is the dock exactly")
        s.follow(pull, distance: 120)
        XCTAssertEqual(s.offset, travel - 120)
        s.follow(pull, distance: 60)
        XCTAssertEqual(s.offset, travel - 60, "pulling back down lowers it again")
        s.follow(pull, distance: travel + 30)
        XCTAssertLessThan(s.offset, 0)
        XCTAssertGreaterThan(s.offset, -SheetSpring.CAP_PT, "past open: the rubber band, never past the cap")
    }

    func testAReleaseUnderAQuarterSpringsBackToTheDock() {
        let (s, pull) = pulledSheet(0.24 * travel)
        s.release(pull, velocity: 0, gestureMs: 900, now: 0)
        XCTAssertEqual(s.state, .closing)
        XCTAssertFalse(s.focusable)
        let seen = run(s)
        XCTAssertEqual(s.state, .gone)
        XCTAssertEqual(s.offset, travel, "back at the dock exactly")
        XCTAssertEqual(seen, seen.sorted(), "the snap-back only goes down: critically damped, no bounce")
        XCTAssertTrue((15...21).contains(seen.count), "about 0.3 s (\(seen.count) frames)")
    }

    func testAReleaseAtAQuarterOpensWithOneSmallBounce() {
        let (s, pull) = pulledSheet(0.25 * travel)
        s.release(pull, velocity: 0, gestureMs: 900, now: 0)
        XCTAssertEqual(s.state, .opening)
        let seen = run(s)
        XCTAssertEqual(s.state, .open)
        XCTAssertEqual(s.offset, 0)
        let lowest = seen.min() ?? 0
        XCTAssertLessThan(lowest, -8, "one visible overshoot")
        XCTAssertGreaterThan(lowest, -SheetSpring.CAP_PT, "within the cap")
        XCTAssertTrue((27...34).contains(seen.count), "settles in about 450 to 550 ms (\(seen.count) frames)")
    }

    func testAFlingDecidesWhereverTheSheetIs() {
        let (up, upPull) = pulledSheet(0.05 * travel)
        up.release(upPull, velocity: -SheetSpring.FLING_PT, gestureMs: 900, now: 0)
        XCTAssertEqual(up.state, .opening, "5% shown, flung up: opens")
        let (quick, quickPull) = pulledSheet(20)
        quick.release(quickPull, velocity: -400, gestureMs: 80, now: 0)
        XCTAssertEqual(quick.state, .opening, "a flick that lifts right after the swipe opens")
        let (down, downPull) = pulledSheet(0.8 * travel)
        down.release(downPull, velocity: SheetSpring.FLING_PT, gestureMs: 900, now: 0)
        XCTAssertEqual(down.state, .closing, "80% shown, flung down: back to the dock")
    }

    /// The hand-off keeps the finger's speed: a release flung up starts the spring at that speed.
    func testTheReleaseHandsItsSpeedToTheSpring() {
        let (s, pull) = pulledSheet(0.5 * travel)
        s.release(pull, velocity: -1500, gestureMs: 900, now: 0)
        s.tick(now: 0.001)
        XCTAssertEqual((s.offset - 0.5 * travel) / 0.001, -1500, accuracy: 50)
    }

    func testAReleaseOrATapBeforeTheTravelIsKnownWaitsForIt() {
        let s = DockSheetMotion()
        let pull = s.pull()
        s.follow(pull, distance: 200)
        s.release(pull, velocity: 0, gestureMs: 900, now: 0)
        XCTAssertEqual(s.state, .pulled, "waits for the first layout")
        s.measured(travel: travel, at: 0)
        XCTAssertEqual(s.state, .opening, "200 of 600 shown: a third, past the commit point")
        let tap = DockSheetMotion()
        tap.open(now: 0)
        XCTAssertEqual(tap.state, .pulled)
        XCTAssertEqual(tap.offset, 0)
        tap.measured(travel: travel, at: 0)
        XCTAssertEqual(tap.state, .opening, "All's tap springs it open from the dock")
        tap.tick(now: 0)
        XCTAssertEqual(tap.offset, travel, accuracy: 1e-6)
        run(tap)
        XCTAssertEqual(tap.state, .open)
    }

    func testTheSheetsOwnDragDown() {
        let (s, pull) = pulledSheet(travel)
        s.release(pull, velocity: 0, gestureMs: 900, now: 0)
        run(s)
        XCTAssertEqual(s.state, .open)
        // Down under a quarter: back open (a snap-back up with its small bounce).
        var drag = s.take(y: 300)
        XCTAssertEqual(s.state, .dragged)
        s.drag(drag, y: 300 + 0.2 * travel)
        XCTAssertEqual(s.offset, 0.2 * travel)
        s.drop(drag, y: 300 + 0.2 * travel, velocity: 0, gestureMs: 900, now: 10)
        XCTAssertEqual(s.state, .opening)
        run(s, from: 10)
        XCTAssertEqual(s.state, .open)
        // Up past open: a third of the finger, toward the cap.
        drag = s.take(y: 300)
        s.drag(drag, y: 270)
        XCTAssertEqual(s.offset, SheetSpring.dragged(-30, travel: travel, cap: SheetSpring.CAP_PT))
        // Down a quarter: closes.
        s.drag(drag, y: 300 + 0.25 * travel)
        s.drop(drag, y: 300 + 0.25 * travel, velocity: 0, gestureMs: 900, now: 20)
        XCTAssertEqual(s.state, .closing)
        run(s, from: 20)
        XCTAssertEqual(s.state, .gone)
        // A quick flick down closes from just under open.
        let (f, fPull) = pulledSheet(travel)
        f.release(fPull, velocity: 0, gestureMs: 900, now: 0)
        run(f)
        let flick = f.take(y: 300)
        f.drop(flick, y: 300 + 0.05 * travel, velocity: 400, gestureMs: 90, now: 5)
        XCTAssertEqual(f.state, .closing)
    }

    /// A finger on the sheet while it closes catches it; a plain tap lets it carry on closing, a drag up a quarter
    /// reopens it.
    func testACatchWhileClosing() {
        let (s, pull) = pulledSheet(0.6 * travel)
        s.release(pull, velocity: 0, gestureMs: 900, now: 0)
        run(s)
        s.close(now: 10)
        s.tick(now: 10.1)
        XCTAssertEqual(s.state, .closing)
        let at = s.offset
        var drag = s.catchAt(y: 400)
        XCTAssertEqual(s.state, .dragged)
        XCTAssertTrue(s.focusable, "caught, it takes focus again")
        XCTAssertEqual(s.offset, at, "stops where it is, no jump")
        s.drop(drag, y: 400, velocity: 0, gestureMs: 80, now: 10.2)
        XCTAssertEqual(s.state, .closing, "a plain tap: carries on closing")
        s.tick(now: 10.25)
        drag = s.catchAt(y: 400)
        s.drag(drag, y: 400 - 0.25 * travel)
        s.drop(drag, y: 400 - 0.25 * travel, velocity: 0, gestureMs: 900, now: 11)
        XCTAssertEqual(s.state, .opening, "dragged up a quarter: reopens")
        XCTAssertEqual(s.catchAt(y: 400), -1, "only a closing sheet is caught")
    }

    /// The owner lets go (Home leaves for a page a row opened): a closing sheet finishes its close and goes, and nothing
    /// reopens it (its rows would be dead); any other goes at once.
    func testLetGoNeverReopens() {
        let (s, pull) = pulledSheet(travel)
        s.release(pull, velocity: 0, gestureMs: 900, now: 0)
        run(s)
        XCTAssertTrue(s.rowsTake)
        s.close(now: 5)
        XCTAssertFalse(s.rowsTake, "a closing sheet's rows take no tap")
        s.leave()
        XCTAssertTrue(s.letGo)
        XCTAssertEqual(s.state, .closing, "its close carries on")
        s.open(now: 5.05)
        XCTAssertEqual(s.state, .closing, "open is refused")
        XCTAssertEqual(s.pull(), -1, "a pull is refused")
        XCTAssertEqual(s.catchAt(y: 300), -1, "a finger doesn't catch it: the touch is swallowed")
        s.close(now: 5.06)
        s.leave()
        XCTAssertEqual(s.state, .closing)
        s.measured(travel: travel + 40, at: 5.1)
        XCTAssertEqual(s.state, .closing, "a new travel restarts the close, never an open")
        run(s, from: 5.1)
        XCTAssertEqual(s.state, .gone)
        XCTAssertFalse(s.showing)
        // Open, or held by a finger: gone at once.
        let (open, openPull) = pulledSheet(travel)
        open.release(openPull, velocity: 0, gestureMs: 900, now: 0)
        run(open)
        open.leave()
        XCTAssertEqual(open.state, .gone)
        let (held, heldPull) = pulledSheet(100)
        held.leave()
        XCTAssertEqual(held.state, .gone)
        held.follow(heldPull, distance: 300)
        XCTAssertEqual(held.state, .gone, "a gone sheet ignores everything")
        held.open(now: 0)
        XCTAssertEqual(held.state, .gone, "and is never shown again")
    }

    /// Tokens: anything else that moves the sheet ends the rest of an old touch.
    func testAnOldTouchMovesNothing() {
        let (s, pull) = pulledSheet(200)
        s.close(now: 0)
        XCTAssertEqual(s.state, .closing)
        let at = s.offset
        s.follow(pull, distance: 500)
        s.release(pull, velocity: -5000, gestureMs: 50, now: 0.01)
        XCTAssertEqual(s.state, .closing, "the pull's later moves are ignored")
        XCTAssertEqual(s.offset, at)
        run(s)
        let (o, oPull) = pulledSheet(travel)
        o.release(oPull, velocity: 0, gestureMs: 900, now: 0)
        run(o)
        let drag = o.take(y: 300)
        o.close(now: 1)
        XCTAssertFalse(o.holds(drag), "close ends the drag's touch")
        o.drag(drag, y: 100)
        o.drop(drag, y: 100, velocity: -5000, gestureMs: 50, now: 1.01)
        XCTAssertEqual(o.state, .closing, "the rest of that touch does nothing")
        // A second finger while the dock's pulls: settled by where it is.
        let (two, twoPull) = pulledSheet(0.3 * travel)
        two.secondFinger(now: 0)
        XCTAssertEqual(two.state, .opening)
        two.follow(twoPull, distance: 10)
        XCTAssertEqual(two.state, .opening, "and the pull's moves after it do nothing")
    }

    func testAPullCatchesASettlingSheet() {
        let (s, pull) = pulledSheet(0.6 * travel)
        s.release(pull, velocity: 0, gestureMs: 900, now: 0)
        s.tick(now: 0.05)
        let at = s.offset
        let again = s.pull()
        XCTAssertNotEqual(again, pull)
        XCTAssertEqual(s.state, .pulled)
        XCTAssertEqual(s.offset, at, accuracy: 1e-9, "caught where it is")
        s.release(again, velocity: 0, gestureMs: 900, now: 0.1)
        XCTAssertEqual(s.state, .opening, "a plain catch of an opening sheet keeps opening")
        let drag = s.take(y: 300)
        XCTAssertEqual(s.pull(), -1, "a sheet its own finger holds isn't pulled")
        _ = drag
    }

    func testReduceMotionJumpsEverySettleToItsEnd() {
        let (s, pull) = pulledSheet(0.3 * travel)
        s.motion = false
        s.follow(pull, distance: 0.4 * travel)
        XCTAssertEqual(s.offset, 0.6 * travel, "it still follows the finger")
        s.release(pull, velocity: 0, gestureMs: 900, now: 0)
        XCTAssertEqual(s.state, .open)
        XCTAssertEqual(s.offset, 0)
        XCTAssertFalse(s.settling)
        s.close(now: 1)
        XCTAssertEqual(s.state, .gone, "closed at once")
        let tap = DockSheetMotion()
        tap.motion = false
        tap.open(now: 0)
        tap.measured(travel: travel, at: 0)
        XCTAssertEqual(tap.state, .open)
    }

    /// A new travel mid-settle (the window turned, larger text): the same end, from where it is, at its speed.
    func testANewTravelRestartsTheSettle() {
        let (s, pull) = pulledSheet(0.5 * travel)
        s.release(pull, velocity: 0, gestureMs: 900, now: 0)
        s.tick(now: 0.05)
        let at = s.offset
        s.measured(travel: travel + 100, at: 0.05)
        XCTAssertEqual(s.state, .opening)
        XCTAssertEqual(s.travel, travel + 100)
        XCTAssertEqual(s.offset, at, "from where it is")
        run(s, from: 0.05)
        XCTAssertEqual(s.state, .open)
    }

    /// The rows: readable only open or faded in to half, and never while closing, let go or held mid-way.
    func testRowsTakeTapsOnlyWhenReadable() {
        let (s, pull) = pulledSheet(0.25 * travel)
        XCTAssertFalse(s.rowsTake, "pulled: the dock's finger holds it")
        s.release(pull, velocity: 0, gestureMs: 900, now: 0)
        XCTAssertEqual(s.state, .opening)
        XCTAssertFalse(s.readable, "early in the opening the rows are transparent")
        XCTAssertFalse(s.rowsTake)
        run(s)
        XCTAssertTrue(s.rowsTake)
        s.close(now: 9)
        XCTAssertFalse(s.rowsTake)
    }

    /// HubPages.dockSwipe: up more than twice the slop (8 pt) and more up than across.
    func testTheDocksSwipe() {
        XCTAssertFalse(DockSheetMotion.dockSwipe(up: 16, across: 0), "twice the slop: not yet")
        XCTAssertTrue(DockSheetMotion.dockSwipe(up: 16.5, across: 0))
        XCTAssertTrue(DockSheetMotion.dockSwipe(up: 30, across: 29))
        XCTAssertFalse(DockSheetMotion.dockSwipe(up: 30, across: 30), "as much across: the item's")
        XCTAssertFalse(DockSheetMotion.dockSwipe(up: -40, across: 0), "down: nothing")
    }

    func testNewAndClose() {
        let s = DockSheetMotion()
        XCTAssertFalse(s.showing)
        s.close(now: 0)
        XCTAssertEqual(s.state, .gone, "close on a new sheet: gone with nothing shown")
        let t = DockSheetMotion()
        t.open(now: 0)
        t.close(now: 0)
        XCTAssertEqual(t.state, .gone, "closed before its travel is known: gone at once")
    }
}
