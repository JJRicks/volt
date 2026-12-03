// The Java tests' own cases, ported: ChargeTraceDetailTest whole; ChargeBarDragTest's rules (the mark, offered values,
// geometry and right to left, steps, a touch only near the mark, the band below the stage); and ChargingFitTest's
// invariants (sound: the plan fills the slot, the readings stay, the track stays under the percentage, the percentage
// never below its least height) checked over every plan the golden file holds. The rest of those suites' inputs are in
// ios/Parity/charging-views-v1.json with Java's answers (ChargingViewsParityTests).
import Foundation
import XCTest
@testable import VoltKit

final class ChargingViewsJavaTests: XCTestCase {
    // MARK: ChargeTraceDetailTest

    func testTraceDetail() {
        typealias D = ChargeTraceDetail
        let version = ChargingEstimate.ESTIMATOR_VERSION
        let brief = D.shortVersion(version)!
        XCTAssertEqual(brief.replacingOccurrences(of: "\u{2060}", with: ""), String(version.prefix { $0 != "." }) + "\u{2026}")
        let units = Array(brief.utf16)
        for (i, u) in units.enumerated() where u == 0x2D { XCTAssertTrue(i + 1 < units.count && units[i + 1] == 0x2060, "no break after the hyphen at \(i)") }
        XCTAssertEqual(D.shortVersion("v12"), "v12")
        XCTAssertNil(D.shortVersion(nil)); XCTAssertNil(D.shortVersion(" "))
        XCTAssertEqual(D.pick(fullLine: 300, version: 60, shortVersion: 60, room: 360), .full)
        XCTAssertEqual(D.pick(fullLine: 360, version: 60, shortVersion: 60, room: 360), .full)
        XCTAssertEqual(D.pick(fullLine: 500, version: 60, shortVersion: 60, room: 360), .wrapped)
        XCTAssertEqual(D.pick(fullLine: 620, version: 400, shortVersion: 120, room: 360), .shortVersion)
        XCTAssertEqual(D.pick(fullLine: 620, version: 500, shortVersion: 400, room: 360), .noVersion)
        XCTAssertEqual(D.pick(fullLine: 620, version: .nan, shortVersion: .nan, room: 360), .noVersion)
        XCTAssertEqual(D.pick(fullLine: 100, version: 50, shortVersion: 50, room: 0), .noVersion)
        XCTAssertEqual(D.pick(fullLine: 100, version: 50, shortVersion: 50, room: .nan), .noVersion)
        let older = "ut5-stock-finish-v9"
        XCTAssertEqual(D.shown(older, .full), older)
        let wrapped = D.shown(older, .wrapped)!
        XCTAssertEqual(wrapped.replacingOccurrences(of: "\u{2060}", with: ""), older)
        let w = Array(wrapped.utf16)
        for (i, u) in w.enumerated() where u == 0x2D { XCTAssertTrue(i + 1 < w.count && w[i + 1] == 0x2060) }
        XCTAssertEqual(D.shown(older, .shortVersion), D.shortVersion(older))
        XCTAssertNil(D.shown(older, .noVersion))
    }

    // MARK: ChargeBarDragTest

    static let START: Float = 20, END: Float = 320, BAR: Float = 100, ABOVE: Float = 30, BELOW: Float = 18, HALF: Float = 28, SLOP: Float = 8
    static let LIMITS = [80, 85, 90, 95, 100]

    func testBarMark() {
        typealias B = ChargeBarDrag
        XCTAssertEqual(B.kind(limitControl: true, limit: 85, alertsOffered: false, alertOn: false), B.LIMIT)
        XCTAssertEqual(B.kind(limitControl: true, limit: 100, alertsOffered: false, alertOn: false), B.LIMIT)
        XCTAssertEqual(B.kind(limitControl: true, limit: nil, alertsOffered: true, alertOn: true), B.NONE)
        XCTAssertEqual(B.kind(limitControl: true, limit: 85, alertsOffered: true, alertOn: true), B.LIMIT)
        XCTAssertEqual(B.kind(limitControl: true, limit: .nan, alertsOffered: false, alertOn: false), B.NONE)
        XCTAssertEqual(B.kind(limitControl: true, limit: 0, alertsOffered: false, alertOn: false), B.NONE)
        XCTAssertEqual(B.kind(limitControl: true, limit: 120, alertsOffered: false, alertOn: false), B.NONE)
        XCTAssertEqual(B.kind(limitControl: false, limit: nil, alertsOffered: true, alertOn: true), B.ALERT)
        XCTAssertEqual(B.kind(limitControl: false, limit: 85, alertsOffered: true, alertOn: true), B.ALERT)
        XCTAssertEqual(B.kind(limitControl: false, limit: nil, alertsOffered: true, alertOn: false), B.NONE)
        XCTAssertEqual(B.kind(limitControl: false, limit: nil, alertsOffered: false, alertOn: true), B.NONE)
        XCTAssertEqual(B.kind(limitControl: false, limit: 85, alertsOffered: false, alertOn: false), B.NONE)
    }

