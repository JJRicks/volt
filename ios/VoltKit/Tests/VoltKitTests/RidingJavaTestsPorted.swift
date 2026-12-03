// Android's riding unit tests, ported case for case (tests/ReadingSpanTest.java, RidingPowerCueTest.java,
// RidingLinkTest.java, RidingLayoutTest.java, RidingConfigTest.java, RidingNameGroupTest.java). Each test names the
// Java method it ports; the messages are the Java's. The golden files (riding*-v1.json) cover the same classes over
// generated inputs; these keep the owner's named cases readable on the iPhone side.
import Foundation
import XCTest
@testable import VoltKit

final class RidingJavaTestsPorted: XCTestCase {

    // ---------------------------------------------------------------- ReadingSpanTest

    func testReadingSpanLastWidthSplitThreeRefit() {
        XCTAssertEqual(ReadingSpan.last(count: 3, columns: 2), 2, "3 tiles in 2 columns: the last spans 2")
        XCTAssertEqual(ReadingSpan.last(count: 3, columns: 4), 2, "3 tiles in 4 columns: the last takes the leftover 2")
        XCTAssertEqual(ReadingSpan.last(count: 1, columns: 4), 4, "1 tile in 4 columns spans all 4")
        XCTAssertEqual(ReadingSpan.last(count: 5, columns: 4), 4, "5 tiles in 4 columns: the lone fifth spans the row")
        XCTAssertEqual(ReadingSpan.last(count: 5, columns: 2), 2)
        XCTAssertEqual(ReadingSpan.last(count: 5, columns: 3), 2)
        for (count, columns) in [(4, 2), (3, 3), (4, 4), (2, 2), (6, 3), (1, 1), (2, 1), (3, 1)] {
            XCTAssertEqual(ReadingSpan.last(count: count, columns: columns), 1, "\(count) in \(columns): full rows")
        }
        for columns in 1...6 {
            for count in 1...12 {
                let span = ReadingSpan.last(count: count, columns: columns)
                XCTAssert(span >= 1 && span <= columns, "\(count) in \(columns) stays inside the grid")
                let lastColumn = (count - 1) % columns
                XCTAssert(lastColumn + span == columns || span == 1 && lastColumn == columns - 1, "\(count) in \(columns) ends at the row's end edge")
            }
        }
        XCTAssert(ReadingSpan.last(count: 0, columns: 2) == 1 && ReadingSpan.last(count: 3, columns: 0) == 1, "No tiles or no columns: 1")
        XCTAssertEqual(ReadingSpan.width(span: 1, cellWidth: 100, gap: 10), 100)
        XCTAssertEqual(ReadingSpan.width(span: 2, cellWidth: 100, gap: 10), 210)
        XCTAssertEqual(ReadingSpan.width(span: 3, cellWidth: 90, gap: 12), 294)
        XCTAssertEqual(ReadingSpan.width(span: 0, cellWidth: 100, gap: 10), 100)

        func split(_ count: Int, _ columns: Int, _ width: Int, _ budget: Int, _ gap: Int, _ full: Int) -> Bool {
            ReadingSpan.splitThree(count: count, columns: columns, width: width, budget: budget, gap: gap, fullTile: full)
        }
        XCTAssert(split(3, 3, 291, 246, 10, 96), "Unfolded Widgets: 3 pillars wrap 2 + 1")
        for width in [312, 328, 380] { XCTAssertFalse(split(3, 3, width, 118, 10, 96), "\(width) dp phone card keeps one row") }
        XCTAssertFalse(split(3, 3, 758, 246, 10, 96), "Square tiles stay in one row")
        XCTAssertFalse(split(3, 3, 291, 182, 10, 96), "Three grid rows: full tiles don't fit twice")
        XCTAssert(split(3, 3, 291, 323, 10, 125), "Unfolded Widgets at 1.3x text wraps")
        for count in [1, 2, 4, 5] { XCTAssertFalse(split(count, min(count, 3), 291, 246, 10, 96), "\(count) readings unchanged") }
        XCTAssertFalse(split(3, 2, 291, 246, 10, 96))
        XCTAssertFalse(split(3, 1, 291, 246, 10, 96))
        XCTAssertFalse(split(3, 3, 291, 0, 10, 96))
        XCTAssert(!split(3, 3, 0, 246, 10, 96) && !split(3, 3, 20, 246, 10, 96) && !split(3, 3, 291, 246, 10, 0), "Degenerate sizes: never wraps")
        XCTAssert(split(3, 3, 291, 202, 10, 96) && !split(3, 3, 291, 201, 10, 96), "Two full rows exactly: the boundary")
        for budget in [202, 246, 323, 500] {
            var flips = 0
            var previous = split(3, 3, 60, budget, 10, 96)
            for width in 61...2000 {
                let now = split(3, 3, width, budget, 10, 96)
                if now != previous { flips += 1; XCTAssert(previous, "\(budget) dp: only wrap-to-row flips, at \(width)") }
                previous = now
            }
            XCTAssertLessThanOrEqual(flips, 1)
        }
        var flip = 0
        for width in 291...758 where flip == 0 { if !split(3, 3, width, 246, 10, 96) { flip = width } }
        XCTAssert(flip > 291 && flip < 758, "246 dp card: the flip lies between the Fold card and a full-width one (\(flip))")

        XCTAssert(ReadingSpan.refit(sameSpace: false, natural: 40, perRow: 60, lastMode: false)
                  && ReadingSpan.refit(sameSpace: false, natural: 80, perRow: 60, lastMode: true))
        XCTAssert(!ReadingSpan.refit(sameSpace: true, natural: 60, perRow: 60, lastMode: false)
                  && !ReadingSpan.refit(sameSpace: true, natural: 40, perRow: 60, lastMode: false))
        XCTAssert(ReadingSpan.refit(sameSpace: true, natural: 61, perRow: 60, lastMode: false))
        XCTAssertFalse(ReadingSpan.refit(sameSpace: true, natural: 80, perRow: 60, lastMode: true))
        XCTAssertFalse(ReadingSpan.refit(sameSpace: true, natural: 80, perRow: Int(Int32.max), lastMode: false))
    }

    // ---------------------------------------------------------------- RidingPowerCueTest

    private static let FULL: Float = 188, CUE: Float = 72
    private typealias D = RidingValues.Direction

    func testPowerCueRungsLabelsAndWatts() {
        let FULL = Self.FULL, CUE = Self.CUE
        XCTAssertEqual(RidingPowerCue.rung(fullPx: FULL, cuePx: CUE, room: 260), RidingPowerCue.FULL, "the full caption fits")
        XCTAssertEqual(RidingPowerCue.rung(fullPx: FULL, cuePx: CUE, room: FULL), RidingPowerCue.FULL, "the full caption fits exactly")
        XCTAssertEqual(RidingPowerCue.rung(fullPx: FULL, cuePx: CUE, room: FULL - 1), RidingPowerCue.CUE)
        XCTAssertEqual(RidingPowerCue.rung(fullPx: FULL, cuePx: CUE, room: 104), RidingPowerCue.CUE, "the 640 dp landscape Halo column takes the cue")
        XCTAssertEqual(RidingPowerCue.rung(fullPx: FULL, cuePx: CUE, room: CUE), RidingPowerCue.CUE)
        XCTAssertEqual(RidingPowerCue.rung(fullPx: FULL, cuePx: CUE, room: CUE - 1), RidingPowerCue.NONE)
        XCTAssertEqual(RidingPowerCue.rung(fullPx: FULL, cuePx: CUE, room: 0), RidingPowerCue.NONE)
        XCTAssertEqual(RidingPowerCue.rungOfLabel(0), RidingPowerCue.FULL)
        XCTAssertEqual(RidingPowerCue.rungOfLabel(1), RidingPowerCue.CUE)
        XCTAssertEqual(RidingPowerCue.rungOfLabel(2), RidingPowerCue.NONE)
        XCTAssertEqual(RidingPowerCue.rungOfLabel(-1), RidingPowerCue.NONE, "an icon alone is no cue")
        let d = D.REGEN_INFERRED
        XCTAssertEqual(RidingPowerCue.shownWatts(-151, d, rung: RidingPowerCue.FULL), -151)
        XCTAssertEqual(RidingPowerCue.shownWatts(-151, d, rung: RidingPowerCue.CUE), -151)
        XCTAssertEqual(RidingPowerCue.shownWatts(-151, d, rung: RidingPowerCue.NONE), 151, "no cue, no sign, the same size")
        XCTAssertEqual(RidingPowerCue.shownWatts(-151.4, d, rung: RidingPowerCue.NONE), 151.4, "the magnitude is never changed")
        XCTAssert(RidingPowerCue.applies(.REGEN_INFERRED))
        for other in [D.DRAW, .REGEN, .UNKNOWN, .DRAW_INFERRED] {
            XCTAssertFalse(RidingPowerCue.applies(other))
            for rung in [RidingPowerCue.FULL, RidingPowerCue.CUE, RidingPowerCue.NONE] {
                XCTAssertEqual(RidingPowerCue.shownWatts(-151, other, rung: rung), -151, "\(other) keeps its sign at rung \(rung)")
                XCTAssertEqual(RidingPowerCue.shownWatts(151, other, rung: rung), 151)
            }
        }
    }

    private static let UNKNOWN = "power (direction unknown)", DRAW_PEAK = "power · peak 450 W", REGEN_PEAK = "regen · peak 600 W"
    private func shown(_ watts: Double, _ d: D, _ rung: Int) -> String { "\(RidingValues.round(RidingPowerCue.shownWatts(watts, d, rung: rung))) W" }

    func testPowerCueSpoken() {
        let UNKNOWN = Self.UNKNOWN
        let inferred = D.REGEN_INFERRED
        let expected = ["-151 W, " + UNKNOWN, "-151 W, " + UNKNOWN, "151 W, " + UNKNOWN]
        let rungs = [RidingPowerCue.FULL, RidingPowerCue.CUE, RidingPowerCue.NONE]
        for i in 0..<rungs.count {
            let said = RidingPowerCue.spokenValue(shown(-151, inferred, rungs[i]), note: RidingPowerCue.readoutNote(inferred, unknown: UNKNOWN, caption: "power"))
            XCTAssertEqual(said, expected[i], "readout at rung \(rungs[i])")
            let tile = RidingPowerCue.spokenValue(shown(-151, inferred, RidingPowerCue.rungOfLabel(i == 2 ? -1 : i)), note: UNKNOWN)
            XCTAssertEqual(tile, expected[i], "tile at label rung \(i)")
        }
        XCTAssertEqual(RidingPowerCue.readoutNote(.UNKNOWN, unknown: UNKNOWN, caption: "power"), UNKNOWN)
        XCTAssertEqual(RidingPowerCue.spokenValue(shown(320, .DRAW, RidingPowerCue.FULL),
                                                  note: RidingPowerCue.readoutNote(.DRAW, unknown: UNKNOWN, caption: Self.DRAW_PEAK)), "320 W, " + Self.DRAW_PEAK)
        XCTAssertEqual(RidingPowerCue.spokenValue(shown(-210, .REGEN, RidingPowerCue.FULL),
                                                  note: RidingPowerCue.readoutNote(.REGEN, unknown: UNKNOWN, caption: Self.REGEN_PEAK)), "-210 W, " + Self.REGEN_PEAK)
        XCTAssertEqual(RidingPowerCue.spokenValue(shown(-210, .REGEN, RidingPowerCue.NONE),
                                                  note: RidingPowerCue.readoutNote(.REGEN, unknown: UNKNOWN, caption: "regen")), "-210 W, regen")
        XCTAssertEqual(RidingPowerCue.readoutNote(.DRAW_INFERRED, unknown: UNKNOWN, caption: Self.DRAW_PEAK), Self.DRAW_PEAK)
        XCTAssertEqual(RidingPowerCue.spokenValue("320 W", note: nil), "320 W")
        XCTAssertEqual(RidingPowerCue.spokenValue("320 W", note: ""), "320 W")
    }

    private struct Captions: RidingPowerCue.Captions {
        func unknown() -> String { RidingJavaTestsPorted.UNKNOWN }
        func peak(regen: Bool, watts: Int64) -> String { (regen ? "regen" : "power") + " · peak \(watts) W" }
    }

