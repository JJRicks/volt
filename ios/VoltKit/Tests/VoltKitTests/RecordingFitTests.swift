import XCTest
@testable import VoltKit

/// RecordingFit (tests/l10n/RecordingFitTest.java's cases): the mock-up's sizes on its phone, every checked window and
/// text size with no band of 40 or more, the give-way order, the largest text, the ribbon's trace from a real
/// RideLibrary recording, the one recording time, and the pieces; plus the iPhone's own windows (SE, 16e, 16 Pro Max at
/// default and AX5 text), and the no-picture centring of Clean's charging stage (ChargingFit.noPhotoTop).
final class RecordingFitTests: XCTestCase {
    private func describe(_ l: RecordingFit.Layout) -> String {
        "{head \(l.head), time \(l.clock) (\(l.clockSize)), ribbon \(l.ribbon)+\(l.ribbonGap), gap \(l.gap), readings \(l.stats), "
            + "button \(l.button), under \(l.bottom), gaps +\(l.spread), total \(l.total)}"
    }

    private func area(_ w: Int, _ h: Int, _ text: Float) -> Int {
        TopArea.heightDp(screenWidthDp: w, screenHeightDp: h, wide: false, textScale: text)
    }

    /// RecordingFitTest.fits: nothing runs past the area, no band of 40 or more, the button a whole 48 dp target, the
    /// time at or over its floor, the ribbon at its least or gone, the time shrinking only once the ribbon is gone.
    private func fits(_ name: String, _ area: Int, _ content: Float, _ text: Float, file: StaticString = #filePath, line: UInt = #line) {
        let l = RecordingFit.layout(area, content, text)
        XCTAssertLessThanOrEqual(l.total, area, "\(name): the parts fit the \(area) area \(describe(l))", file: file, line: line)
        XCTAssertTrue(l.button >= 48 && l.head >= RecordingFit.HEAD_DP, "\(name): a 48 target, the head its line \(describe(l))", file: file, line: line)
        XCTAssertGreaterThanOrEqual(l.clockSize, RecordingFit.CLOCK_FLOOR_SP - 0.01, "\(name): the time at its floor or over", file: file, line: line)
        let spare: Float = (Float(l.clock) - l.clockSize * RecordingFit.LINE_EM) / 2
        let overTime: Float = Float(l.gap + l.spread) + spare + 0.435 * l.clockSize
        XCTAssertTrue(l.bottom < 40 && l.clockSpare < 40 && area - l.total < 40 && l.gap + l.spread < 40 && l.gap >= RecordingFit.MIN_GAP_DP
                      && overTime < 40, "\(name): no band of 40 or more (\(overTime) over the time) \(describe(l))", file: file, line: line)
        XCTAssertTrue(l.ribbon == 0 || l.ribbon >= RecordingFit.MIN_RIBBON_DP, "\(name): the ribbon at its least or gone \(describe(l))", file: file, line: line)
        XCTAssertTrue(l.ribbon == 0 || l.clockSize == RecordingFit.clockDp(content, Float(area), text),
                      "\(name): the time shrinks only once the ribbon is gone \(describe(l))", file: file, line: line)
    }

    /// The mock-up's phone, 390x844 at 1x: every part at the mock-up's size, 12 under the button.
    func testTheMockUpsSizes() {
        let a = area(390, 844, 1)
        XCTAssertEqual(a, 342)
        let l = RecordingFit.layout(a, 358, 1)
        XCTAssertEqual([l.head, l.clock, l.ribbon, l.stats, l.button], [28, 76, 92, 44, 50], describe(l))
        XCTAssertEqual(l.clockSize, 78)
        XCTAssertEqual(l.bottom, 12)
        XCTAssertEqual(l.total, a)
    }