    func testBarOnlyOfferedValues() {
        typealias B = ChargeBarDrag
        XCTAssertEqual(B.limitValues([100, 80, 85, 85, 0, 101, 90, 95]), Self.LIMITS)
        XCTAssertTrue(B.limitValues(nil).isEmpty && B.limitValues([0, 150]).isEmpty)
        let alerts = B.steps(ChargeAlertPolicy.CHARGE_MIN, ChargeAlertPolicy.CHARGE_MAX, ChargeAlertPolicy.STEP)
        XCTAssertEqual(alerts, [50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100])
        XCTAssertTrue(B.steps(10, 5, 5).isEmpty && B.steps(10, 20, 0).isEmpty)
        var p = 0.0
        while p <= 100 {
            XCTAssertTrue(B.offered(B.snap(p, Self.LIMITS)!, Self.LIMITS)); XCTAssertTrue(B.offered(B.snap(p, alerts)!, alerts))
            p += 0.5
        }
        XCTAssertEqual(B.snap(10, Self.LIMITS), 80); XCTAssertEqual(B.snap(83, Self.LIMITS), 85); XCTAssertEqual(B.snap(82.5, Self.LIMITS), 80)
        var g = B.Gesture()
        let mark = B.x(85, Self.START, Self.END, rtl: false)
        XCTAssertTrue(g.down(mark, Self.BAR, markX: mark, barY: Self.BAR, above: Self.ABOVE, below: Self.BELOW, halfWidth: Self.HALF, live: true, value: 85))
        var x: Float = -100
        while x < 500 {
            _ = g.move(x, Self.BAR, slop: Self.SLOP, start: Self.START, end: Self.END, rtl: false, allowed: Self.LIMITS)
            XCTAssertTrue(!g.dragging || B.offered(g.value, Self.LIMITS))
            x += 3
        }
        let up = g.up()
        XCTAssertTrue(up == nil || B.offered(up!, Self.LIMITS))
    }

    func testBarGeometryStepsAndTouch() {
        typealias B = ChargeBarDrag
        let s = Self.START, e = Self.END
        XCTAssertEqual(B.x(0, s, e, rtl: false), s); XCTAssertEqual(B.x(100, s, e, rtl: false), e)
        XCTAssertEqual(B.x(0, s, e, rtl: true), e); XCTAssertEqual(B.x(100, s, e, rtl: true), s)
        XCTAssertEqual(B.x(50, s, e, rtl: true), 170)
        for p in stride(from: 0, through: 100, by: 5) {
            for rtl in [false, true] { XCTAssertLessThan(abs(B.percentAt(B.x(Double(p), s, e, rtl: rtl), s, e, rtl: rtl) - Double(p)), 1e-3) }
        }
        XCTAssertEqual(B.percentAt(-50, s, e, rtl: false), 0); XCTAssertEqual(B.percentAt(900, s, e, rtl: false), 100)
        XCTAssertEqual(B.percentAt(100, 50, 50, rtl: false), 0)
        XCTAssertEqual(B.x(.nan, s, e, rtl: false), s); XCTAssertEqual(B.x(250, s, e, rtl: false), e)
        var g = B.Gesture()
        let mark = B.x(85, s, e, rtl: true)
        XCTAssertTrue(g.down(mark, Self.BAR, markX: mark, barY: Self.BAR, above: Self.ABOVE, below: Self.BELOW, halfWidth: Self.HALF, live: true, value: 85))
        XCTAssertEqual(g.move(mark - 16, Self.BAR, slop: Self.SLOP, start: s, end: e, rtl: true, allowed: Self.LIMITS), B.Gesture.STARTED)
        XCTAssertEqual(g.value, 90)
        XCTAssertEqual(g.up(), 90)
        let ltr = B.x(85, s, e, rtl: false)
        _ = g.down(ltr, Self.BAR, markX: ltr, barY: Self.BAR, above: Self.ABOVE, below: Self.BELOW, halfWidth: Self.HALF, live: true, value: 85)
        _ = g.move(ltr - 16, Self.BAR, slop: Self.SLOP, start: s, end: e, rtl: false, allowed: Self.LIMITS)
        XCTAssertEqual(g.up(), 80)
        // Steps.
        XCTAssertEqual(B.step(85, 1, Self.LIMITS), 90); XCTAssertEqual(B.step(85, -1, Self.LIMITS), 80)
        XCTAssertEqual(B.step(100, 1, Self.LIMITS), 100); XCTAssertEqual(B.step(80, -1, Self.LIMITS), 80)
        XCTAssertEqual(B.step(87, 1, Self.LIMITS), 90); XCTAssertEqual(B.step(87, -1, Self.LIMITS), 85)
        XCTAssertEqual(B.step(85, 1, []), 85)
        // Only near the mark.
        var t = B.Gesture()
        XCTAssertFalse(t.down(ltr, Self.BAR - Self.ABOVE - 1, markX: ltr, barY: Self.BAR, above: Self.ABOVE, below: Self.BELOW, halfWidth: Self.HALF, live: true, value: 85))
        XCTAssertFalse(t.down(ltr, Self.BAR + Self.BELOW + 1, markX: ltr, barY: Self.BAR, above: Self.ABOVE, below: Self.BELOW, halfWidth: Self.HALF, live: true, value: 85))
        XCTAssertFalse(t.down(ltr - Self.HALF - 1, Self.BAR, markX: ltr, barY: Self.BAR, above: Self.ABOVE, below: Self.BELOW, halfWidth: Self.HALF, live: true, value: 85))
        XCTAssertFalse(t.active)
        XCTAssertTrue(t.down(ltr + Self.HALF, Self.BAR - Self.ABOVE, markX: ltr, barY: Self.BAR, above: Self.ABOVE, below: Self.BELOW, halfWidth: Self.HALF, live: true, value: 85))
        XCTAssertEqual(t.value, 85)
        XCTAssertEqual(t.move(ltr + Self.HALF, Self.BAR - Self.ABOVE, slop: Self.SLOP, start: s, end: e, rtl: false, allowed: Self.LIMITS), B.Gesture.NOTHING)
        XCTAssertEqual(t.move(ltr + Self.HALF + Self.SLOP, Self.BAR - Self.ABOVE, slop: Self.SLOP, start: s, end: e, rtl: false, allowed: Self.LIMITS), B.Gesture.NOTHING)
        XCTAssertEqual(t.move(ltr + Self.HALF + Self.SLOP + 1, Self.BAR - Self.ABOVE, slop: Self.SLOP, start: s, end: e, rtl: false, allowed: Self.LIMITS), B.Gesture.STARTED)
        XCTAssertEqual(t.value, 90, "the mark moves by the finger's travel, not to the finger")
        // The band below the stage.
        let dp: Float = 3, width: Float = 400, track = 30 * dp, foot = track + 7.5 * dp, bottom = track + 18 * dp
        XCTAssertTrue(B.overhang(10, foot, width: width, foot: foot, bottom: bottom) && B.overhang(width, bottom, width: width, foot: foot, bottom: bottom))
        XCTAssertFalse(B.overhang(10, foot - 1, width: width, foot: foot, bottom: bottom))
        XCTAssertFalse(B.overhang(10, bottom + 1, width: width, foot: foot, bottom: bottom))
        XCTAssertFalse(B.overhang(-1, foot + 1, width: width, foot: foot, bottom: bottom) || B.overhang(width + 1, foot + 1, width: width, foot: foot, bottom: bottom))
    }

