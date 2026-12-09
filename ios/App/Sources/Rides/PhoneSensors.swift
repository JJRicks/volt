// The phone's own sensors in a ride (Android's PhoneRideRecorder and ScooterService's startPhoneRecording,
// stopPhoneRecording, discardPhoneRide and recordPhoneTelemetry): the GPS route, the barometer and motion, written beside
// the ride's journal into Application Support/phone-rides (Android's files/phone-rides) by VoltKit's PhoneRideJournal,
// with PhoneRideRecorderCore's filters, rates and once-a-second flush.
//
// Threads: the journal and the core live on one serial queue (`queue`, utility priority, Android's "Volt-phone-ride"
// thread) and are touched nowhere else. The sensors (PhoneSensorHardware) are started and stopped on the main thread and
// hand every sample to the queue. The ride controller calls rideStarted and rideStopped on the main thread.
//
// When it records (Android's rules): from a ride's start (Start, auto-record, or a ride recovered at launch, as a
// restarted Android service starts it again) to its stop, a simulated ride's too (iPhone-only: App Review sees the
// background location without a scooter; Android never records while simulating). GPS only when the GPS route switch is
// on, Volt is on screen at the start and location is allowed (When In Use; Volt never asks for Always): a ride that
// starts out of sight records the barometer and motion without a route, as Android's does. Once started, GPS goes on
// with the phone locked (the location background mode and iOS's blue indicator, Android's foreground-service notice).
// A ride recovered at launch continues its phone journal after a GAP (PhoneRideJournal.start).
//
// Privacy: a fix goes only into the ride's own phone journal. Nothing here logs, and no position leaves this file but
// through the journal.

import CoreLocation
import CoreMotion
import Foundation
import VoltKit

/// The phone's sensors as the recorder uses them (a double in tests). Main thread.
protocol PhoneSensorHardware: AnyObject {
    /// Location allowed (When In Use or Always).
    var locationPermitted: Bool { get }
    /// Location not asked yet: the rider's tap may ask.
    var locationUndecided: Bool { get }
    var hasBarometer: Bool { get }
    /// CMDeviceMotion (gravity and the rider's own acceleration apart), else only the raw accelerometer, else none.
    var motion: PhoneMotionKind { get }
    /// The phone's location services (off queue: CoreLocation asks it not be read on the main thread).
    func locationServicesOn() -> Bool
    /// Asks When In Use once; `answered` runs on the main thread with whether location is allowed.
    func askLocation(_ answered: @escaping (Bool) -> Void)
    func start(location: Bool, pressure: Bool, motion: Bool, sink: PhoneSensorSink)
    /// Location alone, for a ride already recording the rest (a recovered ride back on screen).
    func startLocation(sink: PhoneSensorSink)
    func stop()
}

enum PhoneMotionKind { case device, rawOnly, none }

/// Where the sensors deliver (any thread).
protocol PhoneSensorSink: AnyObject {
    func fix(_ fix: PhoneRideRecorderCore.Fix)
    func locationLost()
    func locationBack()
    func pressure(kPa: Double, monoMs: Int64)
    func motion(_ sample: PhoneRideRecorderCore.Motion)
}

final class PhoneSensors: ObservableObject, PhoneSensorSink {
    let queue = DispatchQueue(label: "com.jjricks.volt.phone-ride", qos: .utility)
    private let clock: SessionScheduler
    private let settings: UserDefaults
    private(set) var hardware: PhoneSensorHardware
    #if DEBUG
    /// Renders only: a stand-in for the phone's sensors (RenderPhoneHardware), set before anything records.
    func useRenderHardware(_ stand: PhoneSensorHardware) { hardware = stand }
    #endif
    /// Queue-only.
    private var journal: PhoneRideJournal?
    private var core: PhoneRideRecorderCore?
    private var rideId: String?
    private var flushTimer: DispatchSourceTimer?
    /// The folder: Application Support/phone-rides.
    let directory: URL
    /// The wall clock (System.currentTimeMillis); tests tie it to their manual clock.
    var wallClock: () -> Int64 = { RideController.wallMs() }
    /// Tests: no flush timer (they call flushNow on their own clock).
    var timerFlushes = true

