// SheetSpring (SheetSpringTest.java, ported case by case): how the dock's All sheet moves once a finger lets go. Android's
// geometry exactly: units at a 2.625 density (DP; the rules are scale-free) on sheets 300, 600 and 900 tall; every settle is sampled each millisecond. The
// status bar's icon rules aren't ported (IOS-ANDROID-DIFFERENCES: the iPhone keeps the system's status bar).

import XCTest
@testable import VoltKit

final class SheetSpringTests: XCTestCase {
    private let DP = 2.625
    private var CAP: Double { SheetSpring.CAP_PT * DP }
    private var REST: Double { SheetSpring.REST_PT * DP }
    private var FLING: Double { SheetSpring.FLING_PT * DP }
    private var MIN_FLING: Double { 50 * DP }
    private var TRAVELS: [Double] { [300 * DP, 600 * DP, 900 * DP] }

    private func require(_ ok: Bool, _ what: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
        if !ok { XCTFail(what(), file: file, line: line) }
    }

    private func near(_ actual: Double, _ expected: Double, _ tolerance: Double, _ what: @autoclosure () -> String,
                      file: StaticString = #filePath, line: UInt = #line) {
        if !(abs(actual - expected) <= tolerance) { XCTFail("\(what()): \(actual) vs \(expected)", file: file, line: line) }
    }

    private func steps(_ from: Double, _ through: Double, _ by: Double) -> [Double] {
        var out: [Double] = [], v = from
        if by > 0 { while v <= through { out.append(v); v += by } } else { while v >= through { out.append(v); v += by } }
        return out
    }

    func testTheNumbersAreAndroids() {
        XCTAssertEqual(SheetSpring.OPEN_DAMPING, 0.75); XCTAssertEqual(SheetSpring.OPEN_STIFFNESS, 18)
        XCTAssertEqual(SheetSpring.CLOSE_DAMPING, 1); XCTAssertEqual(SheetSpring.CLOSE_STIFFNESS, 16); XCTAssertEqual(SheetSpring.CLOSE_PAST, 0.05)
        XCTAssertEqual(SheetSpring.COMMIT, 0.25); XCTAssertEqual(SheetSpring.FLING_PT, 700); XCTAssertEqual(SheetSpring.QUICK_MS, 250)
        XCTAssertEqual(SheetSpring.CAP_PT, 18); XCTAssertEqual(SheetSpring.REST_PT, 0.5); XCTAssertEqual(SheetSpring.LONGEST, 1.2)
    }

    /// Both springs solve x'' + 2 z w x' + w^2 x = 0 from x0, v0 (checked by finite differences).
    func testSpringMatchesItsEquation() {
        for spring in [SheetSpring.OPENING, SheetSpring.CLOSING] {
            let z = spring.damping, w = spring.stiffness, h = 1e-4
            for start in [(-1000.0, 0.0), (500, -3000), (-20, 4000), (0, 1000)] {
                let (x0, v0) = start
                near(spring.position(x0, v0, 0), x0, 1e-9, "starts at x0")
                near(spring.velocity(x0, v0, 0), v0, 1e-6, "starts at v0")
                for t in steps(0.01, 0.8, 0.037) {
                    let x = spring.position(x0, v0, t)
                    let a = (spring.position(x0, v0, t + h) - 2 * x + spring.position(x0, v0, t - h)) / (h * h)
                    let v = spring.velocity(x0, v0, t)
                    near(a + 2 * z * w * v + w * w * x, 0, 1e-3 * (abs(x0) * w * w + abs(v0) * w + 1), "the equation holds at \(t) (z \(z))")
                }
            }
        }
        XCTAssertNil(SheetSpring.Spring(damping: 1.2, stiffness: 10), "an overdamped spring is refused")
        XCTAssertNil(SheetSpring.Spring(damping: 0.5, stiffness: 0), "no stiffness is refused")
    }

    func testVelocityIsThePositionsSlope() {
        let h = 1e-6
        for spring in [SheetSpring.OPENING, SheetSpring.CLOSING] {
            for t in steps(0, 0.6, 0.05) {
                let slope = (spring.position(-800, 1200, t + h) - spring.position(-800, 1200, t - min(h, t))) / (h + min(h, t))
                near(spring.velocity(-800, 1200, t), slope, 1e-2 * 800 * 18, "velocity is the slope at \(t)")
            }
        }
    }

