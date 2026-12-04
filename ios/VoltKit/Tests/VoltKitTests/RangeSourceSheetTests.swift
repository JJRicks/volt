import XCTest
@testable import VoltKit

/// RangeSource's own cases from the Java tests that check it (tests/l10n/RecordingFitTest.java: the choice every
/// glanceable range makes; tests/l10n/RecordingMomentTest.java: the recording moment's range follows it), and
/// MainActivity.RangeSourceSheet's decisions and words (RangeSourceSheet).
final class RangeSourceSheetTests: XCTestCase {
    // MARK: RecordingFitTest's RangeSource checks

    func testRecordingFitTestRangeSource() {
        XCTAssertNil(RangeSource.learnedKm(learned: false, simulating: false, batteryPercent: 50, learnedKm: 11), "the scooter's own range by default")
        XCTAssertEqual(RangeSource.learnedKm(learned: true, simulating: false, batteryPercent: 50, learnedKm: 11), 11, "learned: Volt's figure at this battery reading")
        XCTAssertNil(RangeSource.learnedKm(learned: true, simulating: true, batteryPercent: 50, learnedKm: 11), "never in simulation")
        XCTAssertNil(RangeSource.learnedKm(learned: true, simulating: false, batteryPercent: 50, learnedKm: nil), "no learned figure yet: the scooter's")
        XCTAssertNil(RangeSource.learnedKm(learned: true, simulating: false, batteryPercent: nil, learnedKm: 11), "no battery reading: the scooter's")
        XCTAssertNil(RangeSource.learnedKm(learned: true, simulating: false, batteryPercent: 50, learnedKm: .nan), "an unusable figure: the scooter's")
        XCTAssertNil(RangeSource.learnedKm(learned: true, simulating: false, batteryPercent: 50, learnedKm: .infinity))
        XCTAssertNil(RangeSource.learnedKm(learned: true, simulating: false, batteryPercent: 50, learnedKm: -.infinity), "an infinite figure: the scooter's")
        XCTAssertTrue(RangeSource.learned(profileId: "p1", stored: "learned"))
        XCTAssertFalse(RangeSource.learned(profileId: "p1", stored: "scooter"))
        XCTAssertFalse(RangeSource.learned(profileId: "p1", stored: nil))
        XCTAssertFalse(RangeSource.learned(profileId: "", stored: "learned"))
        XCTAssertFalse(RangeSource.learned(profileId: nil, stored: "learned"), "only a stored learned choice for a scooter")
        XCTAssertEqual(RangeSource.key("p1"), "range_source_p1", "the key per scooter")
    }

    /// RecordingMomentTest: the moment's range cell takes the scooter's own by default, the learned figure with Learned,
    /// and the scooter's again in simulation.
    func testRecordingMomentTestRangeSource() {
        let learnedKm = 23.5
        XCTAssertNil(RangeSource.learnedKm(learned: false, simulating: false, batteryPercent: 73, learnedKm: learnedKm))
        XCTAssertEqual(RangeSource.learnedKm(learned: true, simulating: false, batteryPercent: 73, learnedKm: learnedKm), learnedKm)
        XCTAssertNil(RangeSource.learnedKm(learned: true, simulating: true, batteryPercent: 73, learnedKm: learnedKm))
    }

    // MARK: the sheet

    func testATapOnAnOption() {
        typealias S = RangeSourceSheet
        XCTAssertEqual(S.choose(learned: true, simulating: true, pending: false, status: .READY, followsRidingMode: true, introSeen: true),
                       .exitSimulation)
        XCTAssertEqual(S.choose(learned: true, simulating: false, pending: true, status: nil, followsRidingMode: true, introSeen: true), .checking)
        XCTAssertEqual(S.choose(learned: true, simulating: false, pending: false, status: nil, followsRidingMode: true, introSeen: true), .checking)
        XCTAssertEqual(S.choose(learned: true, simulating: false, pending: false, status: .UNAVAILABLE, followsRidingMode: true, introSeen: true), .retry)
        XCTAssertEqual(S.choose(learned: true, simulating: false, pending: false, status: .INSUFFICIENT, followsRidingMode: true, introSeen: true),
                       .moreRides, "the choice stays the scooter's")
        XCTAssertEqual(S.choose(learned: true, simulating: false, pending: false, status: .READY, followsRidingMode: true, introSeen: false),
                       .apply(learned: true, followMode: false, intro: true), "the first Volt choice explains it once")
        XCTAssertEqual(S.choose(learned: true, simulating: false, pending: false, status: .READY, followsRidingMode: false, introSeen: true),
                       .apply(learned: true, followMode: false, intro: false), "choosing Volt keeps a fixed firmware preference")
        // The scooter's estimate can always be chosen, also in simulation and while checking; it turns following on.
        XCTAssertEqual(S.choose(learned: false, simulating: true, pending: true, status: nil, followsRidingMode: false, introSeen: false),
                       .apply(learned: false, followMode: true, intro: false))
        XCTAssertEqual(S.choose(learned: false, simulating: false, pending: false, status: .UNAVAILABLE, followsRidingMode: true, introSeen: true),
                       .apply(learned: false, followMode: false, intro: false))
    }

