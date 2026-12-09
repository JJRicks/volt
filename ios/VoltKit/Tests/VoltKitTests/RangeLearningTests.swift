// Android's tests/RangeLearningTest.java, ported case for case: why the "?" shows, the shortfall it explains against
// LearnedRangeEstimate's thresholds (each one from real synthesized journals), the promise kept, the decision table, aged
// rides counted by the ride folder, the rings and the tap's gate, riding mode never standing in the scooter's range, the
// session's hooks, and the seen flag's registration. Plus the sheet's lines (RidingScreen.learningLines).
import Foundation
import XCTest
@testable import VoltKit

final class RangeLearningTests: XCTestCase {
    private static let NOW: Int64 = 1_800_000_000_000, DAY: Int64 = 86_400_000
    private var directories: [URL] = []

    override func tearDown() {
        for dir in directories { try? FileManager.default.removeItem(at: dir) }
        directories = []
        super.tearDown()
    }

    /// The "?" shows only on Range at this pace without the live energy model; no power readings get their own reason.
    func testWhy() {
        let none = RangeLearning.Progress(readable: true, rides: 0, batteryPoints: 0, km: 0, olderRides: 0)
        XCTAssertEqual(RangeLearning.why(RidingLayout.RANGE_SCOOTER, paceModel: false, progress: none, powerSeen: true, readingsSeen: true), .NONE, "the scooter's range has no ?")
        XCTAssertEqual(RangeLearning.why(RidingLayout.RANGE_VOLT, paceModel: false, progress: none, powerSeen: true, readingsSeen: true), .NONE, "Volt's range chosen has no ?")
        XCTAssertEqual(RangeLearning.why(RidingLayout.BATTERY, paceModel: false, progress: none, powerSeen: true, readingsSeen: true), .NONE, "other readings have no ?")
        XCTAssertEqual(RangeLearning.why(RidingLayout.RANGE_AT_PACE, paceModel: true, progress: none, powerSeen: true, readingsSeen: true), .NONE,
                       "the live energy model (or its answer still to come): no ?")
        XCTAssertEqual(RangeLearning.why(RidingLayout.RANGE_AT_PACE, paceModel: false, progress: none, powerSeen: true, readingsSeen: true), .LEARNING,
                       "power readings, no model yet: learning")
        XCTAssertEqual(RangeLearning.why(RidingLayout.RANGE_AT_PACE, paceModel: false, progress: nil, powerSeen: true, readingsSeen: true), .LEARNING,
                       "no counts but power: learning")
        XCTAssertEqual(RangeLearning.why(RidingLayout.RANGE_AT_PACE, paceModel: false, progress: none, powerSeen: false, readingsSeen: false), .LEARNING,
                       "before any reading: learning, not a guess at no power")
        XCTAssertEqual(RangeLearning.why(RidingLayout.RANGE_AT_PACE, paceModel: false, progress: none, powerSeen: false, readingsSeen: true), .NO_POWER,
                       "battery readings but never power: no power")
        let recorded = RangeLearning.Progress(readable: true, rides: 1, batteryPoints: 9, km: 1.2, olderRides: 0)
        XCTAssertEqual(RangeLearning.why(RidingLayout.RANGE_AT_PACE, paceModel: false, progress: recorded, powerSeen: false, readingsSeen: true), .LEARNING,
                       "a recorded ride had power: learning, even before this ride's first power reading")
    }