    /// From any release that opens (a quarter to all of it shown, at rest or flung up at up to 6000 pt/s), the sheet
    /// reaches open, passes it once by under the cap, comes back, and any second ripple is barely visible.
    func testOpeningBouncesOnceWithinTheCap() {
        var biggest = 0.0
        for travel in TRAVELS { for shown in steps(0.25, 1.0001, 0.05) { for up in [0.0, 300, 700, 2000, 4000, 6000] {
            let plan = SheetSpring.Plan.open(offset: (1 - shown) * travel, velocity: -up * DP, travel: travel, cap: CAP, tolerance: REST)
            var lowest = 0.0, ripple = 0.0, passed = false, back = false, previous = (1 - shown) * travel
            for t in steps(0, plan.seconds, 0.001) {
                let o = plan.offset(t)
                require(o > -CAP, "never past the cap: \(o / DP) pt")
                if o < 0 { passed = true }
                if passed && o >= previous && o < 0 && !back { back = true }
                if back && o > 0 { ripple = max(ripple, o) }
                lowest = min(lowest, o)
                previous = o
            }
            if shown < 0.95 || up > 0 { require(lowest < -0.5 * DP, "a visible bounce from \(shown) at \(up) pt/s: \(lowest / DP) pt") }
            require(ripple < (up <= 2000 && shown < 0.85 ? 1 : 3) * DP, "the second ripple is barely visible: \(ripple / DP) pt from \(shown) at \(up)")
            biggest = max(biggest, -lowest)
        } } }
        require(biggest < CAP && biggest > CAP * 0.9, "the hardest fling nears the cap without passing it: \(biggest / DP) pt")
        // From rest a quarter shown on a 600 pt sheet: about 3% of the way (11 pt), the peak a quarter second in.
        let travel = 600 * DP
        let rest = SheetSpring.Plan.open(offset: 0.75 * travel, velocity: 0, travel: travel, cap: CAP, tolerance: REST)
        var lowest = 0.0, at = 0.0
        for t in steps(0, rest.seconds, 0.001) where rest.offset(t) < lowest { lowest = rest.offset(t); at = t }
        require(-lowest / DP > 8 && -lowest / DP < 14, "from rest the bounce is about 11 pt: \(-lowest / DP)")
        require(at > 0.2 && at < 0.3, "its peak about a quarter second in: \(at)")
        var previous = rest.offset(0)
        for t in steps(0.001, at, 0.001) { require(rest.offset(t) <= previous + 1e-9, "monotonic until the bounce at \(t)"); previous = rest.offset(t) }
        previous = rest.offset(at)
        for t in steps(at + 0.001, 0.45, 0.001) { require(rest.offset(t) >= previous - 1e-9, "the way back is monotonic at \(t)"); previous = rest.offset(t) }
    }

    /// Settled (within half a point) in about 450 to 550 ms from a commit-point release, and never past 800 ms.
    func testOpeningSettlesInTheOwnersWindow() {
        for travel in TRAVELS {
            let commit = SheetSpring.Plan.open(offset: 0.75 * travel, velocity: 0, travel: travel, cap: CAP, tolerance: REST)
            require(commit.millis >= 450 && commit.millis <= (travel > 700 * DP ? 600 : 550), "a commit-point release settles in about half a second: \(commit.millis) ms on \(travel / DP) pt")
            for shown in steps(0.25, 1, 0.05) { for up in [0.0, 700, 3000] {
                let plan = SheetSpring.Plan.open(offset: (1 - shown) * travel, velocity: -up * DP, travel: travel, cap: CAP, tolerance: REST)
                require(plan.millis <= 800, "settles within 800 ms: \(plan.millis)")
                for t in steps(plan.seconds, plan.seconds + 0.3, 0.005) { require(abs(plan.offset(t)) <= REST, "stays settled after its end") }
                if shown < 0.9 { require(abs(plan.offset(plan.seconds - 0.1)) <= 3 * DP, "close to rest 100 ms before the end") }
            } }
        }
        XCTAssertEqual(SheetSpring.Plan.open(offset: 0, velocity: 0, travel: 600 * DP, cap: CAP, tolerance: REST).millis, 0, "already open and still")
    }

