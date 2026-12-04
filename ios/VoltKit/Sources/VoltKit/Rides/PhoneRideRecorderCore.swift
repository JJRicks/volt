// Android's PhoneRideRecorder without its sensors: what each GPS fix, pressure reading, motion sample and scooter reading
// becomes in the phone journal, the once-a-second flush (a MOTION summary row, then the batch; a failed write leaves a
// GAP boundary), and the status a screen shows. The app feeds it from CoreLocation and CoreMotion on one serial queue;
// times are the session clock's (Android's elapsedRealtime: sleep-inclusive), wall times the fix's own.
//
// Where the iPhone's sensors differ (the values are converted here, so the files read as Android's):
// - a fix's accuracy is CoreLocation's horizontal accuracy (negative: no accuracy, rejected as Android rejects a fix
//   without one); speed, speed accuracy and altitude are left out when CoreLocation marks them invalid; altitude is
//   ellipsoidal (Android's Location.getAltitude is WGS84 too);
// - pressure comes in kPa (CMAltimeter) and is written in hPa (Android's TYPE_PRESSURE);
// - motion is one CMDeviceMotion sample (gravity, user acceleration and attitude together, in g and relative to
//   magnetic north with z up): written in Android's axes and units (m/s², accelerometer sign: +g up at rest; the earth
//   frame east, north, up; the rotation quaternion in that frame);
// - Android writes its sensors' floats with Float.toString; the iPhone's values are doubles and are written with
//   Double.toString (the reader takes either).

import Foundation

public final class PhoneRideRecorderCore {
    /// PhoneRideRecorder.Gps: each state's English (status()'s words).
    public enum Gps: String, Equatable, Sendable {
        case off = "GPS off", starting = "Starting phone sensors", waiting = "Waiting for GPS", locationOff = "Location is off"
        case unavailable = "GPS unavailable", permissionUnavailable = "GPS permission unavailable"
        case noPermission = "Location permission not granted", recording = "GPS recording", signalLost = "GPS signal lost"
        case signalUnavailable = "GPS signal unavailable"
    }

    /// PhoneRideRecorder.StatusFlag.
    public enum StatusFlag: Equatable, Hashable, Sendable {
        case storageError, saving, idle, gps(Gps), barometer, motionExperimental, motionRaw, motionUnavailable
    }

    /// One CoreLocation fix, as the app reads it.
    public struct Fix: Equatable, Sendable {
        public var wallMs: Int64, monoMs: Int64
        public var latitude: Double, longitude: Double
        /// CLLocation.horizontalAccuracy (negative: invalid).
        public var horizontalAccuracy: Double
        /// CLLocation.speed and speedAccuracy (negative: invalid).
        public var speed: Double, speedAccuracy: Double
        /// CLLocation.ellipsoidalAltitude and verticalAccuracy (verticalAccuracy not positive: no altitude).
        public var altitude: Double, verticalAccuracy: Double
        public init(wallMs: Int64, monoMs: Int64, latitude: Double, longitude: Double, horizontalAccuracy: Double, speed: Double = -1,
                    speedAccuracy: Double = -1, altitude: Double = 0, verticalAccuracy: Double = -1) {
            self.wallMs = wallMs; self.monoMs = monoMs; self.latitude = latitude; self.longitude = longitude
            self.horizontalAccuracy = horizontalAccuracy; self.speed = speed; self.speedAccuracy = speedAccuracy
            self.altitude = altitude; self.verticalAccuracy = verticalAccuracy
        }
    }

    /// One CMDeviceMotion sample (iOS axes and units: g; the attitude relative to magnetic north, z up).
    public struct Motion: Equatable, Sendable {
        public var monoMs: Int64
        public var gravity: (Double, Double, Double)
        public var user: (Double, Double, Double)
        /// The attitude quaternion (x, y, z, w), device to the north-west-up reference frame.
        public var quaternion: (x: Double, y: Double, z: Double, w: Double)?
        /// CMMagneticFieldCalibrationAccuracy's raw value (-1 uncalibrated ... 2 high), as Android's 0...3.
        public var calibration: Int
        public init(monoMs: Int64, gravity: (Double, Double, Double), user: (Double, Double, Double),
                    quaternion: (x: Double, y: Double, z: Double, w: Double)?, calibration: Int) {
            self.monoMs = monoMs; self.gravity = gravity; self.user = user; self.quaternion = quaternion; self.calibration = calibration
        }
        public static func == (a: Motion, b: Motion) -> Bool {
            a.monoMs == b.monoMs && a.gravity == b.gravity && a.user == b.user && a.calibration == b.calibration
                && a.quaternion.map { [$0.x, $0.y, $0.z, $0.w] } == b.quaternion.map { [$0.x, $0.y, $0.z, $0.w] }
        }
    }

