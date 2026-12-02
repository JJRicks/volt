// "Try it without a scooter": a SimulatedScooter set up as a UT5 MAX on its charger, with the reports a switched-on
// UT5 MAX pushes about once a second (0x90 home, 0x92 ride). The numbers move a little so the dashboard is alive. No
// radio, no saved scooter, and the owner key is the parity kit's test identity, which binds nothing real.

public final class SimulationScene {
    /// ProtocolTest's identity (ParityExport.TEST_IDENTITY): the simulated scooter is bound to it.
    public static let ownerKey = "860012345678"
    public static let serial = SimulatedScooter.defaultSerial
    public static let advertisedPid = "25382"

    public let scooter: SimulatedScooter
    public private(set) var tick = 0
    /// Battery tenths of a percent, so charging creeps up.
    private var batteryTenths = 742
    private let odometerTenths = 7071
    /// The lock as the simulated scooter holds it (its status reply), so a confirmed lock or unlock stays.
    public var locked: Bool {
        get { (scooter.replies[.vehicle].map { $0.count > 3 ? $0[3] : 1 } ?? 1) != 0 }
        set {
            guard var status = scooter.replies[.vehicle], status.count > 3 else { return }
            status[3] = newValue ? 1 : 0
            scooter.replies[.vehicle] = status
        }
    }
    /// Riding speed in the ride report (0: parked), for tests of the gate's motion rule.
    public var speedRaw = 0

    public init(scheduler: SessionScheduler) {
        scooter = SimulatedScooter(owner: SimulationScene.ownerKey, style: .aes, serial: SimulationScene.serial, scheduler: scheduler)
        // One notification per frame: pushes and poll replies sent at the same moment must not interleave their chunks.
        scooter.chunkSize = 255
        // A UT5 MAX's usual settings (US): top speed 50 km/h, energy recovery Low, traction control on, kick-start 3 km/h,
        // dual motor, tail light on. The rest stay 0 (off), as SimulatedScooter's status has them.
        if var status = scooter.replies[.vehicle] {
            for (key, value) in [("maximum_speed", 50), ("energy_recovery", 30), ("traction_control", 1), ("start_speed", 3),
                                 ("dual_drive", 1), ("headlight", 1)] {
                guard let f = ScooterCommands.feature(key), f.payloadOffset + 1 < status.count else { continue }
                let at = f.payloadOffset + 1
                status[at] = UInt8((Int(status[at]) & ~f.readbackMask) | ((value << f.readbackShift) & f.readbackMask))
            }
            scooter.replies[.vehicle] = status
        }
        refreshReplies()
    }

    public var batteryPercent: Int { batteryTenths / 10 }
    var millivolts: Int { 46_000 + batteryTenths * 8 }
    var chargingMilliamps: Int { 2160 - (tick % 7) * 10 }

    /// One second of simulated time: push the reports and nudge the numbers.
    public func step() {
        tick += 1
        if batteryTenths < 1000 { batteryTenths += 1 }
        refreshReplies()
        scooter.push(0x90, homeReport())
        scooter.push(0x92, rideReport())
    }

    /// 0x90 (status byte first): warning, mode, battery %, battery status, charging state, lock push, range, lock (0
    /// none, 1 unlocked, 2 locked), voltage mV and current mA (little-endian, sign bit 31 = negative), hide E9.
    func homeReport() -> [UInt8] {
        var d = [UInt8](repeating: 0, count: 19)
        d[2] = 3
        d[3] = UInt8(batteryPercent)
        d[5] = 1
        d[7] = UInt8(rangeKm)
        d[8] = locked ? 2 : 1
        put32(&d, 9, UInt32(millivolts))
        put32(&d, 13, 0x8000_0000 | UInt32(chargingMilliamps))
        return d
    }

    /// 0x92 (status byte first): battery %, driving status, speed, range, trip, trip minutes, max and average speed (all
    /// tenths), 16-bit odometer tenths, 32-bit odometer tenths.
    func rideReport() -> [UInt8] {
        var d = [UInt8](repeating: 0, count: 19)
        d[1] = UInt8(batteryPercent)
        d[2] = speedRaw > 0 ? 1 : 0 // driving status
        d[3] = UInt8(speedRaw & 255); d[4] = UInt8((speedRaw >> 8) & 255)
        d[5] = UInt8(rangeKm)
        d[6] = 0x4c; d[7] = 0x00 // trip 7.6 km
        d[8] = 23 // trip minutes
        d[9] = 0xf4; d[10] = 0x00 // max 24.4 km/h
        d[11] = 0xa7; d[12] = 0x00 // average 16.7 km/h
        d[13] = UInt8(odometerTenths & 255); d[14] = UInt8(odometerTenths >> 8)
        put32(&d, 15, UInt32(odometerTenths))
        return d
    }

    var rangeKm: Int { batteryTenths * 42 / 1000 }

    private func refreshReplies() {
        var replies = SimulatedScooter.standardReplies(serial: SimulationScene.serial)
        // The settings the scooter holds (writes the session sent and the simulator applied) stay; it starts locked.
        if let kept = scooter.replies[.vehicle] { replies[.vehicle] = kept }
        var battery = [UInt8](repeating: 0, count: 37)
        battery[2] = UInt8(batteryPercent)
        put32(&battery, 3, UInt32(millivolts))
        put32(&battery, 7, 0x8000_0000 | UInt32(chargingMilliamps))
        battery[11] = 97 // health
        battery[12] = 19 // temperature
        battery[13] = 1 // charging state
        battery[14] = 0x2a; battery[15] = 0x00 // 42 charges (little-endian at data 13)
        battery[24] = 0x05; battery[25] = 0x14 // rated 13.00 Ah (big-endian hundredths)
        replies[.battery] = battery
        scooter.replies = replies
    }

    private func put32(_ d: inout [UInt8], _ at: Int, _ value: UInt32) {
        for i in 0..<4 { d[at + i] = UInt8((value >> (8 * UInt32(i))) & 255) }
    }
}