    /// What the live card's sensor icons would say (PhoneRideRecorder.statusFlags), refreshed with each flush; Android's
    /// final flags after a stop. Main thread.
    @Published private(set) var flags: Set<PhoneRideRecorderCore.StatusFlag> = [.idle]
    /// Motion samples came in the last two seconds (the live card's motion icon: green, else orange), with `flags`.
    @Published private(set) var motionArriving = false
    /// Recording, and the ride's id (main thread).
    @Published private(set) var running = false
    private var mainRideId: String?
    /// Stops still writing their last batch and STOP (ScooterService.phoneSavingCount; main thread). Up in rideStopped
    /// before its queue work, down on the main thread once that work is over, whatever happened in it (a failed write,
    /// a ride with nothing to write), so it always comes back down. Read by the work reasons (phoneSaving), the scooter
    /// change refusal, riding mode's Record and auto-record.
    @Published private(set) var saving = 0
    var isSaving: Bool { saving > 0 }
    /// AppModel: `saving` changed, so the work policy runs again (a stop waiting for the save goes ahead once it's done).
    var onSavingChanged: (() -> Void)?
    /// iOS's background time while a save runs (AppModel.holdBackgroundTime, as a ride's countdown takes it), so a stop
    /// made out of sight isn't suspended mid-write; let go when the last save ends, or when iOS ends it first.
    var backgroundTime: () -> ((@escaping () -> Void) -> (() -> Void)?)? = { nil }
    private var releaseBackgroundTime: (() -> Void)?

    init(root: URL, settings: UserDefaults, clock: SessionScheduler, hardware: PhoneSensorHardware) {
        self.clock = clock
        self.settings = settings
        self.hardware = hardware
        directory = root.appendingPathComponent("phone-rides", isDirectory: true)
    }

    private func setting(_ pref: Pref<Bool>) -> Bool {
        settings.object(forKey: pref.name) as? Bool ?? pref.defaultValue ?? true
    }

    // MARK: start and stop (ScooterService.startPhoneRecording, stopPhoneRecording)

    /// A ride started or was recovered, a simulated one too (the phone's own sensors are real either way). `visible`: Volt
    /// on screen (GPS starts only then).
    func rideStarted(_ id: String, visible: Bool) {
        guard !running else { return }
        running = true
        mainRideId = id
        let permitted = hardware.locationPermitted
        let gps = setting(PrefsRegistry.App.phoneGps) && visible && permitted
        let motionOn = setting(PrefsRegistry.App.phoneMotion)
        let pressure = hardware.hasBarometer
        let kind = hardware.motion
        let now = clock.nowMs, wall = wallClock()
        queue.async { [self] in
            let made = PhoneRideRecorderCore()
            core = made
            rideId = id
            do {
                let j = try journal ?? PhoneRideJournal(directory: directory)
                journal = j
                try j.start(id, wallMs: wall, monoMs: now)
            } catch {
                made.storageFailed()
                publish()
                return
            }
            let locationOn = gps && hardware.locationServicesOn()
            made.started(gpsEnabled: gps, permitted: permitted, locationOn: locationOn, pressure: pressure,
                         motionEnabled: motionOn, linear: kind == .device, raw: kind != .none)
            let wantLocation = made.locationActive, wantMotion = motionOn && kind != .none
            DispatchQueue.main.async { [self] in
                guard running, mainRideId == id else { return }
                hardware.start(location: wantLocation, pressure: pressure, motion: wantMotion, sink: self)
            }
            startFlushing()
            publish()
        }
    }

    /// The ride stopped: sensors off, the last batch and STOP written. A ride too short to keep (`discarded`) takes its
    /// phone files to its held entry for Undo (`hold`), else they go (discardPhoneRide).
    func rideStopped(discarded: String?, hold: ((String, [URL]) -> Bool)? = nil) {
        guard running else {
            // A ride this run never recorded the phone for (one a recovery ended at launch) still takes its phone files
            // with it when it is discarded: held for Undo, else removed, never left without a ride (#1028 r2 F02).
            if let id = discarded { let urls = self.files(id); queue.async { Self.discard(id, urls, hold) } }
            return
        }
        running = false
        mainRideId = nil
        hardware.stop()
        let now = clock.nowMs, wall = wallClock()
        savingStarted()
        queue.async { [self] in
            // However this block ends, the save is over: the count comes back down on the main thread.
            defer { DispatchQueue.main.async { [self] in savingEnded() } }
            stopFlushing()
            if let core, let journal, let id = rideId, core.active {
                core.stopping()
                write(core.takeBatch(wallMs: wall, monoMs: now))
                do { try journal.stop(id, wallMs: wall, monoMs: now) } catch { core.writeFailed(wallMs: wall, monoMs: now) }
                core.stopped()
            }
            if let id = discarded { Self.discard(id, files(id), hold) }
            publish()
            rideId = nil
        }
    }