    /// RecordingFitTest.windows: every checked window at 1x to 1.6x, tabletop and the area's floor.
    func testEveryWindowFits() {
        let phones = [(344, 882), (390, 844), (412, 915), (360, 640), (280, 640), (411, 731), (393, 852)]
        for text: Float in [1, 1.3, 1.4, 1.6] {
            for (w, h) in phones { fits("\(w)x\(h) at \(text)x", area(w, h, text), Float(min(w - 32, 560)), text) }
            fits("tabletop at \(text)x", TopArea.tabletopDp(areaDp: area(790, 820, text), paneRoomDp: 150), 330, text)
            fits("the floor at \(text)x", TopArea.FLOOR_DP, 300, text)
        }
        var l = RecordingFit.layout(area(412, 915, 1), 380, 1)
        XCTAssertTrue(l.clockSize > 78 && l.clockSize <= 78 * RecordingFit.CLOCK_MAX_GROWTH && l.ribbon > 92, "412x915: the time grows " + describe(l))
        l = RecordingFit.layout(area(344, 882, 1), 312, 1)
        XCTAssertTrue(l.clockSize == 78 && l.ribbon >= RecordingFit.MIN_RIBBON_DP && l.bottom == 0, "344x882: the room under the button first " + describe(l))
        l = RecordingFit.layout(area(344, 882, 1.3), 312, 1.3)
        XCTAssertTrue(l.ribbon == 0 && l.clockSize >= 78, "344x882 at 1.3x: the ribbon gives way before the time " + describe(l))
    }

    /// The iPhone's windows (points, safe areas included, as VoltDashboard measures them), at the iPhone's default text
    /// and at Accessibility XXXL (body scale 53/17), as Home's top area sizes the moment: TopArea's height, the content
    /// width less the page's 16 pt sides.
    func testTheIPhoneWindowsFit() {
        let phones: [(String, Int, Int)] = [("SE", 375, 667), ("16e", 390, 844), ("16", 393, 852), ("16 Pro Max", 440, 956)]
        for (name, w, h) in phones {
            for text: Float in [1, 53.0 / 17.0] {
                let a = area(w, h, text)
                fits("\(name) at \(text)x", a, Float(w - 32), text)
                let l = RecordingFit.layout(a, Float(w - 32), text)
                print("RecordingFitTests: \(name) at \(text)x, area \(a): " + describe(l))
                // The SE's 270 pt area is short of the ribbon's room, as Android's 360x640 phone is: the ribbon gives way first.
                if text == 1 && name != "SE" { XCTAssertTrue(l.ribbon >= RecordingFit.MIN_RIBBON_DP && l.stats > 0, "\(name): the ribbon and the readings " + describe(l)) }
                if text == 1 && name == "SE" { XCTAssertTrue(l.ribbon == 0 && l.stats > 0 && l.clockSize == 78, "SE: no ribbon, the rest whole " + describe(l)) }
            }
        }
    }

    /// RecordingFitTest.largest: with the largest text the readings give way only where they must, whole or not at all.
    func testTheLargestTextGivesTheReadingsUpOnlyWhereItMust() {
        let phones = [(308, 686), (308, 614), (308, 640), (300, 650), (274, 610), (262, 672), (344, 882), (280, 640), (360, 640)]
        var gave = false
        for text: Float in [1.8, 2, 2.4, 2.8] {
            for (w, h) in phones {
                let a = area(w, h, text), content = Float(min(w - 32, 560))
                fits("\(w)x\(h) at \(text)x", a, content, text)
                let l = RecordingFit.layout(a, content, text)
                let floorBox = RecordingFit.lineBox(RecordingFit.clockFloorDp(RecordingFit.clockDp(content, Float(a), text)))
                let withReadings = RecordingFit.headDp(text) + RecordingFit.statsDp(text) + RecordingFit.buttonDp(text) + 3 * RecordingFit.MIN_GAP_DP + floorBox
                XCTAssertEqual(l.stats == 0, withReadings > a, "\(w)x\(h) at \(text)x: only where they must " + describe(l))
                XCTAssertTrue(l.stats == 0 || l.stats == RecordingFit.statsDp(text), "whole or not at all " + describe(l))
                gave = gave || l.stats == 0
            }
        }
        XCTAssertTrue(gave)
        // Below that, nothing changes: the readings stay at every size the windows check (RecordingFitTest.largest's end).
        for text: Float in [1, 1.3, 1.4, 1.6] {
            for (w, h) in [(344, 882), (390, 844), (412, 915), (360, 640), (280, 640), (411, 731), (393, 852)] {
                XCTAssertGreaterThan(RecordingFit.layout(area(w, h, text), Float(min(w - 32, 560)), text).stats, 0, "\(w)x\(h) at \(text)x: the readings stay")
            }
        }
        let a = area(308, 614, 2)
        let l = RecordingFit.layout(a, 276, 2)
        XCTAssertTrue(a == TopArea.FLOOR_DP && l.stats == 0 && l.total <= a && l.button >= 48 && l.clockSize >= RecordingFit.CLOCK_FLOOR_SP,
                      "F03's case " + describe(l))
    }

