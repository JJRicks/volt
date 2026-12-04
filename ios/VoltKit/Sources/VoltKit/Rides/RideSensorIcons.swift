// The live ride card's three phone-sensor icons (RidesScreen.refreshSensorIcons) and their spoken status
// (RidesScreen.phoneStatusText), from PhoneRideRecorder's status flags: GPS, barometer and motion, each green while live,
// orange while its signal is lost or missing, grey while off.

public enum RideSensorIcons {
    /// An icon's colour: Ui.ok, Ui.orange or Ui.dim.
    public enum Tone: Equatable, Sendable { case ok, orange, dim }

    public struct Tones: Equatable, Sendable {
        public let gps: Tone, barometer: Tone, motion: Tone
        public init(gps: Tone, barometer: Tone, motion: Tone) { self.gps = gps; self.barometer = barometer; self.motion = motion }
    }

    typealias Flag = PhoneRideRecorderCore.StatusFlag

    /// refreshSensorIcons. `motionArriving`: motion samples came in the last two seconds (ScooterService.phoneLiveReadings
    /// is neither empty nor "Waiting for motion sensors").
    public static func tones(_ flags: Set<PhoneRideRecorderCore.StatusFlag>, motionArriving: Bool) -> Tones {
        let capturing = !flags.contains(.saving) && !flags.contains(.idle) && !flags.contains(.storageError)
        guard capturing else { return Tones(gps: .dim, barometer: .dim, motion: .dim) }
        let gps: Tone = flags.contains(.gps(.recording)) ? .ok
            : flags.contains(.gps(.signalLost)) || flags.contains(.gps(.waiting)) ? .orange : .dim
        let barometer: Tone = flags.contains(.barometer) ? .ok : .dim
        let motionOn = flags.contains(.motionExperimental) || flags.contains(.motionRaw)
        let motion: Tone = flags.contains(.motionUnavailable) ? .orange : motionOn ? (motionArriving ? .ok : .orange) : .dim
        return Tones(gps: gps, barometer: barometer, motion: motion)
    }

    /// phoneStatusText: the status in the shown language (status() keeps the English id).
    public static func status(_ flags: Set<PhoneRideRecorderCore.StatusFlag>) -> String {
        if flags.contains(.saving) { return TextCatalog.string("rides_saving_sensors") }
        if flags.contains(.storageError) { return TextCatalog.string("rides_sensor_status_storage") }
        if flags.contains(.idle) { return TextCatalog.string("rides_sensor_status_idle") }
        var text = TextCatalog.string(gpsKey(flags))
        if flags.contains(.barometer) { text = TextCatalog.string("rides_sensor_status_barometer", text) }
        if flags.contains(.motionExperimental) { text = TextCatalog.string("rides_sensor_status_motion_experimental", text) }
        else if flags.contains(.motionRaw) { text = TextCatalog.string("rides_sensor_status_motion_raw", text) }
        else if flags.contains(.motionUnavailable) { text = TextCatalog.string("rides_sensor_status_motion_unavailable", text) }
        return text
    }

    /// The GPS words' key, in phoneStatusText's order (starting first, GPS off when no GPS flag is set).
    static func gpsKey(_ flags: Set<PhoneRideRecorderCore.StatusFlag>) -> String {
        let order: [(PhoneRideRecorderCore.Gps, String)] = [
            (.starting, "rides_sensor_status_gps_starting"), (.waiting, "rides_sensor_status_gps_waiting"),
            (.locationOff, "rides_sensor_status_location_off"), (.unavailable, "rides_sensor_status_gps_unavailable"),
            (.permissionUnavailable, "rides_sensor_status_permission_unavailable"),
            (.noPermission, "rides_sensor_status_no_permission"), (.recording, "rides_sensor_status_gps_recording"),
            (.signalLost, "rides_sensor_status_signal_lost"), (.signalUnavailable, "rides_sensor_status_signal_unavailable"),
        ]
        for (gps, key) in order where flags.contains(.gps(gps)) { return key }
        return "rides_sensor_status_gps_off"
    }
}