    /// Each threshold short, from journals the real estimator reads: rides, battery, distance, age, and none readable.
    func testShortfalls() throws {
        let NOW = Self.NOW, DAY = Self.DAY
        let one = gap("A", [try energy("A", 10, 60, 1.25, 600, NOW)])
        XCTAssertTrue(one.line == .RIDES_AND_BATTERY && one.rides == 2 && one.batteryPoints == 13 && one.km == 0 && !one.olderRides,
                      "one ride: 2 more rides, 13% more battery (11 to count + 1 uncounted per ride): \(one)")
        var small: [LearnedRangeEstimate.Evidence] = []
        for i in 0..<3 { small.append(try energy("B", 5, 60, 1.5, 600, NOW - Int64(i) * DAY)) }
        let battery = gap("B", small)
        XCTAssertTrue(battery.line == .BATTERY && battery.rides == 0 && battery.batteryPoints == 9, "three short rides: battery only, 9%: \(battery)")
        let rides = gap("C", [try energy("C", 20, 60, 2.5, 600, NOW), try energy("C", 20, 30, 2.5, 600, NOW - DAY)])
        XCTAssertTrue(rides.line == .RIDES && rides.rides == 1 && rides.batteryPoints == 0, "two long rides: one more ride: \(rides)")
        var slow: [LearnedRangeEstimate.Evidence] = []
        for i in 0..<3 { slow.append(try energy("D", 10, 60 - Double(i) * 10, 0.8, 600, NOW - Int64(i) * DAY)) }
        let distance = gap("D", slow)
        XCTAssertTrue(distance.line == .DISTANCE && distance.rides == 0 && distance.batteryPoints == 0 && abs(distance.km - 0.6) < 1e-6,
                      "slow short rides: distance only: \(distance)")
        XCTAssertTrue(RangeLearning.tenthsUp(distance.km, "km") == 0.6 && RangeLearning.tenthsUp(distance.km, "mi") == 0.4,
                      "the distance left rounds up to a tenth in the rider's unit")
        XCTAssertEqual(RangeLearning.tenthsUp(0.001, "km"), 0.1, "a sliver left never reads 0.0")
        var aged: [LearnedRangeEstimate.Evidence] = []
        for i in 0..<3 { aged.append(try energy("E", 20, 60, 2.5, 600, NOW - Int64(91 + i) * DAY)) }
        aged.append(try energy("E", 10, 60, 1.25, 600, NOW))
        let agedResult = LearnedRangeEstimate.calculate(profile: "E", evidence: aged, now: NOW)
        XCTAssertTrue(agedResult.olderRides == 3 && agedResult.status != .READY, "rides past 90 days are counted apart: \(agedResult.olderRides)")
        let age = RangeLearning.gap(RangeLearning.Progress.of(agedResult))
        XCTAssertTrue(age.line == .RIDES_AND_BATTERY && age.rides == 2 && age.olderRides, "aged-out rides: the countdown and the 90-day line: \(age)")
        var ready: [LearnedRangeEstimate.Evidence] = []
        for i in 0..<3 { ready.append(try energy("F", 20, 60, 2.5, 600, NOW - Int64(i) * DAY)) }
        let readyResult = LearnedRangeEstimate.calculate(profile: "F", evidence: ready, now: NOW)
        XCTAssertTrue(readyResult.model == .ENERGY && LiveRangeEstimator.Prior.of(readyResult)!.energy, "the fixture's three rides make the energy model")
        XCTAssertEqual(RangeLearning.gap(RangeLearning.Progress.of(readyResult)).line, .NONE, "nothing short once ready")
        let unreadable = RangeLearning.gap(RangeLearning.Progress.of(LearnedRangeEstimate.unavailable(profile: "G", reason: "Some recorded rides could not be read", now: NOW)))
        XCTAssertTrue(unreadable.line == .NONE && !unreadable.olderRides, "an unavailable result promises no countdown")
        XCTAssertEqual(RangeLearning.gap(nil).line, .NONE, "no result: no countdown")
        var unpowered: [LearnedRangeEstimate.Evidence] = []
        for i in 0..<3 { unpowered.append(try distanceOnly("H", 20, 3, NOW - Int64(i) * DAY)) }
        let distanceModel = LearnedRangeEstimate.calculate(profile: "H", evidence: unpowered, now: NOW)
        let noPower = RangeLearning.Progress.of(distanceModel)!
        XCTAssertTrue(distanceModel.status == .READY && distanceModel.model == .DISTANCE && !LiveRangeEstimator.Prior.of(distanceModel)!.energy,
                      "no power: the distance model, as today")
        XCTAssertTrue(!noPower.powerEvidence
                      && RangeLearning.why(RidingLayout.RANGE_AT_PACE, paceModel: false, progress: noPower, powerSeen: false, readingsSeen: true) == .NO_POWER,
                      "no power readings: the ? says why, with no countdown")
    }