    /// RecordingFitTest.giveWay: as the area shrinks, the room under the button goes, then the ribbon, then the time.
    func testTheGiveWayOrder() {
        var before: RecordingFit.Layout?
        var ribbonGone = false
        for a in stride(from: 420, through: 180, by: -1) {
            let l = RecordingFit.layout(a, 358, 1)
            if let b = before {
                let spare = l.total - l.head - l.clock - l.ribbon - l.stats - l.button
                let spareBefore = b.total - b.head - b.clock - b.ribbon - b.stats - b.button
                XCTAssertTrue(l.ribbon <= b.ribbon && l.clockSize <= b.clockSize && l.gap <= b.gap
                              && (spare <= spareBefore || (l.ribbon == 0 && b.ribbon > 0)), "\(a): nothing grows " + describe(l))
                if l.ribbon < b.ribbon && l.ribbon > 0 && l.ribbon < RecordingFit.RIBBON_DP { XCTAssertEqual(l.bottom, 0, "\(a)") }
                if l.clockSize < b.clockSize { XCTAssertEqual(l.ribbon, 0, "\(a): the ribbon went before the time shrank") }
            }
            ribbonGone = ribbonGone || l.ribbon == 0
            before = l
        }
        XCTAssertTrue(ribbonGone && (before?.clockSize ?? 78) < 78)
        func split(_ room: Int) -> [Int] {
            RecordingFit.split(room, clockFull: 76, clockFloor: 39, ribbonFull: 92, ribbonMin: 56, ribbonMax: 132, gap: 10, bottom: 12)
        }
        XCTAssertEqual(split(500)[1], 132)
        XCTAssertEqual(split(500)[3], 500 - 86 - 132)
        XCTAssertEqual(split(120), [76, 0, 0, 44])
        XCTAssertEqual(split(20)[0], 39)
        XCTAssertEqual(split(190), [76, 92, 10, 12])
        XCTAssertEqual(split(160), [76, 74, 10, 0])
    }

    /// RecordingFit.layout's spread, case by case from the Java.
    func testSpreadAsTheJavaLayout() {
        let cases: [(Int, Int, Int, Int, Int)] = [
            (0, 0, 3, 0, 0), (2, 0, 3, 0, 2), (31, 0, 3, 7, 10), (9, 0, 3, 2, 3), (42, 0, 3, 10, 12), (20, 0, 3, 5, 5),
            (0, 58, 4, 0, 0), (46, 0, 3, 11, 13), (54, 0, 3, 13, 15), (12, 92, 4, 0, 12), (90, 132, 4, 15, 30), (68, 132, 4, 11, 24)]
        for (bottom, ribbon, gaps, spread, under) in cases {
            let fit = RecordingFit.spread(bottom: bottom, ribbon: ribbon, gaps: gaps)
            XCTAssertEqual(fit.spread, spread, "\(bottom) \(ribbon) \(gaps)")
            XCTAssertEqual(fit.bottom, under, "\(bottom) \(ribbon) \(gaps)")
        }
    }