    /// Snap-back and close: critically damped, so the sheet only ever goes down (unless flung up first).
    func testClosingNeverBounces() {
        for travel in TRAVELS { for shown in steps(0.01, 1.0001, 0.03) { for down in [0.0, 300, 700, 3000] {
            let from = (1 - shown) * travel
            let plan = SheetSpring.Plan.close(offset: from, velocity: down * DP, travel: travel)
            require(!plan.open, "a close plan")
            var previous = from
            for t in steps(0.001, plan.seconds, 0.001) {
                let o = plan.offset(t)
                require(o >= previous - 1e-9, "closing only goes down: \(previous) -> \(o) at \(t)")
                previous = o
            }
            require(plan.offset(plan.seconds) >= travel, "it ends wholly at closed")
        } } }
        let travel = 600 * DP
        let drift = SheetSpring.Plan.close(offset: 0.85 * travel, velocity: -300 * DP, travel: travel)
        var highest = 0.85 * travel, falling = false, previous = highest
        for t in steps(0.001, drift.seconds, 0.001) {
            let o = drift.offset(t)
            if o > previous { falling = true }
            if falling { require(o >= previous - 1e-9, "once it falls it keeps falling") }
            highest = min(highest, o); previous = o
        }
        require(highest > 0.8 * travel, "a slow upward drift lifts it barely: \(1 - highest / travel)")
    }

    /// From rest every close takes about 0.3 s (a 10% snap-back and a close from open alike); a fling down is quicker.
    func testClosingTakesAboutAThirdOfASecond() {
        for travel in TRAVELS { for shown in [0.05, 0.1, 0.15, 0.24, 0.5, 1] {
            let plan = SheetSpring.Plan.close(offset: (1 - shown) * travel, velocity: 0, travel: travel)
            require(plan.millis >= 250 && plan.millis <= 350, "a close from \(shown) shown takes \(plan.millis) ms")
            let flung = SheetSpring.Plan.close(offset: (1 - shown) * travel, velocity: 2000 * DP, travel: travel)
            require(flung.millis < plan.millis, "a fling down is quicker")
        } }
        XCTAssertEqual(SheetSpring.Plan.close(offset: 600 * DP, velocity: 0, travel: 600 * DP).millis, 0, "already closed")
        XCTAssertEqual(SheetSpring.Plan.close(offset: 700 * DP, velocity: 0, travel: 600 * DP).millis, 0, "below closed")
    }

    /// Position and velocity carry over from the finger, both on the way and past open (where the soft limit is undone).
    func testHandOffKeepsPositionAndSpeed() {
        let travel = 600 * DP
        for offset in [0.6 * travel, 0.1 * travel, 0, -5 * DP, -15 * DP] { for v in [-1500 * DP, -200 * DP, 0, 400 * DP] {
            let open = SheetSpring.Plan.open(offset: offset, velocity: v, travel: travel, cap: CAP, tolerance: REST)
            if open.seconds == 0 { continue }
            near(open.offset(0), offset, 1e-6 * travel, "opening starts where the sheet is (\(offset))")
            near(open.velocity(0), v, 1e-3 * abs(v) + 1e-6, "opening starts at the finger's speed (\(offset), \(v))")
            let h = 1e-5
            near((open.offset(h) - open.offset(0)) / h, v, 0.02 * abs(v) + 50, "and moves at it (\(offset), \(v))")
            if offset < 0 { continue }
            let close = SheetSpring.Plan.close(offset: offset, velocity: v, travel: travel)
            near(close.offset(0), offset, 1e-6 * travel, "closing starts where the sheet is")
            near(close.velocity(0), v, 1e-3 * abs(v) + 1e-6, "closing starts at the finger's speed")
        } }
    }

    private func opens(_ startedOpen: Bool, _ offset: Double, _ travel: Double, _ velocity: Double, _ ms: Int64) -> Bool {
        SheetSpring.opens(startedOpen: startedOpen, offset: offset, travel: travel, velocity: velocity, fling: FLING, minFling: MIN_FLING, gestureMs: ms)
    }

