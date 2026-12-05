// A ride journal's START reads with any number in its wall time, as Android's RideStore.acceptedStartRecord: a start no
// phone could have written (Int64.min, past year 9999) still makes a ride, shown with its start unknown, so a restore
// never refuses or skips it (#846 r1). The replay reads such a start as 0, the unset clock (#867 r1): nothing that
// subtracts it overflows (the learned range's checks), it never wins recovery, and it lists last. Synthetic times only.
import XCTest
@testable import VoltKit

final class RideStartWallTests: XCTestCase {
    private func start(wall: String) -> [String] {
        ["1", "START", "", wall, "0", "", "scooter", "", "", "", "", "", "", "", ""]
    }

    func testAnyReadableStartIsTaken() {
        for wall in ["1767225600000", "0", "-1", String(Int64.min), String(Int64.max), String(DisplayTime.maxWallMs + 1)] {
            XCTAssertTrue(RideJournal.acceptedStart(start(wall: wall)), wall)
        }
        XCTAssertFalse(RideJournal.acceptedStart(start(wall: "x")), "unreadable, as Android")
        XCTAssertFalse(DisplayTime.shows(Int64.min), "shown as unknown")
    }

    /// A journal whose START wall time is Int64.min still replays into a ride (a restore keeps it), and nothing in the
    /// replay overflows.
    func testAJournalWithADamagedStartStillReplays() throws {
        let start = RideJournal.csvRow(["1", "START", "", String(Int64.min), "0", "", "scooter", "", "", "", "", "", "", "", ""])
        let stop = RideJournal.csvRow(["1", "STOP", "", String(Int64.min + 60_000), "60000", "", "", "", "", "", "", "", "", "", ""])
        let ride = try XCTUnwrap(try RideJournal.replay(start + stop, id: "damaged"), "the ride reads")
        XCTAssertEqual(ride.startWall, 0, "read as unset (#867 r1)")
        XCTAssertEqual(RideJournal.start(start + stop)?.wallMs, Int64.min, "the restore's identity keeps the raw number")
    }

    private static let real: Int64 = 1_767_225_600_000 // Jan 1 2026, 00:00 UTC

    private func journal(startWall: Int64, stopWall: Int64?, direction: String = "POSITIVE_IS_DRAW") -> String {
        let header = RideJournal.csvRow(RideArchive.journalHeader.components(separatedBy: ",").map { $0 })
        var text = header + RideJournal.csvRow(["1", "START", "", String(startWall), "0", "", "scooter", "", "", "", "", "", "", direction, ""])
        if let stopWall { text += RideJournal.csvRow(["1", "STOP", "", String(stopWall), "120000", "", "", "", "", "", "", "", "", "", ""]) }
        return text
    }

    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ride-start-wall-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testAnImpossibleStartReplaysAsUnset() throws {
        for raw in [Int64.min, Int64.max, -1, DisplayTime.maxWallMs + 1] {
            let text = journal(startWall: raw, stopWall: Self.real)
            XCTAssertEqual(try RideJournal.replay(text, id: "r")?.startWall, 0, "\(raw)")
            XCTAssertEqual(RideJournal.start(text)?.wallMs, raw, "identity stays raw: \(raw)")
        }
        XCTAssertEqual(try RideJournal.replay(journal(startWall: Self.real, stopWall: Self.real + 120_000), id: "r")?.startWall, Self.real)
        XCTAssertEqual(RideJournal.replayStartWall(DisplayTime.maxWallMs), DisplayTime.maxWallMs)
    }

    /// LearnedRangeEstimate's clock check (Inspector's rejection and rideWh share it) with an Int64.min or Int64.max START
    /// and ends anywhere: no trap, and the ride is refused as Android refuses it.
    func testLearnedRangeChecksNeverOverflow() throws {
        let dir = try folder()
        for start in [Int64.min, Int64.max] {
            for stop in [Self.real, Int64.max, Int64.min, 0] {
                let url = dir.appendingPathComponent("\(UUID().uuidString.lowercased()).csv")
                try journal(startWall: start, stopWall: stop).write(to: url, atomically: true, encoding: .utf8)
                let inspector = LearnedRangeEstimate.Inspector()
                let ride = try XCTUnwrap(try RideJournal.replay(file: url, id: "r", inspector: inspector))
                let summary = RideStore.Summary(ride)
                XCTAssertEqual(summary.startWallMs, 0)
                XCTAssertTrue(LearnedRangeEstimate.wallsDisagree(summary), "\(start) → \(stop)")
                XCTAssertEqual(inspector.finish(summary).rejection, "Recording has gaps or clock changes", "\(start) → \(stop)")
            }
        }
    }

