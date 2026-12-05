// The phone's sensors in a ride (PhoneSensors through RideController) on a ManualScheduler with a sensor double:
// Android's ScooterService.startPhoneRecording choices (GPS only on screen, with the switch and location allowed),
// the journal beside the ride (fixes, pressure, motion, the scooter's readings, STOP), location withdrawn mid-ride (a
// GAP), a short ride's phone files held for Undo and back with it, a ride recovered at launch continuing its phone
// journal after a GAP, storage that can't be written, the rider's tap asking for location once, and the Recording
// settings' names and defaults. Synthetic data only (open ocean near 0.5 N, 160 W).

import Combine
import SwiftUI
import XCTest
import VoltKit
@testable import Volt

private let phoneTestKey = "860012345678"

final class FakePhoneHardware: PhoneSensorHardware {
    var locationPermitted = true
    var locationUndecided = false
    var hasBarometer = true
    var motion: PhoneMotionKind = .device
    var servicesOn = true
    var askAnswer = true
    private(set) var asks = 0
    private(set) var started: (location: Bool, pressure: Bool, motion: Bool)?
    private(set) var starts = 0, stops = 0
    private(set) weak var sink: PhoneSensorSink?

    func locationServicesOn() -> Bool { servicesOn }
    func askLocation(_ answered: @escaping (Bool) -> Void) {
        asks += 1
        locationUndecided = false
        locationPermitted = askAnswer
        answered(askAnswer)
    }
    func start(location: Bool, pressure: Bool, motion: Bool, sink: PhoneSensorSink) {
        started = (location, pressure, motion)
        starts += 1
        self.sink = sink
    }
    private(set) var locationStarts = 0
    func startLocation(sink: PhoneSensorSink) {
        locationStarts += 1
        started?.location = true
        self.sink = sink
    }
    func stop() { stops += 1; started = nil; sink = nil }
}

