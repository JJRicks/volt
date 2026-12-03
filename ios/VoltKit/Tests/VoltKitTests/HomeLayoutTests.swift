// Ports of tests/CleanHeaderFitTest.java (whole: its widths are a per-letter estimate) and tests/QuickActionLayoutTest.java
// (the parts on plain widths: ladder, oneWordFirst, firstNames, order, narrow, states, the row rule). The Java test's
// font-measured sizes need Android's Saira font file; on the iPhone the app measures with its own font, and the
// home-* renders at phone and large-text sizes show the result.
import Foundation
import XCTest
@testable import VoltKit

final class CleanHeaderFitTests: XCTestCase {
    private let bold: Float = 1.08

    private func em(_ c: Character) -> Float {
        if "iljtfr .:,'I".contains(c) { return 0.3 }
        if c == "m" || c == "w" { return 0.85 }
        if c.isUppercase { return 0.65 }
        return 0.55
    }

    private func width(_ text: Float, _ wider: Float) -> (String) -> Float {
        { s in
            var total: Float = 0
            for c in s { total += self.em(c) }
            return total * CleanHeaderFit.nameSp * text * self.bold * wider
        }
    }

    private func lineDp(_ sp: Float, _ lines: Int) -> Float { sp * (1.172 * Float(lines) + 0.155) }

    func testSizes() {
        for window in [344, 725] { for text in [1, 1.4] as [Float] { for wider in [1, 1.15] as [Float] { size(window, text, wider) } } }
    }

    private func size(_ window: Int, _ text: Float, _ wider: Float) {
        let at = "\(window) dp at \(text)x" + (wider > 1 ? ", wider text" : "")
        let row: Float = min(Float(window - 36), 560)
        let room = CleanHeaderFit.nameRoomDp(row)
        if window == 344 { XCTAssertEqual(room, 208, at) }
        let w = width(text, wider)
        let status = lineDp(12.5 * text, 1)
        XCTAssertEqual(CleanHeaderFit.statusTargetDp(status), Float(CleanHeaderFit.topDp) + status, at)
        XCTAssertGreaterThanOrEqual(CleanHeaderFit.statusTargetDp(status), 24, at)
        for name in ["Your scooter", "Midnight Runner", "Segway Ninebot Max G2", "Max", "ABCDEFGHIJKLMNOPQRSTUVWXYZ"] {
            let fit = CleanHeaderFit.name(name, room, w)
            XCTAssertTrue((1...2).contains(fit.lines), at + name)
            XCTAssertTrue(fit.scale >= CleanHeaderFit.minScale() - 0.01 && fit.scale <= 1, at + name)
            let nameDp = lineDp(CleanHeaderFit.nameSp * text * fit.scale, fit.lines)
            XCTAssertGreaterThanOrEqual(CleanHeaderFit.nameRowDp(nameDp), Float(CleanHeaderFit.targetDp), at + name)
            let header = CleanHeaderFit.heightDp(status, nameDp)
            XCTAssertGreaterThanOrEqual(header, CleanHeaderFit.statusTargetDp(status) + CleanHeaderFit.nameRowDp(nameDp), at + name)
            XCTAssertGreaterThanOrEqual(header, Float(CleanHeaderFit.targetDp + CleanHeaderFit.topDp) + status, at + name)
            if fit.lines == 1 { XCTAssertLessThanOrEqual(header, text > 1 ? 92 : 82, at + name) } else { XCTAssertLessThanOrEqual(header, 136, at + name) }
            if !fit.clipped { XCTAssertTrue(CleanHeaderFit.fits(name, room / fit.scale, fit.lines, w), at + name) }
        }
        if wider == 1 {
            XCTAssertEqual(CleanHeaderFit.name("Your scooter", room, w).lines, 1, at)
            if text == 1 { XCTAssertEqual(CleanHeaderFit.name("Midnight Runner", room, w).lines, 1, at) }
        } else if text == 1 {
            XCTAssertEqual(CleanHeaderFit.name("Your scooter", room, w).lines, 1, at)
        }
        if window == 344 && text == 1 && wider == 1 {
            XCTAssertEqual(CleanHeaderFit.name("Your scooter", room, w).scale, 1)
            let midnight = CleanHeaderFit.name("Midnight Runner", room, w)
            XCTAssertTrue(midnight.lines == 1 && midnight.scale == 1)
            let long = CleanHeaderFit.name("Segway Ninebot Max G2", room, w)
            XCTAssertTrue(long.lines == 1 && long.scale < 1 && !long.clipped, "\(long)")
            let longer = CleanHeaderFit.name("Segway Ninebot Kickscooter Max G2", room, w)
            XCTAssertTrue(longer.lines == 2 && !longer.clipped, "\(longer)")
            let one = CleanHeaderFit.heightDp(lineDp(12.5, 1), lineDp(23, 1))
            XCTAssertLessThan(abs(one - (Float(CleanHeaderFit.topDp) + lineDp(12.5, 1) + 48 + Float(CleanHeaderFit.bottomDp))), 1e-3)
            XCTAssertLessThan(one, 80)
        }
        if window == 725 {
            XCTAssertEqual(CleanHeaderFit.name("Segway Ninebot Max G2", room, w).lines, 1, at)
            if text == 1 { XCTAssertEqual(CleanHeaderFit.name("Segway Ninebot Max G2", room, w).scale, 1, at) }
        }
    }

