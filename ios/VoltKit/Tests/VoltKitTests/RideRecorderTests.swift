// RideRecorder: ScooterService's ride paths driven by a simulated Session's readings and a manual clock. The journal it
// writes is RideLibrary's (held to Java's bytes in RideRecorderParityTests); these check which rows each path writes.
import Foundation
import XCTest
@testable import VoltKit

final class RideRecorderTests: XCTestCase {
    private var folders: [URL] = []
    override func tearDown() { for f in folders { try? FileManager.default.removeItem(at: f) } }

    private func setUp(hold: Bool = true) throws -> (RideRecorder, URL) {
        let root = try RecorderParity.temporaryFolder()
        folders.append(root)
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), makeId: RecorderParity.ids())
        if hold { library.hold = RideHold(root: root.appendingPathComponent("held")) }
        return (RideRecorder(library: library), root)
    }
    private func session() -> (Session, ManualScheduler) {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, advertisedPid: "2538", link: scooter, scheduler: clock)
        scooter.session = session
        session.linkReady()
        clock.advance(6_000)
        return (session, clock)
    }
    private func up(_ mono: Int64, speedRaw: Int = 150, switchedOff: Bool = false) -> RideAutoStopPolicy.Link {
        .up(profile: "scooter-1", serial: "N2538000US0000001", transport: 1, frameMono: mono, motionMono: mono, speedRaw: speedRaw, driving: speedRaw > 0 ? 1 : 0,
            switchedOff: switchedOff, pushMono: mono)
    }
    private func rows(_ recorder: RideRecorder, _ id: String) throws -> [[String]] {
        try RideJournal.records(String(decoding: Data(contentsOf: recorder.library.journal(id)), as: UTF8.self))
    }
    private static let wall0: Int64 = 1_764_633_600_000

    func testEveryReadingOfASessionIsOneCommittedSample() throws {
        let (recorder, _) = try setUp()
        let (session, clock) = session()
        let id = try recorder.start(scooterId: "scooter-1", label: "Synthetic", wallMs: Self.wall0, monoMs: clock.nowMs, timeZone: "America/Boise",
                                    byHand: true, liveCharging: false)
        var refreshes = 0
        for tick in 1...3 {
            clock.advance(1_000)
            if try recorder.record(wallMs: Self.wall0 + Int64(tick) * 1000, monoMs: clock.nowMs, link: up(clock.nowMs),
                                   metrics: session.telemetry.metrics) { refreshes += 1 }
        }
        XCTAssertEqual(refreshes, 1)
        let r = try rows(recorder, id)
        XCTAssertEqual(r[1][1], "START")
        XCTAssertEqual(r[1][13], "POSITIVE_IS_DRAW")
        XCTAssertEqual(r[1][14], "time_zone=America/Boise")
        let sensors = r.filter { $0[1] == "SENSOR" && $0[5] == "1" }
        XCTAssertEqual(sensors.map { $0[6] }, session.telemetry.metrics.map(\.key))
        let voltage = try XCTUnwrap(sensors.first { $0[6] == "voltage_v" })
        XCTAssertEqual(voltage[8], "52.345 V")
        XCTAssertEqual(voltage[7], RideJournal.javaDouble(session.telemetry.number("voltage_v")!))
        XCTAssertEqual(r.filter { $0[1] == "COMMIT" }.count, 3)
        XCTAssertEqual(recorder.library.activeSummary?.sampleCount, 3)
        // Started by hand while not charging: the standing is NO, which needs no CHARGE row.
        XCTAssertFalse(r.contains { $0[1] == "CHARGE" })
    }

    func testALossWritesOneGapThenHeartbeatsAndASwitchOffKeepsCoverage() throws {
        let (recorder, _) = try setUp()
        let id = try recorder.start(scooterId: "scooter-1", label: "Gaps", wallMs: Self.wall0, monoMs: 10_000, byHand: true, liveCharging: nil)
        let r0 = try rows(recorder, id)
        XCTAssertEqual(r0.last?[1], "CHARGE")
        XCTAssertEqual(r0.last?[14], "UNDECIDED")
        let speed = Metric(group: "Ride", key: "speed_kmh", label: "Speed", value: "15.0 km/h", numericValue: 15, sourceCmd: 0x76, updatedMs: 0)
        func metrics(_ mono: Int64) -> [Metric] {
            [Metric(group: speed.group, key: speed.key, label: speed.label, value: speed.value, numericValue: speed.numericValue,
                    sourceCmd: speed.sourceCmd, updatedMs: mono)]
        }
        var mono: Int64 = 10_000, wall = Self.wall0
        func tick(_ link: RideAutoStopPolicy.Link) throws { mono += 1000; wall += 1000; try recorder.record(wallMs: wall, monoMs: mono, link: link, metrics: metrics(mono)) }
        for _ in 0..<5 { try tick(up(mono + 1000)) }
        for _ in 0..<3 { try tick(.down(.RECOVERABLE)) }
        for _ in 0..<5 { try tick(up(mono + 1000)) }
        for _ in 0..<3 { try tick(up(mono + 1000, switchedOff: true)) }
        let events = try rows(recorder, id).map { $0[1] }.filter { $0 == "GAP" || $0 == "HEARTBEAT" }
        XCTAssertEqual(events, ["GAP", "HEARTBEAT", "HEARTBEAT", "HEARTBEAT", "GAP", "HEARTBEAT", "HEARTBEAT", "HEARTBEAT"])
        let gaps = try rows(recorder, id).filter { $0[1] == "GAP" }.map { $0[14] }
        XCTAssertEqual(gaps, [RideRecorder.disconnectedGap, RideRecorder.switchedOffGap])
        XCTAssertEqual(recorder.library.activeSummary?.gapCount, 2)
    }

    func testAShortRideIsHeldForUndoAndComesBack() throws {
        let (recorder, root) = try setUp()
        let id = try recorder.start(scooterId: "scooter-1", label: "Short", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: false)
        let outcome = try XCTUnwrap(recorder.stop(wallMs: Self.wall0 + 5_000, monoMs: 6_000))
        XCTAssertTrue(outcome.discarded)
        XCTAssertEqual(recorder.currentUndoOffer(monoMs: 6_000 + RideRecorder.undoNoticeMs), id)
        XCTAssertNil(recorder.currentUndoOffer(monoMs: 6_001 + RideRecorder.undoNoticeMs))
        XCTAssertEqual(recorder.currentUndoOffer(monoMs: 6_001 + RideRecorder.undoNoticeMs, onScreen: true), id)
        XCTAssertEqual(try recorder.library.list().count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("held/\(id)/\(id).csv").path))
        XCTAssertTrue(recorder.undo(id))
        XCTAssertNil(recorder.undoOffer)
        XCTAssertEqual(try recorder.library.list().map(\.id), [id])
        XCTAssertFalse(recorder.undo(id))
    }

    func testWithoutAHoldAShortRideIsDeleted() throws {
        let (recorder, _) = try setUp(hold: false)
        let id = try recorder.start(scooterId: "scooter-1", label: "Short", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: false)
        XCTAssertTrue(try XCTUnwrap(recorder.stop(wallMs: Self.wall0 + 5_000, monoMs: 6_000)).discarded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try recorder.library.journal(id).path))
        XCTAssertFalse(recorder.undo(id))
    }

    func testAChargeEndsAnAutomaticRide() throws {
        let (recorder, _) = try setUp(hold: false)
        recorder.discardsShort = false
        let id = try recorder.start(scooterId: "scooter-1", label: "Auto", wallMs: Self.wall0, monoMs: 1_000, byHand: false, liveCharging: nil)
        // A reading from before the start never ends it; one after it does, once.
        XCTAssertNil(try recorder.observeCharge(profile: "scooter-1", live: true, readingMono: 900, movingFast: false, nowMs: 1_500, wallMs: Self.wall0 + 500))
        XCTAssertNil(try recorder.observeCharge(profile: "scooter-1", live: true, readingMono: 2_000, movingFast: true, nowMs: 2_000, wallMs: Self.wall0 + 1_000))
        let outcome = try XCTUnwrap(recorder.observeCharge(profile: "scooter-1", live: true, readingMono: 3_000, movingFast: false, nowMs: 3_000,
                                                           wallMs: Self.wall0 + 2_000))
        XCTAssertEqual(outcome.rideId, id)
        XCTAssertEqual(outcome.reason, RideStore.stopCharging)
        XCTAssertTrue(outcome.endedByItself)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(try rows(recorder, id).last?[14], RideStore.stopCharging)
    }

    func testARideStartedByHandWhileChargingIsExempt() throws {
        let (recorder, _) = try setUp(hold: false)
        let id = try recorder.start(scooterId: "scooter-1", label: "Hand", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: true)
        XCTAssertNil(try recorder.observeCharge(profile: "scooter-1", live: true, readingMono: 3_000, movingFast: false, nowMs: 3_000, wallMs: Self.wall0 + 2_000))
        XCTAssertTrue(recorder.isRecording)
        XCTAssertEqual(try rows(recorder, id).filter { $0[1] == "CHARGE" }.map { $0[14] }, ["YES"])
    }

    func testAParkedScooterThatGoesAwayEndsTheRide() throws {
        let (recorder, _) = try setUp(hold: false)
        recorder.discardsShort = false
        let id = try recorder.start(scooterId: "scooter-1", label: "Parked", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: false)
        var mono: Int64 = 1_000
        var outcome: RideRecorder.StopOutcome?
        // Riding, then two stationary pushes 3 s apart, then the link goes.
        for step in 0..<60 {
            mono += 1_000
            let link: RideAutoStopPolicy.Link = step < 30 ? up(mono, speedRaw: step < 25 ? 150 : 0) : .down(.RECOVERABLE)
            recorder.observeAutoStop(monoMs: mono, link: link, profile: "scooter-1", serial: "N2538000US0000001")
            if let done = try recorder.autoStopDue(nowMs: mono, wallMs: Self.wall0 + mono, link: link) { outcome = done; break }
        }
        let stop = try XCTUnwrap(outcome)
        XCTAssertEqual(stop.rideId, id)
        XCTAssertEqual(stop.reason, RideStore.stopAutoParked)
        // The link went at 32 s; the parked rule ends the ride its grace later.
        XCTAssertTrue((32_000 + RideAutoStopPolicy.disconnectGraceMs...33_000 + RideAutoStopPolicy.disconnectGraceMs).contains(mono), "\(mono)")
        XCTAssertEqual(try recorder.library.get(id)?.stopReasonName, "automatic_parked_disconnect")
    }

    func testTheRidersSettingOrAnotherScooterCancelsTheAutomaticEnd() throws {
        let (recorder, _) = try setUp(hold: false)
        _ = try recorder.start(scooterId: "scooter-1", label: "Off", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: false)
        // No serial: no policy at all.
        recorder.observeAutoStop(monoMs: 1_000, link: .down(.RECOVERABLE), profile: "scooter-1", serial: nil)
        XCTAssertNil(recorder.autoStop)
        var mono: Int64 = 1_000
        for step in 0..<60 {
            mono += 1_000
            let link: RideAutoStopPolicy.Link = step < 30 ? up(mono, speedRaw: step < 25 ? 150 : 0) : .down(.RECOVERABLE)
            recorder.observeAutoStop(monoMs: mono, link: link, profile: "scooter-1", serial: "N2538000US0000001", enabled: false)
            XCTAssertNil(try recorder.autoStopDue(nowMs: mono, wallMs: Self.wall0 + mono, link: link))
        }
        XCTAssertTrue(recorder.isRecording)
    }

    func testTheServiceEndingLeavesAJournalTheNextStartRecovers() throws {
        let (recorder, root) = try setUp(hold: false)
        let id = try recorder.start(scooterId: "scooter-1", label: "Restart", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: false)
        recorder.serviceEnded(wallMs: Self.wall0 + 2_000, monoMs: 3_000)
        let reopened = try RideLibrary(directory: root.appendingPathComponent("rides"))
        XCTAssertEqual(reopened.activeId, id)
        let events = try RideJournal.records(String(decoding: Data(contentsOf: reopened.journal(id)), as: UTF8.self)).suffix(2)
        XCTAssertEqual(events.map { $0[1] }, ["GAP", "RECOVER"])
        XCTAssertEqual(events.first?[14], RideRecorder.serviceEndedGap)
        XCTAssertEqual(events.last?[14], "Recorder process restarted")
        XCTAssertTrue(reopened.activeSummary!.recovered)
    }

    func testAutoRecordStartsOnMotionAndAHandStopHoldsIt() throws {
        let (recorder, _) = try setUp(hold: false)
        recorder.discardsShort = false
        final class Transport {}
        let transport = Transport()
        func look(_ mono: Int64, speed: Int, up: Bool = true, generation: Int = 1, enabled: Bool = true, charging: Bool? = false) -> RideRecorder.AutoStartLook {
            RideRecorder.AutoStartLook(linkUp: up, generation: generation, transport: transport, speedRaw: speed, speedSampleMs: mono,
                                       profile: "scooter-1", liveCharging: charging, enabled: enabled, canStart: up)
        }
        // Switch off, or standing still: nothing starts.
        XCTAssertNil(recorder.observeAutoStart(look(1_000, speed: 150, enabled: false), monoMs: 1_000, wallMs: Self.wall0, label: { "x" }))
        XCTAssertNil(recorder.observeAutoStart(look(2_000, speed: 0), monoMs: 2_000, wallMs: Self.wall0, label: { "x" }))
        let id = try XCTUnwrap(recorder.observeAutoStart(look(3_000, speed: 150), monoMs: 3_000, wallMs: Self.wall0, label: { "Auto ride" }))
        XCTAssertEqual(try recorder.library.get(id)?.label, "Auto ride")
        // An automatic start's standing is NO: no CHARGE row.
        XCTAssertFalse(try rows(recorder, id).contains { $0[1] == "CHARGE" })
        _ = try recorder.stop(wallMs: Self.wall0 + 60_000, monoMs: 63_000)
        XCTAssertTrue(recorder.autoStart.recordHeld)
        XCTAssertNil(recorder.observeAutoStart(look(64_000, speed: 150), monoMs: 64_000, wallMs: Self.wall0 + 61_000, label: { "x" }))
        // The link lost for real for two minutes ends the session; back on a scooter that is on, the hold is gone.
        XCTAssertNil(recorder.observeAutoStart(look(65_000, speed: 0, up: false), monoMs: 65_000, wallMs: Self.wall0, label: { "x" }))
        XCTAssertNil(recorder.observeAutoStart(look(186_000, speed: 0, up: false), monoMs: 186_000, wallMs: Self.wall0, label: { "x" }))
        XCTAssertNotNil(recorder.observeAutoStart(look(187_000, speed: 150, generation: 2), monoMs: 187_000, wallMs: Self.wall0 + 190_000, label: { "Again" }))
        // An automatic end sets no hold.
        _ = try recorder.stop(reason: RideStore.stopAutoNoMotion, wallMs: Self.wall0 + 900_000, monoMs: 900_000)
        XCTAssertFalse(recorder.autoStart.recordHeld)
    }

    func testAutoRecordWaitsWhileTheScooterCharges() throws {
        let (recorder, _) = try setUp(hold: false)
        let look = RideRecorder.AutoStartLook(linkUp: true, generation: 1, transport: nil, speedRaw: 30, speedSampleMs: 5_000,
                                              profile: "scooter-1", liveCharging: true, enabled: true, canStart: true)
        XCTAssertNil(recorder.observeAutoStart(look, monoMs: 5_000, wallMs: Self.wall0, label: { "x" }))
        XCTAssertFalse(recorder.isRecording)
    }

    func testRideNamesFollowAndroidsParts() {
        let utc = TimeZone(identifier: "UTC")!, us = Locale(identifier: "en_US")
        let twelve = RideNames.defaultName(wallMs: 1_764_669_600_000, zone: utc, locale: us, use24Hour: false, mode: "SPORT")
        XCTAssertTrue(twelve.hasPrefix("Dec 2, 2025 - 10:00"), twelve)
        XCTAssertTrue(twelve.hasSuffix("AM - SPORT"), twelve)
        XCTAssertEqual(RideNames.defaultName(wallMs: 1_764_669_600_000, zone: utc, locale: us, use24Hour: true, mode: nil), "Dec 2, 2025 - 10:00")
        XCTAssertTrue(RideNames.is24Hour(timeFormat: "24h", phone24Hour: false))
        XCTAssertFalse(RideNames.is24Hour(timeFormat: "12h", phone24Hour: true))
        XCTAssertTrue(RideNames.is24Hour(timeFormat: "system", phone24Hour: true))
        func mode(_ code: Double?, _ updated: Int64) -> Metric {
            Metric(group: "Ride", key: "driving_mode", label: "Mode", value: nil, numericValue: code, sourceCmd: 0x75, updatedMs: updated)
        }
        XCTAssertEqual(RideNames.modeLabel(mode(3, 10_000), driveModeProduct: 2538, nowMs: 17_000), "SPORT")
        XCTAssertEqual(RideNames.modeLabel(mode(3, 10_000), driveModeProduct: 2538, nowMs: 17_001), "")
        XCTAssertEqual(RideNames.modeLabel(mode(7, 10_000), driveModeProduct: 2538, nowMs: 11_000), "Mode 7 (raw)")
        XCTAssertEqual(RideNames.modeLabel(mode(nil, 10_000), driveModeProduct: 2538, nowMs: 11_000), "")
        XCTAssertEqual(RideNames.modeLabel(mode(3, 12_000), driveModeProduct: 2538, nowMs: 11_000), "")
    }

    /// The #690 review's follow-up: a recovery or a later gap clears the switch-off mark, so a Bluetooth loss after a
    /// switch-off breaks coverage as any loss does.
    func testANewGapClearsTheSwitchOffMark() {
        let a = RideStore.Accumulator(id: "a", scooterId: "s", label: "", wallMs: 0, monoMs: 0, direction: .POSITIVE_IS_DRAW)
        a.apply(.sample(wallMs: 1_000, monoMs: 1_000, values: ["speed_kmh": RideStore.Sample(number: 10, updatedMonoMs: 1_000)]))
        a.apply(.gap(wallMs: 2_000, monoMs: 2_000, switchedOff: true))
        XCTAssertFalse(a.linkGap())
        a.apply(.gap(wallMs: 3_000, monoMs: 3_000))
        XCTAssertTrue(a.linkGap())
        a.apply(.gap(wallMs: 4_000, monoMs: 4_000, switchedOff: true))
        a.apply(.recover)
        XCTAssertTrue(a.linkGap())
    }

    func testLibraryRefusesWhatJavaRefuses() throws {
        let (recorder, _) = try setUp(hold: false)
        let library = recorder.library
        let id = try library.start(scooterId: "s", label: "x", wallMs: 1, monoMs: 1)
        XCTAssertThrowsError(try library.start(scooterId: "s", label: "y", wallMs: 2, monoMs: 2))
        XCTAssertThrowsError(try library.delete(id))
        XCTAssertThrowsError(try library.get("not-a-ride-id"))
        XCTAssertThrowsError(try library.rename(id: id, name: " \n "))
        try library.stop(wallMs: 3, monoMs: 3)
        XCTAssertThrowsError(try library.start(scooterId: "s", label: "z", wallMs: -1, monoMs: 1))
        XCTAssertTrue(RideHold.validId("00000000-0000-4000-8000-000000000001"))
        XCTAssertFalse(RideHold.validId("0-0-0-0-1"))
        let totals = try library.totals(now: 10, zone: TimeZone(identifier: "UTC")!, firstDayOfWeek: 2)
        XCTAssertEqual(totals[RideTotals.today].rides, 1)
    }
}