    /// The owner-visible case (council round 1, F04): one 10% ride, and the sheet's promise kept.
    func testPromise() throws {
        let NOW = Self.NOW, DAY = Self.DAY
        let first = try energy("P", 10, 60, 1.25, 600, NOW - 2 * DAY)
        let after1 = gap("P", [first])
        XCTAssertTrue(after1.line == .RIDES_AND_BATTERY && after1.rides == 2 && after1.batteryPoints == 13, "one 10% ride: 2 rides, 13%: \(after1)")
        let kept = LearnedRangeEstimate.calculate(profile: "P", evidence: [first, try energy("P", 7, 50, 1, 600, NOW - DAY), try energy("P", 6, 40, 1, 600, NOW)], now: NOW)
        XCTAssertTrue(kept.model == .ENERGY && kept.gaugePoints == 20 && LiveRangeEstimator.Prior.of(kept)!.energy,
                      "7% + 6% (the 13% promised): the energy model is ready: \(kept.gaugePoints)")
        XCTAssertEqual(RangeLearning.gap(RangeLearning.Progress.of(kept)).line, .NONE, "the promise kept: nothing short")
        let six = try energy("P", 6, 50, 1, 600, NOW - DAY)
        let five = try energy("P", 5, 40, 1, 600, NOW)
        let fell = LearnedRangeEstimate.calculate(profile: "P", evidence: [first, six, five], now: NOW)
        XCTAssertTrue(fell.gaugePoints == 18 && !LiveRangeEstimator.Prior.of(fell)!.energy, "6% + 5%: 18 counted, still learning: \(fell.gaugePoints)")
        XCTAssertLessThan(6 + 5, after1.batteryPoints, "6% + 5% used less than the sheet asked for")
        let after3 = RangeLearning.gap(RangeLearning.Progress.of(fell))
        XCTAssertTrue(after3.line == .BATTERY && after3.rides == 0 && after3.batteryPoints == 3, "then: battery alone, 3% (2 to count + 1): \(after3)")
        let last = LearnedRangeEstimate.calculate(profile: "P", evidence: [first, six, five, try energy("P", 3, 30, 0.5, 600, NOW - 3_600_000)], now: NOW)
        XCTAssertTrue(last.gaugePoints == 20 && LiveRangeEstimator.Prior.of(last)!.energy, "the 3% asked for: ready: \(last.gaugePoints)")
    }

    /// The PR's decision table, row by row: which line shows, with which figures.
    func testDecisions() {
        row(1, 9, 1.25, .RIDES_AND_BATTERY, 2, 13, 0)
        row(0, 0, 0, .RIDES_AND_BATTERY, 3, 23, 0)
        row(2, 19, 4, .RIDES_AND_BATTERY, 1, 2, 0)
        row(2, 25, 5, .RIDES, 1, 0, 0)
        row(3, 12, 4.5, .BATTERY, 0, 9, 0)
        row(4, 19, 6, .BATTERY, 0, 2, 0)
        row(3, 30, 2.4, .DISTANCE, 0, 0, 0.6)
        row(3, 20, 3, .NONE, 0, 0, 0)
    }

    private func row(_ rides: Int, _ points: Int, _ km: Double, _ line: RangeLearning.Line, _ moreRides: Int, _ battery: Int, _ moreKm: Double,
                     file: StaticString = #filePath, lineNo: UInt = #line) {
        let g = RangeLearning.gap(RangeLearning.Progress(readable: true, rides: rides, batteryPoints: points, km: km, olderRides: 0))
        XCTAssertTrue(g.line == line && g.rides == moreRides && g.batteryPoints == battery && abs(g.km - moreKm) < 1e-9,
                      "\(rides) rides, \(points) points, \(km) km: \(g)", file: file, line: lineNo)
    }