    func testSmallerThenWrappedThenCut() {
        let w = width(1, 1)
        let one = w("Midnight Runner")
        XCTAssertEqual(CleanHeaderFit.name("Midnight Runner", one, w).scale, 1)
        let smaller = CleanHeaderFit.name("Midnight Runner", one * 0.9, w)
        XCTAssertTrue(smaller.lines == 1 && smaller.scale < 1 && smaller.scale >= 0.9 - 1e-4, "\(smaller)")
        let two = CleanHeaderFit.name("Midnight Runner", one * 0.6, w)
        XCTAssertTrue(two.lines == 2 && two.scale == 1, "\(two)")
        let cut = CleanHeaderFit.name("Midnight Runner", w("Midnight") * 0.5, w)
        XCTAssertTrue(cut.clipped && cut.lines == 2)
        XCTAssertEqual(CleanHeaderFit.name("", 10, w).lines, 1)
        XCTAssertEqual(CleanHeaderFit.nameRoomDp(100), 0)
    }

    func testTargets() {
        XCTAssertGreaterThanOrEqual(CleanHeaderFit.targetDp, 48)
        XCTAssertTrue(CleanHeaderFit.discDp <= CleanHeaderFit.targetDp && CleanHeaderFit.discDp >= 36)
        XCTAssertEqual(CleanHeaderFit.statusTargetDp(80), 80 + Float(CleanHeaderFit.topDp))
        XCTAssertEqual(CleanHeaderFit.topDp, 8)
        XCTAssertLessThan(CleanHeaderFit.statusTargetDp(12.5 * 1.327), 30)
        XCTAssertEqual(CleanHeaderFit.nameRowDp(10), 48)
        XCTAssertEqual(CleanHeaderFit.buttons, 2)
        XCTAssertEqual(CleanHeaderFit.nameRoomDp(308), Float(308 - 2 * 48 - CleanHeaderFit.buttonGapDp))
        XCTAssertEqual(CleanHeaderFit.buttonsDp(1), 48 + CleanHeaderFit.buttonGapDp)
        XCTAssertEqual(CleanHeaderFit.buttonsDp(2), 2 * 48 + CleanHeaderFit.buttonGapDp)
        XCTAssertEqual(CleanHeaderFit.nameRoomDp(328, buttons: 1), Float(328 - 48 - CleanHeaderFit.buttonGapDp))
        XCTAssertEqual(CleanHeaderFit.nameRoomDp(328, buttons: 1) - CleanHeaderFit.nameRoomDp(328, buttons: 2), 48)
        XCTAssertEqual(CleanHeaderFit.nameRoomDp(308, buttons: 2), CleanHeaderFit.nameRoomDp(308))
        XCTAssertEqual(CleanHeaderFit.nameRoomDp(40, buttons: 1), 0)
        XCTAssertEqual(CleanHeaderFit.nameRoomDp(300, buttons: -1), Float(300 - CleanHeaderFit.buttonGapDp))
        for text in [1, 1.4] as [Float] {
            let w = width(text, 1)
            let room = CleanHeaderFit.nameRoomDp(328, buttons: 1)
            let usual = CleanHeaderFit.name("Midnight Runner", room, w)
            XCTAssertTrue(usual.lines == 1 && !usual.clipped)
            XCTAssertFalse(CleanHeaderFit.name("Segway Ninebot Max G2", room, w).clipped)
        }
        XCTAssertLessThan(CleanHeaderFit.nameRoomDp(308), CleanHeaderFit.nameRoomDp(328, buttons: 1))
    }
}

final class QuickActionLayoutTests: XCTestCase {
    private let w: (String, Float) -> Float = { Float($0.count) * 10 * $1 }

