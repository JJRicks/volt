// Riding mode's controls as Android draws and moves them (parity sweep lane RB2, B.md rows 6, 7, 12-24, 26): the chips'
// self-naming rule, marks and line icons, Focus's chip rows, the warning chip's ladder, the stopped controls' sizes and
// motion, the enter/leave crossfade and the edge swipe. Pure rules; RidingControlsRenderTests drives the model and host.

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class RidingControlsTests: XCTestCase {
    private func chip(_ rungs: [String], icon: String?, main: String, suffix: String = "") -> RidingShown {
        var s = RidingShown()
        s.rungs = rungs; s.icon = icon; s.main = main; s.suffix = suffix
        return s
    }

    private var nameFont: UIFont { RidingChipMeasure.font(.medium, RidingChipMeasure.nameSize, .large) }

    /// Row 14: battery temperature and the clock name themselves (RidingLayout.chipNamesItself): their icon and value, never
    /// a name, the icon gone from the NO_ICONS rung; drive mode's badge has neither.
    func testTemperatureAndClockChipsShowTheirIconNeverAName() {
        let temperature = chip(["Battery temperature", "Batt temp"], icon: "temperature", main: "31", suffix: " °C")
        let clock = chip(["Clock"], icon: "clock", main: "12:48")
        let mode = chip(["Drive mode"], icon: "mode", main: "SPORT")
        for rung in 0..<RidingChipFit.RUNGS {
            let step = RidingChipFit.nameStep(rung)
            let expected: RidingChipMeasure.Mark = rung < RidingChipFit.NO_ICONS ? .icon("temperature") : .none
            XCTAssertEqual(RidingChipMeasure.mark(temperature, content: RidingLayout.BATTERY_TEMPERATURE, rung: rung, step: step, nameFont: nameFont),
                           expected, "rung \(rung)")
            XCTAssertEqual(RidingChipMeasure.mark(clock, content: RidingLayout.CLOCK, rung: rung, step: step, nameFont: nameFont),
                           rung < RidingChipFit.NO_ICONS ? .icon("clock") : .none)
            XCTAssertEqual(RidingChipMeasure.mark(mode, content: RidingLayout.DRIVE_MODE, rung: rung, step: step, nameFont: nameFont), .none)
        }
        XCTAssertEqual(RidingChipMeasure.marks(temperature, content: RidingLayout.BATTERY_TEMPERATURE),
                       [nil, nil, RidingChipFit.iconMark("temperature")])
        XCTAssertEqual(RidingChipMeasure.marks(mode, content: RidingLayout.DRIVE_MODE), [nil, nil, nil])
        // Its width counts the icon and its gap, never a name.
        let full = RidingChipMeasure.width(temperature, content: RidingLayout.BATTERY_TEMPERATURE, rung: RidingChipFit.FULL, step: 0, .large)
        let bare = RidingChipMeasure.width(temperature, content: RidingLayout.BATTERY_TEMPERATURE, rung: RidingChipFit.NO_ICONS, step: 2, .large)
        XCTAssertEqual(full - bare, Int(RidingChipMeasure.icon + RidingChipMeasure.iconGap), accuracy: 1)
    }

    /// Row 14: any other chip carries its name (full, then short), and its icon only where that's narrower than its short
    /// name (Chip.iconAt); drive mode's 0.06 letter spacing counts at the full rung only.
    func testOtherChipsCarryTheirNameAndTheModeBadgeSpacesAtFull() {
        let average = chip(["Average speed", "Avg"], icon: "speed_average", main: "18.4", suffix: " mph")
        let c = RidingLayout.AVERAGE_SPEED
        XCTAssertEqual(RidingChipMeasure.mark(average, content: c, rung: RidingChipFit.FULL, step: 0, nameFont: nameFont), .name("Average speed"))
        XCTAssertEqual(RidingChipMeasure.mark(average, content: c, rung: RidingChipFit.SHORT_NAMES, step: 1, nameFont: nameFont), .name("Avg"))
        XCTAssertEqual(RidingChipMeasure.mark(average, content: c, rung: RidingChipFit.ICON_NAMES, step: 2, nameFont: nameFont), .icon("speed_average"))
        let narrow = chip(["V"], icon: "voltage", main: "54.2")
        XCTAssertEqual(RidingChipMeasure.mark(narrow, content: RidingLayout.VOLTAGE, rung: RidingChipFit.ICON_NAMES, step: 2, nameFont: nameFont),
                       .name("V"), "an icon wider than the short name: the name stays")
        let mode = chip([], icon: nil, main: "SPORT")
        let spaced = RidingChipMeasure.width(mode, content: RidingLayout.DRIVE_MODE, rung: RidingChipFit.FULL, step: 0, .large)
        let plain = RidingChipMeasure.width(mode, content: RidingLayout.DRIVE_MODE, rung: RidingChipFit.NO_SPACING, step: 0, .large)
        XCTAssertGreaterThan(spaced, plain)
        XCTAssertEqual(RidingChipMeasure.modeKern(true, rung: RidingChipFit.NO_SPACING, size: 17), 0)
    }

    /// Row 23: Focus's chips split into rows (up to half the head), 4 pt under the number; a chip with nothing to show
    /// hides without changing the split.
    func testFocusChipsSplitIntoRowsUnderTheNumber() {
        let contents = [RidingLayout.AVERAGE_SPEED, RidingLayout.DRIVE_MODE, RidingLayout.TRIP]
        var readings: [String: RidingShown] = [:]
        readings[RidingLayout.AVERAGE_SPEED] = chip(["Average speed", "Avg"], icon: "speed_average", main: "18.4", suffix: " mph")
        readings[RidingLayout.DRIVE_MODE] = chip([], icon: nil, main: "SPORT")
        readings[RidingLayout.TRIP] = chip(["Trip"], icon: "trip", main: "12.4", suffix: " mi")
        let samples: (String) -> [String] = { _ in ["888.8 mph"] }
        let wide = RidingFocusChips.place(contents: contents, readings: readings, samples: samples, typeSize: .large, width: 900, height: 300)
        XCTAssertEqual(wide.split.rows, 1)
        XCTAssertEqual(wide.numberHeight, 300 - wide.height - RidingFocusChips.rowsGap)
        let narrow = RidingFocusChips.place(contents: contents, readings: readings, samples: samples, typeSize: .large, width: 330, height: 300)
        XCTAssertGreaterThan(narrow.split.rows, 1, "too many for one row: a second row")
        XCTAssertEqual(narrow.height, CGFloat(narrow.split.rows * narrow.rowHeight + (narrow.split.rows - 1) * RidingFocusChips.gap))
        let low = RidingFocusChips.place(contents: contents, readings: readings, samples: samples, typeSize: .large, width: 330, height: 100)
        XCTAssertEqual(low.split.rows, 1, "half of 100 holds one row")
        XCTAssertTrue(low.showing.contains(false), "the rest hide from the end")
        var waiting = readings
        waiting[RidingLayout.DRIVE_MODE] = nil
        let held = RidingFocusChips.place(contents: contents, readings: waiting, samples: samples, typeSize: .large, width: 330, height: 300)
        XCTAssertEqual(held.split, narrow.split, "a drive mode waiting for its mode keeps the rows")
        XCTAssertFalse(held.showing[1])
    }

    /// Row 23, the Duo: a wide window's number has a unit line with room right of the unit, a phone's isn't wide, and a
    /// reading without a unit has no line.
    func testTheUnitLineOnAWideWindow() {
        var speed = chip(["Speed"], icon: "speed", main: "18", suffix: "mph")
        speed.fraction = ".4"
        let m = RidingFocusUnitLine.metrics([speed])
        XCTAssertTrue(m.any)
        XCTAssertGreaterThan(m.cap, 0.5)
        XCTAssertLessThan(m.unitCap, m.cap)
        let place = RidingFocusUnitLine.place(m, maxSize: 200, box: CGSize(width: 560, height: 260), chipHeight: 40)
        XCTAssertNotNil(place)
        XCTAssertGreaterThan(place?.room ?? 0, 100)
        XCTAssertGreaterThan(place?.top ?? 0, 0)
        XCTAssertTrue(RidingChipPlace.wide(669), "the Duo's inner display, open")
        XCTAssertFalse(RidingChipPlace.wide(440))
        XCTAssertNil(RidingFocusUnitLine.place(RidingFocusUnitLine.metrics([chip(["Clock"], icon: "clock", main: "12:48")]), maxSize: 200,
                                               box: CGSize(width: 560, height: 260), chipHeight: 40))
    }

    /// Row 22: "Code 36" on a phone, "36" alone with the link down, the full and short wording on a wide window.
    func testWarningChipWordingLadder() {
        let short = TextCatalog.string("riding_warning_code_short", "36"), full = TextCatalog.string("riding_warning_code", "36")
        XCTAssertEqual(RidingWarningChip.rungs("36", narrow: true, connected: true), [short])
        XCTAssertEqual(RidingWarningChip.rungs("36", narrow: true, connected: false), ["36"])
        XCTAssertEqual(RidingWarningChip.rungs("36", narrow: false, connected: false), [full, short])
        XCTAssertTrue(RidingWindow.narrow(CGSize(width: 440, height: 956)))
        XCTAssertFalse(RidingWindow.narrow(CGSize(width: 951, height: 669)))
    }

    /// Rows 17-18: Android's Record glyph, and one 220 ms STANDARD motion whose rest is scaled by what's left, with the
    /// readout gone by halfway; none with Reduce Motion.
    func testStoppedControlsSizesAndMotion() {
        XCTAssertEqual([RidingRecordGlyph.ring, RidingRecordGlyph.ringStroke, RidingRecordGlyph.dot, RidingRecordGlyph.square,
                        RidingRecordGlyph.squareCorner], [16, 1.8, 7.2, 12, 2.5])
        var m = RidingDiscMotion()
        XCTAssertEqual(m.want(true, nowMs: 1000, animationsOn: true), 0.22, accuracy: 1e-9)
        let mid = m.at(1110)
        XCTAssertGreaterThan(mid, 0.5, "STANDARD starts quickly")
        XCTAssertLessThan(mid, 1)
        let back = m.want(false, nowMs: 1110, animationsOn: true)
        XCTAssertEqual(back, Double(VoltKit.RidingDisc.duration(fullMs: 220, from: mid, target: false, animationsOn: true)) / 1000, accuracy: 1e-9)
        XCTAssertEqual(m.at(1110), mid, accuracy: 1e-6, "it turns from where it is")
        XCTAssertEqual(m.at(1110 + back * 1000), 0)
        XCTAssertEqual(VoltKit.RidingDisc.readout(0.5), 0, "the readout is gone by halfway")
        var still = RidingDiscMotion()
        XCTAssertEqual(still.want(true, nowMs: 0, animationsOn: false), 0)
        XCTAssertEqual(still.at(0), 1)
        XCTAssertNil(RidingDiscMotion.animation(0))
    }

    /// Rows 7 and 12: a 220 ms crossfade, and the edge swipe's rule (far enough or flung, mostly sideways, either direction).
    func testCrossfadeAndEdgeSwipe() {
        XCTAssertEqual(RidingCrossfade.seconds, 0.22, accuracy: 1e-9)
        let none = CGSize.zero
        XCTAssertTrue(RidingEdgeSwipe.leaves(translation: CGSize(width: 100, height: 10), predicted: none, rightToLeft: false))
        XCTAssertTrue(RidingEdgeSwipe.leaves(translation: CGSize(width: 40, height: 0), predicted: CGSize(width: 200, height: 0), rightToLeft: false))
        XCTAssertFalse(RidingEdgeSwipe.leaves(translation: CGSize(width: 40, height: 0), predicted: CGSize(width: 60, height: 0), rightToLeft: false))
        XCTAssertFalse(RidingEdgeSwipe.leaves(translation: CGSize(width: 100, height: 160), predicted: none, rightToLeft: false), "down the edge")
        XCTAssertTrue(RidingEdgeSwipe.leaves(translation: CGSize(width: -100, height: 0), predicted: none, rightToLeft: true))
        XCTAssertFalse(RidingEdgeSwipe.leaves(translation: CGSize(width: 100, height: 0), predicted: none, rightToLeft: true))
        XCTAssertLessThan(RidingEdgeSwipe.edge, 16, "inside the frame's own margin")
    }
}