    /// Standard gravity (m/s² per g), CoreMotion's unit.
    public static let g = 9.80665

    public private(set) var active = false, locationActive = false, closing = false
    public private(set) var gps: Gps = .off
    public private(set) var storageError: String?
    public private(set) var hasPressure = false, motionEnabled = false, hasLinear = false, hasRaw = false
    /// The latest fix's accuracy and time (riding mode's GPS accuracy reading); never a position.
    public private(set) var latestAccuracy: (monoMs: Int64, accuracyM: Double)?
    public private(set) var lastFixMs: Int64 = -1
    private var lastPressureMs: Int64 = -1, lastMotionMs: Int64 = -1
    private var journal = "", motion = ""
    private var motionCount = 0
    private var motionPeak = 0.0

    public init() {}

    // MARK: start and stop (PhoneRideRecorder.start's choices; the app owns the sensors)

    /// The ride starts: sensors as the app found them. `gpsEnabled`: the GPS route switch, Volt on screen and location
    /// allowed (ScooterService.startPhoneRecording); `permitted`: location allowed at all; `locationOn`: the phone's
    /// location services.
    public func started(gpsEnabled: Bool, permitted: Bool, locationOn: Bool, pressure: Bool, motionEnabled: Bool, linear: Bool, raw: Bool) {
        active = true
        closing = false
        hasPressure = pressure
        self.motionEnabled = motionEnabled
        hasLinear = motionEnabled && linear
        hasRaw = motionEnabled && raw
        if gpsEnabled && permitted {
            if locationOn { locationActive = true; gps = .waiting } else { gps = .locationOff }
        } else {
            gps = gpsEnabled ? .permissionUnavailable : permitted ? .off : .noPermission
        }
    }

    /// iPhone: a ride that started (or was recovered) without its route, Volt back on screen with GPS route on and
    /// location allowed: the route starts now, as at a start on screen (waiting for a fix, or Location is off).
    public func locationResumed(locationOn: Bool) {
        guard active, !closing, !locationActive else { return }
        if locationOn { locationActive = true; gps = .waiting } else { gps = .locationOff }
    }

    /// The store couldn't start the journal: nothing records.
    public func storageFailed() {
        storageError = "Phone sensor storage unavailable"
        active = false
    }

    /// Stop: Android's order (stop listening, flush the last batch); the app then writes STOP.
    public func stopping() { closing = true }
    public func stopped() {
        active = false
        locationActive = false
        closing = false
    }

    // MARK: the sensors

    /// onLocationChanged: a fix older than ten seconds, from the future, or without an accuracy is dropped.
    @discardableResult
    public func location(_ f: Fix, nowMono: Int64) -> Bool {
        guard active else { return false }
        let mono = f.monoMs
        if mono < 0 || mono > nowMono + 1000 || nowMono - mono > 10_000 || f.horizontalAccuracy < 0 { return false }
        let speed: PhoneValue? = f.speed >= 0 ? .double(f.speed) : nil
        let speedAccuracy: PhoneValue? = f.speed >= 0 && f.speedAccuracy >= 0 ? .double(f.speedAccuracy) : nil
        let hasAltitude = f.verticalAccuracy > 0
        let values: [PhoneValue?] = [.double(f.latitude), .double(f.longitude), .double(f.horizontalAccuracy), speed, speedAccuracy,
                                     hasAltitude ? .double(f.altitude) : nil, hasAltitude ? .double(f.verticalAccuracy) : nil]
        journal += PhoneRideJournal.row("GPS", f.wallMs, mono, values)
        latestAccuracy = (mono, f.horizontalAccuracy)
        lastFixMs = mono
        gps = .recording
        return true
    }

    /// onProviderEnabled: waiting again.
    public func locationServicesOn() { if locationActive { gps = .waiting } }

    /// onProviderDisabled (location turned off, or permission withdrawn mid-ride): a GAP, the fix forgotten.
    public func locationLost(wallMs: Int64, monoMs: Int64) {
        guard locationActive else { return }
        gps = .signalUnavailable
        lastFixMs = -1
        latestAccuracy = nil
        journal += PhoneRideJournal.row("GAP", wallMs, monoMs)
    }