    func testLadder() {
        var name = QuickActionLayout.name(60, w, ["Abcdefghijkl", "Abcde"])
        XCTAssertTrue(name.text == "Abcde" && name.scale == 1)
        name = QuickActionLayout.name(60, w, ["Abcdefg", "Abc"])
        XCTAssertTrue(name.text == "Abc" && name.scale == 1)
        name = QuickActionLayout.name(60, w, ["Abcdefg", "Abcdefgh"])
        XCTAssertTrue(name.text == "Abcdefg" && name.scale < 1)
        name = QuickActionLayout.name(60, w, ["Abcdefgh", "Abcdefg"])
        XCTAssertTrue(name.text == "Abcdefg" && name.scale == 0.85, "\(name.description)")
        XCTAssertTrue(QuickActionLayout.name(60, w, ["Abcdefghijkl", "Abcdefghijk"]).iconOnly)
        XCTAssertEqual(QuickActionLayout.name(60, w, ["Abcdefghijkl", nil, "", "Abcdefghijklmn", "Abcdef"]).text, "Abcdef")
        let drawn: (String, Float) -> Float = { Float($0.count) * 10 * $1 + ($1 < 1 ? 3 : 0) }
        name = QuickActionLayout.name(60, drawn, ["Abcdefg"])
        XCTAssertTrue(name.scale < 0.85 && 70 * name.scale + 3 <= 60)
        XCTAssertTrue(QuickActionLayout.name(60, drawn, ["Abcdefgh"]).iconOnly)
        XCTAssertTrue(QuickActionLayout.name(60, w, []).iconOnly && QuickActionLayout.name(60, w, [nil]).iconOnly && QuickActionLayout.name(60, w, [""]).iconOnly)
    }

    func testOneWordFirst() {
        XCTAssertEqual(QuickActionLayout.oneWordFirst(["Controle de cruzeiro", "Cruzeiro", "Cruzeiro"]), ["Cruzeiro", "Controle de cruzeiro", "Cruzeiro"])
        XCTAssertEqual(QuickActionLayout.oneWordFirst(["Cruise", "Cruise ctrl", "Cruise"]), ["Cruise", "Cruise ctrl", "Cruise"])
        XCTAssertEqual(QuickActionLayout.oneWordFirst(["Contrôle traction", nil, "Antipatinage"]), ["Antipatinage", "Contrôle traction", nil])
        XCTAssertEqual(QuickActionLayout.oneWordFirst(["Max. speed", "Max speed"]), ["Max. speed", "Max speed"])
        XCTAssertTrue(QuickActionLayout.oneWordFirst([]).isEmpty)
        XCTAssertEqual(QuickActionLayout.oneWordFirst(["Controle\u{a0}de cruzeiro", "Cruzeiro"]), ["Cruzeiro", "Controle\u{a0}de cruzeiro"])
        let pt = QuickActionLayout.oneWordFirst(["Controle de cruzeiro", "Cruzeiro", "Cruzeiro"])
        XCTAssertEqual(QuickActionLayout.name(400, w, pt).text, "Cruzeiro")
    }

    func testFirstNames() {
        let clean: [[String?]?] = [["Ride", nil, "RIDE"], ["Record", "Record ride"], ["Charge by", "Charge done by", nil, "Done by"], ["Cruise", "Cruise control", "Cruise"]]
        XCTAssertEqual(QuickActionLayout.firstNames(", ", clean), "Ride, Record, Charge by, Cruise")
        let other: [[String?]?] = [["Alerts", "Charge alerts"], ["Recovery", "Energy recovery"], ["Overspeed", "Overspeed control"], ["Descent", "Hill descent"]]
        XCTAssertEqual(QuickActionLayout.firstNames(", ", other), "Alerts, Recovery, Overspeed, Descent")
        XCTAssertEqual(QuickActionLayout.firstNames(" · ", other), "Alerts · Recovery · Overspeed · Descent")
        XCTAssertEqual(QuickActionLayout.firstNames(", ", [[nil, "", "Lights"], ["Data"]]), "Lights, Data")
        XCTAssertEqual(QuickActionLayout.firstNames(", ", [[nil], nil, [], ["Rides"]]), "Rides")
        XCTAssertEqual(QuickActionLayout.firstNames(", ", []), "")
    }