    func testOptionsSayWhyVoltsCantBeChosen() {
        let ready = RangeSourceSheet.option(1, learned: true, simulating: false, pending: false, status: .READY)
        XCTAssertEqual(ready, .init(selected: true, unavailable: false, state: "Selected"))
        XCTAssertEqual(RangeSourceSheet.option(0, learned: true, simulating: false, pending: false, status: .READY),
                       .init(selected: false, unavailable: false, state: "Not selected"))
        XCTAssertEqual(RangeSourceSheet.option(1, learned: false, simulating: true, pending: false, status: .UNAVAILABLE).state,
                       "Not selected, unavailable in simulation")
        XCTAssertEqual(RangeSourceSheet.option(1, learned: false, simulating: false, pending: true, status: nil).state, "Not selected, checking saved rides")
        XCTAssertEqual(RangeSourceSheet.option(1, learned: false, simulating: false, pending: false, status: .INSUFFICIENT).state, "Not selected, more rides needed")
        XCTAssertEqual(RangeSourceSheet.option(1, learned: true, simulating: false, pending: false, status: .UNAVAILABLE).state, "Selected, tap to retry")
        XCTAssertTrue(RangeSourceSheet.option(1, learned: false, simulating: false, pending: false, status: nil).unavailable)
        XCTAssertFalse(RangeSourceSheet.option(0, learned: false, simulating: true, pending: true, status: nil).unavailable, "the scooter's never is")
    }

    func testStatusLine() {
        func line(_ learned: Bool, _ sim: Bool, _ pending: Bool, _ s: LearnedRangeEstimate.Status?) -> String {
            RangeSourceSheet.status(learned: learned, simulating: sim, pending: pending, status: s) { "About 13 mi at 100%" }
        }
        XCTAssertEqual(line(false, true, false, nil), "Exit simulation to use saved rides.")
        XCTAssertEqual(line(true, false, true, nil), "Checking saved rides…")
        XCTAssertEqual(line(true, false, false, nil), "")
        XCTAssertEqual(line(false, false, false, .UNAVAILABLE), "Couldn't read saved rides. Tap Volt's estimate to retry.")
        XCTAssertEqual(line(true, false, false, .INSUFFICIENT), "Using scooter's estimate for now.")
        XCTAssertEqual(line(false, false, false, .INSUFFICIENT), "")
        XCTAssertEqual(line(true, false, false, .READY), "About 13 mi at 100%")
        XCTAssertEqual(line(false, false, false, .READY), "", "the summary only with Volt's chosen")
    }

    /// learnedSummary and wholeDistance: whole numbers in the rider's units, a span where they differ.
    func testSummaryWords() {
        XCTAssertEqual(RangeSourceSheet.wholeDistance(20.9, 20.9, units: "km"), "21 km")
        XCTAssertEqual(RangeSourceSheet.wholeDistance(20.9, 20.9, units: "mi"), "13 mi")
        XCTAssertEqual(RangeSourceSheet.wholeDistance(16, 25, units: "mi"), "10–16 mi")
        XCTAssertEqual(RangeSourceSheet.wholeDistance(20.9, 20.9, units: "dual"), "13 mi / 21 km")
        XCTAssertEqual(RangeSourceSheet.javaRound(2.5), 3)
        XCTAssertEqual(RangeSourceSheet.javaRound(-2.5), -2, "Math.round: halves up")
        let ready = try! XCTUnwrap(Self.readyEstimate())
        XCTAssertEqual(ready.status, .READY)
        let km = try! XCTUnwrap(ready.remainingKm(50))
        let words = RangeSourceSheet.summary(ready, batteryPercent: 50, units: "km")
        let expected = ready.likelyLowKm(50) != nil
            ? "About \(RangeSourceSheet.javaRound(km)) km at 50% · likely " + RangeSourceSheet.wholeDistance(ready.likelyLowKm(50)!, ready.likelyHighKm(50)!, units: "km")
            : "About \(RangeSourceSheet.javaRound(km)) km at 50%"
        XCTAssertEqual(words, expected)
        XCTAssertEqual(RangeSourceSheet.summary(ready, batteryPercent: nil, units: "km"), "", "no battery reading: no summary")
    }

    /// A learned estimate from three recorded rides (each 2 km and 10 battery points): the DISTANCE model's 20 km.
    static func readyEstimate(profile: String = "p1") -> LearnedRangeEstimate.Result? {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("range-source-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        guard let library = try? RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("held")) else { return nil }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for i in 0..<3 {
            let wall = now - Int64(3 - i) * 86_400_000
            _ = try? library.start(scooterId: profile, label: "Ride \(i)", wallMs: wall, monoMs: 0)
            for s in 0...600 {
                let ms = Int64(s) * 1000
                _ = try? library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                    ("speed_kmh", RideJournal.Reading(number: 12, text: "12", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("odometer_km", RideJournal.Reading(number: 100 + Double(i) * 2 + Double(s) / 300, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("battery_percent", RideJournal.Reading(number: 80 - Double(s / 60), text: "", unit: "", sourceCmd: 0x90, updatedMonoMs: ms))])
            }
            _ = try? library.stop(wallMs: wall + 600_000, monoMs: 600_000)
        }
        return try? RideLibrary.learnedRange(directory: root.appendingPathComponent("rides"), excluding: nil, profile: profile, now: now)
    }
}