    /// Java's arithmetic in the clock check: the subtractions wrap, and an abs of Long.MIN_VALUE is never over 5000.
    func testTheClockCheckWrapsAsJava() throws {
        let text = journal(startWall: Self.real, stopWall: Self.real + 120_000)
        let summary = RideStore.Summary(try XCTUnwrap(try RideJournal.replay(text, id: "r")))
        XCTAssertFalse(LearnedRangeEstimate.wallsDisagree(summary), "end − start matches the elapsed time")
        let late = RideStore.Summary(try XCTUnwrap(try RideJournal.replay(journal(startWall: Self.real, stopWall: Self.real + 200_000), id: "r")))
        XCTAssertTrue(LearnedRangeEstimate.wallsDisagree(late))
    }

    /// The Live Activity's ride clock (OngoingNotice: a start over 0 only): an impossible start read as unset has none, so
    /// its range (VoltLiveViews.clockRange) is never built from it.
    func testAnImpossibleStartGivesTheLiveActivityNoClock() throws {
        for raw in [Int64.min, Int64.max] {
            let ride = try XCTUnwrap(try RideJournal.replay(journal(startWall: raw, stopWall: nil), id: "r"))
            var f = OngoingNotice.Facts()
            f.recording = true; f.linked = true; f.rideStartWallMs = ride.startWall
            XCTAssertNil(OngoingNotice.content(f).clockStartWallMs, "\(raw)")
        }
    }

    /// Recovery picks the newest interrupted ride by its start: an impossible start (read as unset) never beats the real
    /// one, whichever order the files list in; and the listing puts it last.
    func testAnImpossibleStartNeverWinsRecoveryAndListsLast() throws {
        for damagedFirst in [true, false] {
            let dir = try folder()
            let realId = damagedFirst ? "ffffffff-0000-4000-8000-000000000001" : "00000000-0000-4000-8000-000000000001"
            let damagedId = damagedFirst ? "00000000-0000-4000-8000-000000000002" : "ffffffff-0000-4000-8000-000000000002"
            try journal(startWall: Self.real, stopWall: nil).write(to: dir.appendingPathComponent(realId + ".csv"), atomically: true, encoding: .utf8)
            try journal(startWall: Int64.max, stopWall: nil).write(to: dir.appendingPathComponent(damagedId + ".csv"), atomically: true, encoding: .utf8)
            let library = try RideLibrary(directory: dir, heldDirectory: dir.appendingPathComponent("held"), nowWallMs: Self.real)
            XCTAssertEqual(library.activeId, realId, "damagedFirst \(damagedFirst)")
        }
        let dir = try folder()
        let ids = ["00000000-0000-4000-8000-00000000000a", "00000000-0000-4000-8000-00000000000b", "00000000-0000-4000-8000-00000000000c"]
        try journal(startWall: Int64.max, stopWall: Self.real).write(to: dir.appendingPathComponent(ids[0] + ".csv"), atomically: true, encoding: .utf8)
        try journal(startWall: Self.real, stopWall: Self.real + 120_000).write(to: dir.appendingPathComponent(ids[1] + ".csv"), atomically: true, encoding: .utf8)
        try journal(startWall: Int64.min, stopWall: Self.real).write(to: dir.appendingPathComponent(ids[2] + ".csv"), atomically: true, encoding: .utf8)
        let library = try RideLibrary(directory: dir, heldDirectory: dir.appendingPathComponent("held"), nowWallMs: Self.real)
        XCTAssertEqual(try library.list().map(\.id), [ids[1], ids[0], ids[2]], "real first; the unset starts last, by id")
    }

    // MARK: #867 r2

    /// An unset start gives the riding pill no clock of its own: the recorded time alone.
    func testTheRecordingPillUsesTheRecordedTimeForAnUnsetStart() {
        XCTAssertEqual(RecordingPill.elapsedMs(recordedElapsedMs: 90_000, startWallMs: 0, wallNowMs: Self.real), 90_000)
        XCTAssertEqual(RecordingPill.elapsedMs(recordedElapsedMs: 5_000, startWallMs: Int64.max, wallNowMs: Self.real), 5_000)
        XCTAssertEqual(RecordingPill.elapsedMs(recordedElapsedMs: 5_000, startWallMs: Self.real - 60_000, wallNowMs: Self.real), 60_000)
    }

    /// A reboot's wall-time coverage after an unset START is measured from the first row that has a wall time, never 1970.
    func testAnUnsetStartGivesNoPreviousWallTime() throws {
        let start = RideJournal.csvRow(["1", "START", "", String(Int64.max), "100000", "", "scooter", "", "", "", "", "", "", "", ""])
        let reboot = RideJournal.csvRow(["1", "HEARTBEAT", "", String(Self.real), "50", "", "", "", "", "", "", "", "", "", ""])
        let next = RideJournal.csvRow(["1", "HEARTBEAT", "", String(Self.real + 30_000), "30050", "", "", "", "", "", "", "", "", "", ""])
        let ride = try XCTUnwrap(try RideJournal.replay(start + reboot + next, id: "r"))
        XCTAssertEqual(ride.startWall, 0)
        XCTAssertEqual(RideStore.Summary(ride).elapsedMs, 30_000, "the reboot adds nothing measured from 1970; the next row adds its 30 s")
        XCTAssertEqual(ride.clockDiscontinuities, 1)
        // A real START still measures a reboot by wall time, as Android.
        let realStart = RideJournal.csvRow(["1", "START", "", String(Self.real - 60_000), "100000", "", "scooter", "", "", "", "", "", "", "", ""])
        let real = try XCTUnwrap(try RideJournal.replay(realStart + reboot, id: "r"))
        XCTAssertEqual(RideStore.Summary(real).elapsedMs, 60_000)
    }