    /// V1 is a quarter of the travel from where the drag began; a fling decides alone; at exactly a quarter, it commits.
    func testReleaseDecision() {
        let travel = 600 * DP, slow: Int64 = 1000
        XCTAssertFalse(opens(false, travel, travel, 0, slow), "nothing shown: closed")
        XCTAssertFalse(opens(false, 0.9 * travel, travel, 0, slow), "10% shown: back")
        XCTAssertFalse(opens(false, 0.76 * travel, travel, 0, slow), "24% shown: back")
        XCTAssertTrue(opens(false, 0.75 * travel, travel, 0, slow), "exactly 25%: open")
        XCTAssertTrue(opens(false, 0.6 * travel, travel, 0, slow), "40% shown: open")
        XCTAssertTrue(opens(false, -10, travel, 0, slow), "past open: open")
        XCTAssertTrue(opens(false, 0.95 * travel, travel, -FLING, slow), "5% shown, flung up: open")
        XCTAssertFalse(opens(false, 0.2 * travel, travel, FLING, slow), "80% shown, flung down: closed")
        XCTAssertTrue(opens(false, 0.6 * travel, travel, FLING * 0.9, slow), "40% shown, drifting down below a fling: open")
        XCTAssertFalse(opens(false, 0.9 * travel, travel, -FLING * 0.9, slow), "10% shown, rising below a fling: back")
        XCTAssertTrue(opens(true, 0.1 * travel, travel, 0, slow), "10% down: back open")
        XCTAssertTrue(opens(true, 0.24 * travel, travel, 0, slow), "24% down: back open")
        XCTAssertFalse(opens(true, 0.25 * travel, travel, 0, slow), "exactly 25% down: closes")
        XCTAssertFalse(opens(true, 0.4 * travel, travel, 0, slow), "40% down: closes")
        XCTAssertFalse(opens(true, 0.05 * travel, travel, FLING, slow), "5% down, flung down: closes")
        XCTAssertTrue(opens(true, 0.6 * travel, travel, -FLING, slow), "60% down, flung up: open")
        XCTAssertTrue(opens(true, -10, travel, 0, slow), "pulled past open: open")
        XCTAssertTrue(opens(true, 0, 0, 0, slow) && !opens(false, 0, 0, 0, slow), "no travel: as it started")
    }

    /// A flick that lifts right after the swipe is recognised: open even below the fling speed.
    func testQuickFlickStillOpens() {
        let travel = 600 * DP, shown = 20 * DP
        XCTAssertTrue(opens(false, travel - shown, travel, -400 * DP, 80), "an 80 ms flick at 400 pt/s opens")
        XCTAssertTrue(opens(false, travel - shown, travel, -MIN_FLING, SheetSpring.QUICK_MS), "at the quick limit, at the minimum fling, opens")
        XCTAssertFalse(opens(false, travel - shown, travel, -400 * DP, SheetSpring.QUICK_MS + 1), "a slower gesture at the same speed does not")
        XCTAssertFalse(opens(false, travel - shown, travel, -MIN_FLING * 0.5, 80), "a quick touch barely moving at the end does not")
        XCTAssertFalse(opens(false, travel - shown, travel, 0, -1), "settling by position (-1) is no flick")
        XCTAssertFalse(opens(true, 0.05 * travel, travel, 400 * DP, 90), "a quick flick down on the open sheet closes it")
    }

    private func caught(_ closing: Bool, _ at: Double, _ to: Double, _ travel: Double, _ velocity: Double, _ ms: Int64) -> Bool {
        SheetSpring.caughtOpens(closing: closing, caughtAt: at, offset: to, moved: at - to, travel: travel, velocity: velocity,
                                fling: FLING, minFling: MIN_FLING, gestureMs: ms)
    }

    private func caughtOpens(_ closing: Bool, _ at: Double, _ to: Double, _ moved: Double, _ travel: Double, _ velocity: Double, _ ms: Int64) -> Bool {
        SheetSpring.caughtOpens(closing: closing, caughtAt: at, offset: to, moved: moved, travel: travel, velocity: velocity,
                                fling: FLING, minFling: MIN_FLING, gestureMs: ms)
    }