    /// RecordingFitTest.pieces.
    func testThePieces() {
        XCTAssertTrue(RecordingFit.startedFits(80, 120, 12, 300))
        XCTAssertFalse(RecordingFit.startedFits(80, 120, 12, 200))
        XCTAssertFalse(RecordingFit.startedFits(80, 0, 12, 300))
        XCTAssertEqual(RecordingFit.rung([90, 60, 40], 100), 0)
        XCTAssertEqual(RecordingFit.rung([90, 60, 40], 70), 1)
        XCTAssertEqual(RecordingFit.rung([90, 60, 40], 10), 2)
        XCTAssertEqual(RecordingFit.rung([90], 0), 0)
        XCTAssertEqual(RecordingFit.clockFit(78, 40, 200, 300), 78)
        XCTAssertLessThan(RecordingFit.clockFit(78, 40, 400, 300), 78)
        XCTAssertEqual(RecordingFit.clockFit(78, 40, 4000, 300), 40)
        XCTAssertEqual(RecordingFit.columns(widthDp: 358), 179)
        XCTAssertTrue(RecordingFit.headDp(1.4) > 28 && RecordingFit.statsDp(1.3) > 44 && RecordingFit.buttonDp(1.4) >= 50)
        XCTAssertEqual(RecordingFit.headLadder(dot: 9, label: 80, gap: 12, full: 100, shorter: 40, width: 300), 0)
        XCTAssertEqual(RecordingFit.headLadder(dot: 9, label: 80, gap: 12, full: 100, shorter: 40, width: 150), 1)
        XCTAssertEqual(RecordingFit.headLadder(dot: 9, label: 80, gap: 12, full: 100, shorter: 40, width: 125), 2)
        XCTAssertEqual(RecordingFit.headLadder(dot: 9, label: 80, gap: 12, full: 100, shorter: 40, width: 70), 3)
        XCTAssertEqual(RecordingFit.headLadder(dot: 9, label: 80, gap: 12, full: 100, shorter: 40, width: 50), 4)
        XCTAssertEqual(RecordingFit.buttonParts(words: 120, room: 200, icon: 20, gap: 10, chevron: 18), 2)
        XCTAssertEqual(RecordingFit.buttonParts(words: 160, room: 200, icon: 20, gap: 10, chevron: 18), 1)
        XCTAssertEqual(RecordingFit.buttonParts(words: 190, room: 200, icon: 20, gap: 10, chevron: 18), 0)
        XCTAssertTrue(RecordingFit.speedNowShown(live: true, capturedWallMs: 10_000, wallNowMs: 15_000, linkGood: true, paused: false))
        XCTAssertFalse(RecordingFit.speedNowShown(live: true, capturedWallMs: 10_000, wallNowMs: 16_001, linkGood: true, paused: false), "older than 6 s")
        XCTAssertFalse(RecordingFit.speedNowShown(live: true, capturedWallMs: 10_000, wallNowMs: 11_000, linkGood: true, paused: true), "paused")
        XCTAssertFalse(RecordingFit.speedNowShown(live: true, capturedWallMs: 10_000, wallNowMs: 11_000, linkGood: false, paused: false), "link")
        XCTAssertEqual(RecordingFit.look(5000, .CONNECTED, off: false, paused: true), .RECORDING_PROBLEM)
        XCTAssertEqual(RecordingFit.look(5000, .CONNECTED, off: false, paused: false), .RECORDING)
    }

    /// RecordingFit.row: equal thirds at full size where the values fit; else smaller together; nil past the floor.
    func testTheReadingsRow() {
        let equal = RecordingFit.row(labels: [30, 50, 40], values: [60, 40, 60], pads: [0, 13, 13], room: 342, top: 20, floor: 12)
        XCTAssertEqual(equal, [20, 114, 114, 114])
        let both = RecordingFit.row(labels: [30, 50, 40], values: [130, 40, 140], pads: [0, 13, 13], room: 342, top: 20, floor: 12)
        XCTAssertNotNil(both)
        if let both {
            XCTAssertLessThan(both[0], 20)
            XCTAssertEqual(both[1] + both[2] + both[3], 342, accuracy: 0.5, "the columns fill the row")
        }
        XCTAssertNil(RecordingFit.row(labels: [30, 50, 40], values: [400, 40, 400], pads: [0, 13, 13], room: 342, top: 20, floor: 12))
    }