    // MARK: ChargingFitTest's invariants, over every golden plan

    func testPlansAreSound() throws {
        let list = try XCTUnwrap(try Parity.load("charging-views-v1.json")["plans"] as? [[String: Any]])
        var checked = 0
        for c in list {
            let v = c["in"] as! [String]
            if v[6] == "1" { continue }
            let inner = Int(v[0])!, line = Int(v[1])!, short = Int(v[2])!, percent = Int(v[3])!, readings = Int(v[4])!
            let density = ChargingViewsParityTests.pf(v[5])
            // Java's windows always measure a percentage; the golden file's zero-size edge case is Java's answer, not a window.
            if density != 1 || inner < 0 || percent <= 0 { continue }
            let p = ChargingFit.plan(inner, line, short, percent, readings, density)
            let stacked = p.stacked(line, Swift.min(short, line), ChargingFit.LINE_GAP_DP, readings)
            if readings <= inner { XCTAssertEqual(stacked, inner, "\(v): fills the slot") } else { XCTAssertLessThanOrEqual(stacked, Swift.max(inner, readings)) }
            XCTAssertTrue(p.readings, "the readings stay")
            let under = ChargingFit.TRACK_DP + ChargingFit.TICK_DP + ChargingFit.PHOTO_GAP_DP
            if p.photo {
                XCTAssertGreaterThanOrEqual(p.photoHeight, ChargingFit.PHOTO_MIN_DP)
                XCTAssertEqual(p.photoHeight, p.stageHeight - under)
            }
            if p.percent && p.track && p.stageHeight > 0 { XCTAssertLessThanOrEqual(ChargingFit.scaled(percent, p.percentScale) + under, p.stageHeight, "\(v)") }
            if p.readings && p.line { XCTAssertTrue(p.readingsGap == ChargingFit.READINGS_GAP_DP || p.readingsGap == ChargingFit.READINGS_GAP_MIN_DP) }
            XCTAssertTrue(!p.percent || (p.percentScale > 0 && p.percentScale <= 1))
            XCTAssertTrue(!p.shortLine || p.line)
            XCTAssertTrue(p.line || !p.percent || p.percentScale <= ChargingFit.HALF_SCALE, "dropping the line never enlarges the percentage past half")
            if !p.track { XCTAssertTrue(!p.photo && (!p.percent || ChargingFit.scaled(percent, p.percentScale) <= p.stageHeight)) }
            XCTAssertTrue(p.percent || inner - readings < ChargingFit.PERCENT_LEAST_DP, "\(v): the percentage stays while there is room")
            XCTAssertTrue(!p.percent || Float(percent) * p.percentScale + 1e-3 >= Float(ChargingFit.PERCENT_LEAST_DP))
            XCTAssertTrue(!p.shortLine || short < line, "a line already on one line keeps its words")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 300)
    }
}