    /// A ride held for Undo at a stop dated earlier (a stale recovery) is stamped with the time given, not the stop's.
    func testAStaleStopsHoldIsStampedNow() throws {
        let dir = try folder()
        let library = try RideLibrary(directory: dir, heldDirectory: dir.appendingPathComponent("held"), nowWallMs: Self.real)
        let id = try library.start(scooterId: "scooter", label: "Short", wallMs: Self.real, monoMs: 0)
        _ = try library.stop(wallMs: 0, monoMs: 1_000, discardShort: true, heldAtWallMs: Self.real + 3_600_000)
        XCTAssertTrue(library.lastStopDiscarded, "too short: held for Undo")
        let stamp = try XCTUnwrap(library.hold.heldAt(id))
        XCTAssertEqual(stamp / 1000, (Self.real + 3_600_000) / 1000, "stamped with the recovery's time, not 1970")
    }

    /// DisplayUnits.featureValueText is the shown language's, as Android's (feature.valueText): Proximity's On and Off and
    /// any other non-speed label translate; a speed keeps featureValue's words.
    func testFeatureValueTextTranslates() throws {
        let near = try XCTUnwrap(ScooterCommands.feature("proximity_key"))
        for language in ["en", "de", "fr"] {
            for v in [0, 1] {
                XCTAssertEqual(TextCatalog.withLanguage(language) { DisplayUnits.featureValueText(near, v, units: "km") },
                               TextCatalog.withLanguage(language) { OptionText.shown(near.valueLabel(v)) }, "\(language) \(v)")
            }
        }
        XCTAssertEqual(DisplayUnits.featureValueText(near, 1, units: "km"), near.valueLabel(1), "English: the catalogue's label")
        let german = TextCatalog.withLanguage("de") { DisplayUnits.featureValueText(near, 1, units: "km") }
        if let message = OptionText.message(near.valueLabel(1)) {
            XCTAssertEqual(german, TextCatalog.withLanguage("de") { message.render() })
        }
        let speed = try XCTUnwrap(ScooterCommands.feature("speed_limit"))
        XCTAssertEqual(DisplayUnits.featureValueText(speed, 25, units: "km"), DisplayUnits.featureValue(speed, 25, units: "km"))
        XCTAssertEqual(TextCatalog.withLanguage("de") { DisplayUnits.featureValueText(speed, 0, units: "km") },
                       TextCatalog.withLanguage("de") { OptionText.shown("Off") }, "a speed cap's Off translates too")
    }

    // MARK: #895 r1

    /// An unset START, then a reboot: the elapsed time misses an interval of unknown length, so the ride is never judged
    /// too short (held for Undo or deleted); it is kept. Without the reboot, or with a real START, the rule is as before.
    func testAnUnknownIntervalIsNeverTooShort() throws {
        func ride(_ startWall: Int64, reboot: Bool) throws -> RideStore.Accumulator {
            var text = RideJournal.csvRow(["1", "START", "", String(startWall), "100000", "", "scooter", "", "", "", "", "", "", "", ""])
            if reboot { text += RideJournal.csvRow(["1", "HEARTBEAT", "", String(Self.real), "50", "", "", "", "", "", "", "", "", "", ""]) }
            let stopMono = reboot ? "5050" : "105000"
            text += RideJournal.csvRow(["1", "STOP", "", String(Self.real + 5_000), stopMono, "", "", "", "", "", "", "", "", "", ""])
            return try XCTUnwrap(try RideJournal.replay(text, id: "r"))
        }
        let unknown = try ride(Int64.max, reboot: true)
        XCTAssertTrue(unknown.unknownInterval)
        XCTAssertFalse(RideStore.tooShort(unknown, phoneKm: nil), "an unknown interval: kept")
        let short = try ride(Int64.max, reboot: false)
        XCTAssertFalse(short.unknownInterval)
        XCTAssertTrue(RideStore.tooShort(short, phoneKm: nil), "5 s with nothing unknown: too short, as before")
        let real = try ride(Self.real - 3_000, reboot: true)
        XCTAssertFalse(real.unknownInterval, "a real START measures the reboot by wall time")
        XCTAssertTrue(RideStore.tooShort(real, phoneKm: nil))
    }
}
