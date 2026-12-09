// SheetMorph (SheetMorphTest.java, ported case by case): the dock growing into its All sheet. Points for Android's dp: a
// 412 x 915 phone with a floating dock, the same phone with an edge-to-edge square-bottomed dock (the iPhone's), and a
// 790 x 820 unfolded Fold with a centred, narrower dock; plus the iPhone's own 375 x 812 with its dock. Each is swept
// from the dock to open and past it in 0.25 pt steps.

import XCTest
@testable import VoltKit

final class SheetMorphTests: XCTestCase {
    private let DP = 1.0
    private var CAP: Double { SheetSpring.CAP_PT * DP }

    private struct Case { let name: String; let dock: SheetMorph.Box; let open: SheetMorph.Box; var travel: Double { dock.top - open.top } }

    private func require(_ ok: Bool, _ what: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
        if !ok { XCTFail(what(), file: file, line: line) }
    }

    private func near(_ actual: Double, _ expected: Double, _ tolerance: Double, _ what: @autoclosure () -> String,
                      file: StaticString = #filePath, line: UInt = #line) {
        if !(abs(actual - expected) <= tolerance) { XCTFail("\(what()): \(actual) (expected \(expected) ± \(tolerance))", file: file, line: line) }
    }

    private var cases: [Case] {
        let w = 412 * DP, h = 915 * DP, nav = 24 * DP, r = 26 * DP, s = 24 * DP
        let surface: UInt32 = 0xff1f201e, bg: UInt32 = 0xff111211, hair: UInt32 = 0x1ff4f5f0, raised: UInt32 = 0xff2a2b28
        let phoneOpen = SheetMorph.Box(left: 0, top: h - 430 * DP, right: w, bottom: h + 24 * DP, radii: [s, s, 0, 0], fill: bg, stroke: raised, strokeWidth: DP, elevation: 0)
        let floating = SheetMorph.Box(left: 14 * DP, top: h - nav - 10 * DP - 94 * DP, right: w - 14 * DP, bottom: h - nav - 10 * DP, radii: [r, r, r, r], fill: surface, stroke: hair, strokeWidth: DP, elevation: 7 * DP)
        let edge = SheetMorph.Box(left: -DP, top: h - 120 * DP, right: w + DP, bottom: h + DP, radii: [r, r, 0, 0], fill: surface, stroke: hair, strokeWidth: DP, elevation: 7 * DP)
        let fw = 790 * DP, fh = 820 * DP, dw = 742 * DP
        let foldOpen = SheetMorph.Box(left: 0, top: fh - 600 * DP, right: fw, bottom: fh + 24 * DP, radii: [s, s, 0, 0], fill: bg, stroke: raised, strokeWidth: DP, elevation: 0)
        let centred = SheetMorph.Box(left: (fw - dw) / 2, top: fh - nav - 10 * DP - 80 * DP, right: (fw + dw) / 2, bottom: fh - nav - 10 * DP, radii: [r, r, r, r], fill: surface, stroke: hair, strokeWidth: DP, elevation: 7 * DP)
        // The iPhone at 375 x 812: its dock edge to edge, square-bottomed, no outline, to the screen's bottom edge; the
        // sheet reaching 24 pt below it.
        let iw = 375.0, ih = 812.0
        let iphoneDock = SheetMorph.Box(left: 0, top: ih - 34 - 96, right: iw, bottom: ih, radii: [r, r, 0, 0], fill: 0xff1f201e, stroke: 0, strokeWidth: 0, elevation: 1)
        let iphoneOpen = SheetMorph.Box(left: 0, top: 120, right: iw, bottom: ih + 24, radii: [s, s, 0, 0], fill: bg, stroke: raised, strokeWidth: 1, elevation: 0)
        return [Case(name: "phone, floating dock", dock: floating, open: phoneOpen),
                Case(name: "phone, edge-to-edge square-bottomed dock (#508)", dock: edge, open: phoneOpen),
                Case(name: "unfolded Fold, centred dock", dock: centred, open: foldOpen),
                Case(name: "iPhone 375, its dock", dock: iphoneDock, open: iphoneOpen)]
    }

    func testTheNumbersAreAndroids() {
        XCTAssertEqual(SheetMorph.BUTTONS_GONE, 0.25)
        XCTAssertEqual(SheetMorph.CONTENT_FROM, 0.35)
        XCTAssertEqual(SheetMorph.LIFT_PT, 8)
        XCTAssertEqual(SheetMorph.READABLE, 0.5)
    }