    /// A sheet caught while it settled: it carries on unless the catch moved it a quarter of the travel against its settle.
    func testCaughtCarriesOn() {
        let travel = 1800.0, slow: Int64 = 900
        XCTAssertFalse(caught(true, 900, 900, travel, 0, slow), "a plain tap on a closing sheet: carries on closing")
        XCTAssertFalse(caught(true, 900, 900, travel, 0, 80), "a quick plain tap: carries on closing")
        XCTAssertFalse(caught(true, 900, 900 - 0.24 * travel, travel, 0, slow), "caught closing, up 24%: carries on closing")
        XCTAssertTrue(caught(true, 900, 900 - 0.25 * travel, travel, 0, slow), "caught closing, up exactly 25%: reopens")
        XCTAssertFalse(caught(true, 900, 900 + 100, travel, 0, slow), "caught closing, taken lower: closes")
        XCTAssertTrue(!caught(true, 900, 900, travel, 0, slow) && opens(false, 900, travel, 0, slow), "back to its start: closes, where a pull would open")
        XCTAssertTrue(caught(true, 0.9 * travel, 0.65 * travel, travel, 0, slow), "caught at a tenth, up 25%: reopens")
        XCTAssertTrue(caught(true, 900, 900, travel, -FLING, slow), "caught closing, flung up: reopens")
        XCTAssertFalse(caught(true, 900, 900 - 0.4 * travel, travel, FLING, slow), "caught closing, up 40% but flung down: closes")
        XCTAssertTrue(caught(true, 900, 900 - 50, travel, -MIN_FLING, 120), "caught closing, a quick flick up: reopens")
        XCTAssertTrue(caught(false, 300, 300, travel, 0, slow), "a plain catch on an opening sheet: keeps opening")
        XCTAssertTrue(caught(false, 300, 300 + 0.24 * travel, travel, 0, slow), "caught opening, down 24%: keeps opening")
        XCTAssertFalse(caught(false, 300, 300 + 0.25 * travel, travel, 0, slow), "caught opening, down exactly 25%: closes")
        XCTAssertTrue(caught(false, 300, 250, travel, 0, slow), "caught opening, taken higher: opens")
        XCTAssertFalse(caught(false, 300, 300, travel, FLING, slow), "caught opening, flung down: closes")
        XCTAssertFalse(caught(false, 300, 300 + 50, travel, MIN_FLING, 120), "caught opening, a quick flick down: closes")
        XCTAssertTrue(caught(true, 0.1 * travel, 0, travel, 0, slow), "caught closing at 90% shown, pushed fully open: stays open")
        XCTAssertTrue(caught(true, 0.1 * travel, -10, travel, 0, slow), "caught closing at 90% shown, pushed past open: stays open")
        XCTAssertFalse(caught(true, 0.1 * travel, 1, travel, 0, slow), "caught closing at 90% shown, pushed to just under open: closes")
        XCTAssertFalse(caught(false, 0.9 * travel, travel, travel, 0, slow), "caught opening at 10% shown, pulled fully down: closes")
        XCTAssertTrue(caught(false, 0.9 * travel, travel - 1, travel, 0, slow), "caught opening at 10% shown, pulled almost down: keeps opening")
        // A close that started during the opening bounce (past open), caught there: the finger's own distance decides.
        let bounce = -5.0, bounceRaw = SheetSpring.undragged(bounce, cap: CAP)
        XCTAssertFalse(caughtOpens(true, bounce, bounce, 0, travel, 0, slow), "caught closing past open, a plain tap: carries on closing")
        XCTAssertFalse(caughtOpens(true, bounce, bounce, 0, travel, 0, 80), "caught closing past open, a quick plain tap: carries on closing")
        let nudged = SheetSpring.dragged(bounceRaw - 30, travel: travel, cap: CAP)
        XCTAssertFalse(caughtOpens(true, bounce, nudged, 30, travel, 0, slow), "caught closing past open, nudged 30 up, slow: carries on closing")
        XCTAssertTrue(caughtOpens(true, bounce, bounce, 0, travel, -FLING, slow), "caught closing past open, flung up: reopens")
        for share in [0.25, 0.4] {
            let up = share * travel, to = SheetSpring.dragged(bounceRaw - up, travel: travel, cap: CAP)
            XCTAssertTrue((bounce - to) / travel < SheetSpring.COMMIT && to >= -CAP, "the rubber band holds the sheet within the cap (\(to))")
            XCTAssertTrue(caughtOpens(true, bounce, to, up, travel, 0, slow), "caught closing past open, a slow drag up \(share): reopens")
        }
        let short24 = 0.24 * travel
        XCTAssertFalse(caughtOpens(true, bounce, SheetSpring.dragged(bounceRaw - short24, travel: travel, cap: CAP), short24, travel, 0, slow), "up 24%: carries on closing")
        let down = 0.25 * travel
        XCTAssertFalse(caughtOpens(false, bounce, SheetSpring.dragged(bounceRaw + down, travel: travel, cap: CAP), -down, travel, 0, slow), "caught opening past open, dragged down a quarter: closes")
        XCTAssertTrue(caughtOpens(false, bounce, bounce, 0, travel, 0, slow), "caught opening past open, a plain catch: keeps opening")
        XCTAssertTrue(caught(false, travel, travel, travel, 0, slow), "caught opening at closed, a plain tap: keeps opening")
        XCTAssertFalse(caught(false, travel, travel, travel, FLING, slow), "caught opening at closed, flung down: closes")
        XCTAssertTrue(!caught(true, 0, 0, 0, 0, slow) && caught(false, 0, 0, 0, 0, slow), "no travel: carries on")
    }