final class PhoneSensorsTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: RideScooterTransport!
    private var hardware: FakePhoneHardware!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var storage: InMemoryScooterListStorage!
    private var secrets: InMemorySecretBackend!
    private var root: URL!
    private var odometer = 12_000
    private let w0: Int64 = 1_791_806_400_000

    override func setUp() {
        suite = "volt-phone-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        storage = InMemoryScooterListStorage()
        secrets = InMemorySecretBackend()
        hardware = FakePhoneHardware()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-phone-tests-\(UUID().uuidString)", isDirectory: true)
        model = makeModel()
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        try? model.keys.save(phoneTestKey, for: scooter.id)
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
        m.rides.inForeground = { true } // the test host's own state varies with the suite; the scene's visibility decides here
        m.makeTransport = { [unowned self] _, _ in
            let t = RideScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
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

    private func openAndConnect(visible: Bool = true) throws {
        model.appVisible(true)
        clock.advance(3_000)
        settle { self.model.rides.storageReady && self.model.rides.history == .loaded }
        XCTAssertEqual(model.connection?.phase, .ready)
        if !visible { model.appVisible(false) }
    }

    /// One second of riding: the scooter's push, a fix heading north, the barometer, motion, then the tick and a flush.
    private func ride(seconds: Int, fixes: Bool = true) {
        for _ in 0..<seconds {
            odometer += 1
            transport.ride(speedTenths: 180, odometerTenths: odometer)
            clock.advance(1_000)
            let now = clock.nowMs
            if fixes, let sink = hardware.sink {
                sink.fix(.init(wallMs: w0 + now, monoMs: now, latitude: 0.5 + Double(now) * 5e-8, longitude: -160.0, horizontalAccuracy: 4.5,
                               speed: 5.0, speedAccuracy: 0.4, altitude: 12.25, verticalAccuracy: 3.0))
            }
            hardware.sink?.pressure(kPa: 101.3, monoMs: now)
            hardware.sink?.motion(.init(monoMs: now, gravity: (0, 0, -1), user: (0.1, 0, 0), quaternion: (0, 0, 0, 1), calibration: 2))
            model.rides.tick()
            settle()
            model.phone.flush()
        }
        settle()
    }

    private func phoneText(_ id: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent("phone-rides/\(id)-phone.csv"), encoding: .utf8)
    }

    private func events(_ text: String) -> [String] {
        text.split(separator: "\n").dropFirst().map { String($0.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)[0]) }
    }

    // MARK: a ride

    func testARideRecordsThePhonesSensorsBesideItsJournal() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        XCTAssertEqual(hardware.started?.location, true, "on screen, switch on, location allowed")
        XCTAssertEqual(hardware.started?.pressure, true)
        XCTAssertEqual(hardware.started?.motion, true)
        let id = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 30)
        XCTAssertEqual(model.phone.statusNow(), "GPS recording · barometer · experimental motion")
        XCTAssertEqual(model.phone.flags, [.gps(.recording), .barometer, .motionExperimental])
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        XCTAssertEqual(hardware.stops, 1)
        XCTAssertFalse(model.phone.running)
        let text = try phoneText(id)
        XCTAssertTrue(text.hasPrefix(PhoneRideJournal.header + "START,"))
        let e = events(text)
        XCTAssertEqual(e.first, "START")
        XCTAssertEqual(e.last, "STOP")
        XCTAssertEqual(e.filter { $0 == "GPS" }.count, 30)
        XCTAssertEqual(e.filter { $0 == "PRESSURE" }.count, 30)
        XCTAssertEqual(e.filter { $0 == "MOTION" }.count, 30)
        XCTAssertEqual(e.filter { $0 == "TELEMETRY" }.count, 30)
        XCTAssertFalse(e.contains("GAP"))
        // The scooter's speed rides along (18.0 km/h, fresh).
        XCTAssertTrue(text.contains("TELEMETRY,") && text.contains(",18.0,"), "the scooter's speed beside the fixes")
        let motion = try String(contentsOf: root.appendingPathComponent("phone-rides/\(id)-motion.csv"), encoding: .utf8)
        XCTAssertEqual(motion.split(separator: "\n").count, 31, "the header and one line a second")
        XCTAssertEqual(model.phone.statusNow(), "Phone sensors idle")
    }

    func testGpsStartsOnlyOnScreenWithTheSwitchAndLocationAllowed() throws {
        // Out of sight at the start (Android's `visible`): barometer and motion, no route.
        try openAndConnect(visible: false)
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        XCTAssertEqual(hardware.started?.location, false)
        XCTAssertEqual(model.phone.statusNow(), "GPS off · barometer · experimental motion")
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        model.awaitPhoneSaved() // the stop's phone save is over before the next start (#866's gate)
        // Location refused: no route, Android's words.
        model.appVisible(true)
        clock.advance(3_000)
        settle()
        if model.connection?.phase != .ready { model.connect(scooter.id); clock.advance(3_000); settle() }
        XCTAssertEqual(model.connection?.phase, .ready)
        hardware.locationPermitted = false
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        XCTAssertEqual(hardware.started?.location, false)
        XCTAssertEqual(model.phone.statusNow(), "Location permission not granted · barometer · experimental motion")
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        model.awaitPhoneSaved() // the stop's phone save is over before the next start (#866's gate)
        // GPS route switched off; Motion sensors off; no barometer: Android's statuses.
        hardware.locationPermitted = true
        hardware.hasBarometer = false
        settings.set(false, forKey: PrefsRegistry.App.phoneGps.name)
        settings.set(false, forKey: PrefsRegistry.App.phoneMotion.name)
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        XCTAssertEqual(hardware.started?.location, false)
        XCTAssertEqual(hardware.started?.motion, false)
        XCTAssertEqual(model.phone.statusNow(), "GPS off")
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        model.awaitPhoneSaved() // the stop's phone save is over before the next start (#866's gate)
        // Location services off on the phone.
        settings.set(true, forKey: PrefsRegistry.App.phoneGps.name)
        hardware.servicesOn = false
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        XCTAssertEqual(hardware.started?.location, false)
        XCTAssertEqual(model.phone.statusNow(), "Location is off")
    }

    func testLocationWithdrawnMidRideIsAGapAndItsReturnWaitsForAFix() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        let id = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 3)
        hardware.sink?.locationLost()
        settle()
        XCTAssertEqual(model.phone.statusNow(), "GPS signal unavailable · barometer · experimental motion")
        ride(seconds: 2, fixes: false)
        hardware.sink?.locationBack()
        settle()
        XCTAssertEqual(model.phone.statusNow(), "Waiting for GPS · barometer · experimental motion")
        ride(seconds: 2)
        model.phone.flush()
        // Read before the stop: a ride this short is held for Undo, its phone files with it.
        let e = events(try phoneText(id))
        XCTAssertEqual(e.filter { $0 == "GAP" }.count, 1)
        XCTAssertEqual(e.filter { $0 == "GPS" }.count, 5)
    }

    func testAStaleOrInaccurateFixIsDroppedAsAndroidDropsIt() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        let id = try XCTUnwrap(model.rides.active?.id)
        clock.advance(20_000)
        let now = clock.nowMs
        hardware.sink?.fix(.init(wallMs: w0 + now - 11_000, monoMs: now - 11_000, latitude: 0.5, longitude: -160, horizontalAccuracy: 4))
        hardware.sink?.fix(.init(wallMs: w0 + now, monoMs: now, latitude: 0.5, longitude: -160, horizontalAccuracy: -1))
        hardware.sink?.fix(.init(wallMs: w0 + now, monoMs: now, latitude: 0.5, longitude: -160, horizontalAccuracy: 6))
        settle()
        model.phone.flush()
        XCTAssertEqual(events(try phoneText(id)).filter { $0 == "GPS" }.count, 1)
    }

    // MARK: short ride, Undo, recovery

    func testAShortRidesPhoneFilesAreHeldAndComeBackWithUndo() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        let id = try XCTUnwrap(model.rides.active?.id)
        for _ in 0..<3 { clock.advance(1_000); model.rides.tick(); settle() }
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let offer = try XCTUnwrap(model.rides.undoOffer)
        XCTAssertEqual(offer.rideId, id)
        let phone = root.appendingPathComponent("phone-rides/\(id)-phone.csv")
        let held = root.appendingPathComponent("rides-held/\(id)/\(id)-phone.csv")
        XCTAssertFalse(FileManager.default.fileExists(atPath: phone.path), "discardPhoneRide: moved to the held entry")
        XCTAssertTrue(FileManager.default.fileExists(atPath: held.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("rides-held/\(id)/\(id)-motion.csv").path))
        model.rides.undo(id)
        settle { !self.model.rides.rides.isEmpty }
        XCTAssertTrue(FileManager.default.fileExists(atPath: phone.path), "back beside the ride")
        XCTAssertEqual(events(try phoneText(id)).last, "STOP")
    }

    func testARideRecoveredAtLaunchContinuesItsPhoneJournalAfterAGap() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        let id = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 5)
        // Volt is ended mid-ride with a torn last line; iOS relaunches it out of sight (no STOP was written).
        let url = root.appendingPathComponent("phone-rides/\(id)-phone.csv")
        let h = try FileHandle(forWritingTo: url)
        try h.seekToEnd(); try h.write(contentsOf: Data("GPS,TORN".utf8)); try h.close()
        let relaunchedHardware = FakePhoneHardware()
        hardware = relaunchedHardware
        let relaunched = makeModel()
        relaunched.rides.inForeground = { false } // iOS relaunched Volt for Bluetooth, out of sight
        relaunched.rides.open(warmRecent: false)
        settle(relaunched) { relaunched.rides.storageReady && relaunchedHardware.started != nil }
        XCTAssertEqual(relaunched.rides.active?.id, id)
        XCTAssertEqual(relaunchedHardware.started?.location, false, "relaunched out of sight: no route until the next ride")
        XCTAssertEqual(relaunchedHardware.started?.pressure, true)
        let text = try phoneText(id)
        XCTAssertFalse(text.contains("TORN"), "the torn line was cut (repairTail)")
        XCTAssertEqual(text.components(separatedBy: PhoneRideJournal.header).count, 2, "one header")
        let e = events(text)
        XCTAssertEqual(e.last, "GAP", "the restart's boundary")
        XCTAssertEqual(e.filter { $0 == "START" }.count, 1)
        XCTAssertEqual(e.filter { $0 == "GPS" }.count, 5)
    }

    /// #733 F04: a ride recovered out of sight records no route; once Volt is back on screen (GPS route on, location
    /// allowed) its route starts, waiting for a fix.
    func testARecoveredRidesRouteStartsWhenVoltComesBackOnScreen() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        let id = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 3)
        let relaunchedHardware = FakePhoneHardware()
        hardware = relaunchedHardware
        let relaunched = makeModel()
        relaunched.rides.inForeground = { false }
        relaunched.rides.open(warmRecent: false)
        settle(relaunched) { relaunched.rides.storageReady && relaunchedHardware.started != nil }
        XCTAssertEqual(relaunchedHardware.started?.location, false)
        XCTAssertEqual(relaunched.phone.statusNow(), "GPS off · barometer · experimental motion")
        relaunched.appVisible(true)
        settle(relaunched) { relaunchedHardware.locationStarts > 0 }
        XCTAssertEqual(relaunchedHardware.locationStarts, 1, "the route starts on screen")
        XCTAssertEqual(relaunched.phone.statusNow(), "Waiting for GPS · barometer · experimental motion")
        relaunched.appVisible(true)
        settle(relaunched)
        XCTAssertEqual(relaunchedHardware.locationStarts, 1, "once")
        // A fix now goes into the recovered ride's journal.
        let now = clock.nowMs
        relaunchedHardware.sink?.fix(.init(wallMs: w0 + now, monoMs: now, latitude: 0.5, longitude: -160, horizontalAccuracy: 4))
        settle(relaunched)
        relaunched.phone.flush()
        XCTAssertEqual(relaunched.rides.active?.id, id)
        XCTAssertEqual(events(try phoneText(id)).filter { $0 == "GPS" }.count, 4)
    }

    /// #733 F09: a short ride without the scooter's speed is kept on the phone's GPS distance (ScooterService.phoneSavedKm),
    /// and discarded without it.
    func testTheShortRideRuleCountsThePhonesGpsDistance() throws {
        try openAndConnect()
        func shortRide(gps: Bool) throws -> String {
            settings.set(gps, forKey: PrefsRegistry.App.phoneGps.name)
            XCTAssertEqual(model.rides.start(), .started)
            settle { self.hardware.started != nil }
            let id = try XCTUnwrap(model.rides.active?.id)
            // Ten seconds, about 55 m north on the phone's fixes; the scooter sends no speed.
            for _ in 0..<10 {
                clock.advance(1_000)
                let now = clock.nowMs
                if let sink = hardware.sink, hardware.started?.location == true {
                    sink.fix(.init(wallMs: w0 + now, monoMs: now, latitude: 0.5 + Double(now) * 5e-8, longitude: -160.0, horizontalAccuracy: 4.5,
                                   speed: 5.5, speedAccuracy: 0.4, altitude: 12.25, verticalAccuracy: 3.0))
                }
                model.rides.tick()
                settle()
            }
            XCTAssertEqual(model.rides.stop(), .stopped)
            settle()
            model.awaitPhoneSaved() // the stop's phone save is over before the next start (#866's gate)
            return id
        }
        let without = try shortRide(gps: false)
        XCTAssertEqual(model.rides.undoOffer?.rideId, without, "no phone evidence: too short, held for Undo")
        let with = try shortRide(gps: true)
        XCTAssertNotEqual(model.rides.undoOffer?.rideId, with, "the GPS track covers 0.01 mi: kept")
        settle { self.model.rides.rides.contains { $0.id == with } }
        XCTAssertTrue(model.rides.rides.contains { $0.id == with })
    }

    /// #733 F07: deleting a ride deletes its phone files first (RidesScreen.confirmDelete's phoneRides.delete): nothing of
    /// it is left in phone-rides or in a later backup; the recording ride is refused, its files kept.
    func testADeletedRideLeavesNoPhoneFilesAndNoneInABackup() throws {
        settings.set(true, forKey: Notices.promptedKey)
        try openAndConnect()
        func savedRide() throws -> String {
            XCTAssertEqual(model.rides.start(), .started)
            settle { self.hardware.started != nil }
            let id = try XCTUnwrap(model.rides.active?.id)
            ride(seconds: 25)
            XCTAssertEqual(model.rides.stop(), .stopped)
            settle()
            model.awaitPhoneSaved() // the stop's phone save is over before the next start (#866's gate)
            XCTAssertNil(model.rides.undoOffer)
            return id
        }
        let deleted = try savedRide(), kept = try savedRide()
        let dir = root.appendingPathComponent("phone-rides")
        XCTAssertTrue(model.rides.deleteRide(deleted))
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertFalse(left.contains { $0.hasPrefix(deleted) }, "its route and motion files are gone")
        XCTAssertEqual(Set(left), [kept + "-phone.csv", kept + "-motion.csv"])
        // A backup with rides now: the kept ride's phone files, none of the deleted ride's.
        let backups = FileManager.default.temporaryDirectory.appendingPathComponent("volt-phone-backup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: backups) }
        let host = try AppBackupHost.makeStorage(root: root, defaults: settings, secrets: secrets)
        let file = backups.appendingPathComponent("rides.voltbackup")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try AppBackup.write(host, to: file, password: "a long backup password", categories: BackupArchive.CATEGORIES)
        let readerSuite = suite + "-reader"
        defer { UserDefaults().removePersistentDomain(forName: readerSuite) }
        let reader = try AppBackupHost.makeStorage(root: backups.appendingPathComponent("reader"), defaults: UserDefaults(suiteName: readerSuite)!,
                                                   secrets: InMemorySecretBackend())
        let staged = try AppBackup.stage(reader, file: file, password: "a long backup password")
        let names = (FileManager.default.enumerator(atPath: staged.directory.path)?.allObjects as? [String]) ?? []
        XCTAssertFalse(names.contains { $0.contains(deleted) }, "nothing of the deleted ride in the backup")
        XCTAssertTrue(names.contains { $0.hasSuffix("phone-rides/" + kept + "-phone.csv") }, "the kept ride's route is")
        XCTAssertTrue(staged.orphans.isEmpty)
        try BackupArchive.discard(reader, staged)
        // The recording ride: refused, its files stay.
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        let recording = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 2)
        XCTAssertFalse(model.rides.deleteRide(recording))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(recording + "-phone.csv").path))
    }

    /// #733 F07: a short ride's phone files held for Undo go with its held entry when the hold runs out.
    func testAHeldShortRidesPhoneFilesGoWhenTheHoldIsPurged() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        let id = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 3)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        XCTAssertEqual(model.rides.undoOffer?.rideId, id)
        let later = w0 + clock.nowMs + RideHold.keepMs + 1
        let purged = model.rides.queue.sync { model.rides.library?.hold.purge(nowWallMs: later) ?? [] }
        XCTAssertEqual(purged, [id])
        let all = (FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String]) ?? []
        XCTAssertFalse(all.contains { $0.contains(id) && $0.hasSuffix(".csv") }, "no phone file (or journal) of it anywhere")
    }

    func testStorageThatCantBeWrittenLeavesTheRideRecording() throws {
        // phone-rides is a file: the journal can't start (Android's storage error); the ride itself records.
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root.appendingPathComponent("phone-rides").path, contents: Data())
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        // The flags reach the main thread in a hand-back from the phone queue, after its failed journal start; wait for
        // that hand-back rather than one fixed 10 ms slice (GitHub's runner read [idle] once, Dec 3 2026, #762's run).
        settle { self.model.phone.flags != [.idle] }
        XCTAssertEqual(model.phone.statusNow(), "Phone sensor storage unavailable")
        XCTAssertEqual(model.phone.flags, [.storageError])
        XCTAssertNil(hardware.started, "no sensors without somewhere to write them")
        XCTAssertTrue(model.rides.recording)
    }

    // MARK: saving: a work reason (ScooterService.phoneSaving)

    /// Holds the phone queue: the next block queued (a stop's save) waits until the gate is signalled. While it's held,
    /// nothing here may drain the queue (settle does); `pump` only runs the main thread.
    private func holdPhoneQueue() -> DispatchSemaphore {
        let gate = DispatchSemaphore(value: 0)
        model.phone.queue.async { gate.wait() }
        return gate
    }

    private func pump(until done: () -> Bool, timeout: TimeInterval = 10) {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// A phone recording of its own (no scooter ride), so only the phone's save can hold the connection.
    private func phoneRecording(_ id: String) {
        model.phone.rideStarted(id, visible: true, simulating: false)
        settle { self.hardware.started != nil }
        XCTAssertTrue(model.phone.running)
    }

    func testAStopOutOfSightWaitsForThePhoneRidesSaveThenGoesAhead() throws {
        var holds = 0, released = 0
        model.holdBackgroundTime = { _ in holds += 1; return { released += 1 } }
        try openAndConnect()
        phoneRecording("phone-save-1")
        model.appVisible(false)
        XCTAssertEqual(holds, 1, "the ten-second stop's own time")
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        XCTAssertTrue(model.phone.isSaving)
        XCTAssertTrue(model.workReasons.phoneSaving)
        XCTAssertEqual(holds, 2, "the save takes background time of its own")
        clock.advance(20_000)
        XCTAssertEqual(model.connection?.phase, .ready, "the stop came due while the save ran: it waits (keepsServiceUp)")
        XCTAssertEqual(released, 1, "the stop's own time went with its cancelled deadline")
        gate.signal()
        pump { !self.model.phone.isSaving }
        XCTAssertFalse(model.workReasons.phoneSaving)
        // The policy runs once auto-record's look (queued at the save's end) is answered, under iOS's time.
        pump { self.model.connection?.phase == .closed }
        XCTAssertEqual(model.connection?.phase, .closed, "the save over, applyWorkPolicy ends the link")
        XCTAssertEqual(holds, 3, "the stop's, the save's, and the wait for the look")
        XCTAssertEqual(released, 3, "every hold let go")
        settle()
        XCTAssertEqual(events(try phoneText("phone-save-1")).last, "STOP", "the save finished: STOP written")
        clock.advance(60_000)
        XCTAssertEqual(holds, 3)
    }

    /// #885 r1 F01: iOS gives the save's end no time, or ends it before the rides' queue answers the save-end look: the
    /// work policy runs then, as the background stop's own time does, so the link isn't left open until a later wake.
    private func assertTheSavesEndPolicyRunsWithoutTheQueue(denied: Bool, _ id: String) throws {
        var holds = 0
        var expire: (() -> Void)?
        model.holdBackgroundTime = { expired in
            holds += 1
            if holds == 3 {
                if denied { return nil }
                expire = expired
            }
            return {}
        }
        try openAndConnect()
        phoneRecording(id)
        model.appVisible(false)
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        clock.advance(20_000)
        XCTAssertEqual(model.connection?.phase, .ready, "the save keeps it")
        // The rides' queue busy (a long read): the save-end look can't be answered yet.
        let ridesHeld = DispatchSemaphore(value: 0)
        var queueFree = false
        model.rides.queue.async { _ = ridesHeld.wait(timeout: .now() + 10); DispatchQueue.main.async { queueFree = true } }
        defer { ridesHeld.signal() }
        gate.signal()
        pump { !self.model.phone.isSaving }
        XCTAssertEqual(holds, 3, "the stop's, the save's, and the save end's")
        if !denied {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            XCTAssertEqual(model.connection?.phase, .ready, "time held: the policy waits for the look")
            try XCTUnwrap(expire)()
        }
        pump { self.model.connection?.phase == .closed }
        XCTAssertEqual(model.connection?.phase, .closed, denied ? "no time: the policy ran at once" : "time ended: the policy ran then")
        XCTAssertFalse(queueFree, "while the rides' queue was still busy")
        ridesHeld.signal()
    }

    func testTheSavesEndWithNoBackgroundTimeRunsThePolicyAtOnce() throws {
        try assertTheSavesEndPolicyRunsWithoutTheQueue(denied: true, "phone-save-11")
    }

    func testTheSavesEndPolicyRunsWhenItsBackgroundTimeEnds() throws {
        try assertTheSavesEndPolicyRunsWithoutTheQueue(denied: false, "phone-save-12")
    }

    /// #885 r1 F02: the save-end policy waits one more hop of the rides' queue, so a look queued right after its first
    /// (a new reading as the save ended), whose ride start reaches the main thread after the first hop's answer, is seen
    /// before the policy runs: a ride it starts keeps the link.
    func testTheSavesEndPolicyWaitsForALookQueuedAfterItsFirstHop() throws {
        model.holdBackgroundTime = { _ in {} }
        try openAndConnect()
        phoneRecording("phone-save-13")
        model.appVisible(false)
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        clock.advance(20_000)
        let ridesHeld = DispatchSemaphore(value: 0)
        model.rides.queue.async { _ = ridesHeld.wait(timeout: .now() + 10) }
        defer { ridesHeld.signal() }
        gate.signal()
        pump { !self.model.phone.isSaving } // the save-end look and its first hop wait behind the held queue
        // A look queued now, as a new reading queues one: its answer reaches the main thread from the queue.
        var phaseAtItsAnswer: ScooterConnection.Phase?
        model.rides.queue.async { DispatchQueue.main.async { phaseAtItsAnswer = self.model.connection?.phase } }
        ridesHeld.signal()
        pump { phaseAtItsAnswer != nil }
        XCTAssertEqual(phaseAtItsAnswer, .ready, "the policy hadn't run: a ride that look started would keep the link")
        pump { self.model.connection?.phase == .closed }
        XCTAssertEqual(model.connection?.phase, .closed, "then it ran")
    }

    /// #907 r1 F02: after its two hops the save-end policy waits for any automatic start still under way (queued later),
    /// so a ride it starts is published before the policy looks; with none under way it runs then.
    func testTheSavesEndPolicyWaitsForAnAutomaticStartUnderWay() throws {
        model.holdBackgroundTime = { _ in {} }
        try openAndConnect()
        phoneRecording("phone-save-14")
        model.appVisible(false)
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        clock.advance(20_000)
        let ridesHeld = DispatchSemaphore(value: 0)
        model.rides.queue.async { _ = ridesHeld.wait(timeout: .now() + 10) }
        defer { ridesHeld.signal() }
        gate.signal()
        pump { !self.model.phone.isSaving }
        // A look that could start a ride, queued after the save's end and not yet answered.
        model.rides.autoStartsUnderWay += 1
        ridesHeld.signal()
        // Two hops of the test's own, queued after the save end's: once they've run, so have the save end's (#911 r1 F03).
        var hopsDone = false
        model.rides.afterQueuedWork { self.model.rides.afterQueuedWork { hopsDone = true } }
        pump { hopsDone }
        XCTAssertTrue(hopsDone)
        XCTAssertEqual(model.connection?.phase, .ready, "the policy waits for the automatic start")
        model.rides.autoStartsUnderWay -= 1 // answered, no ride
        pump { self.model.connection?.phase == .closed }
        XCTAssertEqual(model.connection?.phase, .closed, "then it runs")
    }

    /// #907 r1 F01: iOS gives the save's end no time while auto-record's look is under way with the scooter moving: the
    /// policy waits for that look rather than pausing the link first, and the ride it starts keeps the link.
    func testNoTimeAtTheSavesEndStillLetsAMovingScooterStartItsRide() throws {
        settings.set(true, forKey: PrefsRegistry.App.autoRecordRides.name)
        settings.set(true, forKey: PrefsRegistry.App.autoRecordBackground.name)
        var deny = false
        model.holdBackgroundTime = { _ in deny ? nil : {} }
        try openAndConnect(visible: false)
        XCTAssertFalse(model.backgroundConnection)
        model.phone.rideStarted("phone-save-15", visible: false, simulating: false)
        settle { self.hardware.started != nil }
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        for _ in 0..<8 {
            odometer += 1
            transport.ride(speedTenths: 150, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.linkChanged()
            model.rides.drain()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        clock.advance(20_000)
        XCTAssertEqual(model.connection?.phase, .ready, "the save kept it")
        XCTAssertFalse(model.rides.recording)
        // Still riding as the save ends (a fresh reading), and iOS gives the save's end no time.
        odometer += 1
        transport.ride(speedTenths: 150, odometerTenths: odometer)
        clock.advance(500)
        deny = true
        gate.signal()
        pump { !self.model.phone.isSaving }
        pump { self.model.rides.drain(); return self.model.rides.recording }
        XCTAssertTrue(model.rides.recording, "the save end's look started the ride")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(model.connection?.phase, .ready, "no pause before it: the ride keeps the link")
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
    }

    /// #911 r1 F01: iOS gives the save's end no time and no start is likely: the policy pauses the link, then the link is
    /// looked at again (main's order), so Volt's own pause is seen, and riding off after it releases the rider's stop hold.
    func testNoTimeAtTheSavesEndSeesVoltsOwnPauseAndReleasesTheStopHold() throws {
        settings.set(true, forKey: PrefsRegistry.App.autoRecordRides.name)
        settings.set(true, forKey: PrefsRegistry.App.autoRecordBackground.name)
        var deny = false
        model.holdBackgroundTime = { _ in deny ? nil : {} }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.hardware.started != nil }
        ride(seconds: 30)
        model.appVisible(false)
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        XCTAssertEqual(model.rides.stop(), .stopped)
        XCTAssertTrue(model.rides.autoStartPolicy.recordHeld, "the rider's stop holds auto-record")
        clock.advance(20_000)
        XCTAssertEqual(model.connection?.phase, .ready, "the save keeps it")
        // With no time, iOS suspends Volt as soon as the save end's turn is over: nothing queued for the main thread
        // runs, the connection's own report of its pause included (AppModel.use's sink hop), before Volt is back in front
        // and connecting again. So only the save end itself can show the rides Volt's own pause.
        var pausedAtTheEnd: Bool?
        let wired = model.phone.onSavingChanged
        model.phone.onSavingChanged = { [unowned self] in
            wired?()
            guard !self.model.phone.isSaving, pausedAtTheEnd == nil else { return }
            pausedAtTheEnd = self.model.connection?.pausedInBackground
            deny = false
            self.clock.advance(60_000)
            self.model.appVisible(true)
        }
        deny = true
        gate.signal()
        pump { pausedAtTheEnd != nil }
        XCTAssertEqual(pausedAtTheEnd, true, "no time, no likely start: the policy paused the link")
        clock.advance(3_000)
        settle()
        XCTAssertEqual(model.connection?.phase, .ready)
        for _ in 0..<12 where !model.rides.recording {
            odometer += 1
            transport.ride(speedTenths: 150, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.linkChanged()
            settle()
        }
        XCTAssertTrue(model.rides.recording, "riding off after Volt's own pause ends the hold")
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
    }

    func testTheSaveAlwaysEndsWhateverItsWriteDoes() throws {
        var holds = 0, released = 0
        model.holdBackgroundTime = { _ in holds += 1; return { released += 1 } }
        try openAndConnect()
        phoneRecording("phone-save-2")
        model.appVisible(false)
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        // The folder goes away under the held save (a file in its place): whatever its last write does, the save ends.
        try FileManager.default.removeItem(at: root.appendingPathComponent("phone-rides"))
        FileManager.default.createFile(atPath: root.appendingPathComponent("phone-rides").path, contents: Data())
        clock.advance(20_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        gate.signal()
        pump { !self.model.phone.isSaving }
        XCTAssertEqual(model.phone.saving, 0, "the save ended")
        pump { self.model.connection?.phase == .closed && holds == released }
        XCTAssertEqual(model.connection?.phase, .closed)
        XCTAssertEqual(holds, released, "no background time is left held")
    }

    func testIOSEndingTheSavesTimeFirstLeavesNothingToRelease() throws {
        var expire: (() -> Void)?
        var released = 0
        model.holdBackgroundTime = { expired in expire = expired; return { released += 1 } }
        try openAndConnect()
        phoneRecording("phone-save-3")
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        expire?()
        gate.signal()
        pump { !self.model.phone.isSaving }
        XCTAssertEqual(model.phone.saving, 0)
        pump { released == 1 }
        XCTAssertEqual(released, 1, "only the wait for auto-record's look: iOS ended the save's time itself (not released twice)")
    }

    func testNoSaveWithoutARecordingAndTwoStopsCountTwice() throws {
        var holds = 0
        model.holdBackgroundTime = { _ in holds += 1; return {} }
        try openAndConnect()
        model.phone.rideStopped(discarded: nil)
        XCTAssertEqual(model.phone.saving, 0, "nothing recording: nothing to save (stopPhoneRecording's phoneRecorder null)")
        XCTAssertEqual(holds, 0)
        phoneRecording("phone-save-4")
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        model.phone.rideStarted("phone-save-5", visible: true, simulating: false)
        model.phone.rideStopped(discarded: nil)
        XCTAssertEqual(model.phone.saving, 2)
        XCTAssertEqual(holds, 1, "one hold while any save runs")
        gate.signal()
        pump { !self.model.phone.isSaving }
        XCTAssertEqual(model.phone.saving, 0)
    }

    func testAScooterChangeWaitsForTheSaveInAndroidsWords() throws {
        try openAndConnect()
        phoneRecording("phone-save-6")
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        XCTAssertEqual(model.scooterChangeUnavailable(), "Wait for the ride to finish saving")
        XCTAssertEqual(L.waitRideSaving, "Wait for the ride to finish saving")
        gate.signal()
        pump { !self.model.phone.isSaving }
        XCTAssertNil(model.scooterChangeUnavailable())
    }

    /// #854 r1: a cold launch into the Live Activity's Stop saves before the scene installs holdBackgroundTime: the save
    /// takes iOS's time itself.
    ///
    /// AppModel.phoneSavingTime is one static hook for every model in the process, so a save still finishing on another
    /// test's model can call it while this one runs (GitHub run 47536379241: holds 2 vs 1 under load). Only the calls made
    /// from this model's own save count: the stop itself and its saving-changed handler (where the wait after the save
    /// takes its time) are marked while they run. A call from anywhere else gets the hook that was installed, uncounted.
    func testASaveBeforeTheAppsHoldIsInstalledTakesItsOwnTime() throws {
        var holds = 0, released = 0, ours = 0
        let installed = AppModel.phoneSavingTime
        defer { AppModel.phoneSavingTime = installed }
        AppModel.phoneSavingTime = { expired in
            guard ours > 0 else { return installed?(expired) }
            holds += 1
            return { released += 1 }
        }
        XCTAssertNil(model.holdBackgroundTime)
        try openAndConnect()
        phoneRecording("phone-save-7")
        let handler = model.phone.onSavingChanged
        model.phone.onSavingChanged = { ours += 1; handler?(); ours -= 1 }
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        ours += 1
        model.phone.rideStopped(discarded: nil)
        ours -= 1
        // Another model's save reaching the shared hook meanwhile, as on GitHub's loaded runner: not this save's hold.
        let elsewhere = AppModel.phoneSavingTime?({})
        elsewhere?()
        XCTAssertEqual(holds, 1, "its own background task")
        gate.signal()
        pump { !self.model.phone.isSaving && holds == released }
        XCTAssertEqual(holds, 2, "and the wait for auto-record's look after it, the same way")
        XCTAssertEqual(released, 2)
    }

    /// #854 r1: startRide refuses while the last ride's phone files are written, in Android's words.
    func testARideStartWaitsForTheLastRidesSave() throws {
        try openAndConnect()
        phoneRecording("phone-save-8")
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        XCTAssertEqual(model.rides.start(), .finishing)
        XCTAssertFalse(model.rides.recording)
        XCTAssertEqual(RideController.words(.finishing), "Finishing the previous ride")
        gate.signal()
        pump { !self.model.phone.isSaving }
        XCTAssertEqual(model.rides.start(), .started)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
    }

    /// #866 r1: out of sight with Background connection off, the save's end lets auto-record's look start the ride
    /// before the work policy runs, so the started ride keeps the connection (it never pauses first).
    /// #885 r1 F03: the Ride page's Record tile and All rides' Start recording follow the phone's save through their
    /// parents, which watch AppModel: the save's end publishes AppModel alone (no rides change), and both redraw ready
    /// to start. Read inside the children, the value went stale: SwiftUI skipped them, their inputs unchanged.
    func testTheRecordTileAndCardFollowTheSaveWithNoRidesPublish() throws {
        try openAndConnect()
        var looks: [RideRecordLook] = [], cards: [Bool] = []
        RecordTile.drawn = { looks.append($0) }
        AllRidesRecordCard.drawn = { cards.append($0) }
        defer { RecordTile.drawn = nil; AllRidesRecordCard.drawn = nil }
        // Only AppModel publishes the save's changes here (AppModel+Rides.wirePhoneSaving also runs the policy and the
        // link look, which may publish rides).
        model.phone.onSavingChanged = { [unowned self] in self.model.objectWillChange.send() }
        var pageLoadStarted = false
        let loadWatch = model.rides.$loadStartedMs.dropFirst().sink { if $0 >= 0 { pageLoadStarted = true } }
        defer { loadWatch.cancel() }
        var windows: [UIWindow] = []
        defer { windows.forEach { $0.isHidden = true; $0.rootViewController = nil } }
        for page in [AnyView(RidePageView()), AnyView(AllRidesView())] {
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            window.rootViewController = UIHostingController(rootView: page.environmentObject(model).environmentObject(RidingHost())
                .environmentObject(Router()))
            window.makeKeyAndVisible()
            windows.append(window)
        }
        pump(until: { looks.last == .start && cards.last == true })
        XCTAssertEqual(looks.last, .start)
        XCTAssertEqual(cards.last, true, "connected, storage ready: Start recording")
        // All rides' own load (its onAppear: loadRecent, then measureStorage's count on the background-priority list
        // queue) publishes the rides on its own schedule, late on a busy runner. It's let finish first, so the save end's
        // window below holds nothing else that publishes the rides.
        quietRides(after: { pageLoadStarted })
        phoneRecording("tile-save")
        let gate = holdPhoneQueue()
        model.phone.rideStopped(discarded: nil)
        XCTAssertTrue(model.phone.isSaving)
        pump(until: { looks.last == .saving && cards.last == false })
        XCTAssertEqual(looks.last, .saving, "dim, Saving phone sensors…")
        XCTAssertEqual(cards.last, false)
        quietRides()
        var ridesPublished = 0
        let watch = model.rides.objectWillChange.sink { _ in ridesPublished += 1 }
        defer { watch.cancel() }
        gate.signal()
        pump(until: { !self.model.phone.isSaving && looks.last == .start && cards.last == true })
        XCTAssertFalse(model.phone.isSaving)
        XCTAssertEqual(ridesPublished, 0, "the rides published nothing: AppModel alone")
        XCTAssertEqual(looks.last, .start, "the tile is ready to start again")
        XCTAssertEqual(cards.last, true, "and so is All rides' Start recording")
    }

    /// Lets the rides' own background work finish and reach the main thread: a load once `started` says it has begun
    /// (the rides list's), then the rides' queue and the list queue (the storage count, thumbnails), then one main-thread
    /// hop behind whatever they handed back.
    private func quietRides(after started: @escaping () -> Bool = { true }) {
        pump(until: { started() && self.model.rides.loadStartedMs < 0 })
        XCTAssertTrue(started(), "the rides list's load began")
        XCTAssertLessThan(model.rides.loadStartedMs, 0, "and finished")
        model.rides.drain()
        RideController.listQueue.sync {}
        var hopped = false
        DispatchQueue.main.async { hopped = true }
        pump(until: { hopped })
        XCTAssertLessThan(model.rides.loadStartedMs, 0, "no load started again")
    }

    func testOutOfSightTheSavesEndStartsTheRideBeforeAnyStop() throws {
        settings.set(true, forKey: PrefsRegistry.App.autoRecordRides.name)
        settings.set(true, forKey: PrefsRegistry.App.autoRecordBackground.name)
        model.holdBackgroundTime = { _ in {} }
        try openAndConnect(visible: false)
        XCTAssertFalse(model.backgroundConnection)
        model.phone.rideStarted("phone-save-10", visible: false, simulating: false)
        settle { self.hardware.started != nil }
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        for _ in 0..<8 {
            odometer += 1
            transport.ride(speedTenths: 150, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.linkChanged()
            model.rides.drain()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        clock.advance(20_000)
        XCTAssertEqual(model.connection?.phase, .ready, "the save kept it (the ten-second stop came due)")
        XCTAssertFalse(model.rides.recording)
        // Still riding when the save ends: a fresh reading (AutoStartPolicy.speedFreshMs), no look of its own.
        odometer += 1
        transport.ride(speedTenths: 150, odometerTenths: odometer)
        clock.advance(500)
        gate.signal()
        pump { !self.model.phone.isSaving }
        pump { self.model.rides.drain(); return self.model.rides.recording }
        XCTAssertTrue(model.rides.recording, "the save's end looked and started the ride")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(model.connection?.phase, .ready, "and the ride keeps the connection: no pause before it")
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
    }

    /// #854 r1: movement seen during the save starts the ride once it's done, without waiting for another reading.
    func testAutoRecordHeldByTheSaveStartsWhenItEnds() throws {
        settings.set(true, forKey: PrefsRegistry.App.autoRecordRides.name)
        try openAndConnect()
        phoneRecording("phone-save-9")
        let gate = holdPhoneQueue()
        defer { gate.signal() }
        model.phone.rideStopped(discarded: nil)
        for _ in 0..<8 {
            odometer += 1
            transport.ride(speedTenths: 150, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.linkChanged()
            model.rides.drain()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertFalse(model.rides.recording, "the save holds auto-record (AutoStartPolicy: !phoneSaving)")
        gate.signal()
        pump { !self.model.phone.isSaving }
        pump { self.model.rides.drain(); return self.model.rides.recording }
        XCTAssertTrue(model.rides.recording, "the save's end looked at the link again")
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
    }

    // MARK: asking, settings

    /// #754 F03: About's Location row asks while iOS never has, even with the GPS route off (automatic recording never
    /// asks, and iOS lists no Location switch until it has); once asked, the row opens iOS's Settings instead.
    func testAboutsLocationRowAsksWhileIOSNeverHas() {
        hardware.locationUndecided = true
        hardware.locationPermitted = false
        settings.set(false, forKey: PrefsRegistry.App.phoneGps.name)
        var answered = 0
        XCTAssertTrue(model.phone.askLocationFromAbout { answered += 1 })
        XCTAssertEqual(hardware.asks, 1)
        XCTAssertEqual(answered, 1)
        XCTAssertFalse(model.phone.askLocationFromAbout { answered += 1 }, "asked once: Settings from now on")
        XCTAssertEqual(hardware.asks, 1)
        XCTAssertEqual(answered, 1)
    }

    func testTheRidersTapAsksForLocationOnceAndOnlyWithGpsRouteOn() {
        hardware.locationUndecided = true
        hardware.locationPermitted = false
        settings.set(false, forKey: PrefsRegistry.App.phoneGps.name)
        var ran = 0
        model.phone.askLocationIfNeeded { ran += 1 }
        XCTAssertEqual(hardware.asks, 0, "GPS route off: nothing to ask")
        settings.set(true, forKey: PrefsRegistry.App.phoneGps.name)
        model.phone.askLocationIfNeeded { ran += 1 }
        model.phone.askLocationIfNeeded { ran += 1 }
        XCTAssertEqual(hardware.asks, 1, "asked once; answered, never again")
        XCTAssertEqual(ran, 3, "the start goes ahead after the answer either way")
    }

    /// #733 F03: every start from the rider's own tap asks for location first (Home's Record as the Ride page's Start),
    /// so the ride starts with its route; auto-record can't ask, so Recording settings says location isn't allowed.
    func testEveryManualStartAsksForLocationAndSettingsShowWhatAutoRecordCant() throws {
        settings.set(true, forKey: Notices.promptedKey)
        hardware.locationUndecided = true
        hardware.locationPermitted = false
        XCTAssertTrue(PhoneSensorsSection.needsLocation(hardware), "never asked: needs location")
        XCTAssertEqual(PhoneSensorsSection.gpsCaption(gps: true, needsLocation: true), L.locationNotGranted)
        XCTAssertEqual(PhoneSensorsSection.gpsCaption(gps: false, needsLocation: true), L.gpsRouteSub)
        XCTAssertEqual(PhoneSensorsSection.gpsCaption(gps: true, needsLocation: false), L.gpsRouteSub)
        try openAndConnect()
        // Home's Record.
        CleanHomeQuickLogic.perform(HomeQuickActions.record, connection: try XCTUnwrap(model.connection), rides: model.rides, open: { _ in })
        settle { self.hardware.started != nil }
        XCTAssertEqual(hardware.asks, 1, "Home's Record asked")
        XCTAssertTrue(model.rides.recording)
        XCTAssertEqual(hardware.started?.location, true, "allowed from that tap: the ride has its route")
        XCTAssertFalse(PhoneSensorsSection.needsLocation(hardware))
        CleanHomeQuickLogic.perform(HomeQuickActions.record, connection: try XCTUnwrap(model.connection), rides: model.rides, open: { _ in })
        settle()
        XCTAssertFalse(model.rides.recording, "the second tap stops, nothing asked")
        model.awaitPhoneSaved() // the stop's phone save is over before the next start (#866's gate)
        XCTAssertEqual(hardware.asks, 1)
        // The Ride page's Start, location never asked again on this phone (another install's state).
        hardware.locationUndecided = true
        hardware.locationPermitted = false
        hardware.askAnswer = false
        RidePageContent.recordTapped(model)
        settle { self.hardware.started != nil }
        XCTAssertEqual(hardware.asks, 2, "the Ride page's Start asked")
        XCTAssertTrue(model.rides.recording, "refused: the ride starts anyway, without its route")
        XCTAssertEqual(hardware.started?.location, false)
        XCTAssertTrue(PhoneSensorsSection.needsLocation(hardware))
    }

    func testTheRecordingSettingsNamesAndDefaults() {
        XCTAssertEqual(PrefsRegistry.App.phoneGps.name, "phone_gps")
        XCTAssertEqual(PrefsRegistry.App.phoneMotion.name, "phone_motion")
        XCTAssertEqual(PrefsRegistry.App.phoneGps.defaultValue, true)
        XCTAssertEqual(PrefsRegistry.App.phoneMotion.defaultValue, true)
        XCTAssertEqual(L.recordingSettings, "Recording settings")
        XCTAssertEqual(L.phoneSensors, "Phone sensors")
        XCTAssertEqual(L.gpsRoute, "GPS route")
        XCTAssertEqual(L.gpsRouteSub, "Only while recording")
        XCTAssertEqual(L.barometerElevation, "Barometer elevation")
        XCTAssertEqual(L.barometerAuto, "Auto")
        XCTAssertEqual(L.barometerGps, "GPS altitude")
        XCTAssertEqual(L.motionSensors, "Motion sensors")
        XCTAssertEqual(L.labBadge, "LAB")
        XCTAssertEqual(L.switchExperimental(L.motionSensors), "Motion sensors, experimental")
        XCTAssertEqual(L.nextRide, "Next ride")
        XCTAssertEqual(L.locationNotGranted, "Location permission not granted")
    }
}