    /// At the dock (offset = travel, and past it) every value is the dock's exactly; at open, the sheet's exactly.
    func testExactEnds() {
        for c in cases {
            XCTAssertEqual(SheetMorph.at(dock: c.dock, open: c.open, offset: c.travel, travel: c.travel), c.dock, "\(c.name): at the dock")
            XCTAssertEqual(SheetMorph.at(dock: c.dock, open: c.open, offset: c.travel + 40, travel: c.travel), c.dock, "\(c.name): below the dock still the dock")
            XCTAssertEqual(SheetMorph.at(dock: c.dock, open: c.open, offset: 0, travel: c.travel), c.open, "\(c.name): at open")
            XCTAssertEqual(SheetMorph.progress(c.travel, travel: c.travel), 0)
            XCTAssertEqual(SheetMorph.progress(0, travel: c.travel), 1)
        }
    }

    private func toward(_ before: Double, _ now: Double, _ end: Double) -> Bool { abs(now - end) <= abs(before - end) + 1e-9 }
    private func between(_ v: Double, _ a: Double, _ b: Double) -> Bool { v >= min(a, b) - 1e-9 && v <= max(a, b) + 1e-9 }

    /// From the dock to open: the top only rises, the sides only widen, the bottom only falls, and radii, fill and
    /// shadow only move toward the sheet's; the surface always covers the dock's place; no edge jumps.
    func testMonotonic() {
        for c in cases {
            var last = SheetMorph.at(dock: c.dock, open: c.open, offset: c.travel, travel: c.travel)
            var offset = c.travel - 0.25
            while offset >= 0 {
                let now = SheetMorph.at(dock: c.dock, open: c.open, offset: offset, travel: c.travel)
                require(now.top < last.top, "\(c.name): the top rises at \(offset)")
                require(toward(last.left, now.left, c.open.left) && toward(last.right, now.right, c.open.right), "\(c.name): the sides move toward the sheet's at \(offset)")
                require(now.bottom >= last.bottom - 1e-9, "\(c.name): the bottom only falls at \(offset)")
                for i in 0..<4 { require(toward(last.radii[i], now.radii[i], c.open.radii[i]), "\(c.name): corner \(i) at \(offset)") }
                require(toward(last.elevation, now.elevation, c.open.elevation), "\(c.name): the shadow at \(offset)")
                for shift: UInt32 in [0, 8, 16, 24] {
                    require(toward(Double((last.fill >> shift) & 255), Double((now.fill >> shift) & 255), Double((c.open.fill >> shift) & 255)), "\(c.name): the fill at \(offset)")
                }
                require(between(now.left, c.dock.left, c.open.left) && between(now.right, c.dock.right, c.open.right), "\(c.name): the sides stay between at \(offset)")
                require(now.top <= c.dock.top && now.bottom >= c.dock.bottom - 1e-9 && now.left <= max(c.dock.left, 0) + 1e-9
                        && now.right >= min(c.dock.right, c.open.right) - 1e-9, "\(c.name): the surface covers the dock's place at \(offset)")
                require(abs(now.left - last.left) < 3 && abs(now.right - last.right) < 3 && abs(now.bottom - last.bottom) < 3, "\(c.name): no edge jumps at \(offset)")
                last = now
                offset -= 0.25
            }
        }
    }

    /// Past open (the bounce and the rubber band, up to the cap): the sheet's shape, the top and bottom raised by the offset.
    func testPastOpen() {
        for c in cases {
            var offset = -0.25
            while offset >= -CAP {
                let now = SheetMorph.at(dock: c.dock, open: c.open, offset: offset, travel: c.travel)
                near(now.top, c.open.top + offset, 1e-9, "\(c.name): past open the top is open's plus the offset")
                near(now.bottom, c.open.bottom + offset, 1e-9, "\(c.name): past open the bottom rides up with it")
                require(now.top >= c.open.top - CAP - 1e-9, "\(c.name): never past open by more than the cap")
                require(now.left == c.open.left && now.right == c.open.right && now.radii == c.open.radii, "\(c.name): past open the sheet's sides and corners")
                require(now.fill == c.open.fill && now.elevation == c.open.elevation, "\(c.name): past open the fill and shadow are the sheet's")
                offset -= 0.25
            }
        }
    }

    /// The top is open's top plus the offset everywhere: 1:1 with the finger and the spring.
    func testTopFollowsOffset() {
        for c in cases {
            var offset = c.travel
            while offset >= -CAP {
                near(SheetMorph.at(dock: c.dock, open: c.open, offset: offset, travel: c.travel).top, c.open.top + min(offset, c.travel), 1e-6, "\(c.name): the top follows at \(offset)")
                offset -= 7.3
            }
        }
    }