    /// Past open a drag moves the sheet a third as far, easing toward the cap, never past it; the inverse round-trips.
    func testRubberBand() {
        let travel = 600 * DP
        near(SheetSpring.dragged(-3, travel: travel, cap: CAP), -1, 0.01, "a third of the finger at first")
        var previous = 0.0
        for raw in steps(0, -2000 * DP, -1) {
            let o = SheetSpring.dragged(raw, travel: travel, cap: CAP)
            require(o >= -CAP && o <= previous, "monotonic and never past the cap at \(raw)")
            previous = o
        }
        XCTAssertLessThan(SheetSpring.dragged(-60 * DP, travel: travel, cap: CAP), -0.7 * CAP, "a long pull nears the cap")
        XCTAssertTrue(SheetSpring.dragged(100, travel: travel, cap: CAP) == 100 && SheetSpring.dragged(travel + 500, travel: travel, cap: CAP) == travel,
                      "1:1 on the way, never below closed")
        for raw in [-1.0, -10, -100, -400, 0, 50, 800] {
            near(SheetSpring.undragged(SheetSpring.dragged(raw, travel: travel, cap: CAP), cap: CAP), raw, abs(raw) * 1e-6 + 1e-6, "undragged round-trips \(raw)")
        }
        near(SheetSpring.dragSlope(0, cap: CAP), 1, 0, "1:1 at open")
        near(SheetSpring.dragSlope(-1e-9, cap: CAP), 1.0 / 3, 1e-6, "a third just past open")
        XCTAssertLessThan(SheetSpring.dragSlope(-400, cap: CAP), 1.0 / 3, "less further on")
        near(SheetSpring.capped(-1e-6, cap: CAP), -1e-6, 1e-9, "no kink at open")
        XCTAssertTrue(SheetSpring.capped(-1e6, cap: CAP) >= -CAP && SheetSpring.capped(5, cap: CAP) == 5, "capped past open only")
    }

    /// A plan ends exactly at open (0) or at closed (the travel).
    func testEndsExactly() {
        let travel = 600 * DP
        let open = SheetSpring.Plan.open(offset: 0.5 * travel, velocity: 0, travel: travel, cap: CAP, tolerance: REST)
        XCTAssertTrue(open.offset(open.seconds) == 0 && open.offset(open.seconds + 1) == 0, "open ends at 0")
        let close = SheetSpring.Plan.close(offset: 0.5 * travel, velocity: 0, travel: travel)
        XCTAssertEqual(close.offset(close.seconds), travel, "closed ends at the travel")
        XCTAssertTrue(open.seconds <= SheetSpring.LONGEST && close.seconds <= SheetSpring.LONGEST, "both within the longest")
    }
}
