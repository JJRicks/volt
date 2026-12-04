// "Try it without a scooter": a SimulatedScooter set up as a UT5 MAX on its charger, with the reports a switched-on
// UT5 MAX pushes about once a second (0x90 home, 0x92 ride). The numbers move a little so the dashboard is alive. No
// radio, no saved scooter, and the owner key is the parity kit's test identity, which binds nothing real.
//
// The charge follows the UT5 MAX standard charger's shape in real time: about 110 W to 99%, then a long tapering 99%
// stage, up to the scooter's charge limit, where charging stops.
import Foundation

public final class SimulationScene {
    /// ProtocolTest's identity (ParityExport.TEST_IDENTITY): the simulated scooter is bound to it.
    public static let ownerKey = "860012345678"
    public static let serial = SimulatedScooter.defaultSerial
    public static let advertisedPid = "25382"

    /// Where the simulated charge starts and stops.
    public struct Charge: Equatable, Sendable {
        /// The battery level at the start, in percent.
        public var startPercent: Double
        /// The scooter's charge limit (status byte 31): charging stops there.
        public var limit: Int
        /// How many times faster than the real charger the battery rises each simulated second (1, the default, is the
        /// charger's real shape). Tests that charge across many percent use more, so they step fewer simulated seconds.
        public var pace: Double
        /// The charger plugged in at the start (the Charging scene), else the Parked scene.
        public var pluggedIn: Bool
        /// The lock at the start.
        public var locked: Bool
        public init(startPercent: Double = 74.2, limit: Int = 80, pace: Double = 1, pluggedIn: Bool = true, locked: Bool = true) {
            self.startPercent = startPercent; self.limit = limit; self.pace = pace; self.pluggedIn = pluggedIn; self.locked = locked
        }

        /// What the rider's simulation starts as, as Android's (ScooterSimulation: Scene.PARKED, battery 78, unlocked).
        public static let start = Charge(startPercent: 78, limit: 80, pluggedIn: false, locked: false)
    }

    public let scooter: SimulatedScooter
    public private(set) var tick = 0
    /// The battery level in percent, exactly: it rises with the charge current each second.
    public private(set) var battery: Double
    public let charge: Charge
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
    /// The charger the scene has plugged in: the standard one. As Android's simulation, the app takes it as the charger
    /// in effect (ScooterService.detectedCharger while simulating) instead of waiting for detection, which only
    /// recognises a standard charger below 86%.
    public static let charger = ChargeSessionStore.Charger.stock
    /// The pack's rated capacity (the battery read's 13.00 Ah).
    static let ratedAh = 13.0

    /// The serial the scene's scooter reports: the UT5 MAX's, unless a test asks for another model's.
    public let scooterSerial: String

    public init(scheduler: SessionScheduler, charge: Charge = Charge(), serial: String = SimulationScene.serial) {
        self.charge = charge
        scooterSerial = serial
        battery = max(0, min(100, charge.startPercent))
        scooter = SimulatedScooter(owner: SimulationScene.ownerKey, style: .aes, serial: serial, scheduler: scheduler)
        // One notification per frame: pushes and poll replies sent at the same moment must not interleave their chunks.
        scooter.chunkSize = 255
        // A UT5 MAX's usual settings (US): top speed 50 km/h, energy recovery Low, traction control on, kick-start 3 km/h,
        // dual motor, tail light on. The rest stay 0 (off), as SimulatedScooter's status has them.
        if var status = scooter.replies[.vehicle] {
            if status.count > 32 { status[32] = UInt8(max(0, min(100, charge.limit))) }
            for (key, value) in [("maximum_speed", 50), ("energy_recovery", 30), ("traction_control", 1), ("start_speed", 3),
                                 ("dual_drive", 1), ("headlight", 1)] {
                guard let f = ScooterCommands.feature(key), f.payloadOffset + 1 < status.count else { continue }
                let at = f.payloadOffset + 1
                status[at] = UInt8((Int(status[at]) & ~f.readbackMask) | ((value << f.readbackShift) & f.readbackMask))
            }
            scooter.replies[.vehicle] = status
        }
        pluggedIn = charge.pluggedIn
        refreshReplies()
        if !charge.locked { locked = false }
    }

