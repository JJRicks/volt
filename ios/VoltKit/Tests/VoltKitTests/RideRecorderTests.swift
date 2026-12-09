// RideRecorder: ScooterService's ride paths driven by a simulated Session's readings and a manual clock. The journal it
// writes is RideLibrary's (held to Java's bytes in RideRecorderParityTests); these check which rows each path writes.
import Foundation
#if canImport(Darwin)
import Darwin
#endif
import XCTest
@testable import VoltKit

final class RideRecorderTests: XCTestCase {
    private var folders: [URL] = []
    override func tearDown() { for f in folders { try? FileManager.default.removeItem(at: f) } }

    private func setUp(hold: Bool = true) throws -> (RideRecorder, URL) {
        let root = try RecorderParity.temporaryFolder()
        folders.append(root)
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("held"),
                                      makeId: RecorderParity.ids())
        // Each test its own auto-record holds (the app shares one: AutoStartPolicy.shared).
        return (RideRecorder(library: library, autoStart: AutoStartPolicy()), root)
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

    /// #702 F10: the hold is part of the library: without a folder named, discarded rides wait in "rides-held" beside the
    /// rides, and Undo brings them back.
    func testAShortRideIsAlwaysHeldAndUndoWorks() throws {
        let root = try RecorderParity.temporaryFolder()
        folders.append(root)
        let recorder = RideRecorder(library: try RideLibrary(directory: root.appendingPathComponent("rides")), autoStart: AutoStartPolicy())
        let id = try recorder.start(scooterId: "scooter-1", label: "Short", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: false)
        XCTAssertTrue(try XCTUnwrap(recorder.stop(wallMs: Self.wall0 + 5_000, monoMs: 6_000)).discarded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try recorder.library.journal(id).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("rides-held/\(id)/\(id).csv").path))
        XCTAssertTrue(recorder.undo(id))
        XCTAssertEqual(try recorder.library.list().map(\.id), [id])
    }

    func testAChargeEndsAnAutomaticRide() throws {
        let (recorder, _) = try setUp(hold: false)
        recorder.discardsShort = false
        let id = try recorder.start(scooterId: "scooter-1", label: "Auto", wallMs: Self.wall0, monoMs: 1_000, byHand: false, liveCharging: nil)
        // A reading from before the start never ends it, nor one while ridden fast; one after it posts the stop.
        XCTAssertFalse(recorder.observeCharge(profile: "scooter-1", live: true, readingMono: 900, movingFast: false, nowMs: 1_500))
        XCTAssertFalse(recorder.observeCharge(profile: "scooter-1", live: true, readingMono: 2_000, movingFast: true, nowMs: 2_000))
        XCTAssertTrue(recorder.observeCharge(profile: "scooter-1", live: true, readingMono: 3_000, movingFast: false, nowMs: 3_000))
        XCTAssertEqual(recorder.chargeEndPosted, id)
        XCTAssertTrue(recorder.isRecording)
        // Posted once: a second qualifying reading before it runs posts nothing more.
        XCTAssertFalse(recorder.observeCharge(profile: "scooter-1", live: true, readingMono: 3_100, movingFast: false, nowMs: 3_100))
        let outcome = try XCTUnwrap(recorder.runPostedChargeEnd(profile: "scooter-1", live: true, readingMono: 3_200, movingFast: false, nowMs: 3_200,
                                                                wallMs: Self.wall0 + 2_200))
        XCTAssertEqual(outcome.rideId, id)
        XCTAssertEqual(outcome.reason, RideStore.stopCharging)
        XCTAssertTrue(outcome.endedByItself)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(try rows(recorder, id).last?[14], RideStore.stopCharging)
    }

    func testARideStartedByHandWhileChargingIsExempt() throws {
        let (recorder, _) = try setUp(hold: false)
        let id = try recorder.start(scooterId: "scooter-1", label: "Hand", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: true)
        XCTAssertFalse(recorder.observeCharge(profile: "scooter-1", live: true, readingMono: 3_000, movingFast: false, nowMs: 3_000))
        XCTAssertNil(try recorder.runPostedChargeEnd(profile: "scooter-1", live: true, readingMono: 3_000, movingFast: false, nowMs: 3_000, wallMs: Self.wall0 + 2_000))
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
        // #702 F05: Volt's 12-hour choice holds in a 24-hour locale, and its 24-hour choice in a 12-hour one.
        let gb = RideNames.defaultName(wallMs: 1_764_669_600_000 + 4 * 3_600_000, zone: utc, locale: Locale(identifier: "en_GB"), use24Hour: false, mode: nil)
        XCTAssertTrue(gb.lowercased().contains("pm") && gb.contains("2:00"), gb)
        XCTAssertTrue(RideNames.defaultName(wallMs: 1_764_669_600_000 + 4 * 3_600_000, zone: utc, locale: us, use24Hour: true, mode: nil).hasSuffix("14:00"))
        // #702 r2 F04: the phone's own 24-Hour Time switch shows up as the locale's hours keyword; Volt's choice wins.
        let phone24 = RideNames.defaultName(wallMs: 1_764_669_600_000 + 4 * 3_600_000, zone: utc, locale: Locale(identifier: "en_US@hours=h23"),
                                            use24Hour: false, mode: nil)
        XCTAssertTrue(phone24.uppercased().contains("PM") && phone24.contains("2:00") && !phone24.contains("14:00"), phone24)
        let phone12 = RideNames.defaultName(wallMs: 1_764_669_600_000 + 4 * 3_600_000, zone: utc, locale: Locale(identifier: "en_US@hours=h12"),
                                            use24Hour: true, mode: nil)
        XCTAssertTrue(phone12.hasSuffix("14:00") && !phone12.uppercased().contains("PM"), phone12)
        XCTAssertTrue(RideNames.is24Hour(timeFormat: "24h", phone24Hour: false))
        XCTAssertFalse(RideNames.is24Hour(timeFormat: "12h", phone24Hour: true))
        XCTAssertTrue(RideNames.is24Hour(timeFormat: "system", phone24Hour: true))
        func mode(_ code: Double?, _ updated: Int64) -> Metric {
            Metric(group: "Ride", key: "driving_mode", label: "Mode", value: nil, numericValue: code, sourceCmd: 0x75, updatedMs: updated)
        }
        XCTAssertEqual(RideNames.modeLabel(mode(3, 10_000), driveModeProduct: 2538, nowMs: 17_000), "SPORT")
        XCTAssertEqual(RideNames.modeLabel(mode(3, 10_000), driveModeProduct: 2538, nowMs: 17_001), "")
        XCTAssertEqual(RideNames.modeLabel(mode(7, 10_000), driveModeProduct: 2538, nowMs: 11_000), "Mode 7 (raw)")
        XCTAssertEqual(RideNames.modeLabel(mode(7.5, 10_000), driveModeProduct: 2538, nowMs: 11_000), "Mode 7.5 (raw)")
        // #1035 round 1: "(raw)" is the key's own words, so it translates; only the number is its argument.
        XCTAssertEqual(TextCatalog.template("ios_ride_mode_raw", language: "en"), "Mode %1$s (raw)")
        XCTAssertEqual(TextCatalog.string("ios_ride_mode_raw", "7"), "Mode 7 (raw)")
        XCTAssertEqual(RideNames.modeLabel(mode(nil, 10_000), driveModeProduct: 2538, nowMs: 11_000), "")
        XCTAssertEqual(RideNames.modeLabel(mode(3, 12_000), driveModeProduct: 2538, nowMs: 11_000), "")
    }

    /// #702 F09: a charging blip posts the stop, and the posted step checks again with the readings current then: a
    /// disconnect (no fresh reading) or a not-charging reading keeps the ride, as Android's handler post does.
    func testAChargingBlipThenADisconnectOrNotChargingKeepsTheRide() throws {
        for later in [nil, false] as [Bool?] {
            let (recorder, _) = try setUp()
            recorder.discardsShort = false
            let id = try recorder.start(scooterId: "scooter-1", label: "Blip", wallMs: Self.wall0, monoMs: 1_000, byHand: false, liveCharging: nil)
            XCTAssertTrue(recorder.observeCharge(profile: "scooter-1", live: true, readingMono: 3_000, movingFast: false, nowMs: 3_000))
            XCTAssertNil(try recorder.runPostedChargeEnd(profile: "scooter-1", live: later, readingMono: 3_100, movingFast: false, nowMs: 3_100, wallMs: Self.wall0 + 2_100))
            XCTAssertEqual(recorder.library.activeId, id, "\(String(describing: later))")
            XCTAssertNil(recorder.chargeEndPosted)
            // Nothing runs twice.
            XCTAssertNil(try recorder.runPostedChargeEnd(profile: "scooter-1", live: true, readingMono: 3_200, movingFast: false, nowMs: 3_200, wallMs: Self.wall0 + 2_200))
            XCTAssertTrue(recorder.isRecording)
        }
    }

    /// #702 F07: a ride takes readings only from its own scooter. A's ride recovered while B is connected writes nothing
    /// of B's: the link to B is A gone (one GAP, then heartbeats).
    func testARecoveredRideIgnoresAnotherScootersReadings() throws {
        let (recorder, root) = try setUp()
        let id = try recorder.start(scooterId: "scooter-A", label: "A", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: false)
        recorder.serviceEnded(wallMs: Self.wall0 + 1_000, monoMs: 2_000)
        let reopened = RideRecorder(library: try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("held")),
                                    autoStart: AutoStartPolicy())
        XCTAssertEqual(reopened.library.activeId, id)
        let b = Metric(group: "Ride", key: "speed_kmh", label: "Speed", value: "20.0 km/h", numericValue: 20, sourceCmd: 0x76, updatedMs: 3_000)
        let linkB = RideAutoStopPolicy.Link.up(profile: "scooter-B", serial: "N2538000US0000002", transport: 2, frameMono: 3_000, motionMono: 3_000,
                                               speedRaw: 200, driving: 1, switchedOff: false, pushMono: 3_000)
        for tick in 0..<3 { try reopened.record(wallMs: Self.wall0 + 3_000 + Int64(tick) * 1000, monoMs: 3_000 + Int64(tick) * 1000, link: linkB, metrics: [b]) }
        let events = try rows(reopened, id).map { $0[1] }
        XCTAssertFalse(events.contains("SENSOR"))
        XCTAssertEqual(Array(events.suffix(4)), ["GAP", "HEARTBEAT", "HEARTBEAT", "HEARTBEAT"])
        // The automatic ends: no policy from B's link or the selected B's serial; built once A's link is back.
        reopened.observeAutoStop(monoMs: 6_000, link: linkB, profile: "scooter-B", serial: "N2538000US0000002")
        XCTAssertNil(reopened.autoStop)
        reopened.observeAutoStop(monoMs: 7_000, link: up(7_000), profile: "scooter-B", serial: "N2538000US0000002")
        XCTAssertNil(reopened.autoStop)
        let linkA = RideAutoStopPolicy.Link.up(profile: "scooter-A", serial: "N2538000US0000001", transport: 3, frameMono: 8_000, motionMono: 8_000,
                                               speedRaw: 150, driving: 1, switchedOff: false, pushMono: 8_000)
        reopened.observeAutoStop(monoMs: 8_000, link: linkA, profile: "scooter-B", serial: "N2538000US0000002")
        XCTAssertEqual(reopened.autoStop?.profile, "scooter-A")
        XCTAssertEqual(reopened.autoStop?.serial, "N2538000US0000001")
        try reopened.record(wallMs: Self.wall0 + 8_000, monoMs: 8_000, link: linkA, metrics: [Metric(group: b.group, key: b.key, label: b.label,
            value: b.value, numericValue: 15, sourceCmd: 0x76, updatedMs: 8_000)])
        XCTAssertEqual(try rows(reopened, id).filter { $0[1] == "SENSOR" }.count, 1)
    }

    /// #702 F03: one unreadable journal costs only itself: list and totals give the others and name it.
    func testAnUnreadableJournalCostsOnlyItself() throws {
        let (recorder, root) = try setUp()
        recorder.discardsShort = false
        let good = try recorder.start(scooterId: "scooter-1", label: "Good", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: false)
        _ = try recorder.stop(wallMs: Self.wall0 + 60_000, monoMs: 61_000)
        let bad = "0f0e0d0c-0b0a-4908-8706-050403020100"
        try Data((RideJournal.header + String(repeating: "x", count: 70_000) + "\n").utf8)
            .write(to: root.appendingPathComponent("rides/\(bad).csv"))
        let listing = try recorder.library.listing()
        XCTAssertEqual(listing.rides.map(\.id), [good])
        XCTAssertEqual(listing.unreadable, [bad])
        XCTAssertEqual(try recorder.library.totals(now: Self.wall0 + 70_000, zone: TimeZone(identifier: "UTC")!, firstDayOfWeek: 2)[RideTotals.today].rides, 1)
        // A fresh library opens beside it too.
        XCTAssertEqual(try RideLibrary(directory: root.appendingPathComponent("rides")).list().map(\.id), [good])
    }

    /// #702 F02: a damaged journal's extreme clocks never trap: Java's long arithmetic wraps, and so does the replay.
    func testExtremeClocksReplayWithoutTrapping() throws {
        let row = { (event: String, wall: Int64, mono: Int64) in RideJournal.row(event, wall, mono) }
        var text = RideJournal.header + RideJournal.row("START", 0, Int64.min + 1, key: "s", direction: "POSITIVE_IS_DRAW")
        text += row("HEARTBEAT", Int64.max, Int64.max) + row("HEARTBEAT", Int64.min, Int64.min) + row("GAP", Int64.max, 0)
        text += RideJournal.row("BEGIN", Int64.max, Int64.max, frame: "1", value: "1")
            + RideJournal.row("SENSOR", Int64.max, Int64.max, frame: "1", key: "speed_kmh", value: "10.0", cmd: "1", updated: String(Int64.min + 5))
            + RideJournal.row("COMMIT", Int64.max, Int64.max, frame: "1", value: "1")
        text += row("STOP", Int64.min, Int64.max)
        let summary = try XCTUnwrap(RideJournal.replay(text, id: "x").map { RideStore.Summary($0) })
        XCTAssertFalse(summary.active)
        _ = RideJournal.utc(Int64.min); _ = RideJournal.utc(Int64.max)
    }

    /// #702 F04: the recording's preview ends at its latest point, as RideStore.trendPoints adds it.
    func testTheRecordingsPreviewEndsAtItsLatestPoint() throws {
        let (recorder, _) = try setUp()
        let id = try recorder.start(scooterId: "scooter-1", label: "Long", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: false)
        for i in 1...1_301 {
            let mono = 1_000 + Int64(i) * 1000
            try recorder.library.sample(wallMs: Self.wall0 + Int64(i) * 1000, monoMs: mono,
                                        readings: [("speed_kmh", RideJournal.Reading(number: 12, updatedMonoMs: mono))])
        }
        let points = try XCTUnwrap(recorder.library.points(id))
        XCTAssertLessThanOrEqual(points.count, RideStore.maxTrendPoints)
        XCTAssertEqual(points.last?.monotonicMs, 1_000 + 1_301 * 1000)
        XCTAssertEqual(points.first?.monotonicMs, 2_000)
    }

    /// #702 r2 F06: the charge end takes readings only from the ride's own scooter, at the post and at the recheck.
    func testAnotherScootersChargingNeverEndsTheRide() throws {
        let (recorder, root) = try setUp()
        let id = try recorder.start(scooterId: "scooter-A", label: "A", wallMs: Self.wall0, monoMs: 1_000, byHand: false, liveCharging: nil)
        recorder.serviceEnded(wallMs: Self.wall0 + 1_000, monoMs: 2_000)
        let reopened = RideRecorder(library: try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("held")),
                                    autoStart: AutoStartPolicy())
        XCTAssertEqual(reopened.library.activeId, id)
        // B connected and charging: no post, and a posted end from A's blip isn't completed by B's reading either.
        XCTAssertFalse(reopened.observeCharge(profile: "scooter-B", live: true, readingMono: 5_000, movingFast: false, nowMs: 5_000))
        XCTAssertNil(reopened.chargeEndPosted)
        XCTAssertTrue(reopened.observeCharge(profile: "scooter-A", live: true, readingMono: 6_000, movingFast: false, nowMs: 6_000))
        XCTAssertNil(try reopened.runPostedChargeEnd(profile: "scooter-B", live: true, readingMono: 6_100, movingFast: false, nowMs: 6_100,
                                                     wallMs: Self.wall0 + 6_100))
        XCTAssertEqual(reopened.library.activeId, id)
    }

    /// #702 r2 F02, F05: the Undo folder is kept out of device backups, and expired entries go when the library opens.
    func testTheHoldFolderIsOutOfBackupsAndPurgedAtOpen() throws {
        let (recorder, root) = try setUp()
        let id = try recorder.start(scooterId: "scooter-1", label: "Short", wallMs: Self.wall0, monoMs: 1_000, byHand: true, liveCharging: false)
        XCTAssertTrue(try XCTUnwrap(recorder.stop(wallMs: Self.wall0 + 5_000, monoMs: 6_000)).discarded)
        let held = root.appendingPathComponent("held")
        #if canImport(Darwin)
        // Apple only (Linux has no device backups to leave out; the app job checks it on macOS).
        XCTAssertEqual(try held.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        #endif
        _ = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: held, nowWallMs: Self.wall0 + 5_000 + RideHold.keepMs)
        XCTAssertNotNil(recorder.library.hold.heldAt(id))
        _ = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: held, nowWallMs: Self.wall0 + 5_001 + RideHold.keepMs)
        XCTAssertNil(recorder.library.hold.heldAt(id))
    }

    /// #702 r2 F01: repairing a large journal streams it: the same bytes as the whole-text repair, without holding the
    /// file's rows (peak memory grows by far less than the journal's size).
    func testRepairingALargeJournalStreams() throws {
        #if !canImport(Darwin)
        throw XCTSkip("Measures the Mach memory footprint: Linux CI skips it; the app job runs it on macOS.")
        #else
        let root = try RecorderParity.temporaryFolder()
        folders.append(root)
        let url = root.appendingPathComponent("big.csv")
        let frame = { (n: Int) -> String in
            let w = Self.wall0 + Int64(n) * 1000, m = Int64(n) * 1000, f = String(n)
            var text = RideJournal.row("BEGIN", w, m, frame: f, value: "8")
            for k in 0..<8 { text += RideJournal.row("SENSOR", w, m, frame: f, key: "key_\(k)", value: "12.5", text: "12.5 units", cmd: "114", updated: String(m)) }
            return text + RideJournal.row("COMMIT", w, m, frame: f, value: "8")
        }
        guard FileManager.default.createFile(atPath: url.path, contents: nil), let out = try? FileHandle(forWritingTo: url) else { return XCTFail() }
        try out.write(contentsOf: Data((RideJournal.header + RideJournal.row("START", Self.wall0, 0, key: "s", direction: "POSITIVE_IS_DRAW")).utf8))
        var chunk = ""
        for n in 1...28_000 {
            chunk += frame(n)
            if n % 500 == 0 { try out.write(contentsOf: Data(chunk.utf8)); chunk = "" }
        }
        try out.write(contentsOf: Data((chunk + RideJournal.row("BEGIN", 1, 1, frame: "x", value: "1") + "1,SENSOR,torn").utf8))
        try out.close()
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber).int64Value
        XCTAssertGreaterThan(size, 20_000_000)
        // A whole-text repair holds the decoded text and every row for the whole repair: its footprint rises at least the
        // journal's size above where the repair started. Streaming stays far below it: a quarter of the journal plus 4 MB
        // of allocator slack. Two measures, so the answer doesn't depend on which tests ran before in the process
        // (Dec 3 2026: the process's lifetime peak alone passed in the full suite and failed alone, 25.4 MB against 25.0;
        // without the earlier peak in the bound it failed in the full suite, whose earlier tests peak near 400 MB):
        // - the footprint sampled every millisecond during the repair, which sees the repair whatever came before;
        // - the process's lifetime peak, which also catches a spike between samples, once it's above the earlier peak.
        let budget = size / 4 + (4 << 20)
        let before = Self.footprint(), peakBefore = Self.peakFootprint()
        let sampler = FootprintSampler(sample: Self.footprint)
        sampler.start()
        defer { _ = sampler.stop() }   // joined on a throw too, so it never outlives the test
        try RideJournal.repair(file: url)
        let sampled = sampler.stop()   // joined before the assertions
        let peak = Self.peakFootprint()
        XCTAssertLessThanOrEqual(sampled, before + budget,
                                 "sampled \(sampled), before \(before), journal \(size)")
        XCTAssertLessThanOrEqual(peak, Swift.max(peakBefore, before + budget),
                                 "peak \(peak), before \(before), earlier peak \(peakBefore), journal \(size)")
        let repaired = try Data(contentsOf: url)
        XCTAssertEqual(repaired.suffix(200).last, 0x0A)
        XCTAssertFalse(String(decoding: repaired.suffix(400), as: UTF8.self).contains("torn"))
        XCTAssertEqual(Int64(repaired.count), size - Int64(Data((RideJournal.row("BEGIN", 1, 1, frame: "x", value: "1") + "1,SENSOR,torn").utf8).count))
        #endif
    }
    #if canImport(Darwin)
    private static func vmInfo() -> task_vm_info_data_t {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return info
    }
    private static func footprint() -> Int64 { Int64(vmInfo().phys_footprint) }
    private static func peakFootprint() -> Int64 { Int64(vmInfo().ledger_phys_footprint_peak) }
    /// The largest footprint seen while it runs, sampled every millisecond on a thread of its own. stop() ends the thread
    /// and waits for it; a second stop() returns the same answer at once.
    private final class FootprintSampler: @unchecked Sendable {
        private let sample: () -> Int64
        private let lock = NSLock()
        private var running = true, largest: Int64 = 0, result: Int64?
        private let done = DispatchSemaphore(value: 0)
        init(sample: @escaping () -> Int64) { self.sample = sample }
        private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }   // macOS 13: no withLock
        func start() {
            Thread.detachNewThread { [self] in
                while locked({ running }) {
                    let now = sample()
                    locked { largest = Swift.max(largest, now) }
                    usleep(1000)
                }
                done.signal()
            }
        }
        func stop() -> Int64 {
            if let result = locked({ result }) { return result }
            locked { running = false }
            done.wait()
            let answer = locked { Swift.max(largest, sample()) }
            locked { result = answer }
            return answer
        }
    }
    #endif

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

    /// #732 F02: the rider's recording hold reports each change (the app keeps it with its connection), and a relaunch on
    /// that connection restores it; the riding session's end lets it go as before.
    func testTheRidersRecordHoldReportsItsChangesAndCanBeRestored() {
        let policy = AutoStartPolicy()
        var changes: [Bool] = []
        policy.recordHoldChanged = { changes.append($0) }
        policy.riderStoppedRecording()
        policy.riderStoppedRecording()
        XCTAssertEqual(changes, [true], "only changes")
        let relaunched = AutoStartPolicy()
        XCTAssertFalse(relaunched.recordHeld)
        relaunched.restoreRiderRecordHold()
        XCTAssertTrue(relaunched.recordHeld)
        XCTAssertFalse(relaunched.shouldRecord(enabled: true, moving: true, recording: false, chargeRecording: false, simulating: false,
                                               phoneSaving: false, canStart: true))
        // The scooter seen switched off and back: the session ended, the hold goes (and says so).
        let controller = NSObject()
        policy.observeLink(connected: true, generation: 1, nowMs: 1_000, switchedOff: false, controller: controller, riderDisconnects: 0, ownPause: false)
        policy.observeLink(connected: true, generation: 1, nowMs: 2_000, switchedOff: true, controller: controller, riderDisconnects: 0, ownPause: false)
        policy.observeLink(connected: true, generation: 1, nowMs: 3_000, switchedOff: false, controller: controller, riderDisconnects: 0, ownPause: false)
        XCTAssertFalse(policy.recordHeld)
        XCTAssertEqual(changes, [true, false])
    }
}