    /// Round 1, F01: the ride folder skips journals past the 90 days unread, and now counts this scooter's (never
    /// another scooter's); the estimate still uses only the recent ride.
    func testStored() throws {
        let NOW = Self.NOW, DAY = Self.DAY
        let dir = temp()
        let library = try RideLibrary(directory: dir, heldDirectory: temp(), nowWallMs: NOW)
        for i in 0..<3 { _ = try record(library, "S", 20, 60, 2.5, 600, NOW - Int64(91 + i) * DAY) }
        _ = try record(library, "other", 20, 60, 2.5, 600, NOW - 95 * DAY)
        _ = try record(library, "S", 10, 60, 1.25, 600, NOW)
        let r = try RideLibrary.learnedRange(directory: dir, excluding: nil, profile: "S", now: NOW)
        XCTAssertEqual(r.olderRides, 3, "this scooter's 3 aged-out journals are counted, not the other scooter's")
        XCTAssertTrue(r.energyRides == 1 && r.gaugePoints == 9 && r.status != .READY, "the estimate uses the recent ride only")
        let g = RangeLearning.gap(RangeLearning.Progress.of(r))
        XCTAssertTrue(g.olderRides && g.line == .RIDES_AND_BATTERY && g.rides == 2 && g.batteryPoints == 13, "the 90-day line shows with the countdown: \(g)")
        XCTAssertEqual(try library.learnedRange(profile: "S", now: NOW).olderRides, 3, "the library's own reading counts them too")
        let fresh = temp()
        let recent = try RideLibrary(directory: fresh, heldDirectory: temp(), nowWallMs: NOW)
        _ = try record(recent, "S", 10, 60, 1.25, 600, NOW)
        XCTAssertEqual(try RideLibrary.learnedRange(directory: fresh, excluding: nil, profile: "S", now: NOW).olderRides, 0, "no aged rides: no 90-day line")
    }

    /// Rings until the first tap, only while stopped and with animations on; the tap opens only while stopped.
    func testRings() {
        let learning = RangeLearning.Why.LEARNING
        XCTAssertTrue(RangeLearning.rings(learning, seen: false, stopped: true, motion: true, onScreen: true), "first time, stopped, motion on, on screen: rings")
        XCTAssertFalse(RangeLearning.rings(learning, seen: true, stopped: true, motion: true, onScreen: true), "after the first tap: still")
        XCTAssertFalse(RangeLearning.rings(learning, seen: false, stopped: false, motion: true, onScreen: true), "moving: no rings")
        XCTAssertFalse(RangeLearning.rings(learning, seen: false, stopped: true, motion: false, onScreen: true), "Reduce motion: no rings")
        XCTAssertTrue(RangeLearning.rings(.NO_POWER, seen: false, stopped: true, motion: true, onScreen: true), "the no-power ? rings too until opened")
        XCTAssertFalse(RangeLearning.rings(.NONE, seen: false, stopped: true, motion: true, onScreen: true), "no ?: no rings")
        XCTAssertFalse(RangeLearning.rings(learning, seen: false, stopped: true, motion: true, onScreen: false), "off screen: no rings")
        XCTAssertTrue(RangeLearning.rings(learning, seen: false, stopped: true, motion: true, onScreen: true), "back on screen, not yet tapped: rings again")
        XCTAssertFalse(RangeLearning.rings(learning, seen: true, stopped: true, motion: true, onScreen: true), "back on screen after the first tap: still")
        XCTAssertTrue(RangeLearning.opens(learning, stopped: true, kmh: nil) && !RangeLearning.opens(learning, stopped: false, kmh: nil),
                      "the tap opens the sheet only while stopped")
        XCTAssertTrue(RangeLearning.opens(learning, stopped: true, kmh: 0), "later taps open it as well")
        XCTAssertFalse(RangeLearning.opens(.NONE, stopped: true, kmh: 0), "no ?: a tap does nothing")
        let close = RidingFrames.MENU_CLOSE_KMH
        XCTAssertFalse(RangeLearning.opens(learning, stopped: true, kmh: close), "at the close speed, inside the 2 s hold: no sheet")
        XCTAssertFalse(RangeLearning.opens(learning, stopped: true, kmh: close + 10), "well past it, inside the 2 s hold: no sheet")
        XCTAssertTrue(RangeLearning.opens(learning, stopped: true, kmh: close - 0.01), "just under the close speed while the controls show: opens")
        XCTAssertTrue(RangeLearning.opens(learning, stopped: true, kmh: nil), "disconnected (no live speed) while stopped: opens, as the tune menu's rule")
        XCTAssertTrue(RangeLearning.closes(kmh: close) && !RangeLearning.closes(kmh: close - 0.01) && !RangeLearning.closes(kmh: nil),
                      "riding off closes the sheet at the tune menu's close speed; no live speed keeps it")
    }