    private func readout(_ v: RidingValues, _ now: Int64) -> [String] {
        let p = v.power(now)
        let caption = RidingPowerCue.readoutCaption(p, Captions())
        let brief = p.direction == .REGEN && (p.watts ?? 0) < 0 ? "regen" : "power"
        let shownCaption = caption ?? brief
        let said = RidingPowerCue.spokenValue(shown(p.watts ?? .nan, p.direction, RidingPowerCue.FULL),
                                              note: RidingPowerCue.readoutNote(p.direction, unknown: Self.UNKNOWN, caption: shownCaption))
        return [shownCaption, said]
    }

    private func batteryRead(_ percent: Int, _ millivolts: Int, _ milliamps: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: 11)
        b[1] = 0; b[2] = UInt8(percent)
        for i in 0..<4 {
            b[3 + i] = UInt8(truncatingIfNeeded: millivolts >> (8 * i))
            b[7 + i] = UInt8(truncatingIfNeeded: milliamps >> (8 * i))
        }
        return b
    }
    private func frame(_ telemetry: Telemetry, _ v: RidingValues, _ t: Int64, _ kmh: Double, _ millivolts: Int, _ milliamps: Int) {
        v.sample("speed_kmh", kmh, 0x92, t)
        telemetry.accept(cmd: 0x72, dataWithStatus: batteryRead(80, millivolts, milliamps), elapsedMs: t)
        v.update(telemetry.metrics)
    }
    private func signs(_ telemetry: Telemetry, _ v: RidingValues, _ current: Int, _ t: Int64) {
        telemetry.accept(cmd: 0x79, dataWithStatus: [0, 0, UInt8(current)], elapsedMs: t)
        v.update(telemetry.metrics)
    }
    private static let BRAKE_W = 3 * 50.25, BRAKE_END_KMH = 24 - 4 * 3.2
    private func unsignedBrake(_ telemetry: Telemetry, _ v: RidingValues, _ start: Int64) -> Int64 {
        var t = start, kmh = 0.0
        for _ in 0..<8 { frame(telemetry, v, t, 0, 50000, 200); t += 1000 }
        for _ in 0..<8 { kmh += 3; frame(telemetry, v, t, kmh, 48560, 18000); t += 1000 }
        for _ in 0..<8 { frame(telemetry, v, t, kmh, 50000, 300); t += 1000 }
        for _ in 0..<4 { kmh -= 3.2; frame(telemetry, v, t, kmh, 50250, 3000); t += 1000 }
        return t
    }
    private func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.01 } ?? false }
    private func inferredBrake(_ v: RidingValues, _ now: Int64, _ label: String) {
        let p = v.power(now)
        XCTAssert(p.direction == .REGEN_INFERRED && near(p.watts, -Self.BRAKE_W), "\(label): the brake is inferred regen: \(p.direction) \(String(describing: p.watts))")
        XCTAssert(near(p.peakInferredRegenW, Self.BRAKE_W), "\(label): its inferred peak")
        let r = readout(v, now)
        XCTAssert(r[0] == Self.UNKNOWN && r[1] == "-151 W, " + Self.UNKNOWN, "\(label): inferred regen says the direction is unknown: \(r)")
    }
    private func confirmedTwenty(_ v: RidingValues, _ now: Int64, _ label: String, _ confirmedPeak: Double) {
        let p = v.power(now)
        XCTAssert(p.direction == .REGEN && near(p.watts, -20), "\(label): confirmed regen: \(p.direction) \(String(describing: p.watts))")
        XCTAssert(near(p.peakRegenW, confirmedPeak) && near(p.peakInferredRegenW, Self.BRAKE_W), "\(label): the peaks stay apart")
        let r = readout(v, now)
        let expected = "regen · peak \(RidingValues.round(confirmedPeak)) W"
        XCTAssertEqual(r[0], expected, "\(label): the caption names the confirmed peak only")
        XCTAssertEqual(r[1], "-20 W, " + expected, "\(label): and so does the spoken description")
        XCTAssert(!r[0].contains("151") && !r[1].contains("151"), "\(label): the inferred 151 W is never named as confirmed")
    }

    func testPowerCueInferredPeakNeverConfirmed() {
        for resigned in [true, false] {
            let label = resigned ? "re-signed in place" : "measured under the sign"
            let telemetry = Telemetry()
            let v = RidingValues()
            v.setNominalIntervals(rideMs: 1000, electricalMs: 2000)
            signs(telemetry, v, 254, 0)
            let t = unsignedBrake(telemetry, v, 1000)
            inferredBrake(v, t - 900, label)
            XCTAssertEqual(v.power(t - 900).peakRegenW, 0, "\(label): no confirmed regen yet")
            frame(telemetry, v, t, Self.BRAKE_END_KMH, 50000, 400)
            XCTAssert(v.power(t + 100).direction == .UNKNOWN && readout(v, t + 100)[0] == Self.UNKNOWN, "\(label): the newer reading is unknown")
            let now: Int64
            if resigned {
                signs(telemetry, v, 1, t + 500)
                now = t + 600
            } else {
                signs(telemetry, v, 0, t + 500)
                XCTAssert(v.power(t + 600).direction == .DRAW && readout(v, t + 600)[0] == "power · peak 20 W", "\(label): re-signed as draw first")
                signs(telemetry, v, 1, t + 1500)
                frame(telemetry, v, t + 2000, Self.BRAKE_END_KMH, 50000, 400)
                now = t + 2100
            }
            confirmedTwenty(v, now, label, 20)
        }
    }

    func testPowerCueConfirmedPeakSurvivesAnUnknownStretch() {
        let telemetry = Telemetry()
        let v = RidingValues()
        v.setNominalIntervals(rideMs: 1000, electricalMs: 2000)
        signs(telemetry, v, 0, 0)
        frame(telemetry, v, 1000, 20, 49400, 8000)
        telemetry.accept(cmd: 0x79, dataWithStatus: [0, 0, 1], elapsedMs: 1500)
        frame(telemetry, v, 2000, 17, 50000, 2000)
        XCTAssert(v.power(2100).direction == .REGEN && readout(v, 2100)[0] == "regen · peak 100 W", "confirmed 100 W regen first: \(readout(v, 2100)[0])")
        telemetry.accept(cmd: 0x79, dataWithStatus: [0, 0, 0], elapsedMs: 2500)
        telemetry.accept(cmd: 0x79, dataWithStatus: [0, 0, 254], elapsedMs: 2800)
        let t = unsignedBrake(telemetry, v, 3000)
        inferredBrake(v, t - 900, "unknown after confirmed")
        XCTAssert(near(v.power(t - 900).peakRegenW, 100), "the confirmed peak is untouched by the inference")
        telemetry.accept(cmd: 0x79, dataWithStatus: [0, 0, 1], elapsedMs: t + 500)
        frame(telemetry, v, t + 1000, Self.BRAKE_END_KMH, 50000, 400)
        confirmedTwenty(v, t + 1100, "sign back after an unknown stretch", 100)
    }

    func testPowerCueSignReturnsAfterAReconnect() {
        let telemetry = Telemetry()
        let v = RidingValues()
        v.setNominalIntervals(rideMs: 1000, electricalMs: 2000)
        v.setLinkGeneration(1, connectionStartMs: 0)
        signs(telemetry, v, 254, 0)
        let t = unsignedBrake(telemetry, v, 1000)
        inferredBrake(v, t - 900, "before the reconnect")
        telemetry.clear()
        v.setLinkGeneration(2, connectionStartMs: t)
        frame(telemetry, v, t + 500, Self.BRAKE_END_KMH, 50000, 400)
        XCTAssert(v.power(t + 600).direction == .UNKNOWN && readout(v, t + 600)[0] == Self.UNKNOWN, "the new connection's first reading has no sign yet")
        XCTAssert(near(v.power(t + 600).peakInferredRegenW, Self.BRAKE_W) && v.power(t + 600).peakRegenW == 0, "the old inferred peak stays inferred across the reconnect")
        signs(telemetry, v, 1, t + 900)
        confirmedTwenty(v, t + 1000, "after the reconnect", 20)
    }

    // ---------------------------------------------------------------- RidingLinkTest

    private static let T: Int64 = 5_000_000, GRACE = RidingLink.PAUSE_GRACE_MS
    private typealias Log = RidingLink.Log
    private typealias Leave = RidingLink.Leave
    private func up() -> Log { let log = Log(process: 7); log.observe(connected: true, ownPause: false); return log }
    private func lost(_ leave: Leave?, _ log: Log, _ at: Int64) -> Bool {
        RidingLink.lost(linkSeen: true, leave: leave, now: log.now(), recording: false, elapsedMs: at)
    }
    private func leave(_ log: Log) -> Leave { Leave(log.now(), elapsedMs: Self.T) }

    func testRidingLinkLogAndOwnPause() {
        let T = Self.T, GRACE = Self.GRACE
        XCTAssertEqual(GRACE, 120_000, "the grace is 2 minutes")
        let log = Log(process: 7)
        XCTAssertFalse(log.now().connected, "nothing has connected yet")
        log.observe(connected: false, ownPause: false)
        log.observe(connected: true, ownPause: false)
        XCTAssert(log.now().connected)
        let paused = up()
        paused.observe(connected: false, ownPause: true)
        let before = Leave(paused.now(), elapsedMs: T)
        paused.observe(connected: false, ownPause: false)
        paused.observe(connected: false, ownPause: false)
        XCTAssertFalse(lost(before, paused, T + 1000), "only the fall itself is classified: later looks while down add nothing")
        let down = Log(process: 7)
        down.observe(connected: false, ownPause: true)
        XCTAssert(lost(Leave(down.now(), elapsedMs: T), down, T + 1000), "suspending a link that never came up isn't a pause of one")
        let again = up()
        again.observe(connected: false, ownPause: true)
        again.observe(connected: true, ownPause: false)
        let leftUp = Leave(again.now(), elapsedMs: T)
        again.observe(connected: false, ownPause: false)
        XCTAssert(lost(leftUp, again, T + 1000), "a real drop after a pause and a reconnect counts at once")

        let own = up()
        let left = leave(own)
        own.observe(connected: false, ownPause: true)
        XCTAssertFalse(lost(left, own, T + 11_000), "paused at 10 s, back at 11 s: stays")
        XCTAssertFalse(lost(left, own, T + GRACE - 1), "one millisecond inside the grace: stays")
        XCTAssert(lost(left, own, T + GRACE), "at 2 minutes it counts")
        XCTAssert(lost(left, own, T + 3_600_000), "an hour away counts")
        own.observe(connected: true, ownPause: false)
        XCTAssertFalse(lost(left, own, T + 30_000), "paused and already reconnected, inside the grace: stays")
        XCTAssert(lost(left, own, T + GRACE), "paused and reconnected, past the grace: still counts")
        let stayed = up()
        XCTAssertFalse(lost(leave(stayed), stayed, T + 3_600_000), "connected throughout, an hour away: stays")
        let quick = up()
        XCTAssertFalse(lost(leave(quick), quick, T + 5000), "back before the pause: stays")
    }

    func testRidingLinkRealDropProcessDeathClockRecording() {
        let T = Self.T, GRACE = Self.GRACE
        let log = up()
        let left = leave(log)
        log.observe(connected: false, ownPause: false)
        XCTAssert(lost(left, log, T + 1), "a real drop while away counts at once")
        log.observe(connected: true, ownPause: false)
        XCTAssert(lost(left, log, T + 1), "even if it has reconnected by the return")
        let down = up()
        down.observe(connected: false, ownPause: false)
        let leftDown = leave(down)
        XCTAssert(lost(leftDown, down, T + 1), "dropped and still down when Volt left: counts")
        down.observe(connected: true, ownPause: false)
        XCTAssert(lost(leftDown, down, T + 1), "and it stays counted with the link back")
        let blip = up()
        blip.observe(connected: false, ownPause: false)
        blip.observe(connected: true, ownPause: false)
        XCTAssertFalse(lost(leave(blip), blip, T + 1), "a drop and reconnect on screen counts for nothing")
        let both = up()
        let leftBoth = leave(both)
        both.observe(connected: false, ownPause: false)
        both.observe(connected: false, ownPause: true)
        XCTAssert(lost(leftBoth, both, T + 12_000), "a real drop before the pause counts, though the pause followed")
        let unseen = up()
        let leftUnseen = leave(unseen)
        unseen.observe(connected: false, ownPause: false)
        XCTAssertFalse(RidingLink.lost(linkSeen: false, leave: leftUnseen, now: unseen.now(), recording: false, elapsedMs: T + 1))
        XCTAssertFalse(RidingLink.lost(linkSeen: true, leave: nil, now: unseen.now(), recording: false, elapsedMs: T + 1), "on screen there's no leave to judge")

        // processDeath
        let beforeDeath = up()
        let leftBeforeDeath = leave(beforeDeath)
        let after = Log(process: 8)
        XCTAssert(lost(leftBeforeDeath, after, T + 1), "a new process counts, however soon the rider is back")
        after.observe(connected: true, ownPause: false)
        XCTAssert(lost(leftBeforeDeath, after, T + 1), "and with a link up already")
        XCTAssert(lost(leftBeforeDeath, after, T - 500_000), "after a reboot the monotonic clock restarts: still the new process")
        let pausedDeath = up()
        pausedDeath.observe(connected: false, ownPause: true)
        XCTAssert(lost(Leave(pausedDeath.now(), elapsedMs: T), Log(process: 8), T + 1000), "a pause that a process death followed counts")

        // clock
        let clock = up()
        let leftClock = leave(clock)
        clock.observe(connected: false, ownPause: true)
        XCTAssertFalse(lost(leftClock, clock, T + 60_000), "60 s of monotonic time is 60 s, whatever the wall clock did")
        XCTAssert(lost(leftClock, clock, T - 1), "a monotonic clock that ran backwards can only be a reboot: counts")

        // recording
        let rec = up()
        let leftRec = leave(rec)
        rec.observe(connected: false, ownPause: false)
        XCTAssertFalse(RidingLink.lost(linkSeen: true, leave: leftRec, now: rec.now(), recording: true, elapsedMs: T + 1))
        XCTAssert(RidingLink.lost(linkSeen: true, leave: leftRec, now: rec.now(), recording: false, elapsedMs: T + 1))
        let recPaused = up()
        let leftRecPaused = leave(recPaused)
        recPaused.observe(connected: false, ownPause: true)
        XCTAssertFalse(RidingLink.lost(linkSeen: true, leave: leftRecPaused, now: recPaused.now(), recording: true, elapsedMs: T + GRACE))
        XCTAssert(RidingLink.lost(linkSeen: true, leave: leftRecPaused, now: recPaused.now(), recording: false, elapsedMs: T + GRACE))
        XCTAssertFalse(RidingLink.lost(linkSeen: true, leave: leftRecPaused, now: recPaused.now(), recording: false, elapsedMs: T + 30_000))
        XCTAssertFalse(RidingLink.lost(linkSeen: true, leave: leave(recPaused), now: recPaused.now(), recording: true, elapsedMs: T + 1))
        XCTAssertFalse(RidingLink.lost(linkSeen: true, leave: leftRec, now: Log(process: 8).now(), recording: true, elapsedMs: T + 1))
    }

    func testRidingLinkRecreatedReturnAgainBadState() {
        let T = Self.T, GRACE = Self.GRACE
        let log = up()
        let saved = Leave.of(leave(log).state())
        log.observe(connected: false, ownPause: true)
        XCTAssertFalse(lost(saved, log, T + GRACE - 1), "the saved leave's time away carries through a recreation")
        XCTAssert(lost(saved, log, T + GRACE), "past the grace, through a recreation")
        XCTAssertNil(Leave.of(nil), "no leave saved")
        XCTAssertFalse(RidingLink.lost(linkSeen: true, leave: Leave.of(nil), now: log.now(), recording: false, elapsedMs: T + 3_600_000))

        let again = up()
        again.observe(connected: false, ownPause: true)
        let second = T + 100_000
        let secondLeave = Leave(again.now(), elapsedMs: second)
        XCTAssertFalse(lost(secondLeave, again, second + GRACE - 1), "a second leave with the pause still in force gets its own 2 minutes")
        XCTAssert(lost(secondLeave, again, second + GRACE))
        again.observe(connected: true, ownPause: false)
        let fresh = Leave(again.now(), elapsedMs: second)
        XCTAssertFalse(lost(fresh, again, second + 3_600_000), "reconnected before the second leave: nothing pending")
        again.observe(connected: false, ownPause: true)
        XCTAssert(lost(fresh, again, second + GRACE), "and a new pause runs on the new leave's time")

        XCTAssertNil(Leave.of([Int64](repeating: 0, count: 4)), "wrong shape")
        XCTAssertNil(Leave.of([1, 0, 0, 3, 0]), "unknown state")
        XCTAssertNil(Leave.of([1, 0, 0, -1, 0]), "negative state")
    }

    // ---------------------------------------------------------------- RidingLayoutTest

    private typealias L = RidingLayout

    func testLayoutDefaultsAndCatalog() {
        let layout = L()
        XCTAssert(layout.frame == L.FOCUS && L.DEFAULT_FRAME == L.FOCUS, "Focus is the default frame (owner, Q10)")
        XCTAssertEqual(L.FRAMES, ["focus", "halo", "trace"])
        XCTAssertEqual(layout.content("focus", "top"), L.STATUS)
        XCTAssertEqual(layout.content("focus", "big"), L.SPEED)
        XCTAssertEqual(layout.content("focus", "highlight"), L.RANGE_AT_PACE)
        XCTAssertEqual(["tile_1", "tile_2", "tile_3", "tile_4"].map { layout.content("focus", $0) }, ["battery", "trip", "ride_time", "battery_temperature"])
        XCTAssert(layout.on("focus", L.POWER_BAR) && !layout.on("focus", L.CHIPS))
        XCTAssert(layout.content("halo", "ring") == L.RING_SPEED && layout.on("halo", L.CHIPS))
        XCTAssertEqual(layout.content("trace", "trace"), L.TRACE_SPEED_POWER)
        XCTAssert(layout.content("focus", "ring") == nil && layout.content("nope", "big") == nil)
        for frame in L.FRAMES {
            XCTAssert(layout.isDefault(frame))
            let def = L.frameDef(frame)!
            var ids = Set<String>()
            for spot in def.spots {
                XCTAssert(ids.insert(spot.id).inserted, "spot ids are unique in \(frame)")
                XCTAssert(L.accepts(spot.kind, spot.fallback), "each default fits its spot: \(frame)/\(spot.id)")
                XCTAssertNotNil(spot.id.range(of: "^[a-z][a-z0-9_]+$", options: .regularExpression), "spot ids are storage ids: \(spot.id)")
            }
            XCTAssert(def.spot("big") != nil && def.spot("top") != nil)
        }
        var seen = Set<String>()
        for c in L.CATALOG {
            XCTAssert(seen.insert(c.id).inserted, "catalog ids are unique: \(c.id)")
            XCTAssertFalse(c.accepts.isEmpty)
            XCTAssertNil(c.id.range(of: "^(.*_)?lock(_.*)?$", options: .regularExpression), "no lock state in riding mode (owner, Q16): \(c.id)")
        }
        for range in [L.RANGE_AT_PACE, L.RANGE_SCOOTER, L.RANGE_VOLT] { XCTAssert(L.accepts(.HIGHLIGHT, range) && L.accepts(.BIG, range)) }
        XCTAssert(L.item(L.RIDE_TIME) != nil && L.item(L.RECORDING_TIME) != nil)
        XCTAssertFalse(L.accepts(.RING, L.DRIVE_MODE))
        XCTAssert(L.accepts(.RING, L.BATTERY) && L.accepts(.RING, L.POWER))
        XCTAssertEqual(L.choices(.CHIP).filter { $0 != "gps_accuracy" }, ["power", "range_at_pace", "range_scooter", "range_volt", "battery", "trip",
            "ride_time", "recording_time", "average_speed", "max_speed", "efficiency", "ride_energy", "voltage", "current",
            "battery_temperature", "drive_mode", "clock", "odometer"])
        for id in L.choices(.CHIP) { XCTAssert(L.accepts(.TILE, id), "a chip shows only what a tile can: \(id)") }
        XCTAssert(L.chipNamesItself(L.DRIVE_MODE) && L.chipNamesItself(L.BATTERY_TEMPERATURE) && L.chipNamesItself(L.CLOCK))
        for id in [L.AVERAGE_SPEED, L.MAX_SPEED, L.CURRENT, L.ODOMETER, L.BATTERY, nil] { XCTAssertFalse(L.chipNamesItself(id)) }
        XCTAssertEqual(L.choices(.TOP), ["status"])
        XCTAssert(L.item(L.RECORD) == nil && !L.accepts(.TOP, L.RECORD))
        XCTAssertEqual(L.choices(.TRACE).count, 3)
        XCTAssert(!L.accepts(.TILE, L.RECORD) && !L.accepts(.TILE, L.TRACE_POWER))
        XCTAssert(L.item(nil) == nil && !L.accepts(.TILE, nil))
    }

    func testLayoutEditingAndJson() {
        let layout = L()
        XCTAssert(layout.setContent("focus", "highlight", L.RANGE_SCOOTER) && layout.content("focus", "highlight") == L.RANGE_SCOOTER)
        XCTAssert(!layout.setContent("focus", "highlight", L.RECORD) && layout.content("focus", "highlight") == L.RANGE_SCOOTER)
        XCTAssert(!layout.setContent("focus", "ring", L.BATTERY) && !layout.setContent("nope", "big", L.SPEED))
        XCTAssert(layout.setFrame("halo") && layout.setContent("halo", "big", L.POWER))
        XCTAssert(!layout.setFrame("cockpit") && layout.frame == "halo")
        XCTAssertEqual(layout.content("focus", "highlight"), L.RANGE_SCOOTER)
        XCTAssertEqual(layout.content("big"), L.POWER)
        XCTAssert(layout.setOn("halo", L.CHIPS, false) && !layout.on(L.CHIPS))
        XCTAssert(!layout.setOn("focus", L.CHIPS, true) && !layout.on("focus", L.CHIPS))
        layout.reset("halo")
        XCTAssert(layout.isDefault("halo") && layout.on("halo", L.CHIPS) && layout.content("halo", "big") == L.SPEED)
        XCTAssertFalse(layout.isDefault("focus"))
        XCTAssert(layout.setContent("focus", "highlight", L.RANGE_AT_PACE) && layout.isDefault("focus"))

        let saved = L()
        XCTAssertEqual(saved.toJson(), "{\"v\":1,\"frame\":\"focus\",\"frames\":{}}")
        _ = saved.setFrame("trace")
        _ = saved.setContent("trace", "trace", L.TRACE_POWER)
        _ = saved.setOn("trace", L.POWER_BAR, false)
        _ = saved.setContent("focus", "tile_4", L.CLOCK)
        let back = L.parse(saved.toJson())
        XCTAssertEqual(back.toJson(), saved.toJson())
        XCTAssert(back.frame == "trace" && back.content("trace", "trace") == L.TRACE_POWER && !back.on("trace", L.POWER_BAR)
                  && back.content("focus", "tile_4") == L.CLOCK)
        XCTAssertEqual(L.parse(back.toJson()).toJson(), saved.toJson())
    }

    func testLayoutChipsAndFallbacks() {
        let old = L.parse("{\"v\":1,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"chip_1\":\"clock\",\"chip_3\":\"drive_mode\"}},"
            + "\"trace\":{\"spots\":{\"chip_2\":\"clock\"}}}}")
        XCTAssert(old.content("halo", "chip_1") == L.CLOCK && old.content("halo", "chip_2") == L.BATTERY_TEMPERATURE
                  && old.content("halo", "chip_3") == L.DRIVE_MODE && old.content("trace", "chip_2") == L.CLOCK, "a 1.13.0 chip layout loads as saved")
        let layout = L()
        let picks = [L.AVERAGE_SPEED, L.MAX_SPEED, L.CURRENT, L.ODOMETER, L.BATTERY]
        XCTAssert(layout.setContent("halo", "chip_1", picks[0]) && layout.setContent("halo", "chip_2", picks[1]) && layout.setContent("halo", "chip_3", picks[2])
                  && layout.setContent("trace", "chip_1", picks[3]) && layout.setContent("trace", "chip_2", picks[4]))
        let back = L.parse(layout.toJson())
        XCTAssertEqual(["chip_1", "chip_2", "chip_3"].map { back.content("halo", $0)! } + ["chip_1", "chip_2"].map { back.content("trace", $0)! }, picks)
        XCTAssert(layout.toJson().hasPrefix("{\"v\":1,"))
        let bad = L.parse("{\"v\":1,\"frame\":\"trace\",\"frames\":{\"halo\":{\"spots\":{\"chip_1\":\"speed\",\"chip_2\":\"ring_speed\",\"chip_3\":\"trace_power\"}},"
            + "\"trace\":{\"spots\":{\"chip_1\":\"record\",\"chip_2\":\"lap_time\",\"tile_1\":\"odometer\"}}}}")
        XCTAssert(bad.content("halo", "chip_1") == L.DRIVE_MODE && bad.content("halo", "chip_2") == L.BATTERY_TEMPERATURE && bad.content("halo", "chip_3") == L.CLOCK)
        XCTAssert(bad.content("trace", "chip_1") == L.DRIVE_MODE && bad.content("trace", "chip_2") == L.BATTERY_TEMPERATURE
                  && bad.content("trace", "tile_1") == L.ODOMETER && bad.isDefault("halo"))
        let wrongType = L.parse("{\"v\":1,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"chip_1\":null,\"chip_2\":7,\"chip_3\":{\"id\":\"current\"}}}}}")
        XCTAssert(wrongType.isDefault("halo") && wrongType.frame == "halo")
        XCTAssert(!layout.setContent("halo", "chip_1", nil) && !layout.setContent("halo", "chip_1", L.SPEED) && layout.content("halo", "chip_1") == picks[0])

        for text in [nil, "", "not json", "[1,2]", "{\"frame\":7}", "{\"frames\":[]}", "{\"v\":1,\"frame\":\"focus\"", "\"focus\""] as [String?] {
            let l = L.parse(text)
            XCTAssert(l.frame == "focus" && l.isDefault("focus") && l.isDefault("halo"), "unreadable text gives the defaults: \(String(describing: text))")
        }
        let legacy = L.parse("{\"v\":1,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"top\":\"record\",\"tile_1\":\"voltage\"}},\"focus\":{\"spots\":{\"top\":\"record\"}}}}")
        XCTAssert(legacy.frame == "halo" && legacy.content("halo", "top") == L.STATUS && legacy.content("focus", "top") == L.STATUS)
        XCTAssert(legacy.content("halo", "tile_1") == L.VOLTAGE && legacy.isDefault("focus"))
        XCTAssertFalse(legacy.toJson().contains("record"))
        XCTAssert(L.migrated(L.RECORD) == L.STATUS && L.migrated(L.SPEED) == L.SPEED)
        let unknownFrame = L.parse("{\"v\":1,\"frame\":\"cockpit\",\"frames\":{\"cockpit\":{\"spots\":{\"big\":\"speed\"}}}}")
        XCTAssert(unknownFrame.frame == "focus" && unknownFrame.toJson() == L().toJson())
        let mixed = L.parse("{\"v\":1,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"big\":\"lock_state\",\"ring\":\"drive_mode\",\"tile_1\":\"voltage\",\"nowhere\":\"speed\",\"tile_2\":5},"
            + "\"switches\":{\"chips\":false,\"power_bar\":\"no\",\"glow\":true}}}}")
        XCTAssertEqual(mixed.frame, "halo")
        XCTAssertEqual(mixed.content("halo", "big"), L.SPEED)
        XCTAssertEqual(mixed.content("halo", "ring"), L.RING_SPEED)
        XCTAssertEqual(mixed.content("halo", "tile_1"), L.VOLTAGE)
        XCTAssertEqual(mixed.content("halo", "tile_2"), L.BATTERY)
        XCTAssert(!mixed.on("halo", L.CHIPS) && mixed.on("halo", L.POWER_BAR))
        XCTAssert(!mixed.toJson().contains("nowhere") && !mixed.toJson().contains("glow") && !mixed.toJson().contains("lock_state"))
        let newer = L.parse("{\"v\":2,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"big\":\"power\"}}}}")
        XCTAssert(newer.frame == "focus" && newer.isDefault("halo"), "a newer format shows the defaults instead of guessing")
        XCTAssert(L.parse(String(repeating: "[", count: 50)).isDefault("focus"), "deeply nested text never throws")
    }

    /// The brief's case: a layout holding a content the iPhone's screen can't draw yet (the phone-GPS reading) loads and
    /// saves back byte for byte; VoltKit never drops a known id because of an iPhone gap.
    func testLayoutKeepsAContentTheIPhoneCannotShowYet() {
        let json = "{\"v\":1,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"chip_1\":\"gps_accuracy\"}}}}"
        let layout = L.parse(json)
        XCTAssertEqual(layout.content("halo", "chip_1"), L.GPS_ACCURACY)
        XCTAssertEqual(layout.toJson(), json)
    }

    // ---------------------------------------------------------------- RidingConfigTest

    private func stored(_ prefs: MemoryPrefStorage, _ key: String) -> String? {
        if case .string(let text)? = prefs.value("app_settings", key, as: .string) { return text }
        return nil
    }

    func testConfigStoragePerScooter() {
        let prefs = MemoryPrefStorage()
        let a = RidingConfig(prefs, profileId: "abc-1"), b = RidingConfig(prefs, profileId: "xyz-2")
        XCTAssert(a.layout().isDefault("focus") && a.layout().frame == "focus", "no saved layout gives the defaults")
        let layout = a.layout()
        _ = layout.setFrame("halo")
        _ = layout.setContent("halo", "highlight", RidingLayout.RANGE_VOLT)
        a.save(layout)
        XCTAssertNotNil(stored(prefs, "riding_layout_v1_abc-1"), "stored under riding_layout_v1_<profile>")
        XCTAssert(a.layout().frame == "halo" && a.layout().content("halo", "highlight") == RidingLayout.RANGE_VOLT)
        XCTAssertEqual(b.layout().frame, "focus", "each scooter has its own layout")
        prefs.set(.string("{broken"), "app_settings", "riding_layout_v1_xyz-2")
        XCTAssert(b.layout().isDefault("focus"), "a damaged layout shows the defaults")
        let scale = a.powerScale()
        XCTAssert(scale.drawW == 1000 && scale.regenW == 500)
        _ = scale.observe(1420, .DRAW)
        a.save(scale)
        XCTAssertEqual(stored(prefs, "riding_power_scale_v1_abc-1"), "{\"draw\":1500,\"regen\":500}")
        XCTAssertEqual(a.powerScale().drawW, 1500)
        XCTAssertEqual(b.powerScale().drawW, 1000)
        for bad in ["x", "[]", "{\"draw\":\"big\"}", "{\"draw\":-5,\"regen\":1e9}"] {
            prefs.set(.string(bad), "app_settings", "riding_power_scale_v1_xyz-2")
            let s = b.powerScale()
            XCTAssert(s.drawW >= 1000 && s.drawW <= RidingValues.PowerScale.DRAW_CAP_W && s.regenW >= 500 && s.regenW <= RidingValues.PowerScale.REGEN_CAP_W,
                      "a damaged scale is safe: \(bad)")
        }
        for key in ["riding_layout_v1_abc-1", "riding_power_scale_v1_abc-1"] {
            let rule = PrefsRegistry.rule("app_settings", key)
            XCTAssert(rule != nil && rule!.perProfile && rule!.type == .string, "riding storage travels with Dashboards, per scooter: \(key)")
        }
        XCTAssertNil(PrefsRegistry.rule("app_settings", "riding_layout_v1_"), "a bare prefix is not a key")
    }

    private func refresh(_ values: RidingValues, _ config: RidingConfig, _ simulating: Bool, _ readings: () -> Void) {
        values.followSimulation(simulating, saved: { config.powerScale() })
        readings()
        if values.takeScaleChanged() { config.save(values.scale) }
    }

    func testConfigSimulatedScaleIsNeverSaved() {
        let prefs = MemoryPrefStorage()
        let key = "riding_power_scale_v1_ut5-1"
        let config = RidingConfig(prefs, profileId: "ut5-1")
        config.save(RidingValues.PowerScale(drawW: 1250, regenW: 500))
        let values = RidingValues(config.powerScale())
        values.setNominalIntervals(rideMs: 1000, electricalMs: 2000)
        var t: Int64 = 0
        refresh(values, config, false) { values.sample("current_sign_state", 0, 0x79, t); values.sample("power_w", 1400, 0x72, t) }
        XCTAssertEqual(stored(prefs, key), "{\"draw\":1500,\"regen\":500}", "a real reading's scale is saved")
        var saved = stored(prefs, key)
        for _ in 0..<5 {
            t += 2000
            refresh(values, config, true) { values.sample("current_sign_state", 1, 0x79, t); values.sample("power_w", -705, 0x72, t) }
        }
        XCTAssert(values.scale.regenW == 750 && values.scale.drawW == 1500, "the simulated scene grows the scale it shows")
        XCTAssertEqual(stored(prefs, key), saved, "but nothing it grew is saved")
        t += 2000
        refresh(values, config, false) { values.sample("current_sign_state", 0, 0x79, t); values.sample("power_w", 300, 0x72, t) }
        XCTAssert(values.scale.drawW == 1500 && values.scale.regenW == 500, "after simulation the scale is the saved one")
        XCTAssertEqual(stored(prefs, key), saved)
        t += 2000
        refresh(values, config, false) { values.sample("current_sign_state", 1, 0x79, t); values.sample("power_w", -600, 0x72, t) }
        XCTAssertEqual(stored(prefs, key), "{\"draw\":1500,\"regen\":750}", "a real regen after simulation grows and saves from the real scale only")
        let opened = RidingValues(config.powerScale())
        saved = stored(prefs, key)
        refresh(opened, config, true) { opened.sample("current_sign_state", 0, 0x79, 50_000); opened.sample("power_w", 3100, 0x72, 50_000) }
        XCTAssert(opened.scale.drawW == 3250 && stored(prefs, key) == saved, "a riding mode opened in simulation saves nothing it grows")
    }

    func testConfigBurnIn() {
        let start = RidingBurnIn.offsetDp(0)
        XCTAssert(start.x == 0 && start.y == 0, "the drift starts at the centre")
        var maxX = 0.0, maxY = 0.0, fastest = 0.0
        var previous = start
        var cells = Set<String>()
        var t: Int64 = 1000
        while t <= 60 * 60_000 {
            let o = RidingBurnIn.offsetDp(t)
            XCTAssert(abs(o.x) <= RidingBurnIn.AMPLITUDE_DP + 1e-4 && abs(o.y) <= RidingBurnIn.AMPLITUDE_DP + 1e-4)
            maxX = max(maxX, Double(abs(o.x))); maxY = max(maxY, Double(abs(o.y)))
            fastest = max(fastest, hypot(Double(o.x - previous.x), Double(o.y - previous.y)))
            cells.insert("\(RidingFocus.round(o.x)),\(RidingFocus.round(o.y))")
            previous = o
            t += 1000
        }
        XCTAssert(maxX > 3.9 && maxY > 3.9, "an hour's drift uses the whole amplitude")
        XCTAssertLessThan(fastest, 0.075, "at most about 0.07 dp a second, too slow to see")
        XCTAssertGreaterThanOrEqual(cells.count, 60, "the orbit covers the square instead of retracing a line")
        XCTAssert(RidingBurnIn.chromeAlpha(0) == 1 && RidingBurnIn.chromeAlpha(RidingBurnIn.CHROME_FULL_MS) == 1)
        XCTAssert(RidingBurnIn.chromeAlpha(RidingBurnIn.CHROME_FULL_MS + RidingBurnIn.CHROME_RAMP_MS) == RidingBurnIn.CHROME_DIM
                  && RidingBurnIn.chromeAlpha(3_600_000) == RidingBurnIn.CHROME_DIM, "and settles at the dim level")
        var last: Float = 1
        t = RidingBurnIn.CHROME_FULL_MS
        while t <= RidingBurnIn.CHROME_FULL_MS + RidingBurnIn.CHROME_RAMP_MS {
            let a = RidingBurnIn.chromeAlpha(t)
            XCTAssert(a <= last && last - a < 0.01, "the dimming is a slow, even fade")
            last = a
            t += 1000
        }
    }

    // ---------------------------------------------------------------- RidingNameGroupTest

    private static let NONE = -1, U = RidingNameGroup.UNMEASURED, ICON = RidingNameGroup.ICON
    private static let TEMP = "temperature", BATT = "battery", ROUTE = "route"

    private func expect(_ fits: [Int], _ icons: [String?], _ rungs: [Int], _ shown: [Int], _ name: String, contents: [String?]? = nil) {
        let contents = contents ?? fits.indices.map { "reading\($0)" }
        let group = RidingNameGroup.icons(fits, icons, contents)
        for i in fits.indices {
            XCTAssertEqual(RidingNameGroup.shown(fits[i], rungs: rungs[i], icon: icons[i] != nil, icons: group), shown[i], "\(name): member \(i)")
        }
    }

    private func underRing(_ rangeFit: Int, _ tileFits: [Int], _ tileIcons: [String?], _ tileRungs: [Int], _ rangeShown: Int, _ tilesShown: [Int], _ name: String) {
        let range = RidingLayout.icon(RidingLayout.RANGE_AT_PACE)
        XCTAssertEqual(RidingNameGroup.shown(rangeFit, rungs: 2, icon: true, icons: RidingNameGroup.alone(rangeFit, range)), rangeShown, "\(name): range")
        expect(tileFits, tileIcons, tileRungs, tilesShown, name)
    }

    func testNameGroup() {
        let NONE = Self.NONE, U = Self.U, ICON = Self.ICON, TEMP = Self.TEMP, BATT = Self.BATT, ROUTE = Self.ROUTE
        let AVERAGE = RidingLayout.icon(RidingLayout.AVERAGE_SPEED), MAX = RidingLayout.icon(RidingLayout.MAX_SPEED)
        let RANGE = RidingLayout.icon(RidingLayout.RANGE_AT_PACE), TRIP = RidingLayout.icon(RidingLayout.TRIP), BATTERY = RidingLayout.icon(RidingLayout.BATTERY)
        let both: [String?] = [TEMP, BATT]
        expect([NONE, 0], both, [2, 1], [ICON, ICON], "English strip: both icons")
        expect([1, NONE], both, [2, 1], [ICON, ICON], "Portuguese strip: both icons")
        expect([1, 0], both, [2, 1], [1, 0], "both fit: both names")
        expect([0, 0], both, [2, 2], [0, 0], "both full names")
        expect([NONE, 0], [TEMP, BATT], [2, 1], [ICON, ICON], "tiles under the ring")
        expect([0, NONE], [nil, TEMP], [2, 2], [0, ICON], "no icon keeps its name")
        expect([NONE, 0], [nil, TEMP], [2, 1], [1, 0], "no icon to give: names")
        expect([U, NONE], both, [2, 1], [0, ICON], "unmeasured member")
        expect([U, 1], both, [2, 2], [0, 1], "unmeasured member, names")
        expect([NONE], [TEMP], [2], [ICON], "alone, icon")
        expect([1], [TEMP], [2], [1], "alone, short name")
        expect([NONE], [nil], [2], [1], "alone, no icon")
        for f in U...1 { for icon in [nil, TEMP] as [String?] {
            XCTAssertEqual(RidingNameGroup.alone(f, icon), RidingNameGroup.icons([f], [icon], [nil]), "alone differs from a group of one at \(f)")
        } }
        let tiles: [String?] = [TRIP, BATTERY]
        underRing(0, [NONE, 0], tiles, [2, 1], 0, [ICON, ICON], "trip tight")
        underRing(0, [0, NONE], tiles, [2, 1], 0, [ICON, ICON], "battery tight")
        underRing(1, [NONE, NONE], tiles, [2, 1], 1, [ICON, ICON], "both tiles tight")
        underRing(0, [1, 0], tiles, [2, 1], 0, [1, 0], "range, trip and battery fit: names")
        underRing(NONE, [0, 0], tiles, [2, 1], ICON, [0, 0], "range tight, tiles fit")
        underRing(NONE, [NONE, 0], tiles, [2, 1], ICON, [ICON, ICON], "range and trip tight: icons")
        underRing(0, [0, NONE], [TRIP, TEMP], [2, 2], 0, [ICON, ICON], "temperature tile")
        underRing(0, [NONE, 0], [ROUTE, BATTERY], [2, 1], 0, [ICON, ICON], "range tile beside battery")
        for r in -1...1 { for a in -1...1 { for b in -1...1 {
            XCTAssertEqual(RidingNameGroup.shown(r, rungs: 2, icon: true, icons: RidingNameGroup.alone(r, RANGE)), r < 0 ? ICON : r)
            let group = RidingNameGroup.icons([a, b], tiles, ["trip", "battery"])
            let ta = RidingNameGroup.shown(a, rungs: 2, icon: true, icons: group), tb = RidingNameGroup.shown(b, rungs: 1, icon: true, icons: group)
            XCTAssertEqual(ta == ICON, tb == ICON, "tiles differ under the ring: \(a), \(b)")
            XCTAssertEqual(ta == ICON, a < 0 || b < 0)
        } } }
        expect([NONE, 0], [AVERAGE, MAX], [2, 2], [ICON, ICON], "average and max: icons")
        expect([NONE, NONE], [AVERAGE, MAX], [2, 2], [ICON, ICON], "Portuguese average and max")
        expect([1, NONE], [AVERAGE, MAX], [2, 2], [ICON, ICON], "German average fits, max doesn't")
        expect([1, 1], [AVERAGE, MAX], [2, 2], [1, 1], "average and max short names fit")
        expect([0, NONE], [ROUTE, ROUTE], [2, 2], [0, ICON], "two ranges, one tight")
        expect([NONE, NONE], [ROUTE, ROUTE], [2, 2], [ICON, ICON], "two ranges, both tight")
        expect([0, 0, NONE], [ROUTE, ROUTE, BATT], [2, 2, 1], [0, 0, ICON], "battery beside two routes")
        expect([NONE, 0], [TEMP, TEMP], [2, 2], [ICON, ICON], "same reading twice: icons", contents: ["temp", "temp"])
        expect([NONE, U], [ROUTE, ROUTE], [2, 2], [ICON, 0], "unmeasured twin")
        expect([0, NONE], [nil, TEMP], [3, 2], [0, ICON], "cue keeps its rung")
        let cue = RidingPowerCue.NONE
        XCTAssertNil(RidingNameGroup.offered("power", cueRungs: cue, fit: RidingPowerCue.FULL))
        XCTAssertNil(RidingNameGroup.offered("power", cueRungs: cue, fit: RidingPowerCue.CUE))
        XCTAssertEqual(RidingNameGroup.offered("power", cueRungs: cue, fit: RidingPowerCue.NONE), "power")
        XCTAssertEqual(RidingNameGroup.offered("power", cueRungs: cue, fit: NONE), "power")
        XCTAssertEqual(RidingNameGroup.offered("power", cueRungs: 0, fit: 0), "power")
        XCTAssertNil(RidingNameGroup.offered(nil, cueRungs: cue, fit: NONE))
        expect([RidingPowerCue.NONE, NONE], [RidingNameGroup.offered("power", cueRungs: cue, fit: RidingPowerCue.NONE), TEMP], [3, 2], [ICON, ICON], "plain power beside an icon")
        expect([RidingPowerCue.CUE, NONE], [RidingNameGroup.offered("power", cueRungs: cue, fit: RidingPowerCue.CUE), TEMP], [3, 2], [RidingPowerCue.CUE, ICON], "cue beside an icon")
        var owner: [String: String] = [:]
        for content in RidingLayout.choices(.STRIP) {
            guard let icon = RidingLayout.icon(content) else { continue }
            let key = content.hasPrefix("range_") ? "range" : content
            if let before = owner[icon] { XCTAssertEqual(before, key, "\(before) and \(key) share the icon \(icon)") }
            owner[icon] = key
        }
        for pair in ["average_speed max_speed", "range_at_pace trip", "ride_time clock", "recording_time clock", "ride_time recording_time"] {
            let ab = pair.split(separator: " ").map(String.init)
            XCTAssert(RidingLayout.icon(ab[0]) != nil && RidingLayout.icon(ab[0]) != RidingLayout.icon(ab[1]), "\(pair) share an icon")
        }
        for content in RidingLayout.choices(.STRIP) {
            let icon = RidingLayout.icon(content)
            XCTAssertNotNil(icon, "\(content) has no icon")
            if content == RidingLayout.BATTERY_TEMPERATURE { continue }
            expect([0, NONE], [icon, TEMP], [2, 2], [ICON, ICON], "\(content) beside a thermometer")
            expect([NONE, 1], [icon, TEMP], [2, 2], [ICON, ICON], "\(content) tight")
            expect([1, 1], [icon, TEMP], [2, 2], [1, 1], "\(content) with room")
        }
        for content in [RidingLayout.SPEED, RidingLayout.EFFICIENCY, RidingLayout.VOLTAGE, RidingLayout.CURRENT, RidingLayout.DRIVE_MODE, RidingLayout.ODOMETER] {
            XCTAssertNotNil(RidingLayout.icon(content), "\(content) lost its icon")
        }
        expect([1, NONE], [RidingLayout.icon(RidingLayout.ODOMETER), TEMP], [2, 2], [ICON, ICON], "odometer and temperature: icons")
        let keys: [String?] = [nil, ROUTE, TEMP]
        let values = [U, NONE, 0, 1]
        for a in values { for b in values { for c in values { for ia in keys { for ib in keys { for ic in keys {
            let fits = [a, b, c], icons = [ia, ib, ic]
            let group = RidingNameGroup.icons(fits, icons, ["x", "y", "z"])
            for i in 0..<3 where fits[i] == NONE && icons[i] != nil {
                XCTAssertEqual(RidingNameGroup.shown(fits[i], rungs: 2, icon: true, icons: group), ICON, "cut name with an icon to show: \(fits) \(icons)")
            }
        } } } } } }
        for a in -2...1 { for b in -2...1 {
            let icons = RidingNameGroup.icons([a, b], both, ["a", "b"])
            XCTAssertEqual(icons, RidingNameGroup.icons([b, a], [BATT, TEMP], ["b", "a"]), "order changed the choice: \(a), \(b)")
            let sa = RidingNameGroup.shown(a, rungs: 2, icon: true, icons: icons), sb = RidingNameGroup.shown(b, rungs: 2, icon: true, icons: icons)
            if a != U && b != U { XCTAssertEqual(sa == ICON, sb == ICON, "mixed icon and name: \(a), \(b)") }
        } }
    }

    // ---------------------------------------------------------------- the brief: a zone change while riding mode is open

    /// NightSchedule takes the zone with every call and keeps nothing between calls: a phone that crosses into another
    /// zone while riding mode is open gets the new zone's answer on the next look, the same as a fresh open there.
    func testNightFollowsAZoneChangeWhileOpen() {
        let place = NightSchedule.Place(43.6, -116.2, .RIDE)
        let boise = TimeZone(identifier: "America/Boise")!, chicago = TimeZone(identifier: "America/Chicago")!
        let now: Int64 = 1_783_000_000_000
        let before = NightSchedule.state(mode: "scheduled", schedule: "custom", startMin: 20 * 60, endMin: 7 * 60, place: place, zone: boise, nowMs: now)
        let after = NightSchedule.state(mode: "scheduled", schedule: "custom", startMin: 20 * 60, endMin: 7 * 60, place: place, zone: chicago, nowMs: now)
        XCTAssertNotEqual(before.nextMs, after.nextMs, "the custom window's switch moves with the zone")
        XCTAssertEqual(after.nextMs - before.nextMs, -3_600_000, "Chicago's 20:00 or 07:00 comes an hour before Boise's")
        let sunBefore = NightSchedule.state(mode: "scheduled", schedule: "sun", startMin: -1, endMin: -1, place: place, zone: boise, nowMs: now)
        let sunAfter = NightSchedule.state(mode: "scheduled", schedule: "sun", startMin: -1, endMin: -1, place: place, zone: chicago, nowMs: now)
        XCTAssertEqual(sunBefore.night, sunAfter.night, "the sun doesn't care about the zone: same place, same instant")
        XCTAssertEqual(sunBefore.nextMs, sunAfter.nextMs)
    }

    // ---------------------------------------------------------------- RidingChipFitTest

    private typealias Fit = RidingChipFit
    private static let GAP = 8

    private func expectChoose(_ widths: [[Int]], _ room: Int, _ count: Int, _ rung: Int, _ name: String) {
        let fit = Fit.choose(widths, gap: Self.GAP, room: room)
        XCTAssert(fit.count == count && fit.rung == rung, "\(name): room \(room) gave \(fit.count) chips at rung \(fit.rung), expected \(count) at rung \(rung)")
        for i in fit.shown.indices { XCTAssertEqual(fit.shown[i], i < count, "\(name): a row shows its first chips only") }
    }

    func testChipFitRungsInOrder() {
        let THREE = [[96, 90, 104], [90, 90, 104], [90, 90, 104], [90, 90, 104], [90, 66, 80], [76, 52, 66]]
        expectChoose(THREE, 306, 3, Fit.FULL, "exact fit stays full")
        expectChoose(THREE, 305, 3, Fit.NO_SPACING, "one short loses letter spacing first")
        expectChoose(THREE, 300, 3, Fit.NO_SPACING, "exact fit without spacing keeps the icons")
        expectChoose(THREE, 299, 3, Fit.NO_ICONS, "one short of that loses the icons")
        expectChoose(THREE, 252, 3, Fit.NO_ICONS, "exact fit without icons keeps the padding")
        expectChoose(THREE, 251, 3, Fit.TIGHT, "one short of that tightens the padding")
        expectChoose(THREE, 210, 3, Fit.TIGHT, "exact fit at the tightest rung keeps all three")
        expectChoose(THREE, 209, 2, Fit.FULL, "the last chip goes only after every rung")
        expectChoose(THREE, 194, 2, Fit.FULL, "two chips, exact fit")
        expectChoose(THREE, 193, 2, Fit.NO_SPACING, "two chips tighten the same way")
        expectChoose(THREE, 187, 2, Fit.NO_ICONS, "two chips lose icons next")
        expectChoose(THREE, 163, 2, Fit.TIGHT, "two chips tighten the padding last")
        expectChoose(THREE, 136, 2, Fit.TIGHT, "two chips, exact at the tightest rung")
        expectChoose(THREE, 135, 1, Fit.FULL, "then one chip")
        expectChoose(THREE, 95, 1, Fit.NO_SPACING, "one chip without spacing")
        expectChoose(THREE, 89, 1, Fit.TIGHT, "one chip at the tightest rung")
        expectChoose(THREE, 75, 0, Fit.FULL, "no room shows nothing rather than a cut chip")
        expectChoose(THREE, Int(Int32.max), 3, Fit.FULL, "an unbounded row shows everything as designed")
        let two = [[90, 104], [90, 104], [90, 104], [90, 104], [66, 80], [52, 66]]
        expectChoose(two, 154, 2, Fit.NO_ICONS, "the two left fit exactly with one gap")
        expectChoose(two, 153, 2, Fit.TIGHT, "one short of that tightens the padding")
        let wide = [[190, 170, 180], [190, 170, 180], [130, 120, 140], [120, 110, 140], [120, 110, 140], [104, 94, 124]]
        expectChoose(wide, 556, 3, Fit.FULL, "three wide chips at full names")
        expectChoose(wide, 555, 3, Fit.SHORT_NAMES, "one short of full names: short names, not a lost chip")
        expectChoose(wide, 406, 3, Fit.SHORT_NAMES, "exact at short names")
        expectChoose(wide, 405, 3, Fit.ICON_NAMES, "then icons for names")
        expectChoose(wide, 386, 3, Fit.ICON_NAMES, "exact at icon names")
        expectChoose(wide, 385, 3, Fit.TIGHT, "then tight padding")
        expectChoose(wide, 338, 3, Fit.TIGHT, "exact at tight")
        expectChoose(wide, 337, 2, Fit.SHORT_NAMES, "then the last chip goes, and the two left widen back")
        expectChoose(wide, 368, 3, Fit.TIGHT, "three at tight beat two at a wider rung")
        expectChoose([[], [], [], [], [], []], 300, 0, Fit.FULL, "no wanted chips")
        let big = Int(Int32.max) / 2 + 1
        expectChoose([[Int]](repeating: [big, big], count: Fit.RUNGS), Int(Int32.max), 1, Fit.FULL, "huge widths don't overflow")
    }

    private func stack(_ widths: [[Int]], _ room: Int, _ shown: [Bool], _ rung: Int, _ name: String) {
        let fit = Fit.stack(widths, room: room)
        XCTAssert(fit.shown == shown && fit.rung == rung, "\(name): room \(room) gave \(fit.shown) at rung \(fit.rung)")
        XCTAssertEqual(fit.count, shown.filter { $0 }.count, name)
        for i in shown.indices where shown[i] { XCTAssertLessThanOrEqual(widths[rung][i], room, "\(name): chip \(i) shown wider than the room") }
    }

    func testChipFitStacks() {
        let two = [[150, 104], [150, 104], [110, 104], [96, 104], [96, 80], [82, 66]]
        stack(two, 150, [true, true], Fit.FULL, "both fit as designed")
        stack(two, 149, [true, true], Fit.SHORT_NAMES, "the wide one shortens its name")
        stack(two, 103, [true, true], Fit.NO_ICONS, "then the decorative icon goes, one rung for both")
        stack(two, 81, [false, true], Fit.NO_ICONS, "the first is too wide at every rung: the second shows alone")
        stack(two, 65, [false, false], Fit.FULL, "nothing fits: nothing shows")
        stack([[300, 90], [300, 90], [300, 90], [300, 90], [300, 66], [290, 52]], 100, [false, true], Fit.FULL, "a chip too wide steps aside alone")
        stack([[200, 200], [200, 200], [90, 200], [200, 90], [200, 200], [200, 200]], 100, [true, false], Fit.SHORT_NAMES, "no shared rung: the later chip goes")
        stack([[], [], [], [], [], []], 100, [], Fit.FULL, "no chips")
        stack(two, 0, [false, false], Fit.FULL, "no room")
    }

    private func step(_ marks: Fit.Marks, _ contents: [String?], _ chip: Int, _ rung: Int, _ expected: Int, _ name: String) {
        XCTAssertEqual(Fit.nameStep(marks, contents, nil, chip, rung), expected, "\(name): chip \(chip) at rung \(rung)")
    }

    func testChipFitNames() {
        let speed = Fit.iconMark("speed"), route = Fit.iconMark("route"), clock = Fit.iconMark("clock")
        let marks: Fit.Marks = [["Average speed", "Avg", speed], ["Max speed", "Max", speed], [nil, nil, clock]]
        let contents: [String?] = ["average_speed", "max_speed", "clock"]
        step(marks, contents, 0, Fit.FULL, Fit.NAME_FULL, "full names first")
        step(marks, contents, 0, Fit.NO_SPACING, Fit.NAME_FULL, "spacing rung keeps full names")
        step(marks, contents, 0, Fit.SHORT_NAMES, Fit.NAME_SHORT, "short name")
        step(marks, contents, 0, Fit.ICON_NAMES, Fit.NAME_SHORT, "shared speedometer: Avg keeps its short name")
        step(marks, contents, 1, Fit.TIGHT, Fit.NAME_SHORT, "and Max keeps its own")
        step(marks, contents, 2, Fit.ICON_NAMES, -1, "the clock names itself")
        let alone: Fit.Marks = [["Average speed", "Avg", speed], ["Trip", "Trip", route], [nil, nil, clock]]
        let aloneContents: [String?] = ["average_speed", "trip", "clock"]
        step(alone, aloneContents, 0, Fit.ICON_NAMES, Fit.NAME_ICON, "a unique icon replaces the name")
        step(alone, aloneContents, 0, Fit.TIGHT, Fit.NAME_ICON, "and keeps it at the tight rung")
        step([["Ride time", "Time", clock], [nil, nil, clock]], ["ride_time", "clock"], 0, Fit.ICON_NAMES, Fit.NAME_SHORT, "a decorative icon counts as taken")
        let ranges: Fit.Marks = [["Range at this pace", "Range", route], ["Volt's range", "Range", route]]
        step(ranges, ["range_at_pace", "range_volt"], 0, Fit.TIGHT, Fit.NAME_FULL, "two ranges never both say Range")
        step(ranges, ["range_at_pace", "range_volt"], 1, Fit.SHORT_NAMES, Fit.NAME_FULL, "either of them")
        step([["Average speed", "Avg", speed], ["Average speed", "Avg", speed]], ["average_speed", "average_speed"], 1, Fit.ICON_NAMES, Fit.NAME_ICON, "a repeated reading")
        step([["Voltage", "Voltage", nil]], ["voltage"], 0, Fit.TIGHT, Fit.NAME_SHORT, "no icon keeps the name")
        step([[nil, nil, nil]], ["odometer"], 0, Fit.TIGHT, -1, "no names yet")
        step([nil, ["Trip", "Trip", route]], [nil, "trip"], 1, Fit.TIGHT, Fit.NAME_ICON, "a null neighbour")
        step([[]], ["trip"], 0, Fit.TIGHT, -1, "an empty mark list")
        XCTAssert(Fit.iconMark(nil) == nil && Fit.iconMark("speed") != "speed", "an icon mark never equals a name")
    }

    private func named(_ byStep: [[Int]]) -> Fit.Widths {
        { chip, rung, step in byStep[chip][step + 1] - (rung == Fit.TIGHT ? 14 : 0) - (rung >= Fit.NO_ICONS && step < 0 ? 24 : 0) }
    }

    private func fair(_ name: String, _ marks: Fit.Marks, _ contents: [String?], _ fit: Fit) {
        for chip in marks.indices {
            guard fit.shown[chip], fit.steps[chip] >= 0, let own = marks[chip] else { continue }
            let asked = min(Fit.nameStep(fit.rung), own.count - 1)
            if fit.steps[chip] + 1 > asked { continue }
            for k in (fit.steps[chip] + 1)...asked {
                guard let mark = own[k] else { continue }
                var held = false
                for other in marks.indices {
                    guard other != chip, fit.shown[other], let theirs = marks[other], contents[other] != contents[chip] else { continue }
                    if theirs[0] == nil && fit.rung >= Fit.NO_ICONS { continue }
                    for m in theirs where m == mark { held = true }
                }
                XCTAssert(held, "\(name): chip \(chip) kept step \(fit.steps[chip]) at rung \(fit.rung) for no shown chip")
            }
        }
        for a in marks.indices {
            for b in marks.indices where b > a {
                if !fit.shown[a] || !fit.shown[b] || fit.steps[a] < 0 || fit.steps[b] < 0 || contents[a] == contents[b] { continue }
                XCTAssertNotEqual(marks[a]![fit.steps[a]], marks[b]![fit.steps[b]], "\(name): chips \(a) and \(b) look alike")
            }
        }
    }

    private func sweepRow(_ name: String, _ marks: Fit.Marks, _ contents: [String?], _ byStep: [[Int]]) {
        let widths = named(byStep)
        var last = Int.max
        for room in stride(from: 1000, through: 0, by: -1) {
            let fit = Fit.row(marks, contents, widths, Self.GAP, room), again = Fit.row(marks, contents, widths, Self.GAP, room)
            XCTAssert(fit.rung == again.rung && fit.shown == again.shown && fit.steps == again.steps, "\(name) at \(room): not the same twice")
            XCTAssertLessThanOrEqual(fit.count, last, "\(name) at \(room): a chip came back")
            last = fit.count
            var used = Self.GAP * max(0, fit.count - 1)
            for chip in marks.indices where fit.shown[chip] { used += widths(chip, fit.rung, fit.steps[chip]) }
            XCTAssertLessThanOrEqual(used, room, "\(name) at \(room)")
            fair("\(name) at \(room)", marks, contents, fit)
        }
    }

    private func sweepColumn(_ name: String, _ marks: Fit.Marks, _ contents: [String?], _ byStep: [[Int]]) {
        let widths = named(byStep)
        for room in stride(from: 1000, through: 0, by: -1) {
            let fit = Fit.column(marks, contents, widths, room), again = Fit.column(marks, contents, widths, room)
            XCTAssert(fit.rung == again.rung && fit.shown == again.shown && fit.steps == again.steps, "\(name) at \(room): not the same twice")
            for chip in marks.indices where fit.shown[chip] { XCTAssertLessThanOrEqual(widths(chip, fit.rung, fit.steps[chip]), room, "\(name) at \(room): chip \(chip)") }
            fair("\(name) at \(room)", marks, contents, fit)
        }
    }

    func testChipFitNamesAmongShown() {
        let route = Fit.iconMark("route"), battery = Fit.iconMark("battery"), clock = Fit.iconMark("clock")
        let marks: Fit.Marks = [["Volt's range", "Range", route], ["Battery", "Battery", battery], ["Scooter's range", "Range", route]]
        let contents: [String?] = ["range_volt", "battery", "range_scooter"]
        let byStep = [[0, 150, 90, 70], [0, 100, 100, 60], [0, 160, 90, 70]]
        var fit = Fit.row(marks, contents, named(byStep), Self.GAP, 140)
        XCTAssert(fit.count == 2 && fit.rung == Fit.ICON_NAMES && fit.steps[0] == Fit.NAME_ICON && fit.steps[2] == -1,
                  "ranges row at 140: \(fit.count) chips at rung \(fit.rung) steps \(fit.steps)")
        fit = Fit.row(marks, contents, named(byStep), Self.GAP, 1000)
        XCTAssert(fit.count == 3 && fit.steps[0] == Fit.NAME_FULL && fit.steps[2] == Fit.NAME_FULL)
        sweepRow("ranges", marks, contents, byStep)
        let times: Fit.Marks = [["Ride time", "Time", clock], [nil, nil, clock]]
        let timeContents: [String?] = ["ride_time", "clock"]
        XCTAssert(Fit.nameStep(times, timeContents, [true, true], 0, Fit.ICON_NAMES) == Fit.NAME_SHORT
                  && Fit.nameStep(times, timeContents, [true, true], 0, Fit.NO_ICONS) == Fit.NAME_ICON
                  && Fit.nameStep(times, timeContents, [true, true], 0, Fit.TIGHT) == Fit.NAME_ICON, "a decorative icon is taken only while it shows")
        sweepRow("times", times, timeContents, [[0, 100, 60, 44], [90, 0, 0, 0]])
        let two: Fit.Marks = [marks[0], marks[2]]
        let twoContents: [String?] = ["range_volt", "range_scooter"]
        let twoBy = [byStep[0], byStep[2]]
        fit = Fit.column(two, twoContents, named(twoBy), 100)
        XCTAssert(fit.shown == [true, false] && fit.rung == Fit.SHORT_NAMES && fit.steps[0] == Fit.NAME_SHORT, "ranges column at 100: \(fit.shown) \(fit.rung) \(fit.steps)")
        sweepColumn("ranges column", two, twoContents, twoBy)
        let three: Fit.Marks = [["Recording time", "Rec", clock], marks[0], marks[2]]
        sweepColumn("mixed column", three, ["recording_time", "range_volt", "range_scooter"], [[0, 400, 380, 360], byStep[0], byStep[2]])
    }

    // ---------------------------------------------------------------- PowerSignTest (PowerSign is VoltKit's own, Rides/)

    func testPowerSign() {
        let none = PowerSign()
        XCTAssert(none.signedNow && none.signedRide, "no sign state is signed")
        var positive = PowerSign(); positive.current(5)
        XCTAssert(positive.signedNow && positive.signedRide)
        for state in [0.0, 1.0] { var known = PowerSign(); known.signState(state); XCTAssert(known.signedNow && known.signedRide) }
        var gt3 = PowerSign(); gt3.signState(254)
        XCTAssert(!gt3.signedNow && !gt3.signedRide, "254 without a negative current is unsigned")
        gt3.current(12.5); gt3.current(0); gt3.current(-0.0)
        XCTAssert(!gt3.signedNow && !gt3.signedRide, "positive currents, and -0, leave it unsigned")
        var negative = PowerSign(); negative.current(-3); negative.signState(254)
        XCTAssert(negative.signedNow && negative.signedRide)
        var later = PowerSign(); later.signState(254); later.current(-0.5)
        XCTAssert(later.signedNow && later.signedRide)
        var invalid = PowerSign(); invalid.signState(1); invalid.current(-8); invalid.signState(254)
        XCTAssertFalse(invalid.signedNow)
        XCTAssert(invalid.signedRide)
        invalid.current(-9); XCTAssertFalse(invalid.signedNow, "a negative under a stale sign is no evidence")
        invalid.signState(0); XCTAssert(invalid.signedNow, "a known sign returning is signed again")
        var afterKnown = PowerSign(); afterKnown.signState(254); afterKnown.signState(1); afterKnown.current(-4)
        XCTAssertFalse(afterKnown.sawNegative)
        var beforeKnown = PowerSign(); beforeKnown.signState(254); beforeKnown.current(-4); beforeKnown.signState(1)
        XCTAssert(beforeKnown.sawNegative)
        XCTAssert(!none.present && !none.latestUnknown && !none.everKnown)
        XCTAssert(gt3.present && gt3.latestUnknown && !gt3.everKnown)
        XCTAssert(invalid.everKnown && !invalid.latestUnknown)
        for original in [gt3, later, invalid, none] {
            let restored = PowerSign(state: original.state)
            XCTAssert(restored.state == original.state && restored.signedRide == original.signedRide && restored.signedNow == original.signedNow)
        }
    }

    // ---------------------------------------------------------------- RideAutoEndsTest.boundedAcrossManyEnds

    private final class AutoEndsStore: RideAutoEnds.Store {
        var count: Int64 = 0
        var counted: String?
        func save(count: Int64, counted: String) { self.count = count; self.counted = counted }
    }

    /// The rest of RideAutoEndsTest drives Android's recorder and journal (process deaths, failed writes); those belong to
    /// the recorder's own tests and golden cases (RidesParityTests.testRideAutoEndsMatchesJava).
    func testRideAutoEndsBoundedAcrossManyEnds() {
        // java.util.UUID.nameUUIDFromBytes isn't on the iPhone; any 20,000 distinct ids test the same bound.
        let ids = (0..<20_000).map { "ride-\($0)-\(($0 &* 2_654_435_761) % 1_000_003)" }
        let prefs = AutoEndsStore(), ends = RideAutoEnds(store: prefs)
        for i in 0..<2_000 { ends.stopped(ids[i]) }
        XCTAssertLessThanOrEqual(prefs.counted!.count, 1_368, "the record is a fixed size")
        XCTAssertEqual(ends.count, 2_000)
        ends.reconcile(Array(ids[0..<2_000]))
        XCTAssertEqual(ends.count, 2_000, "and no counted ride is counted again")
        let first = AutoEndsStore(), load = RideAutoEnds(store: first)
        load.reconcile(Array(ids[0..<300]))
        XCTAssertEqual(load.count, 300)
        load.reconcile(Array(ids[0..<300]))
        XCTAssertEqual(load.count, 300)
        var missed: Int64 = 0
        for i in 300..<20_000 { let had = load.count; load.reconcile([ids[i]]); if load.count == had { missed += 1 } }
        XCTAssertLessThanOrEqual(first.counted!.count, 1_368)
        load.reconcile(ids)
        XCTAssertEqual(load.count, 20_000 - missed, "after 20,000 no ride counts twice, the filter full or not")
    }

    // ---------------------------------------------------------------- RidingValuesTest (the cases that pin "never invent a
    // value": tenths, sign, staleness, the trace's gaps, sign corrections, speed boundaries, bands and ranges; the rest of
    // its scenarios are covered by the scripted streams in riding-v1.json)

    private func expanded(_ speedTenths: Int, _ tripTenths: Int, _ minutes: Int) -> [UInt8] {
        [0, 72, 1, UInt8(speedTenths & 0xff), UInt8(speedTenths >> 8), 38, UInt8(tripTenths & 0xff), UInt8(tripTenths >> 8), UInt8(minutes), 0, 1, 0, 1, 0, 0]
    }
    private func whole(_ speed: Int, _ trip: Int, _ minutes: Int) -> [UInt8] { [0, 72, 1, UInt8(speed), 38, UInt8(trip), UInt8(minutes), 30, 15, 100] }
    private func signBytes(_ temperature: Int, _ current: Int) -> [UInt8] { [0, UInt8(temperature), UInt8(current)] }
    private func near(_ a: Double?, _ b: Double, _ tolerance: Double) -> Bool { a.map { abs($0 - b) <= tolerance } ?? false }

    func testValuesTenthsSignStaleness() {
        let telemetry = Telemetry()
        let values = RidingValues()
        telemetry.accept(cmd: 0x92, dataWithStatus: expanded(184, 37, 12), elapsedMs: 1000)
        values.update(telemetry.metrics)
        var speed = values.speed(1200)
        XCTAssert(near(speed.kmh, 18.4, 1e-9) && speed.tenths && !speed.stale, "0x92 speed keeps its tenths")
        let older = Telemetry(), wholeValues = RidingValues()
        older.accept(cmd: 0x91, dataWithStatus: whole(18, 3, 12), elapsedMs: 1000)
        wholeValues.update(older.metrics)
        speed = wholeValues.speed(1200)
        XCTAssert(speed.kmh == 18 && !speed.tenths, "0x91 speed shows no tenths it didn't receive")
        values.update(telemetry.metrics)
        XCTAssertEqual(values.reading("speed_kmh", 1200)?.updatedMs, 1000, "a snapshot seen twice adds nothing")
        values.sample("lock_status", 1, 0x70, 1100)
        XCTAssertNil(values.reading("lock_status", 1200), "lock state isn't tracked at all")

        let t2 = Telemetry(), v2 = RidingValues()
        t2.accept(cmd: 0x72, dataWithStatus: batteryRead(72, 50000, 3600), elapsedMs: 1000)
        v2.update(t2.metrics)
        var power = v2.power(1100)
        XCTAssert(power.direction == .DRAW && near(power.watts, 180, 0.01), "with no sign state (UT5 MAX) current is signed: draw")
        XCTAssert(power.peakRegenW == 0 && near(power.peakDrawW, 180, 0.01))
        let noSignState = RidingValues()
        noSignState.sample("power_w", -240, 0x90, 1000)
        XCTAssert(noSignState.power(1100).direction == .REGEN && near(noSignState.power(1100).watts, -240, 0.01) && near(noSignState.power(1100).peakRegenW, 240, 0.01))
        t2.accept(cmd: 0x79, dataWithStatus: signBytes(0, 1), elapsedMs: 1500)
        t2.accept(cmd: 0x72, dataWithStatus: batteryRead(72, 50000, 3600), elapsedMs: 3000)
        v2.update(t2.metrics)
        power = v2.power(3100)
        XCTAssert(power.direction == .REGEN && near(power.watts, -180, 0.01) && near(power.peakRegenW, 180, 0.01), "a confirmed negative current is regen")
        t2.accept(cmd: 0x79, dataWithStatus: signBytes(0, 0), elapsedMs: 3500)
        t2.accept(cmd: 0x72, dataWithStatus: batteryRead(70, 50000, 12800), elapsedMs: 5000)
        v2.update(t2.metrics)
        power = v2.power(5100)
        XCTAssert(power.direction == .DRAW && near(power.watts, 640, 0.01) && near(power.peakDrawW, 640, 0.01))
        t2.accept(cmd: 0x79, dataWithStatus: signBytes(254, 254), elapsedMs: 6000)
        v2.update(t2.metrics)
        v2.sample("current_sign_state", 254, 0x79, 6500)
        XCTAssertEqual(v2.signState(), .UNKNOWN, "a sign byte other than 0/1 is unknown, never a guess")
        XCTAssertEqual(v2.power(5100).direction, .DRAW, "and it doesn't reinterpret the draw already measured")
        v2.sample("power_w", 300, 0x72, 7000)
        XCTAssertEqual(v2.power(7100).direction, .UNKNOWN, "the next reading after it is unknown")

        let v3 = RidingValues()
        v3.setNominalIntervals(rideMs: 1000, electricalMs: 2000)
        v3.sample("speed_kmh", 18.4, 0x92, 10_000)
        XCTAssertFalse(v3.speed(12_900).stale, "speed is fresh within 3 intervals")
        let dim = v3.speed(13_500)
        XCTAssert(dim.stale && dim.kmh != nil, "older than 3 intervals: dim but still shown")
        let gone = v3.speed(16_100)
        XCTAssert(gone.kmh == nil && near(gone.lastKmh, 18.4, 1e-9) && gone.tenths, "after 6 s speed is gone, with the last value for \"last 18.4\"")
        XCTAssert(RidingValues().speed(0).kmh == nil && RidingValues().speed(0).stale, "no speed before the first reading")
        v3.sample("power_w", 500, 0x72, 10_000)
        XCTAssert(v3.power(15_000).watts != nil && v3.power(16_100).watts == nil, "a stale power bar falls back to no value after 3 x 2 s")
    }

    func testValuesTraceGapsAndSignCorrection() {
        let values = RidingValues()
        values.setNominalIntervals(rideMs: 1000, electricalMs: 2000)
        var t: Int64 = 0
        while t <= 150_000 { if t < 100_000 || t > 110_000 { values.sample("speed_kmh", Double(t) / 1000.0, 0x92, t) }; t += 1000 }
        let points = values.speedTrace(150_000, 60_000)
        XCTAssert(points.first!.t == 90_000 && points.last!.t == 150_000, "the trace shows the last 60 s")
        XCTAssertFalse(points.first!.gapBefore, "the first point never starts with a gap")
        let gaps = points.filter(\.gapBefore)
        XCTAssertEqual(gaps.map(\.t), [111_000], "one gap, drawn where the data stopped, never as zero")
        XCTAssert(points.allSatisfy { $0.value != 0 }, "no invented zeros")
        XCTAssertGreaterThanOrEqual(values.speedTrace(150_000, 200_000).first!.t, 30_000, "the buffer keeps about 120 s")
        values.sample("current_sign_state", 254, 0x79, 149_000)
        values.sample("power_w", 200, 0x72, 150_000)
        XCTAssertEqual(values.powerTrace(150_000, 60_000).first!.value, 200, "power trace is unsigned while the direction is unknown")
        values.sample("current_sign_state", 1, 0x79, 150_500)
        XCTAssertEqual(values.powerTrace(150_000, 60_000).first!.value, 200, "a later sign alone doesn't reinterpret it")
        values.sample("power_w", -200, 0x72, 150_000)
        XCTAssertEqual(values.powerTrace(150_000, 60_000).first!.value, -200, "Telemetry re-signing that same measurement does")

        let telemetry = Telemetry(), v = RidingValues()
        v.setNominalIntervals(rideMs: 1000, electricalMs: 2000)
        telemetry.accept(cmd: 0x72, dataWithStatus: batteryRead(72, 50000, 3600), elapsedMs: 1000)
        v.update(telemetry.metrics)
        let interval = v.intervalMs("power_w")
        telemetry.accept(cmd: 0x79, dataWithStatus: signBytes(0, 1), elapsedMs: 1500)
        v.update(telemetry.metrics)
        let telemetryW = telemetry.metrics.first { $0.key == "power_w" }?.numericValue ?? 0
        let power = v.power(1600)
        XCTAssert(near(telemetryW, -180, 0.01) && near(power.watts, telemetryW, 0.01) && power.direction == .REGEN, "a sign correction follows Telemetry")
        XCTAssert(near(power.peakRegenW, 180, 0.01) && power.peakDrawW == 0)
        XCTAssert(v.reading("power_w", 1600)?.updatedMs == 1000 && v.intervalMs("power_w") == interval, "a correction isn't a new measurement")
        XCTAssert(v.powerTrace(1600, 60_000).count == 1 && v.powerTrace(1600, 60_000).first!.value == -180, "nor a new trace point")
    }

    private func open(_ nowMs: Int64) -> RidingSession { RidingSession(profileId: "p1", scale: nil, nowMs: nowMs) }
    private func feed(_ session: RidingSession, _ nowMs: Int64) { session.feed([], nowMs: nowMs, charging: false, units: "km", tenths: true) }
    private func speed(_ session: RidingSession, _ kmh: Double, _ nowMs: Int64) {
        session.values.sample(RidingValues.SPEED_KEY, kmh, 0x92, nowMs)
        feed(session, nowMs)
    }

    func testValuesSpeedBoundaries() {
        XCTAssert(RidingSpeed.MOVING_KMH == 1 && RidingFrames.STOPPED_KMH > 1.6, "Max and Avg keep 1 km/h; the controls use 1 mph")
        let walk = RidingSpeed(openedMs: 0)
        walk.accept(0, 0); walk.accept(1.0, 1000)
        XCTAssert(walk.maxKmh() == 1.0 && near(walk.averageKmh(), 0.5, 1e-9))
        let s = RidingSpeed(openedMs: 0)
        s.accept(0, 0); s.accept(1.3, 1000); s.accept(1.6, 2000); s.accept(0.9, 3000); s.accept(0.5, 4000)
        XCTAssertEqual(s.maxKmh(), 1.6)
        XCTAssert(near(s.averageKmh(), (650 + 1450 + 1250) / 3000.0, 1e-9), "Avg over the three moving seconds")
        let crawl = RidingSpeed(openedMs: 0)
        crawl.accept(0, 0); crawl.accept(0.9, 1000)
        XCTAssert(crawl.maxKmh() == 0 && near(crawl.averageKmh(), 0, 1e-9), "under 1 km/h nothing has moved")

        let t: Int64 = 12_000_000
        let moving = open(t)
        speed(moving, 20, t)
        XCTAssert(moving.maxKmh() == 20 && moving.averageKmh() == nil, "moving at open with no time yet: Max, and no misleading zero Avg")
        speed(moving, 0, t + 1000)
        XCTAssert(moving.maxKmh() == 20 && near(moving.averageKmh(), 10, 1e-9))
        for i in 2..<30 { speed(moving, 0, t + Int64(i) * 1000) }
        XCTAssert(moving.maxKmh() == 20 && near(moving.averageKmh(), 10, 1e-9), "and it holds through the stop")
        let atOpen = open(t), beforeOpen = open(t)
        atOpen.values.sample(RidingValues.SPEED_KEY, 40, 0x92, t); feed(atOpen, t)
        beforeOpen.values.sample(RidingValues.SPEED_KEY, 40, 0x92, t - 1000); feed(beforeOpen, t)
        for session in [atOpen, beforeOpen] { speed(session, 40, t + 1000); speed(session, 20, t + 2000) }
        XCTAssert(near(atOpen.averageKmh(), 35, 1e-9) && near(beforeOpen.averageKmh(), 35, 1e-9), "time before the open never counts")
        let ramp = open(t)
        ramp.values.sample(RidingValues.SPEED_KEY, 0, 0x92, t - 1000); feed(ramp, t)
        speed(ramp, 20, t + 1000)
        XCTAssert(near(ramp.averageKmh(), 15, 1e-9), "a baseline's speed is read at the open")
        let before = open(t)
        speed(before, 20, t); speed(before, 30, t + 1000)
        let after = RidingSession(profileId: "p1", scale: nil, nowMs: t + 1500, resume: before.resume())
        speed(after, 30, t + 2000)
        XCTAssert(near(after.averageKmh(), (25000.0 + 30000) / 2000, 1e-9), "recreated, the next interval joins the last reading")
        let gap = open(t)
        speed(gap, 20, t); speed(gap, 20, t + 1000); speed(gap, 40, t + 61_000); speed(gap, 40, t + 62_000)
        XCTAssert(near(gap.averageKmh(), 30, 1e-9) && gap.maxKmh() == 40, "the dropout's time isn't moving time")
        let firstOnly = open(t)
        speed(firstOnly, 18, t)
        XCTAssertNil(RidingSession(profileId: "p1", scale: nil, nowMs: t + 500, resume: firstOnly.resume()).averageKmh(), "no moving time carries over as no value")
    }

    func testValuesBatteryBandsAndRanges() {
        XCTAssert(RidingValues.band(30) == .GREEN && RidingValues.band(29.9) == .AMBER, "amber below 30 % (owner)")
        XCTAssert(RidingValues.band(15) == .AMBER && RidingValues.band(14) == .RED && RidingValues.band(0) == .RED, "red below 15 % (owner)")
        let values = RidingValues()
        XCTAssertNil(values.batteryBand(0))
        values.sample("battery_percent", 22, 0x91, 0)
        XCTAssertEqual(values.batteryBand(0), .AMBER)

        let r = RidingValues()
        let pace = r.range(RidingLayout.RANGE_AT_PACE, 0)!
        XCTAssert(pace.km == nil && pace.source == RidingValues.RangeReading.PLACEHOLDER, "a placeholder until its estimator is plugged in")
        XCTAssertNil(r.range(RidingLayout.RANGE_SCOOTER, 0)?.km, "no scooter range before a report")
        r.sample("remaining_range_km", 38, 0x92, 1000)
        let scooter = r.range(RidingLayout.RANGE_SCOOTER, 1500)!
        XCTAssert(scooter.km == 38 && scooter.source == RidingValues.RangeReading.SCOOTER && scooter.confidence == 1)
        XCTAssertEqual(r.range(RidingLayout.RANGE_SCOOTER, 60_000)?.confidence, 0, "a stale scooter estimate has no confidence")
        XCTAssertNil(r.range(RidingLayout.RANGE_VOLT, 0)?.km, "Volt's estimate needs its source plugged in")
        r.setRangeSource(RidingLayout.RANGE_VOLT) { _ in RidingValues.RangeReading(41.5, 0.7, RidingValues.RangeReading.VOLT) }
        r.setRangeSource(RidingLayout.RANGE_AT_PACE) { _ in RidingValues.RangeReading(23.6, 2, RidingValues.RangeReading.PACE) }
        XCTAssert(r.range(RidingLayout.RANGE_VOLT, 0)?.km == 41.5 && r.range(RidingLayout.RANGE_AT_PACE, 0)?.confidence == 1, "confidence clamped to 0..1")
        r.setRangeSource(RidingLayout.SPEED) { _ in RidingValues.RangeReading(1, 1, RidingValues.RangeReading.VOLT) }
        XCTAssertNil(r.range(RidingLayout.SPEED, 0), "only range contents take a range source")
    }

    /// MainActivity's keep-awake rule (KeepScreenOn.wanted) over every input.
    func testKeepScreenOn() {
        for bits in 0..<16 {
            let resumed = bits & 1 != 0, setting = bits & 2 != 0, recording = bits & 4 != 0, riding = bits & 8 != 0
            XCTAssertEqual(KeepScreenOn.wanted(resumed: resumed, keepAwakeSetting: setting, recording: recording, ridingShown: riding),
                           resumed && (riding || setting && recording), "\(bits)")
        }
    }

    /// The review's case: a NaN coordinate in a phone-ride journal is skipped, never a crash and never latitude 0 (Android's
    /// Math.round(NaN) gives 0 there; the iPhone differs on purpose). Rounding itself follows Java's for NaN and huge values.
    func testNaNCoordinatesAndJavaRounding() {
        let journal = "GPS,1,2,NaN,-116.2,5\nGPS,1,2,43.6,NaN,5\nGPS,1,2,43.61,-116.21,5\n"
        let place = NightPlaces.firstFix(journal)
        XCTAssertEqual(place?.latitude, 43.6)
        XCTAssertEqual(place?.longitude, -116.2)
        XCTAssertNil(NightPlaces.firstFix("GPS,1,2,NaN,NaN,5\n"))
        XCTAssertEqual(RidingValues.round(.nan), 0)
        XCTAssertEqual(RidingValues.round(.infinity), Int64.max)
        XCTAssertEqual(RidingValues.round(-.infinity), Int64.min)
        XCTAssertEqual(RidingValues.round(1e300), Int64.max)
        XCTAssertEqual(RidingValues.round(-2.5), -2)
        XCTAssertEqual(RidingFocus.round(Float.nan), 0)
        XCTAssertEqual(RidingFocus.round(Float(1e30)), Int(Int32.max))
        XCTAssertEqual(RidingFocus.round(-Float(1e30)), Int(Int32.min))
        XCTAssertEqual(NightSchedule.Place(.nan, 10, .ZONE).latitude, 0, "a Place never traps, as Java's")
    }
}