    private func savingStarted() {
        saving += 1
        if releaseBackgroundTime == nil, let hold = backgroundTime() {
            // iOS ends the time itself after this handler (VoltApp.holdBackgroundTime); the write goes on when it can.
            releaseBackgroundTime = hold { [weak self] in self?.releaseBackgroundTime = nil }
        }
        onSavingChanged?()
    }

    private func savingEnded() {
        saving = max(0, saving - 1)
        if saving == 0, let release = releaseBackgroundTime {
            releaseBackgroundTime = nil
            release()
        }
        onSavingChanged?()
    }

    /// A recording ride that started (or was recovered) out of sight, back on screen with GPS route on and location
    /// allowed: its route starts now (iPhone: a ride iOS relaunched in the background would otherwise run without one).
    func cameOnScreen() {
        guard running, let id = mainRideId, setting(PrefsRegistry.App.phoneGps), hardware.locationPermitted else { return }
        queue.async { [self] in
            guard let core, core.active, !core.locationActive, rideId == id else { return }
            core.locationResumed(locationOn: hardware.locationServicesOn())
            publish()
            guard core.locationActive else { return }
            DispatchQueue.main.async { [self] in
                guard running, mainRideId == id else { return }
                hardware.startLocation(sink: self)
            }
        }
    }

    /// RidesScreen.confirmDelete's phoneRides.delete: a saved ride's phone files (its route and motion), before the ride
    /// itself. False (nothing deleted) for the ride still recording, or when a file can't be removed.
    func delete(_ id: String) -> Bool {
        guard PhoneRideJournal.valid(id) else { return false }
        return queue.sync { () -> Bool in
            if rideId == id, core?.active == true { return false }
            for url in files(id) where FileManager.default.fileExists(atPath: url.path) {
                do { try FileManager.default.removeItem(at: url) } catch { return false }
            }
            return true
        }
    }