    /// Range at this pace keeps its name over a dash, never the scooter's figure; the scooter's own choice is unchanged.
    func testSpot() {
        let r = RidingFocus.shown(RidingLayout.RANGE_AT_PACE, nil, scooterKm: 38.4, scooterStale: false, learnedKm: nil, batteryPercent: 70, batteryStale: false, units: "km")
        XCTAssertTrue(r.kind == .NONE && r.value == nil, "no model: a dash, not the scooter's 38 km: \(r.kind)")
        XCTAssertEqual(RidingFocus.namedAs(RidingLayout.RANGE_AT_PACE, r.kind), RidingLayout.RANGE_AT_PACE, "it keeps the Range at this pace name")
        let scooter = RidingFocus.shown(RidingLayout.RANGE_SCOOTER, nil, scooterKm: 38.4, scooterStale: false, learnedKm: nil, batteryPercent: 70, batteryStale: false, units: "km")
        XCTAssertTrue(scooter.kind == .SCOOTER && scooter.value == 38, "the scooter's range stays its own choice")
    }

    /// The session keeps the learned counts with its prior, under the same rule, and notes power and battery readings.
    func testSession() {
        let insufficient = LearnedRangeEstimate.unavailable(profile: "p1", reason: "x", now: Self.NOW)
        let session = RidingSession(profileId: "p1", scale: RidingValues.PowerScale(), nowMs: 0)
        XCTAssertTrue(session.paceModel && session.learning == nil, "before the answer: the live model is assumed, no counts")
        learned(session, insufficient) { "p1" }
        XCTAssertTrue(!session.paceModel && session.learning != nil && !session.learning!.readable, "the answer lands: counts and no live model")
        let other = RidingSession(profileId: "p1", scale: RidingValues.PowerScale(), nowMs: 0)
        learned(other, insufficient) { "p2" }
        XCTAssertTrue(other.learning == nil && other.paceModel, "another scooter active: nothing lands")
        let closed = RidingSession(profileId: "p1", scale: RidingValues.PowerScale(), nowMs: 0)
        closed.close()
        learned(closed, insufficient) { "p1" }
        XCTAssertNil(closed.learning, "a closed riding mode drops a late answer")

        XCTAssertTrue(!session.powerSeen && !session.batterySeen, "nothing seen before a reading")
        for t in stride(from: Int64(1000), through: 5000, by: 1000) {
            session.feed([metric("battery_percent", 70, 0x90, t), metric("speed_kmh", 12, 0x92, t)], nowMs: t, charging: false, units: "km", tenths: true)
        }
        XCTAssertTrue(session.batterySeen && !session.powerSeen, "battery without power readings")
        for t in stride(from: Int64(6000), through: 8000, by: 1000) {
            session.feed([metric("battery_percent", 70, 0x90, t), metric(RidingValues.POWER_KEY, 300, 0x72, t)], nowMs: t, charging: false, units: "km", tenths: true)
        }
        XCTAssertTrue(session.powerSeen, "a power reading is noted")
    }

