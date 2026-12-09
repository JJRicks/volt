// A simulated ride (iPhone-only, owner Dec 9 2026: App Review must see the background location work without a
// scooter): in the simulation, the rider's Start records a ride like a real one, under the reserved scooter id
// "simulation" and named after the simulated scooter, with the phone's real GPS from the same location prompt and on
// in the background. It never outlives its simulation (Exit ends it; a relaunch finishes it at its last row), never
// holds auto-record for a real scooter, and only the rider's tap starts one. On a ManualScheduler with the phone
// sensor double; synthetic fixes only (open ocean near 0.5 N, 160 W).

import XCTest
import VoltKit
@testable import Volt

final class SimulatedRideTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var hardware: FakePhoneHardware!
    private var model: AppModel!
    private var storage: InMemoryScooterListStorage!
    private var secrets: InMemorySecretBackend!
    private var root: URL!
    private var transports = 0
    private let w0: Int64 = 1_791_806_400_000

    override func setUp() {
        suite = "volt-simride-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        settings.set(true, forKey: Notices.promptedKey)
        clock = ManualScheduler()
        storage = InMemoryScooterListStorage()
        secrets = InMemorySecretBackend()
        hardware = FakePhoneHardware()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-simride-tests-\(UUID().uuidString)", isDirectory: true)
        model = makeModel()
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeModel() -> AppModel {
        let m = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root, phoneHardware: hardware)
        m.rides.timerTicks = false
        m.rides.autoStartPolicy = AutoStartPolicy()
        m.rides.wallClock = { [unowned self] in self.w0 + self.clock.nowMs }
        m.phone.wallClock = { [unowned self] in self.w0 + self.clock.nowMs }
        m.phone.timerFlushes = false
        m.rides.inForeground = { true }
        // No real scooter is ever opened here: a transport made at all would be a real connection.
        m.makeTransport = { [unowned self] _, _ in
            self.transports += 1
            return RideScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: UUID()))
        }
        return m
    }

    private func settle(_ m: AppModel? = nil, _ until: () -> Bool = { true }, timeout: TimeInterval = 30) {
        let m = m ?? model!
        let end = Date().addingTimeInterval(timeout)
        repeat {
            m.rides.drain(); m.phone.drain()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        } while !until() && Date() < end
        m.rides.drain(); m.phone.drain()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    /// App Review's path: no saved scooter, the simulation on, the ride library open.
    private func simulate() {
        model.appVisible(true)
        model.startSimulation(charge: .start)
        clock.advance(3_000)
        settle { self.model.rides.storageReady && self.model.rides.history == .loaded }
        XCTAssertEqual(model.connection?.isSimulated, true)
        XCTAssertEqual(model.connection?.phase, .ready)
    }

    /// The rider's tap, as the Ride page's tile, Home's Record and riding mode's disc all start a ride.
    private func tapStart() -> RideController.Outcome? {
        var outcome: RideController.Outcome?
        model.rides.startFromTap { outcome = $0 }
        settle { outcome != nil }
        return outcome
    }

    /// Seconds of walking with the phone: a fix heading north (about 5.5 m a second), the barometer, motion, the tick.
    private func walk(seconds: Int) {
        for _ in 0..<seconds {
            clock.advance(1_000)
            let now = clock.nowMs
            if let sink = hardware.sink {
                sink.fix(.init(wallMs: w0 + now, monoMs: now, latitude: 0.5 + Double(now) * 5e-8, longitude: -160.0, horizontalAccuracy: 4.5,
                               speed: 5.5, speedAccuracy: 0.4, altitude: 12.25, verticalAccuracy: 3.0))
                sink.pressure(kPa: 101.3, monoMs: now)
            }
            model.rides.tick()
            settle()
            model.phone.flush()
        }
        settle()
    }

    private func phoneEvents(_ id: String) throws -> [String] {
        let text = try String(contentsOf: root.appendingPathComponent("phone-rides/\(id)-phone.csv"), encoding: .utf8)
        return text.split(separator: "\n").dropFirst().map { String($0.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)[0]) }
    }

    // MARK: the reviewer's path

    func testASimulatedRideRecordsThePhonesRealLocationAndKeepsItInTheBackground() throws {
        hardware.locationUndecided = true
        hardware.locationPermitted = false
        simulate()
        XCTAssertEqual(tapStart(), .started, "the simulation records a ride")
        XCTAssertEqual(hardware.asks, 1, "the same When In Use prompt a real ride's tap asks")
        settle { self.hardware.started != nil }
        XCTAssertEqual(hardware.started?.location, true, "the phone's GPS, as a real ride on screen")
        let ride = try XCTUnwrap(model.rides.active)
        XCTAssertEqual(ride.scooterId, RideController.simulationScooterId, "kept apart from every saved scooter")
        XCTAssertTrue(ride.label.hasPrefix(L.simulatedScooterAny + " · "), "named as a simulated scooter's: \(ride.label)")
        walk(seconds: 20)
        // Volt leaves the screen (the phone locked or another app): the recording and its GPS go on.
        model.appVisible(false)
        clock.advance(15_000) // past the ten-second background stop: a recording keeps the link
        settle()
        XCTAssertTrue(model.rides.recording)
        XCTAssertEqual(model.connection?.phase, .ready, "the simulated link stays up for the recording")
        XCTAssertEqual(hardware.stops, 0, "location is never stopped for the background")
        XCTAssertEqual(hardware.started?.location, true)
        walk(seconds: 40)
        model.appVisible(true)
        settle()
        XCTAssertEqual(tapStop(), .stopped)
        settle()
        XCTAssertEqual(hardware.stops, 1)
        let e = try phoneEvents(ride.id)
        XCTAssertEqual(e.first, "START")
        XCTAssertEqual(e.last, "STOP")
        XCTAssertGreaterThanOrEqual(e.filter { $0 == "GPS" }.count, 50, "the fixes from both on screen and out of sight")
        // Kept and listed like any ride, still marked: its route loads for the details' map.
        settle { self.model.rides.rides.contains { $0.id == ride.id } }
        let saved = try XCTUnwrap(model.rides.rides.first { $0.id == ride.id })
        XCTAssertEqual(saved.scooterId, RideController.simulationScooterId)
        var track: PhoneTrack?
        var loaded = false
        model.rides.loadPhoneTrack(ride.id) { track = $0; loaded = true }
        settle { loaded }
        XCTAssertGreaterThan(try XCTUnwrap(track).distanceMeters ?? 0, 100, "the walked route")
        XCTAssertEqual(transports, 0, "no real scooter was ever opened")
    }

    private func tapStop() -> RideController.Outcome { model.rides.stop() }

    func testLocationRefusedStillRecordsTheSimulatedRideWithoutARoute() throws {
        hardware.locationUndecided = true
        hardware.askAnswer = false
        simulate()
        XCTAssertEqual(tapStart(), .started)
        settle { self.hardware.started != nil }
        XCTAssertEqual(hardware.started?.location, false)
        XCTAssertEqual(model.phone.statusNow(), "Location permission not granted · barometer · experimental motion")
    }

    func testNoSimulatedRideBeforeTheSimulationIsReadyNorFromAutoRecord() throws {
        model.appVisible(true)
        clock.advance(1_000)
        settle { self.model.rides.storageReady }
        settings.set(true, forKey: PrefsRegistry.App.autoRecordRides.name)
        model.startSimulation(charge: .start)
        XCTAssertNotEqual(model.connection?.phase, .ready)
        XCTAssertEqual(model.rides.start(), .notConnected, "Connect first, while the simulation connects")
        // Riding in the simulation never starts a ride by itself.
        clock.advance(3_000)
        model.connection?.simulationScene?.speedRaw = 290
        for _ in 0..<10 { clock.advance(1_000); model.rides.linkChanged(); settle() }
        XCTAssertFalse(model.rides.recording, "auto-record stays off in the simulation")
    }

    // MARK: its end

    func testExitingTheSimulationEndsItsRideWithoutHoldingAutoRecord() throws {
        simulate()
        XCTAssertEqual(tapStart(), .started)
        settle { self.hardware.started != nil }
        let id = try XCTUnwrap(model.rides.active?.id)
        walk(seconds: 30)
        model.exitSimulation()
        settle()
        XCTAssertFalse(model.rides.recording, "the simulated ride ends with its simulation")
        XCTAssertFalse(model.phone.running)
        XCTAssertEqual(hardware.stops, 1)
        XCTAssertEqual(try phoneEvents(id).last, "STOP")
        XCTAssertFalse(model.rides.autoStartPolicy.recordHeld, "a simulated stop never holds a real scooter's auto-record")
        XCTAssertNil(settings.string(forKey: RideController.riderHoldKey))
    }

    func testTheRidersStopOfASimulatedRideLeavesAutoRecordAsItWas() throws {
        simulate()
        XCTAssertEqual(tapStart(), .started)
        walk(seconds: 5)
        XCTAssertEqual(tapStop(), .stopped)
        settle()
        XCTAssertFalse(model.rides.autoStartPolicy.recordHeld)
        XCTAssertNil(settings.string(forKey: RideController.riderHoldKey))
    }

    func testASimulatedRideRecoveredAtLaunchEndsAtItsLastRow() throws {
        simulate()
        XCTAssertEqual(tapStart(), .started)
        settle { self.hardware.started != nil }
        let id = try XCTUnwrap(model.rides.active?.id)
        walk(seconds: 30)
        // iOS ends Volt mid-ride (no STOP); End rides automatically off, so a real ride would resume.
        settings.set(false, forKey: PrefsRegistry.App.rideAutoStop.name)
        let relaunchedHardware = FakePhoneHardware()
        hardware = relaunchedHardware
        clock.advance(60_000)
        let relaunched = makeModel()
        relaunched.rides.open()
        settle(relaunched) { relaunched.rides.storageReady && relaunched.rides.history == .loaded }
        XCTAssertNil(relaunched.rides.active, "never resumed: its simulation is gone")
        XCTAssertFalse(relaunched.rides.recording)
        XCTAssertNil(relaunchedHardware.started, "no phone recording for it")
        let text = try String(contentsOf: root.appendingPathComponent("rides/\(id).csv"), encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.contains(",STOP,") }.count, 1, "finished in its file")
    }

    func testARealScooterCantBeChosenWhileASimulatedRideRecords() throws {
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        simulate()
        XCTAssertEqual(tapStart(), .started)
        XCTAssertTrue(model.refuseScooterChange())
        XCTAssertEqual(model.rides.message?.text, L.stopRecordingFirst)
        XCTAssertEqual(transports, 0)
    }

    // MARK: an isolated record (council #1028 r1: simulation never touches real history)

    /// F04: a simulated ride is listed (marked by its name) but never counts in the Ride page's totals.
    func testASimulatedRideNeverCountsInTheRidePagesTotals() throws {
        simulate()
        XCTAssertEqual(tapStart(), .started)
        let id = try XCTUnwrap(model.rides.active?.id)
        walk(seconds: 30)
        XCTAssertEqual(tapStop(), .stopped)
        settle { self.model.rides.rides.contains { $0.id == id } }
        let saved = try XCTUnwrap(model.rides.rides.first { $0.id == id }, "still listed in All rides")
        XCTAssertEqual(saved.scooterId, "simulation")
        XCTAssertTrue(saved.label.hasPrefix(TextCatalog.string("ios_sweep_simulated_scooter") + " · "), "marked as simulated: \(saved.label)")
        let now = Date(timeIntervalSince1970: Double(w0 + clock.nowMs) / 1000)
        for period in model.rides.totals(now: now) {
            XCTAssertEqual(period.rides, 0, "a simulated ride is no ride of the rider's")
            XCTAssertEqual(period.elapsedMs, 0)
            XCTAssertEqual(period.km, 0)
        }
    }

    /// F07: the ride is named after the model the simulator runs, not always the UT5 MAX.
    func testASimulatedRideIsNamedAfterTheSimulatedModel() throws {
        let gt3 = try XCTUnwrap(SimulatorModels.entries.first { $0.name.uppercased().contains("GT3") })
        model.chooseSimulatedModel(gt3)
        simulate()
        XCTAssertEqual(tapStart(), .started)
        let label = try XCTUnwrap(model.rides.active?.label)
        XCTAssertTrue(label.hasPrefix(TextCatalog.string("ios_sweep_simulated_scooter") + " · " + gt3.label + " · "), label)
    }

    /// F03: the default Parked scene never moves; a walk recorded in it is not ended by the no-motion rule.
    func testAParkedSimulationNeverEndsAWalkForNoMotion() throws {
        simulate()
        XCTAssertEqual(tapStart(), .started)
        for _ in 0..<12 {
            clock.advance(60_000)
            model.rides.linkChanged()
            model.rides.tick()
            settle()
        }
        XCTAssertTrue(model.rides.recording, "twelve still minutes: still recording")
    }

    /// F01: a simulated ride whose stop can't be written still turns the phone's sensors off when the simulation ends.
    func testExitingAfterAFailedStopStillTurnsThePhoneSensorsOff() throws {
        simulate()
        XCTAssertEqual(tapStart(), .started)
        settle { self.hardware.started != nil }
        let id = try XCTUnwrap(model.rides.active?.id)
        walk(seconds: 10)
        let journal = root.appendingPathComponent("rides/\(id).csv")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: journal.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path) }
        model.exitSimulation()
        settle()
        XCTAssertFalse(model.phone.running, "no GPS left on without its simulation")
        XCTAssertEqual(hardware.stops, 1)
        // r2 F01: set aside with its simulation (held, never saved), so no Retry save holds a real scooter's auto-record.
        XCTAssertFalse(model.rides.recording, "the simulated ride left with its simulation")
        XCTAssertNil(model.rides.recordingError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path), "its journal is held, never listed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("phone-rides/\(id)-phone.csv").path),
                       "its GPS file is held with it")
        XCTAssertFalse(model.rides.rides.contains { $0.id == id })
    }


    /// F05 and F06: a short simulated ride recovered at launch keeps its phone GPS distance (not discarded as quiet),
    /// and its phone journal's torn last row is cut back, so a later backup can read it.
    func testARecoveredShortSimulatedRideKeepsItsWalkAndARepairedPhoneJournal() throws {
        simulate()
        XCTAssertEqual(tapStart(), .started)
        settle { self.hardware.started != nil }
        let id = try XCTUnwrap(model.rides.active?.id)
        walk(seconds: 15) // about 80 m: more than a quiet ride's 0.01 mi
        // iOS ends Volt mid-batch: a torn last row in the phone journal.
        let raw = root.appendingPathComponent("phone-rides/\(id)-phone.csv")
        let handle = try FileHandle(forWritingTo: raw)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("GPS,17918064".utf8))
        try handle.close()
        hardware = FakePhoneHardware()
        clock.advance(60_000)
        let relaunched = makeModel()
        relaunched.rides.open()
        settle(relaunched) { relaunched.rides.storageReady && relaunched.rides.history == .loaded }
        XCTAssertNil(relaunched.rides.undoOffer, "kept, not held for Undo as a quiet ride")
        XCTAssertTrue(relaunched.rides.rides.contains { $0.id == id }, "listed")
        let text = try String(contentsOf: raw, encoding: .utf8)
        XCTAssertTrue(text.hasSuffix("\n"), "the torn row is cut back to the last whole one")
        XCTAssertFalse(text.contains("GPS,17918064\n") || text.hasSuffix("GPS,17918064"))
    }

    // MARK: one rule (council #1028 r2): a simulated ride shows only in All rides and its own page

    /// r2 F04 (P2): Home's last-ride surfaces skip a simulated ride: Just back never offers it and the Ride line says
    /// "no rides", as its made-up distance isn't the rider's.
    func testHomesLastRideSurfacesNeverShowASimulatedRide() throws {
        simulate()
        XCTAssertEqual(tapStart(), .started)
        let id = try XCTUnwrap(model.rides.active?.id)
        walk(seconds: 30)
        XCTAssertEqual(tapStop(), .stopped)
        settle { self.model.rides.rides.contains { $0.id == id } }
        model.exitSimulation()
        settle()
        clock.advance(60_000)
        let wall = w0 + clock.nowMs
        XCTAssertEqual(model.rideSummary(now: Date(timeIntervalSince1970: Double(wall) / 1000)), HubSummaryText.rideNone,
                       "Home's Ride line: no ride of the rider's")
        let keeper = HomeMomentKeeper()
        let next = keeper.next(chargingOn: true, charging: false, recordingOn: true, rideOn: true, rides: model.rides, dismissed: nil, now: wall)
        XCTAssertNil(next.ride, "Just back never picks a simulated ride")
        XCTAssertNotEqual(next.moment, .justBack)
        XCTAssertFalse(model.rides.lastStopKept, "no saved hand-off holds Home's card for it")
        // The Ride page's Recent rides and Search read homeRides; All rides still lists it.
        XCTAssertFalse(model.rides.homeRides.contains { $0.id == id }, "not in Recent rides")
        XCTAssertTrue(model.rides.rides.contains { $0.id == id }, "still in All rides")
        XCTAssertFalse(model.searchIndex(units: "mi", temperature: "c").contains { $0.anchor == id }, "Search never finds it")
    }

    /// r2 F02 (P2): a short simulated ride that recovery discards (held for Undo) takes its phone files with it, so no
    /// GPS file is left in phone-rides without a ride; Undo brings both back.
    func testARecoveredRideHeldAsTooShortTakesItsPhoneFilesWithIt() throws {
        simulate()
        XCTAssertEqual(tapStart(), .started)
        settle { self.hardware.started != nil }
        let id = try XCTUnwrap(model.rides.active?.id)
        clock.advance(2_000)
        model.rides.tick()
        settle()
        model.phone.flush()
        settle()
        let raw = root.appendingPathComponent("phone-rides/\(id)-phone.csv"), motion = root.appendingPathComponent("phone-rides/\(id)-motion.csv")
        XCTAssertTrue(FileManager.default.fileExists(atPath: raw.path), "the phone journal was started")
        // iOS ends Volt two seconds in; the relaunch finishes the ride at its last row, too short to keep.
        hardware = FakePhoneHardware()
        clock.advance(60_000)
        let relaunched = makeModel()
        relaunched.rides.open()
        settle(relaunched) { relaunched.rides.storageReady && relaunched.rides.history == .loaded }
        XCTAssertEqual(relaunched.rides.undoOffer?.rideId, id, "too short: held for Undo")
        settle(relaunched)
        XCTAssertFalse(FileManager.default.fileExists(atPath: raw.path), "its GPS file is held with it, not left behind")
        XCTAssertFalse(FileManager.default.fileExists(atPath: motion.path))
        relaunched.rides.undo(id)
        settle(relaunched) { relaunched.rides.rides.contains { $0.id == id } }
        XCTAssertTrue(FileManager.default.fileExists(atPath: raw.path), "Undo brings the GPS file back with the ride")
    }
}