    /// RecordingFitTest.trace: a real recording, 6 min riding, a 2 min stop, a gap with no link, then riding again.
    func testTheTraceFromARealRecording() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("recording-fit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let rides = try RideLibrary(directory: dir)
        let wall: Int64 = 1_700_000_000_000, mono: Int64 = 1_000_000
        let id = try rides.start(scooterId: "scooter", label: "Synthetic ride clock", wallMs: wall, monoMs: mono)
        XCTAssertTrue(RecordingFit.trace(try rides.trend(id), startWallMs: wall, nowWallMs: wall, columns: 179).isEmpty)
        func sample(_ base: Int64, _ m: Int64, _ second: Int, _ kmh: Double) throws {
            let at = m + Int64(second) * 1000
            try rides.sample(wallMs: base + Int64(second) * 1000, monoMs: at, readings: [
                ("speed_kmh", RideJournal.Reading(number: kmh, updatedMonoMs: at)),
                ("battery_percent", RideJournal.Reading(number: 80 - Double(second) / 100, updatedMonoMs: at))])
        }
        var t = 0
        while t <= 360 { try sample(wall, mono, t, 20 + 8 * sin(Double(t) / 30)); t += 1 }
        while t <= 480 { try sample(wall, mono, t, 0); t += 1 }
        try rides.markGap(wallMs: wall + Int64(t + 1) * 1000, monoMs: mono + Int64(t + 1) * 1000, reason: "Bluetooth disconnected")
        t += 90
        while t <= 840 { try sample(wall, mono, t, 22); t += 1 }
        let points = try rides.trend(id)
        let trace = RecordingFit.trace(points, startWallMs: wall, nowWallMs: wall + 845_000, columns: 179)
        XCTAssertTrue(trace.count > 100 && trace.count <= 179, "downsampled: \(trace.count)")
        let breaks = (1..<trace.count).filter { trace.breaks[$0] }.count
        XCTAssertEqual(breaks, 1, "the line breaks once, at the gap")
        XCTAssertTrue((0..<trace.count).contains { trace.x[$0] > 0.45 && trace.x[$0] < 0.55 && trace.y[$0] == 0 }, "the stop on the baseline")
        XCTAssertEqual(trace.scaleKmh, 28, accuracy: 0.1, "the scale runs to the ride's fastest")
        XCTAssertTrue(trace.x[trace.count - 1] > 0.98 && trace.y[trace.count - 1] > 0.75, "the line ends at now")
        for i in 1..<trace.count { XCTAssertGreaterThan(trace.x[i], trace.x[i - 1]) }
        _ = try rides.stop(wallMs: wall + 900_000, monoMs: mono + 900_000)
        let slow = try rides.start(scooterId: "scooter", label: "Synthetic walk", wallMs: wall + 1_000_000, monoMs: mono + 1_000_000)
        for s in 0...60 { try sample(wall + 1_000_000, mono + 1_000_000, s, 4) }
        let walk = RecordingFit.trace(try rides.trend(slow), startWallMs: wall + 1_000_000, nowWallMs: wall + 1_060_000, columns: 100)
        XCTAssertTrue(walk.scaleKmh == RecordingFit.MIN_SCALE_KMH && walk.y[walk.count - 1] <= 0.21, "a slow ride keeps the 20 km/h scale")
        _ = try rides.stop(wallMs: wall + 1_070_000, monoMs: mono + 1_070_000)
        XCTAssertTrue(RecordingFit.trace(nil, startWallMs: wall, nowWallMs: wall + 1000, columns: 50).isEmpty)
        XCTAssertTrue(RecordingFit.trace(points, startWallMs: wall, nowWallMs: wall + 1000, columns: 0).isEmpty)
    }

    /// RecordingFitTest.clock: the one recording time, frozen at the stop while held, ticking on the second.
    func testTheOneRecordingTime() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("recording-clock-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let rides = try RideLibrary(directory: dir)
        let wall: Int64 = 1_700_000_000_000
        _ = try rides.start(scooterId: "scooter", label: "Synthetic", wallMs: wall, monoMs: 5000)
        let active = rides.activeSummary
        XCTAssertEqual(RecordingFit.elapsedMs(active, wall + 878_400), 878_400)
        XCTAssertEqual(RecordingFit.elapsedMs(active, wall - 10_000), 0)
        XCTAssertEqual(RecordingFit.elapsedMs(nil, wall), 0)
        XCTAssertEqual(RecordingFit.shownElapsedMs(active, stopWallMs: wall + 878_400, wallNowMs: wall + 878_400 + 30 * 60_000), 878_400)
        XCTAssertEqual(RecordingFit.shownElapsedMs(active, stopWallMs: -1, wallNowMs: wall + 878_400), 878_400)
        XCTAssertEqual(RecordingFit.shownElapsedMs(active, stopWallMs: wall + 900_000, wallNowMs: wall + 878_400), 878_400)
        XCTAssertEqual(RecordingFit.untilNextSecond(878_400), 615)
        XCTAssertEqual(RecordingFit.untilNextSecond(878_000), 1015)
        _ = try rides.stop(wallMs: wall + 2000, monoMs: 7000)
    }

    /// ChargingFit.noPhotoTop: with no charging picture the percentage and the track are centred together in the stage.
    func testTheChargingStageCentresWithoutAPicture() {
        XCTAssertEqual(ChargingFit.noPhotoTop(216, 70, 27), 59)
        XCTAssertEqual(ChargingFit.noPhotoTop(97, 70, 27), 0, "no room to spare: the percentage at the stage's top")
        XCTAssertEqual(ChargingFit.noPhotoTop(50, 70, 27), 0, "never negative")
        for stage in stride(from: 97, through: 400, by: 7) {
            let top = ChargingFit.noPhotoTop(stage, 70, 27)
            XCTAssertLessThanOrEqual(abs((stage - 70 - 27 - top) - top), 1, "\(stage): as much above as below")
        }
    }
}