    /// The reading as riding mode shows it: a learning session's Range at this pace is the dash with its "?", the
    /// scooter's range picked by itself has none.
    func testShownCarriesTheCue() {
        let session = RidingSession(profileId: "p1", scale: RidingValues.PowerScale(), nowMs: 0)
        learned(session, LearnedRangeEstimate.unavailable(profile: "p1", reason: "x", now: Self.NOW)) { "p1" }
        session.feed([metric("battery_percent", 70, 0x90, 1000), metric(RidingValues.SCOOTER_RANGE_KEY, 38.4, 0x90, 1000)],
                     nowMs: 1000, charging: false, units: "km", tenths: true)
        let context = RidingShownContext(nowMs: 1000, units: "km", tenthsOn: true, simulating: false, temperatureUnit: nil, driveMode: nil, clock: "")
        let pace = RidingShownFormat.shown(RidingLayout.RANGE_AT_PACE, session: session, context)
        XCTAssertEqual(pace.learning, .NO_POWER, "battery readings, never power, no recorded power: the no-power ?")
        XCTAssertTrue(pace.missing, "a dash, never the scooter's 38 km")
        XCTAssertEqual(pace.rungs.first, TextCatalog.string("riding_label_range_at_pace"))
        let scooter = RidingShownFormat.shown(RidingLayout.RANGE_SCOOTER, session: session, context)
        XCTAssertEqual(scooter.learning, .NONE)
        XCTAssertEqual(scooter.main, "38")
    }

    /// The sheet's lines (RidingScreen.learningLines): why, the countdown in the rider's units, the 90-day line.
    func testSheetLines() {
        let body = TextCatalog.string("riding_range_learning_body")
        XCTAssertEqual(RangeLearning.lines(.NO_POWER, nil, units: "km"), [TextCatalog.string("riding_range_learning_no_power")])
        func p(_ rides: Int, _ points: Int, _ km: Double, older: Int = 0) -> RangeLearning.Progress {
            RangeLearning.Progress(readable: true, rides: rides, batteryPoints: points, km: km, olderRides: older)
        }
        XCTAssertEqual(RangeLearning.lines(.LEARNING, p(1, 9, 1.25), units: "km"), [body, "Record 2 more rides, using about 13% more battery."])
        XCTAssertEqual(RangeLearning.lines(.LEARNING, p(2, 19, 4), units: "km"), [body, "Record 1 more ride, using about 2% more battery."])
        XCTAssertEqual(RangeLearning.lines(.LEARNING, p(2, 25, 5), units: "km"), [body, "Record 1 more ride."])
        XCTAssertEqual(RangeLearning.lines(.LEARNING, p(1, 25, 5), units: "km"), [body, "Record 2 more rides."])
        XCTAssertEqual(RangeLearning.lines(.LEARNING, p(3, 12, 4.5), units: "km"), [body, "Record rides using about 9% more battery."])
        XCTAssertEqual(RangeLearning.lines(.LEARNING, p(3, 30, 2.4), units: "km"), [body, "Record rides covering about 0.6 km more."])
        XCTAssertEqual(RangeLearning.lines(.LEARNING, p(3, 30, 2.4), units: "mi"), [body, "Record rides covering about 0.4 mi more."])
        XCTAssertEqual(RangeLearning.lines(.LEARNING, p(1, 9, 1.25, older: 3), units: "km"),
                       [body, "Record 2 more rides, using about 13% more battery.", "Only rides from the last 90 days count."])
        XCTAssertEqual(RangeLearning.lines(.LEARNING, nil, units: "km"), [body], "no readable result: no countdown")
    }

    /// The seen flag is an app preference: it travels in a backup, so a restored phone doesn't ring again.
    func testSeenFlagIsBackedUp() {
        XCTAssertEqual(RangeLearning.SEEN_KEY, "riding_range_learning_seen")
        let rule = PrefsRegistry.rule("app_settings", RangeLearning.SEEN_KEY)
        XCTAssertEqual(rule?.category, .preferences, "registered with App preferences")
        XCTAssertEqual(rule?.type, .boolean)
        XCTAssertTrue(PrefsRegistry.rules.contains { $0.key == RangeLearning.SEEN_KEY }, "in the list that equals Java's BackupRegistry")
    }

    // MARK: fixtures

    private func learned(_ session: RidingSession, _ result: LearnedRangeEstimate.Result, _ active: @escaping () -> String?) {
        session.requestPrior({ answer in
            session.noteLearned(result, activeProfile: active)
            answer(LiveRangeEstimator.Prior.of(result))
        }, activeProfile: active)
    }

    private func metric(_ key: String, _ value: Double, _ cmd: Int, _ ms: Int64) -> Metric {
        Metric(group: "Ride", key: key, label: key, value: String(value), numericValue: value, sourceCmd: cmd, updatedMs: ms)
    }