    /// Queue-only. A discarded ride's phone files: into its Undo hold (`hold`), else removed.
    private static func discard(_ id: String, _ files: [URL], _ hold: ((String, [URL]) -> Bool)?) {
        guard !files.isEmpty, !(hold?(id, files) ?? false) else { return }
        for url in files where FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.removeItem(at: url) }
    }

    /// The phone files of a ride (Undo puts them back beside its journal).
    func files(_ id: String) -> [URL] {
        guard PhoneRideJournal.valid(id) else { return [] }
        return [directory.appendingPathComponent(id + "-phone.csv"), directory.appendingPathComponent(id + "-motion.csv")]
    }

    /// Waits for the queue (tests; Undo, so a stop still finishing has moved the files first).
    func drain() { queue.sync {} }

    // MARK: the scooter's readings (recordPhoneTelemetry, each record step)

    func telemetry(wallMs: Int64, nowMono: Int64, recordsReadings: Bool, metrics: [Metric]) {
        guard running else { return }
        queue.async { [self] in core?.telemetry(wallMs: wallMs, nowMono: nowMono, recordsReadings: recordsReadings, metrics: metrics) }
    }

    // MARK: the sensors (any thread)

    func fix(_ fix: PhoneRideRecorderCore.Fix) {
        let now = clock.nowMs
        queue.async { [self] in core?.location(fix, nowMono: now) }
    }

    func locationLost() {
        let now = clock.nowMs, wall = wallClock()
        queue.async { [self] in core?.locationLost(wallMs: wall, monoMs: now); publish() }
    }

    func locationBack() { queue.async { [self] in core?.locationServicesOn(); publish() } }

    func pressure(kPa: Double, monoMs: Int64) {
        let wall = wallClock()
        queue.async { [self] in core?.pressure(kPa: kPa, wallMs: wall, monoMs: monoMs) }
    }

    func motion(_ sample: PhoneRideRecorderCore.Motion) {
        queue.async { [self] in
            guard let core else { return }
            core.motion(sample)
            // Android's defensive cap: past 1 MB of motion, flush now.
            if core.motionBuffered > 1024 * 1024 { flushNow() }
        }
    }

    // MARK: the flush (queue)

    private func startFlushing() {
        guard timerFlushes else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.flushNow() }
        timer.resume()
        flushTimer = timer
    }

    private func stopFlushing() {
        flushTimer?.cancel()
        flushTimer = nil
    }

    /// Queue: one flush (the 1 s timer's; tests call it through flush()).
    private func flushNow() {
        guard let core, core.active else { return }
        write(core.takeBatch(wallMs: wallClock(), monoMs: clock.nowMs))
        publish()
    }

    /// One flush on the queue, waited for (the app going away; tests).
    func flush() { queue.sync { flushNow() } }

    /// PhoneRideRecorder.status() now, in Android's English (tests and the STATE notes; screens use flags).
    func statusNow() -> String {
        queue.sync { (core ?? PhoneRideRecorderCore()).status(nowMono: clock.nowMs) }
    }

    private func write(_ batch: (journal: String, motion: String)) {
        guard let core, let journal, let id = rideId else { return }
        do { try journal.appendBatch(id, journal: batch.journal, motion: batch.motion) }
        catch { core.writeFailed(wallMs: wallClock(), monoMs: clock.nowMs) }
    }

    private func publish() {
        guard let core else { return }
        let now = clock.nowMs
        let set = core.statusFlags(nowMono: now)
        let arriving = core.motionArriving(nowMono: now)
        DispatchQueue.main.async { [self] in
            flags = set
            motionArriving = arriving
        }
    }

    // MARK: the rider's ask (When In Use, from a tap)

    /// From the rider's own tap (the GPS route switch turned on, or Start with GPS route on): asks for location when it
    /// was never asked, then runs `then` (on the main thread) with the answer; else runs it at once.
    func askLocationIfNeeded(_ then: @escaping () -> Void) {
        guard setting(PrefsRegistry.App.phoneGps), hardware.locationUndecided else { then(); return }
        hardware.askLocation { _ in then() }
    }

    /// About & permissions' Location row: iOS's prompt while iOS has never asked, whatever the GPS route setting (iOS
    /// lists no Location switch for Volt until it has asked once, and automatic recording never asks). True when it
    /// asked; `answered` runs after the answer. False: iOS has asked before, and the row opens iOS's Settings instead.
    @discardableResult
    func askLocationFromAbout(_ answered: @escaping () -> Void) -> Bool {
        guard hardware.locationUndecided else { return false }
        hardware.askLocation { _ in answered() }
        return true
    }
}

// MARK: the iPhone's sensors