    /// onSensorChanged for TYPE_PRESSURE: at most one row per 900 ms. `kPa` from CMAltimeter, written in hPa.
    public func pressure(kPa: Double, wallMs: Int64, monoMs: Int64) {
        guard active, monoMs >= 0 else { return }
        guard lastPressureMs < 0 || monoMs - lastPressureMs >= 900 else { return }
        lastPressureMs = monoMs
        journal += PhoneRideJournal.row("PRESSURE", wallMs, monoMs, [.double(kPa * 10)])
    }

    /// One motion sample: at most one line per 45 ms. Raw is gravity plus the user's acceleration; linear the user's;
    /// both in Android's sign (an accelerometer reads +g up at rest) and m/s²; the earth frame and the quaternion from
    /// the attitude when there is one.
    public func motion(_ m: Motion) {
        guard active, motionEnabled, m.monoMs >= 0 else { return }
        guard lastMotionMs < 0 || m.monoMs - lastMotionMs >= 45 else { return }
        lastMotionMs = m.monoMs
        let g = Self.g
        let raw = (-(m.gravity.0 + m.user.0) * g, -(m.gravity.1 + m.user.1) * g, -(m.gravity.2 + m.user.2) * g)
        let linear: (Double, Double, Double)? = hasLinear ? (-m.user.0 * g, -m.user.1 * g, -m.user.2 * g) : nil
        var earth: (Double, Double, Double)?
        var q: (x: Double, y: Double, z: Double, w: Double)?
        if let linear, let attitude = m.quaternion {
            let nwu = Self.rotate(attitude, linear)
            earth = (-nwu.1, nwu.0, nwu.2) // east = -west, north, up
            q = Self.toEastNorthUp(attitude)
        }
        func d(_ x: Double?) -> PhoneValue? { x.map { .double($0) } }
        let rawOn = hasRaw
        let values: [PhoneValue?] = [.long(m.monoMs), rawOn ? d(raw.0) : nil, rawOn ? d(raw.1) : nil, rawOn ? d(raw.2) : nil,
                                     d(linear?.0), d(linear?.1), d(linear?.2), d(earth?.0), d(earth?.1), d(earth?.2),
                                     d(q?.x), d(q?.y), d(q?.z), d(q?.w), .int(Self.androidAccuracy(m.calibration))]
        motion += PhoneRideJournal.motionLine(values)
        motionCount += 1
        if let linear {
            let x = linear.0, y = linear.1, z = linear.2
            let squares: Double = x * x + y * y + z * z
            motionPeak = max(motionPeak, squares.squareRoot())
        }
    }

    /// The scooter's readings beside the phone's (ScooterService.recordPhoneTelemetry's row).
    public func telemetry(wallMs: Int64, sourceMs: Int64, speedKmh: Double?, powerW: Double?, batteryPercent: Double?,
                          speedUpdatedMs: Int64, powerUpdatedMs: Int64, batteryUpdatedMs: Int64) {
        guard active else { return }
        journal += PhoneRideJournal.row("TELEMETRY", wallMs, sourceMs, [speedKmh.map { .double($0) }, powerW.map { .double($0) },
                                                                         batteryPercent.map { .double($0) }, .long(speedUpdatedMs),
                                                                         .long(powerUpdatedMs), .long(batteryUpdatedMs)])
    }

    /// ScooterService.recordPhoneTelemetry: from a link that records readings, each of speed, voltage, current and
    /// battery fresh within 3 s of `nowMono`; power only from a plausible voltage and current pair of one reading
    /// (same time and opcode). Nothing from a link that doesn't record readings: the row then carries nothing but times.
    public func telemetry(wallMs: Int64, nowMono: Int64, recordsReadings: Bool, metrics: [Metric]) {
        var speed: Metric?, volts: Metric?, amps: Metric?, battery: Metric?
        if recordsReadings {
            for m in metrics {
                guard m.numericValue != nil, m.updatedMs >= 0, nowMono >= m.updatedMs, nowMono - m.updatedMs <= 3000 else { continue }
                switch m.key {
                case "speed_kmh": speed = m
                case "voltage_v": volts = m
                case "current_a": amps = m
                case "battery_percent": battery = m
                default: break
                }
            }
        }
        var power: Double?
        if let volts, let amps, let v = volts.numericValue, let a = amps.numericValue, v > 0, v <= 200, abs(a) <= 500,
           volts.updatedMs == amps.updatedMs, volts.sourceCmd == amps.sourceCmd { power = v * a }
        telemetry(wallMs: wallMs, sourceMs: nowMono, speedKmh: speed?.numericValue, powerW: power, batteryPercent: battery?.numericValue,
                  speedUpdatedMs: speed?.updatedMs ?? -1, powerUpdatedMs: power == nil ? -1 : volts!.updatedMs,
                  batteryUpdatedMs: battery?.updatedMs ?? -1)
    }