    func testOrder() {
        var name = QuickActionLayout.name(60, w, ["Abcdef"])
        XCTAssertTrue(name.scale == 1 && name.text == "Abcdef")
        name = QuickActionLayout.name(60, w, ["Abcdefg"])
        XCTAssertTrue(name.scale < 1 && name.scale >= QuickActionLayout.minScale && 70 * name.scale <= 60)
        XCTAssertTrue(QuickActionLayout.name(60, w, ["Abcdefghijkl"]).iconOnly)
        for length in 6...8 {
            let text = String("Abcdefghij".prefix(length))
            let fit = QuickActionLayout.name(60, w, [text])
            if !fit.iconOnly && fit.scale < 1 { XCTAssertGreaterThan(Float(length * 10) * (fit.scale + 0.05), 60, text) }
        }
    }

    func testRowRule() {
        var row = QuickActionLayout.names(60, w, [["Ab"], ["Abcd"], ["Abcdefg"], ["Abc"]])
        for name in row { XCTAssertTrue(name.scale == row[2].scale && name.scale < 1 && !name.iconOnly) }
        for name in row { XCTAssertLessThanOrEqual(w(name.text!, name.scale), 60) }
        row = QuickActionLayout.names(60, w, [["Ab"], ["Abcd"], ["Abcdef"], ["Abc"]])
        for name in row { XCTAssertTrue(name.scale == 1 && !name.iconOnly) }
        row = QuickActionLayout.names(60, w, [["Ab"], ["Abcdefghijkl"], ["Abc"], [nil]])
        XCTAssertTrue(row[0].scale == 1 && row[1].iconOnly && row[2].scale == 1 && row[3].iconOnly)
        row = QuickActionLayout.names(60, w, [["Ab"], ["Abcdefghijkl", "Abcde"], ["Abc"]])
        XCTAssertTrue(row[1].text == "Abcde" && row[0].scale == 1 && row[1].scale == 1)
    }

    func testNarrow() {
        XCTAssertEqual(QuickActionLayout.columns(280, 4), 4)
        XCTAssertEqual(QuickActionLayout.circle(QuickActionLayout.column(280, 4)), 54)
        XCTAssertEqual(QuickActionLayout.columns(240, 4), 2)
        XCTAssertEqual(QuickActionLayout.circle(40), QuickActionLayout.minCircleDp)
        XCTAssertEqual(QuickActionLayout.circle(50), 50)
        XCTAssertEqual(QuickActionLayout.columns(400, 3), 3); XCTAssertEqual(QuickActionLayout.columns(400, 1), 1); XCTAssertEqual(QuickActionLayout.columns(400, 0), 1)
    }

    func testStates() {
        for live in [true, false] {
            let unknown = QuickActionLayout.lock(nil, live: live)
            XCTAssertTrue(unknown.look == .unknown && !unknown.open)
            XCTAssertEqual(QuickActionLayout.lock(2, live: live).look, .unknown)
            let locked = QuickActionLayout.lock(1, live: live), unlocked = QuickActionLayout.lock(0, live: live)
            XCTAssertTrue(locked.look == .on && !locked.open && locked.dimmed == !live)
            XCTAssertTrue(unlocked.look == .off && unlocked.open && unlocked.dimmed == !live)
            XCTAssertTrue(QuickActionLayout.alerts(level: 80, low: nil).look == .on && !QuickActionLayout.alerts(level: 80, low: nil).dimmed)
            XCTAssertTrue(QuickActionLayout.alerts(level: 0, low: 20).look == .on)
            let off = QuickActionLayout.alerts(level: 0, low: nil), none = QuickActionLayout.alerts(level: nil, low: nil)
            XCTAssertTrue(off.look == .off && !off.dimmed)
            XCTAssertTrue(none.look == .off && none.dimmed)
            for level in [30, 60, 90] {
                let on = QuickActionLayout.setting(level, off: 0, live: live)
                XCTAssertTrue(on.look == .on && on.dimmed == !live)
                XCTAssertEqual(QuickActionLayout.setting(level, off: nil, live: live).look, .on)
            }
            let recoveryOff = QuickActionLayout.setting(0, off: 0, live: live)
            XCTAssertTrue(recoveryOff.look == .off && recoveryOff.dimmed == !live)
            let unread = QuickActionLayout.setting(nil, off: 0, live: live)
            XCTAssertTrue(unread.look == .off && unread.dimmed)
            XCTAssertEqual(QuickActionLayout.setting(2, off: 0, live: live).look, .on)
            let armed = QuickActionLayout.schedule(armed: true, live: live), idle = QuickActionLayout.schedule(armed: false, live: live)
            XCTAssertTrue(armed.look == .on && armed.dimmed == !live)
            XCTAssertTrue(idle.look == .off && idle.dimmed == !live)
        }
    }
}