    /// The dock's buttons are gone by a quarter, the sheet's content shows from 35%: never both, each monotonic.
    func testContentWindows() {
        var lastButtons = 1.0, lastContent = 0.0, lastLift = SheetMorph.LIFT_PT * DP
        var p = -0.2
        while p <= 1.1 {
            let buttons = SheetMorph.buttons(p), content = SheetMorph.content(p), lift = SheetMorph.lift(p, lift: SheetMorph.LIFT_PT * DP)
            require(buttons >= 0 && buttons <= 1 && content >= 0 && content <= 1, "opacities within 0..1 at \(p)")
            require(min(buttons, content) == 0, "the dock's buttons and the sheet's content never show together (\(p): \(buttons), \(content))")
            if p >= SheetMorph.BUTTONS_GONE { require(buttons == 0, "the buttons are gone by a quarter (\(p))") }
            if p <= SheetMorph.CONTENT_FROM { require(content == 0, "the content is hidden up to 35% (\(p))") }
            if p <= 0 { require(buttons == 1, "the buttons are whole at the dock") }
            if p >= 1 { require(content == 1 && lift == 0, "the content is whole and in place at open and past it") }
            require(buttons <= lastButtons + 1e-12 && content >= lastContent - 1e-12, "the fades only go one way at \(p)")
            require(lift <= lastLift + 1e-12 && lift >= 0 && lift <= SheetMorph.LIFT_PT * DP + 1e-9, "the content settles up by at most 8 pt at \(p)")
            lastButtons = buttons; lastContent = content; lastLift = lift
            p += 0.0005
        }
        XCTAssertLessThan(SheetMorph.BUTTONS_GONE, SheetMorph.CONTENT_FROM, "a gap between the two fades")
    }

    func testEasing() {
        XCTAssertEqual(SheetMorph.ease(0), 0); XCTAssertEqual(SheetMorph.ease(1), 1)
        XCTAssertEqual(SheetMorph.ease(-3), 0); XCTAssertEqual(SheetMorph.ease(4), 1)
        var last = 0.0, p = 0.001
        while p < 1 { let e = SheetMorph.ease(p); require(e >= last && e > 0 && e < 1, "ease rises at \(p)"); last = e; p += 0.001 }
        for c in [(0.2, 0.0, 0.0, 1.0), (0.4, 0, 1, 1), (0, 0, 0.2, 1)] {
            let curve = MotionCurve(c.0, c.1, c.2, c.3)
            var t = 0.05
            while t < 1 {
                let u = 1 - t
                let x = 3 * u * u * t * c.0 + 3 * u * t * t * c.2 + t * t * t, y = 3 * u * u * t * c.1 + 3 * u * t * t * c.3 + t * t * t
                near(curve.at(x), y, 1e-9, "the curve \(c) at t \(t)")
                t += 0.05
            }
        }
        XCTAssertEqual(SheetMorph.STANDARD, MotionCurve(0.2, 0, 0, 1))
        XCTAssertEqual(SheetMorph.FADE_OUT, MotionCurve(0.4, 0, 1, 1))
        XCTAssertEqual(SheetMorph.FADE_IN, MotionCurve(0, 0, 0.2, 1))
    }

    func testColours() {
        XCTAssertEqual(SheetMorph.mix(0xff000000, 0xffffffff, 0), 0xff000000)
        XCTAssertEqual(SheetMorph.mix(0xff000000, 0xffffffff, 1), 0xffffffff)
        XCTAssertEqual(SheetMorph.mix(0x00ff0000, 0xff0000ff, 0.5), 0x80800080, "each channel, alpha too")
    }

    /// The frame the iPhone draws: the dock exactly until the travel is known, then the morph's numbers.
    func testFrame() {
        let c = cases[3]
        let before = SheetMorph.frame(dock: c.dock, open: nil, offset: 0, travel: 0, lift: 8)
        XCTAssertEqual(before.box, c.dock); XCTAssertEqual(before.buttons, 1); XCTAssertEqual(before.content, 0); XCTAssertEqual(before.showing, 0)
        let half = SheetMorph.frame(dock: c.dock, open: c.open, offset: c.travel / 2, travel: c.travel, lift: 8)
        XCTAssertEqual(half.buttons, 0); XCTAssertEqual(half.content, SheetMorph.content(0.5), accuracy: 1e-12)
        XCTAssertEqual(half.panelY, c.travel / 2 + SheetMorph.lift(0.5, lift: 8), accuracy: 1e-12)
        XCTAssertEqual(half.showing, 0.5, accuracy: 1e-12)
        let bounce = SheetMorph.frame(dock: c.dock, open: c.open, offset: -6, travel: c.travel, lift: 8)
        XCTAssertEqual(bounce.showing, 1, "the dim holds at its fullest past open")
        XCTAssertEqual(bounce.panelY, -6, "the content rides the bounce, in place")
    }
}