    private func gap(_ profile: String, _ evidence: [LearnedRangeEstimate.Evidence]) -> RangeLearning.Gap {
        RangeLearning.gap(RangeLearning.Progress.of(LearnedRangeEstimate.calculate(profile: profile, evidence: evidence, now: Self.NOW)))
    }

    private func temp() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("volt-range-learning-\(UUID().uuidString)", isDirectory: true)
        directories.append(dir)
        return dir
    }

    private func reading(_ number: Double, _ ms: Int64, text: String? = nil, unit: String? = nil, cmd: Int = -1) -> RideJournal.Reading {
        RideJournal.Reading(number: number, text: text, unit: unit, sourceCmd: cmd, updatedMonoMs: ms)
    }

    /// A ride with power (LearnedRangeEstimateTest's energy fixture): from soc0 + drop down to soc0 over 600 s.
    private func energy(_ profile: String, _ drop: Double, _ soc0: Double, _ km: Double, _ watts: Double, _ end: Int64) throws -> LearnedRangeEstimate.Evidence {
        let library = try RideLibrary(directory: temp(), heldDirectory: temp(), nowWallMs: Self.NOW)
        let id = try record(library, profile, drop, soc0, km, watts, end)
        return LearnedRangeEstimate.inspect(try library.get(id), try RideLibrary.fullTrend(library.fullTrendSource(id), id: id))
    }

    /// Records the energy fixture's ride into a library (several rides can share one), and returns its id.
    @discardableResult
    private func record(_ library: RideLibrary, _ profile: String, _ drop: Double, _ soc0: Double, _ km: Double, _ watts: Double, _ end: Int64) throws -> String {
        let seconds = 600
        let start = end - Int64(seconds) * 1000
        try library.setCurrentDirection(.POSITIVE_IS_DRAW)
        let id = try library.start(scooterId: profile, label: "Synthetic", wallMs: start, monoMs: 0)
        for sec in 0...seconds {
            let mono = Int64(sec) * 1000
            let fraction = Double(sec) / Double(seconds)
            let soc: Double = (soc0 + drop - drop * fraction).rounded(.up)
            try library.sample(wallMs: start + mono, monoMs: mono, readings: [
                ("battery_percent", reading(soc, mono)),
                ("odometer_km", reading(100 + km * fraction, mono)),
                ("speed_kmh", reading(km * 3600 / Double(seconds), mono)),
                ("charging_state", reading(0, mono)),
                ("voltage_v", reading(50.0, mono, text: "50V", unit: "V", cmd: 0x72)),
                ("current_a", reading(watts / 50, mono, text: "current", unit: "A", cmd: 0x72))])
        }
        _ = try library.stop(wallMs: end, monoMs: Int64(seconds) * 1000)
        return id
    }

    /// A ride with no power readings (LearnedRangeEstimateTest's plain fixture): 80% down by drop over 1000 s.
    private func distanceOnly(_ profile: String, _ drop: Double, _ km: Double, _ end: Int64) throws -> LearnedRangeEstimate.Evidence {
        let library = try RideLibrary(directory: temp(), heldDirectory: temp(), nowWallMs: Self.NOW)
        let seconds = 1000
        let start = end - Int64(seconds) * 1000
        let id = try library.start(scooterId: profile, label: "Synthetic", wallMs: start, monoMs: 0)
        for sec in 0...seconds {
            let mono = Int64(sec) * 1000
            let fraction = Double(sec) / Double(seconds)
            try library.sample(wallMs: start + mono, monoMs: mono, readings: [
                ("battery_percent", reading(80 - drop * fraction, mono)),
                ("odometer_km", reading(100 + km * fraction, mono)),
                ("speed_kmh", reading(km * 3600 / Double(seconds), mono)),
                ("temperature_c", reading(20, mono)),
                ("charging_state", reading(0, mono))])
        }
        _ = try library.stop(wallMs: end, monoMs: Int64(seconds) * 1000)
        return LearnedRangeEstimate.inspect(try library.get(id), try RideLibrary.fullTrend(library.fullTrendSource(id), id: id))
    }
}