    public var batteryPercent: Int { Int(battery.rounded(.down)) }
    /// The charge limit the simulated scooter holds now (status byte 31): the scene's, until Controls writes another.
    public var limit: Int {
        guard let status = scooter.replies[.vehicle], status.count > 32 else { return charge.limit }
        return Int(status[32])
    }
    /// The charger is plugged in (Android's Charging scene); false is its Parked scene, not charging.
    public var pluggedIn = true
    /// Charging until the battery reaches the limit, while plugged in.
    public var charging: Bool { pluggedIn && battery < Double(limit) }
    /// The standard charger's shape, after Volt's UT5 MAX reference (Ut5MaxStockChargeReference): about 110 W to 99%,
    /// then the 99% stage, which tapers from 110 W to 37 W over FINISH_SECONDS before the gauge shows 100%.
    static let FINISH_SECONDS = 26.0 * 60
    /// How far through the 99% stage (0-1), or 0 below it.
    var finishShare: Double { battery >= 99 ? min(1, battery - 99) : 0 }
    /// The pack voltage while charging (V): rising through the bulk, then the charger's constant-voltage finish.
    var chargeVolts: Double { battery < 99 ? 46.0 + battery * 0.078 : 53.8 + 0.59 * finishShare }
    /// The charge current (A).
    var chargeAmps: Double { (battery < 99 ? 110.0 : 110.0 - 73.0 * finishShare) / chargeVolts }
    var millivolts: Int { charging ? Int(chargeVolts * 1000) : Int((45.6 + battery * 0.078) * 1000) }
    var chargingMilliamps: Int { charging ? Int(chargeAmps * 1000) - (tick % 7) * 10 : 0 }

    /// One second of simulated time: push the reports and nudge the numbers.
    public func step() {
        tick += 1
        if charging {
            let real: Double = battery < 99 ? chargeAmps / (Self.ratedAh * 3600) * 100 : 1 / Self.FINISH_SECONDS
            let step: Double = real * charge.pace
            battery = min(Double(limit), battery < 99 ? min(99, battery + step) : battery + step)
        }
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
        d[5] = charging ? 1 : 0
        d[7] = UInt8(rangeKm)
        d[8] = locked ? 2 : 1
        put32(&d, 9, UInt32(millivolts))
        put32(&d, 13, (charging ? 0x8000_0000 : 0) | UInt32(chargingMilliamps))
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

    var rangeKm: Int { Int(battery * 10) * 42 / 1000 }

    private func refreshReplies() {
        var replies = SimulatedScooter.standardReplies(serial: scooterSerial)
        // The settings the scooter holds (writes the session sent and the simulator applied) stay: it starts locked,
        // with the scene's charge limit, and a charge limit written from Controls moves where charging stops.
        if let kept = scooter.replies[.vehicle] { replies[.vehicle] = kept }
        var battery = [UInt8](repeating: 0, count: 37)
        battery[2] = UInt8(batteryPercent)
        put32(&battery, 3, UInt32(millivolts))
        put32(&battery, 7, (charging ? 0x8000_0000 : 0) | UInt32(chargingMilliamps))
        battery[11] = 97 // health
        battery[12] = 19 // temperature
        battery[13] = charging ? 1 : 0 // charging state
        battery[14] = 0x2a; battery[15] = 0x00 // 42 charges (little-endian at data 13)
        battery[24] = 0x05; battery[25] = 0x14 // rated 13.00 Ah (big-endian hundredths)
        replies[.battery] = battery
        scooter.replies = replies
    }

    private func put32(_ d: inout [UInt8], _ at: Int, _ value: UInt32) {
        for i in 0..<4 { d[at + i] = UInt8((value >> (8 * UInt32(i))) & 255) }
    }
}