/// CoreLocation, CMAltimeter and CMMotionManager, converted for PhoneRideRecorderCore. Main thread (the location manager
/// is made and driven here; its callbacks come here).
final class DevicePhoneSensors: NSObject, PhoneSensorHardware, CLLocationManagerDelegate {
    private let clock: SessionScheduler
    private lazy var location = CLLocationManager()
    private let altimeter = CMAltimeter()
    private let motionManager = CMMotionManager()
    private let sensorQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.jjricks.volt.phone-sensors"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .utility
        return q
    }()
    private weak var sink: PhoneSensorSink?
    private var locating = false
    private var lost = false
    private var asked: [(Bool) -> Void] = []

    init(clock: SessionScheduler) {
        self.clock = clock
        super.init()
    }

    var locationPermitted: Bool {
        let s = location.authorizationStatus
        return s == .authorizedWhenInUse || s == .authorizedAlways
    }

    var locationUndecided: Bool { location.authorizationStatus == .notDetermined }
    var hasBarometer: Bool { CMAltimeter.isRelativeAltitudeAvailable() }
    var motion: PhoneMotionKind {
        motionManager.isDeviceMotionAvailable ? .device : motionManager.isAccelerometerAvailable ? .rawOnly : .none
    }

    func locationServicesOn() -> Bool { CLLocationManager.locationServicesEnabled() }

    func askLocation(_ answered: @escaping (Bool) -> Void) {
        location.delegate = self
        asked.append(answered)
        location.requestWhenInUseAuthorization()
    }

    func start(location wantLocation: Bool, pressure: Bool, motion wantMotion: Bool, sink: PhoneSensorSink) {
        self.sink = sink
        if wantLocation { startLocation(sink: sink) }
        if pressure {
            altimeter.startRelativeAltitudeUpdates(to: sensorQueue) { [weak self] data, _ in
                guard let self, let data else { return }
                self.sink?.pressure(kPa: data.pressure.doubleValue, monoMs: self.mono(data.timestamp))
            }
        }
        if wantMotion { startMotion() }
    }

    func startLocation(sink: PhoneSensorSink) {
        self.sink = sink
        guard !locating else { return }
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.distanceFilter = kCLDistanceFilterNone
        location.activityType = .otherNavigation
        location.pausesLocationUpdatesAutomatically = false
        location.allowsBackgroundLocationUpdates = true
        location.showsBackgroundLocationIndicator = true
        locating = true
        lost = false
        location.startUpdatingLocation()
    }

    private func startMotion() {
        // Android's 50 000 µs.
        if motionManager.isDeviceMotionAvailable {
            motionManager.deviceMotionUpdateInterval = 0.05
            let north = CMMotionManager.availableAttitudeReferenceFrames().contains(.xMagneticNorthZVertical)
            motionManager.startDeviceMotionUpdates(using: north ? .xMagneticNorthZVertical : .xArbitraryZVertical, to: sensorQueue) { [weak self] m, _ in
                guard let self, let m else { return }
                let q = m.attitude.quaternion
                // Only an attitude tied to north gives an earth frame (east, north, up).
                let attitude: (x: Double, y: Double, z: Double, w: Double)? = north ? (q.x, q.y, q.z, q.w) : nil
                self.sink?.motion(.init(monoMs: self.mono(m.timestamp), gravity: (m.gravity.x, m.gravity.y, m.gravity.z),
                                        user: (m.userAcceleration.x, m.userAcceleration.y, m.userAcceleration.z),
                                        quaternion: attitude, calibration: Int(m.magneticField.accuracy.rawValue)))
            }
        } else if motionManager.isAccelerometerAvailable {
            motionManager.accelerometerUpdateInterval = 0.05
            motionManager.startAccelerometerUpdates(to: sensorQueue) { [weak self] a, _ in
                guard let self, let a else { return }
                self.sink?.motion(.init(monoMs: self.mono(a.timestamp), gravity: (a.acceleration.x, a.acceleration.y, a.acceleration.z),
                                        user: (0, 0, 0), quaternion: nil, calibration: -1))
            }
        }
    }

    func stop() {
        if locating {
            location.stopUpdatingLocation()
            location.allowsBackgroundLocationUpdates = false
            locating = false
        }
        altimeter.stopRelativeAltitudeUpdates()
        motionManager.stopDeviceMotionUpdates()
        motionManager.stopAccelerometerUpdates()
        sink = nil
    }

    /// A sensor's own time (seconds since boot, the clock systemUptime reads) on the session clock.
    private func mono(_ timestamp: TimeInterval) -> Int64 {
        clock.nowMs - Int64(((ProcessInfo.processInfo.systemUptime - timestamp) * 1000).rounded())
    }

    // MARK: CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard locating, let sink else { return }
        let wallNow = RideController.wallMs(), now = clock.nowMs
        for l in locations {
            let wall = Int64((l.timestamp.timeIntervalSince1970 * 1000).rounded(.down))
            sink.fix(.init(wallMs: wall, monoMs: now - (wallNow - wall), latitude: l.coordinate.latitude, longitude: l.coordinate.longitude,
                           horizontalAccuracy: l.horizontalAccuracy, speed: l.speed, speedAccuracy: l.speedAccuracy,
                           altitude: l.ellipsoidalAltitude, verticalAccuracy: l.verticalAccuracy))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Denied mid-ride: Android's onProviderDisabled. A passing failure to find a fix is just no fix.
        if locating, (error as? CLError)?.code == .denied { lose() }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status != .notDetermined, !asked.isEmpty {
            let answers = asked
            asked = []
            let allowed = locationPermitted
            answers.forEach { $0(allowed) }
        }
        guard locating else { return }
        if locationPermitted { if lost { lost = false; sink?.locationBack() } } else { lose() }
    }

    private func lose() {
        guard !lost else { return }
        lost = true
        sink?.locationLost()
    }
}
