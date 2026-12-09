// Scooter warning codes in ride details (RideStore.WarningCode, Android #992), following tests/RideWarningCodesTest.java
// case for case: the same synthesized journals and the same expected codes, starts, durations and "to the end"; then
// the saved index's unknown codes, their one replay and its cache (RideLibrary.withWarningCodes), and the section's text
// (RideHistoryText.warningSection).
import XCTest
@testable import VoltKit

final class RideWarningCodesTests: XCTestCase {
    private static let wall: Int64 = 1_791_806_400_000
    private var made: [URL] = []

    override func tearDown() {
        for url in made { try? FileManager.default.removeItem(at: url) }
        made = []
        super.tearDown()
    }

    // ---- fixtures (RideWarningCodesTest's) -------------------------------------------------------------------

    private func folder(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("volt-warning-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        made.append(url)
        return url
    }
    private func library(_ rides: URL, index: URL? = nil) throws -> RideLibrary {
        try RideLibrary(directory: rides, heldDirectory: rides.deletingLastPathComponent().appendingPathComponent(rides.lastPathComponent + "-held"),
                        summaryDirectory: index)
    }
    private func library(_ name: String) throws -> RideLibrary { try library(try folder(name)) }

    /// One sample with a warning code reading taken at `taken` (code -1: no reading at all).
    private func sample(_ mono: Int64, _ code: Double, _ taken: Int64) -> [(key: String, reading: RideJournal.Reading?)] {
        var values: [(key: String, reading: RideJournal.Reading?)] = [
            ("voltage_v", RideJournal.Reading(number: 50.0, text: "V", unit: "V", sourceCmd: 0x72, updatedMonoMs: mono)),
            ("current_a", RideJournal.Reading(number: 3.0, text: "A", unit: "A", sourceCmd: 0x72, updatedMonoMs: mono)),
            ("speed_kmh", RideJournal.Reading(number: 18, updatedMonoMs: mono)),
            ("odometer_km", RideJournal.Reading(number: Double(mono) / 200000.0, updatedMonoMs: mono)),
            ("battery_percent", RideJournal.Reading(number: 80, updatedMonoMs: mono))]
        if code >= -0.5 || code < -1.5 {
            values.append(("warning_code", RideJournal.Reading(number: code, text: code == 0 ? "None (0)" : "Code \(code)", unit: "",
                                                               sourceCmd: 0x51, updatedMonoMs: taken)))
        }
        return values
    }
    private func put(_ store: RideLibrary, _ wallOffset: Int64, _ mono: Int64, _ code: Double, _ taken: Int64) throws {
        try store.sample(wallMs: Self.wall + wallOffset, monoMs: mono, readings: sample(mono, code, taken))
    }
    /// A ride sampled once a second; codes[i] is the reading taken at that second (-1: the reading is absent).
    @discardableResult
    private func ride(_ store: RideLibrary, _ codes: [Double], wall: Int64 = RideWarningCodesTests.wall, label: String = "Warnings") throws -> RideStore.Summary {
        _ = try store.start(scooterId: "UT5", label: label, wallMs: wall, monoMs: 0)
        for (i, code) in codes.enumerated() {
            let ms = Int64(i) * 1000
            try store.sample(wallMs: wall + ms, monoMs: ms, readings: sample(ms, code, ms))
        }
        let end = Int64(codes.count) * 1000
        return try XCTUnwrap(store.stop(wallMs: wall + end, monoMs: end))
    }
    private func ride(_ codes: [Double]) throws -> RideStore.Summary { try ride(try library("ride"), codes) }
    private func codes(_ s: RideStore.Summary, file: StaticString = #filePath, line: UInt = #line) -> [RideStore.WarningCode] {
        guard let codes = s.warningCodes else { XCTFail("codes unknown", file: file, line: line); return [] }
        return codes
    }
    private func occurrence(_ w: RideStore.WarningCode?, _ code: Int, _ startOffset: Int64, _ duration: Int64, _ toEnd: Bool, _ what: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(w, RideStore.WarningCode(code: code, startWallMs: Self.wall + startOffset, durationMs: duration, toEnd: toEnd), what,
                       file: file, line: line)
    }
    private func repeating(_ code: Double, _ times: Int) -> [Double] { Array(repeating: code, count: times) }

    // ---- cases -------------------------------------------------------------------------------------------------

    func testNoCodeAddsNothing() throws {
        let s = try ride(repeating(0, 30))
        XCTAssertEqual(s.warningCodes, [], "no code: an empty list")
        XCTAssertEqual(s.warningCodesOmitted, 0)
    }

    func testOlderJournalWithoutTheReadingAddsNothing() throws {
        XCTAssertEqual(try ride(repeating(-1, 20)).warningCodes, [], "no warning_code reading: nothing")
    }

    func testOneCodeHasItsStartAndDuration() throws {
        let c = codes(try ride(repeating(0, 10) + repeating(36, 4) + repeating(0, 10)))
        XCTAssertEqual(c.count, 1)
        occurrence(c.first, 36, 10000, 4000, false, "one code")
    }

    func testRepeatsListEachOccurrenceInOrder() throws {
        // The mockup's four codes: 14 for 2 s, 36 for 1 s, 36 again for 4 s, then 22 until the recording stopped.
        let c = codes(try ride(repeating(14, 2) + repeating(0, 5) + repeating(36, 1) + repeating(0, 5) + repeating(36, 4) + repeating(22, 3)))
        XCTAssertEqual(c.count, 4)
        guard c.count == 4 else { return }
        occurrence(c[0], 14, 0, 2000, false, "repeats 1")
        occurrence(c[1], 36, 7000, 1000, false, "repeats 2")
        occurrence(c[2], 36, 13000, 4000, false, "repeats 3 (a code straight into another ends at it)")
        occurrence(c[3], 22, 17000, 2000, true, "repeats 4")
    }

    func testStillShowingAtTheEndSaysSo() throws {
        let c = codes(try ride(repeating(0, 5) + repeating(36, 6)))
        XCTAssertEqual(c.count, 1)
        occurrence(c.first, 36, 5000, 5000, true, "to the end")
        // A single reading at the very end still lists it, to the end.
        occurrence(codes(try ride(repeating(0, 5) + [9])).first, 9, 5000, 0, true, "a last-second code")
    }

    func testFlickerWithinASecondIsOneOccurrence() throws {
        // Readings every half second: 36, 36, 0 (cleared), 36 again 500 ms later, ..., then 0. One occurrence, not two.
        let store = try library("flicker")
        _ = try store.start(scooterId: "UT5", label: "Flicker", wallMs: Self.wall, monoMs: 0)
        for (i, code) in [0.0, 36, 36, 0, 36, 36, 36, 0, 0, 0].enumerated() { try put(store, Int64(i) * 500, Int64(i) * 500, code, Int64(i) * 500) }
        let c = codes(try XCTUnwrap(store.stop(wallMs: Self.wall + 5000, monoMs: 5000)))
        XCTAssertEqual(c.count, 1, "flicker: merged into one row")
        occurrence(c.first, 36, 500, 3000, false, "flicker")
    }

    func testClearLongerThanASecondIsTwoOccurrences() throws {
        // Cleared for exactly one second (reading at +2 s, back at +3 s): not under a second, so two rows.
        let c = codes(try ride(repeating(36, 2) + repeating(0, 1) + repeating(36, 2) + repeating(0, 3)))
        XCTAssertEqual(c.count, 2)
        guard c.count == 2 else { return }
        occurrence(c[0], 36, 0, 2000, false, "two 1")
        occurrence(c[1], 36, 3000, 2000, false, "two 2")
        // Another code in between never merges the two around it.
        let store = try library("between")
        _ = try store.start(scooterId: "UT5", label: "Between", wallMs: Self.wall, monoMs: 0)
        for (i, code) in [36.0, 14, 36, 0, 0].enumerated() { try put(store, Int64(i) * 400, Int64(i) * 400, code, Int64(i) * 400) }
        XCTAssertEqual(codes(try XCTUnwrap(store.stop(wallMs: Self.wall + 2000, monoMs: 2000))).count, 3, "36, 14, 36: three rows")
    }

    func testStartUsesTheReadingsOwnTime() throws {
        // The sample at +10 s carries a reading taken 600 ms earlier: the code started then.
        let store = try library("taken")
        _ = try store.start(scooterId: "UT5", label: "Taken", wallMs: Self.wall, monoMs: 0)
        for i in 0..<10 { try put(store, Int64(i) * 1000, Int64(i) * 1000, 0, Int64(i) * 1000) }
        try put(store, 10000, 10000, 36, 9400)
        try put(store, 11000, 11000, 36, 10900)
        try put(store, 12000, 12000, 0, 11700)
        let c = codes(try XCTUnwrap(store.stop(wallMs: Self.wall + 13000, monoMs: 13000)))
        occurrence(c.first, 36, 9400, 2300, false, "the reading's own time")
    }

    func testRepeatedOrStaleReadingsChangeNothing() throws {
        // One reading of 36 (taken at +5 s) repeated by later samples while still fresh (the last at exactly
        // maxSensorAgeMs old): it stays open until the 0; and a reading older than maxSensorAgeMs when first recorded
        // never starts one.
        let store = try library("stale")
        _ = try store.start(scooterId: "UT5", label: "Stale", wallMs: Self.wall, monoMs: 0)
        for i in 0..<5 { try put(store, Int64(i) * 1000, Int64(i) * 1000, 0, Int64(i) * 1000) }
        for i in 5..<9 { try put(store, Int64(i) * 1000, Int64(i) * 1000, 36, 5000) }
        try put(store, 9000, 9000, 0, 9000)
        try put(store, 20000, 20000, 44, 15000)
        let c = codes(try XCTUnwrap(store.stop(wallMs: Self.wall + 21000, monoMs: 21000)))
        XCTAssertEqual(c.count, 1, "stale: only the fresh code")
        occurrence(c.first, 36, 5000, 4000, false, "a repeated reading")
    }

    /// #992 round 1, F02.
    func testStaleCodeEndsAtItsLastFreshReading() throws {
        // 36 read at +5, +6 and +7 s, then the home reports stop for 30 s while the other readings go on (each sample
        // repeats the reading taken at +7 s). The row ends at +7 s, not at the 0 read at +40 s.
        let store = try library("stale-close")
        _ = try store.start(scooterId: "UT5", label: "Stale close", wallMs: Self.wall, monoMs: 0)
        for i in 0..<5 { try put(store, Int64(i) * 1000, Int64(i) * 1000, 0, Int64(i) * 1000) }
        for i in 5..<8 { try put(store, Int64(i) * 1000, Int64(i) * 1000, 36, Int64(i) * 1000) }
        for i in 8..<40 { try put(store, Int64(i) * 1000, Int64(i) * 1000, 36, 7000) }
        for i in 40..<43 { try put(store, Int64(i) * 1000, Int64(i) * 1000, 0, Int64(i) * 1000) }
        let c = codes(try XCTUnwrap(store.stop(wallMs: Self.wall + 43000, monoMs: 43000)))
        XCTAssertEqual(c.count, 1)
        occurrence(c.first, 36, 5000, 2000, false, "ends at its last fresh reading")

        // Still stale when the recording stops: ended at its last fresh reading, not "to the end"; a replay agrees.
        let endRides = try folder("stale-end")
        let end = try library(endRides)
        let id = try end.start(scooterId: "UT5", label: "Stale end", wallMs: Self.wall, monoMs: 0)
        for i in 0..<3 { try put(end, Int64(i) * 1000, Int64(i) * 1000, 36, Int64(i) * 1000) }
        for i in 3..<20 { try put(end, Int64(i) * 1000, Int64(i) * 1000, 36, 2000) }
        let e = codes(try XCTUnwrap(end.stop(wallMs: Self.wall + 20000, monoMs: 20000)))
        XCTAssertEqual(e.count, 1)
        occurrence(e.first, 36, 0, 2000, false, "stale at the stop")
        XCTAssertEqual(try library(endRides).withWarningCodes(id)?.warningCodes, e, "stale at the stop: a replay agrees")

        // The reading absent from later samples (no warning_code at all) ends it the same way.
        let gone = codes(try ride(repeating(0, 2) + repeating(36, 3) + repeating(-1, 10) + repeating(0, 2)))
        XCTAssertEqual(gone.count, 1)
        occurrence(gone.first, 36, 2000, 2000, false, "reading gone")

        // Fresh reports of the same code after the stale stretch start a new row: Volt didn't see the time between.
        let back = codes(try ride(repeating(0, 2) + repeating(36, 2) + repeating(-1, 6) + repeating(36, 3) + repeating(0, 2)))
        XCTAssertEqual(back.count, 2)
        if back.count == 2 {
            occurrence(back[0], 36, 2000, 1000, false, "before the stale stretch")
            occurrence(back[1], 36, 10000, 3000, false, "after the stale stretch")
        }

        // A live recording whose code has gone stale no longer shows it as showing now.
        let live = try library("stale-live")
        let liveId = try live.start(scooterId: "UT5", label: "Stale live", wallMs: Self.wall, monoMs: 0)
        for i in 0..<3 { try put(live, Int64(i) * 1000, Int64(i) * 1000, 36, Int64(i) * 1000) }
        for i in 3..<10 { try put(live, Int64(i) * 1000, Int64(i) * 1000, 36, 2000) }
        let now = try XCTUnwrap(live.get(liveId))
        XCTAssertTrue(now.active)
        XCTAssertEqual(now.warningCodes, [RideStore.WarningCode(code: 36, startWallMs: Self.wall, durationMs: 2000, toEnd: false)],
                       "recording: a stale code is ended, not showing now")
    }

    func testLinkGapEndsAnOccurrence() throws {
        // 36 shows, the link drops (the Ultra X cut-out), it reconnects showing 36 again, then clears.
        let store = try library("gap")
        _ = try store.start(scooterId: "UT5", label: "Gap", wallMs: Self.wall, monoMs: 0)
        for i in 0..<5 { try put(store, Int64(i) * 1000, Int64(i) * 1000, i < 2 ? 0 : 36, Int64(i) * 1000) }
        try store.markGap(wallMs: Self.wall + 6000, monoMs: 6000, reason: "Bluetooth disconnected")
        for i in 0..<6 { try store.heartbeat(wallMs: Self.wall + 10000 + Int64(i) * 10000, monoMs: 10000 + Int64(i) * 10000) }
        try put(store, 70000, 70000, 36, 70000)
        try put(store, 71000, 71000, 0, 71000)
        let c = codes(try XCTUnwrap(store.stop(wallMs: Self.wall + 72000, monoMs: 72000)))
        XCTAssertEqual(c.count, 2)
        if c.count == 2 {
            occurrence(c[0], 36, 2000, 4000, false, "ends at the gap (last seen +4 s, gap at +6 s)")
            occurrence(c[1], 36, 70000, 1000, false, "after the reconnect")
        }
        // A gap long after its last reading: at most a reading's age (3 s) past it.
        let late = try library("gap-late")
        _ = try late.start(scooterId: "UT5", label: "Late", wallMs: Self.wall, monoMs: 0)
        try put(late, 0, 0, 36, 0)
        try late.markGap(wallMs: Self.wall + 30000, monoMs: 30000, reason: "Bluetooth disconnected")
        let l = codes(try XCTUnwrap(late.stop(wallMs: Self.wall + 60000, monoMs: 60000)))
        occurrence(l.first, 36, 0, RideStore.maxSensorAgeMs, false, "a late gap")
    }

    func testRecoveredRecordingEndsAnOccurrence() throws {
        let rides = try folder("recover")
        let store = try library(rides)
        let id = try store.start(scooterId: "UT5", label: "Interrupted", wallMs: Self.wall, monoMs: 0)
        for i in 0..<6 { try put(store, Int64(i) * 1000, Int64(i) * 1000, i < 2 ? 0 : 36, Int64(i) * 1000) }
        // The process dies; a new library recovers the journal and the ride continues on a new clock.
        let again = try library(rides)
        XCTAssertEqual(again.activeId, id, "recover: the ride continues")
        for i in 0..<3 { try put(again, 20000 + Int64(i) * 1000, 500 + Int64(i) * 1000, 0, 500 + Int64(i) * 1000) }
        let c = codes(try XCTUnwrap(again.stop(wallMs: Self.wall + 23000, monoMs: 3500)))
        XCTAssertEqual(c.count, 1)
        occurrence(c.first, 36, 2000, 3000, false, "recover ends it at its last reading")
        XCTAssertEqual(try again.withWarningCodes(id)?.warningCodes, c, "recover: a replay agrees")
    }

    func testInvalidValuesAreIgnored() throws {
        XCTAssertEqual(try ride(repeating(0, 2) + [300, 2.5, -7] + repeating(0, 2)).warningCodes, [],
                       "out of range or fractional values are not codes")
    }

    func testLongFlappingRideIsCapped() throws {
        // 130 occurrences, each 1 s on and 2 s off: the first 100 are listed, the rest counted.
        let flaps: [Double] = (0..<(130 * 3)).map { $0 % 3 == 0 ? 36 : 0 }
        let s = try ride(flaps)
        XCTAssertEqual(codes(s).count, RideStore.maxWarningCodes)
        XCTAssertEqual(s.warningCodesOmitted, 30)
        XCTAssertTrue(codes(s).allSatisfy { $0.code == 36 && $0.durationMs == 1000 && !$0.toEnd })
        // Still showing at the stop past the cap: counted, not listed.
        let open = try ride(flaps + [36, 36])
        XCTAssertEqual(codes(open).count, RideStore.maxWarningCodes)
        XCTAssertEqual(open.warningCodesOmitted, 31, "the open one past the cap is counted too")
    }

    func testActiveRideShowsTheOpenCode() throws {
        let store = try library("active")
        let id = try store.start(scooterId: "UT5", label: "Live", wallMs: Self.wall, monoMs: 0)
        for i in 0..<4 { try put(store, Int64(i) * 1000, Int64(i) * 1000, i < 1 ? 0 : 36, Int64(i) * 1000) }
        let live = try XCTUnwrap(store.get(id))
        XCTAssertTrue(live.active)
        XCTAssertEqual(live.warningCodes?.count, 1)
        XCTAssertEqual(live.warningCodes?.first?.toEnd, true, "recording: the code showing now is listed")
        XCTAssertEqual(try store.withWarningCodes(id)?.warningCodes, live.warningCodes, "the recording needs no replay")
        XCTAssertEqual(store.replays, 0)
    }

    /// The saved index keeps no codes: unknown, then one replay (cached), then served from memory.
    func testSavedIndexSummaryIsReplayedForCodes() throws {
        let rides = try folder("index-rides"), index = try folder("index")
        let first = try library(rides, index: index)
        let recorded = try ride(first, repeating(0, 3) + repeating(36, 4) + repeating(0, 3))
        let plain = try ride(first, repeating(0, 10), wall: Self.wall + 86_400_000, label: "Plain")
        first.flushIndex()
        // A new process reads summaries from the saved index, which keeps no warning codes: they are unknown, not none.
        let cold = try library(rides, index: index)
        let saved = try XCTUnwrap(cold.get(recorded.id))
        XCTAssertNil(saved.warningCodes, "from the index: unknown")
        XCTAssertEqual(saved.warningCodesOmitted, 0)
        XCTAssertEqual(cold.replays, 0)
        let known = try XCTUnwrap(cold.withWarningCodes(recorded.id))
        XCTAssertEqual(cold.replays, 1, "withWarningCodes replays the journal once")
        XCTAssertEqual(known.warningCodes, recorded.warningCodes, "the replay finds the recorded codes")
        XCTAssertEqual(known.warningCodes?.count, 1)
        XCTAssertEqual(known.distanceKm, recorded.distanceKm)
        XCTAssertEqual(known.elapsedMs, recorded.elapsedMs)
        XCTAssertEqual(try cold.withWarningCodes(recorded.id)?.warningCodes, recorded.warningCodes)
        XCTAssertEqual(cold.replays, 1, "then served from memory")
        XCTAssertNotNil(try cold.get(recorded.id)?.warningCodes, "get() now has them too")
        // The replay kept the preview with it: the Battery temperature line's source needs no replay of its own.
        if case .replay = try cold.temperatureTrendSource(recorded.id) { XCTFail("the codes replay's preview is cached") }
        let none = try cold.withWarningCodes(plain.id)
        XCTAssertEqual(none?.warningCodes, [], "a ride without codes: known and empty after the replay")
        XCTAssertEqual(cold.replays, 2)
        // The steps apart (the app's queues): source, replay, keep.
        let again = try library(rides, index: index)
        guard case .replay(let url, let length, let modified, let fallback) = try again.warningCodesSource(recorded.id) else {
            return XCTFail("from the index: a replay is needed")
        }
        XCTAssertNil(fallback.warningCodes)
        let parsed = try XCTUnwrap(RideLibrary.replayTrend(url, id: recorded.id))
        XCTAssertEqual(again.keepReplayedSummary(recorded.id, length: length, modified: modified, parsed).warningCodes, recorded.warningCodes)
        guard case .ready(let ready) = try again.warningCodesSource(recorded.id) else { return XCTFail("kept: served from memory") }
        XCTAssertEqual(ready?.warningCodes, recorded.warningCodes)
        // A journal that changed between the source and the keep isn't cached.
        let changed = try library(rides, index: index)
        guard case .replay(let url2, let length2, let modified2, _) = try changed.warningCodesSource(plain.id) else { return XCTFail("replay") }
        let parsed2 = try XCTUnwrap(RideLibrary.replayTrend(url2, id: plain.id))
        XCTAssertEqual(changed.keepReplayedSummary(plain.id, length: length2 + 1, modified: modified2, parsed2).warningCodes, [])
        if case .ready = try changed.warningCodesSource(plain.id) { XCTFail("a changed journal's replay isn't kept") }
        XCTAssertEqual(try changed.warningCodesSource("00000000-0000-0000-0000-000000000000").readyNil, true, "no such ride")
    }

    // ---- the section's text --------------------------------------------------------------------------------

    func testSectionText() {
        let clock: (Int64) -> String = { "t" + String(($0 - Self.wall) / 1000) }
        XCTAssertNil(RideHistoryText.warningSection([], omitted: 0, clock: clock), "no codes: no section, no heading")
        let codes = [RideStore.WarningCode(code: 14, startWallMs: Self.wall + 5000, durationMs: 2000, toEnd: false),
                     RideStore.WarningCode(code: 36, startWallMs: Self.wall + 200_000, durationMs: 0, toEnd: false),
                     RideStore.WarningCode(code: 36, startWallMs: Self.wall + 300_000, durationMs: 1499, toEnd: false),
                     RideStore.WarningCode(code: 36, startWallMs: Self.wall + 400_000, durationMs: 1500, toEnd: false),
                     RideStore.WarningCode(code: 7, startWallMs: Self.wall + 500_000, durationMs: 65_000, toEnd: false),
                     RideStore.WarningCode(code: 22, startWallMs: Self.wall + 404_000, durationMs: 9000, toEnd: true)]
        let s = RideHistoryText.warningSection(codes, omitted: 0, clock: clock)
        XCTAssertEqual(s?.title, "Scooter warning codes")
        XCTAssertEqual(s?.rows.map(\.label), ["Code 14", "Code 36", "Code 36", "Code 36", "Code 7", "Code 22"])
        XCTAssertEqual(s?.rows.map(\.value), ["t5 · 2s", "t200 · 1s", "t300 · 1s", "t400 · 2s", "t500 · 1m 05s", "t404 · to the end"],
                       "whole seconds rounded, never 0s; a code still showing says so")
        XCTAssertEqual(s?.rows.map(\.quiet), Array(repeating: false, count: 6))
        XCTAssertNil(s?.more)
        XCTAssertEqual(s?.note, "The number the scooter sent, when it showed and for how long. Volt doesn't know what each number means.")
        XCTAssertEqual(RideHistoryText.warningSection(codes, omitted: 30, clock: clock)?.more, "30 more codes not listed")
        XCTAssertEqual(RideHistoryText.warningSection(codes, omitted: 1, clock: clock)?.more, "1 more code not listed")
    }
}

private extension RideLibrary.WarningCodesSource {
    var readyNil: Bool { if case .ready(nil) = self { return true }; return false }
}