    // MARK: the flush

    /// flushNow's batch: the MOTION summary first (count and peak, the peak only with linear motion), then everything
    /// buffered. The caller writes it; `failed` tells this recorder the write failed (the buffers are dropped and a GAP
    /// boundary is kept for the next batch, as Android keeps it).
    public func takeBatch(wallMs: Int64, monoMs: Int64) -> (journal: String, motion: String) {
        if motionCount > 0 {
            journal += PhoneRideJournal.row("MOTION", wallMs, monoMs, [.int(motionCount), hasLinear ? .double(motionPeak) : nil])
            motionCount = 0
            motionPeak = 0
        }
        let batch = (journal, motion)
        journal = ""
        motion = ""
        return batch
    }

    public func writeFailed(wallMs: Int64, monoMs: Int64) {
        storageError = "Phone sensor storage unavailable"
        journal = "\n" + PhoneRideJournal.row("GAP", wallMs, monoMs)
        motion = ""
    }

    /// Bytes waiting for the next flush (Android flushes early past 1 MB of motion).
    public var buffered: Int { journal.utf8.count + motion.utf8.count }
    public var motionBuffered: Int { motion.utf8.count }

    // MARK: status (PhoneRideRecorder.status and statusFlags)

    public func gpsNow(nowMono: Int64) -> Gps {
        guard locationActive, lastFixMs >= 0 else { return gps }
        return nowMono - lastFixMs > 10_000 ? .signalLost : .recording
    }

    public func status(nowMono: Int64) -> String {
        if let storageError { return storageError }
        if closing { return "Saving phone sensors" }
        if !active { return "Phone sensors idle" }
        var text = gpsNow(nowMono: nowMono).rawValue
        if hasPressure { text += " · barometer" }
        if motionEnabled { text += hasLinear ? " · experimental motion" : hasRaw ? " · raw motion" : " · motion sensor unavailable" }
        return text
    }

    /// The live card's motion icon reads PhoneRideRecorder.liveMotion: neither empty (motion off) nor "Waiting for motion
    /// sensors" (stopped, or no sample in the last two seconds) means samples are arriving.
    public func motionArriving(nowMono: Int64) -> Bool {
        motionEnabled && active && lastMotionMs >= 0 && nowMono - lastMotionMs <= 2000
    }

    public func statusFlags(nowMono: Int64) -> Set<StatusFlag> {
        if storageError != nil { return [.storageError] }
        if closing { return [.saving] }
        if !active { return [.idle] }
        var flags: Set<StatusFlag> = [.gps(gpsNow(nowMono: nowMono))]
        if hasPressure { flags.insert(.barometer) }
        if motionEnabled { flags.insert(hasLinear ? .motionExperimental : hasRaw ? .motionRaw : .motionUnavailable) }
        return flags
    }

    // MARK: frames

    /// v rotated by the unit quaternion q (device to reference).
    static func rotate(_ q: (x: Double, y: Double, z: Double, w: Double), _ v: (Double, Double, Double)) -> (Double, Double, Double) {
        // t = 2 q.xyz × v; v' = v + w t + q.xyz × t
        let tx: Double = 2 * (q.y * v.2 - q.z * v.1)
        let ty: Double = 2 * (q.z * v.0 - q.x * v.2)
        let tz: Double = 2 * (q.x * v.1 - q.y * v.0)
        let x: Double = v.0 + q.w * tx + (q.y * tz - q.z * ty)
        let y: Double = v.1 + q.w * ty + (q.z * tx - q.x * tz)
        let z: Double = v.2 + q.w * tz + (q.x * ty - q.y * tx)
        return (x, y, z)
    }

    /// The attitude in the east-north-up frame: a quarter turn about z (north-west-up to east-north-up) after it.
    static func toEastNorthUp(_ q: (x: Double, y: Double, z: Double, w: Double)) -> (x: Double, y: Double, z: Double, w: Double) {
        let s = 0.5.squareRoot() // cos 45° = sin 45°
        // r = (0, 0, s, s); r ⊗ q
        let w: Double = s * q.w - s * q.z
        let x: Double = s * q.x - s * q.y
        let y: Double = s * q.y + s * q.x
        let z: Double = s * q.z + s * q.w
        return (x, y, z, w)
    }

    /// CMMagneticFieldCalibrationAccuracy (-1 uncalibrated, 0 low, 1 medium, 2 high) as Android's sensor accuracy (0...3).
    static func androidAccuracy(_ calibration: Int) -> Int { max(0, min(3, calibration + 1)) }
}
