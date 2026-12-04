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
    /// The ride report's trip, its minutes, its top speed and the odometer: fixed while parked or charging, counting
    /// on while the Riding scene rides (ScooterSimulation.advance).
    private var tripKm = 7.6, tripMinutes = 23.0, tripMaxKmh = 24.4, odometerKm = 707.1
    /// The trip's moving minutes (speed above 0.05 km/h), which its average speed is worked out from
    /// (ScooterSimulation.movingMinutes): at the start, those that give the first report's 16.7 km/h.
    private var movingMinutes = 7.6 / 16.7 * 60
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
    /// The charger is plugged in (Android's Charging scene); false is its Parked or Riding scene, not charging.
    public var pluggedIn = true {
        didSet { if pluggedIn { rideLoop = false } }
    }

    // MARK: scenes (ScooterSimulation.Scene, Developer options › Scene)

    /// Android's three scenes: Parked (unplugged, standing), Riding (the ride loop below, while unlocked) and Charging
    /// (plugged in).
    public enum Scene: String, CaseIterable, Sendable { case parked, riding, charging }

    /// The scene now. A switch takes effect at once (the reports go out straight away), and a ride starts from a
    /// standstill (ScooterSimulation.setScene).
    public var scene: Scene {
        get { pluggedIn ? .charging : rideLoop ? .riding : .parked }
        set {
            guard newValue != scene else { return }
            pluggedIn = newValue == .charging
            rideLoop = newValue == .riding
            rideClock = 0
            speedRaw = 0
            report()
            // The current's sign state goes with the switch, as Android's simulation writes it in the same tick, so
            // Riding's draw never reads as Charging's (or regen) until the next battery read (#795 r1).
            if let extra = scooter.replies[.batteryExtra] { scooter.push(Int(ReadCommand.batteryExtra.rawValue), extra) }
        }
    }
    private var rideLoop = false
    /// Seconds into the ride loop.
    public private(set) var rideClock = 0.0
    /// ScooterSimulation's loop: pull away for 8 s, cruise to 38 s, slow down to 48 s, stand to 60 s.
    static let loopSeconds = 60.0, accelerateSeconds = 8.0, cruiseEndSeconds = 38.0, brakeEndSeconds = 48.0
    /// The pack's nominal voltage, for the energy a ride takes.
    static let nominalVolts = 46.8

    /// A setting the simulated scooter holds (its status reply), or nil.
    private func held(_ key: String) -> Int? {
        guard let f = ScooterCommands.feature(key), let status = scooter.replies[.vehicle], f.payloadOffset + 1 < status.count
        else { return nil }
        return (Int(status[f.payloadOffset + 1]) & f.readbackMask) >> f.readbackShift
    }
    /// The cruise speed (km/h): Sport's 27 (the scene's drive mode), under the top speed the scooter holds
    /// (ScooterSimulation.cruise).
    var cruiseKmh: Double {
        guard let top = held("maximum_speed"), top > 2 else { return 27 }
        return min(27, Double(top) - 1.5)
    }
    /// Speed (km/h) at a time into the loop: pull away, cruise with a little wander, slow down, stand (rideSpeed).
    func rideSpeed(_ seconds: Double) -> Double {
        let c = seconds.truncatingRemainder(dividingBy: Self.loopSeconds), cruise = cruiseKmh
        if c < Self.accelerateSeconds { return cruise * (1 - cos(Double.pi * c / Self.accelerateSeconds)) / 2 }
        if c < Self.cruiseEndSeconds { return max(0, cruise + 1.2 * sin(c * 0.9)) }
        if c < Self.brakeEndSeconds {
            return cruise * (1 + cos(Double.pi * (c - Self.cruiseEndSeconds) / (Self.brakeEndSeconds - Self.cruiseEndSeconds))) / 2
        }
        return 0
    }
    /// Power (W) at a time into the loop: more pulling away, less cruising, regen while slowing (with energy recovery
    /// on), a little standing (ridePower).
    func ridePower(_ seconds: Double) -> Double {
        let c = seconds.truncatingRemainder(dividingBy: Self.loopSeconds), v = rideSpeed(seconds)
        if c < Self.accelerateSeconds { return 180 + 30 * v }
        if c < Self.cruiseEndSeconds { return 90 + 11 * v }
        if c < Self.brakeEndSeconds {
            guard let recovery = held("energy_recovery"), recovery > 0 else { return 12 }
            return -(40 + 9 * v) * max(0.4, min(1, Double(recovery) / 90))
        }
        return 18
    }
    /// Riding now: the Riding scene, unlocked (a locked scooter stands, as Android's).
    var riding: Bool { rideLoop && !locked }
    /// The pack at rest (V).
    var restVolts: Double { 45.6 + battery * 0.078 }
    /// The ride's current (A): the loop's power over the pack's voltage; negative while regen charges it.
    var rideAmps: Double { riding ? ridePower(rideClock) / restVolts : 0 }
    /// The current field of the reports: magnitude in mA, sign bit 31 set for current into the pack (charging, regen).
    var currentField: UInt32 {
        if charging { return 0x8000_0000 | UInt32(chargingMilliamps) }
        let amps = rideAmps
        let milliamps = UInt32(Int((abs(amps) * 1000).rounded()))
        return amps < 0 ? 0x8000_0000 | milliamps : milliamps
    }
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
    var millivolts: Int { charging ? Int(chargeVolts * 1000) : Int((restVolts - 0.08 * rideAmps) * 1000) }
    var chargingMilliamps: Int { charging ? Int(chargeAmps * 1000) - (tick % 7) * 10 : 0 }

    /// One second of simulated time: push the reports and nudge the numbers.
    public func step() {
        tick += 1
        if riding {
            // A quarter second at a time, as ScooterSimulation.advance: distance, time, top speed and the energy taken.
            var left = 1.0
            while left > 1e-9 {
                let dt = min(0.25, left)
                left -= dt
                let before = rideSpeed(rideClock)
                rideClock += dt
                let speed = rideSpeed(rideClock), km = (before + speed) / 2 * dt / 3600
                tripKm += km; odometerKm += km; tripMinutes += dt / 60
                if speed > 0.05 { movingMinutes += dt / 60 }
                tripMaxKmh = max(tripMaxKmh, speed)
                battery = max(3, min(100, battery - ridePower(rideClock) * dt / 3600 / (Self.ratedAh * Self.nominalVolts) * 100))
            }
            speedRaw = Int((rideSpeed(rideClock) * 10).rounded())
        } else if rideLoop {
            speedRaw = 0
        }
        if charging {
            let real: Double = battery < 99 ? chargeAmps / (Self.ratedAh * 3600) * 100 : 1 / Self.FINISH_SECONDS
            let step: Double = real * charge.pace
            battery = min(Double(limit), battery < 99 ? min(99, battery + step) : battery + step)
        }
        report()
    }

    /// The scene's reports, pushed now.
    private func report() {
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
        put32(&d, 13, currentField)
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
        put16(&d, 6, Self.tenths(tripKm))                       // trip (7.6 km at the start)
        d[8] = UInt8(max(0, min(255, Int(tripMinutes))))        // trip minutes
        put16(&d, 9, Self.tenths(tripMaxKmh))                   // max (24.4 km/h at the start)
        put16(&d, 11, Self.tenths(averageKmh))                  // average (16.7 km/h at the start)
        let odometerTenths = Self.tenths(odometerKm)            // 707.1 km at the start
        put16(&d, 13, odometerTenths)
        put32(&d, 15, UInt32(odometerTenths))
        return d
    }

    var rangeKm: Int { Int(battery * 10) * 42 / 1000 }

    /// The trip's average speed: its distance over its moving minutes, never above its top speed (ScooterSimulation).
    var averageKmh: Double { movingMinutes > 0 ? min(tripMaxKmh, tripKm / (movingMinutes / 60)) : 0 }

    /// A chart point for the scene's story so far (ScooterSimulation.historyValue): the reading `secondsBefore` the
    /// latest one (`base`), `fraction` of the way along the chart (0 the oldest point). Riding replays the loop and
    /// counts back distance and battery; Charging counts the battery and voltage back down; Parked keeps the first
    /// simulator's gentle shapes (StatsChartRules.simulationValue). Generated, never stored. Uses sin and cos.
    public func historyValue(_ key: String, base: Double, fraction: Double, secondsBefore: Double) -> Double {
        let hours = secondsBefore / 3600
        if riding {
            let at = rideClock - secondsBefore
            let loop = (at.truncatingRemainder(dividingBy: Self.loopSeconds) + Self.loopSeconds).truncatingRemainder(dividingBy: Self.loopSeconds)
            switch key {
            case "speed_kmh": return rideSpeed(loop)
            case "power_w": return ridePower(loop)
            case "current_a": return ridePower(loop) / restVolts
            // Battery and distance count back at the loop's average draw (about a third of its peak) and speed.
            case "battery_percent": return min(100, base + 140 * hours / (Self.ratedAh * Self.nominalVolts) * 100)
            case "odometer_km", "trip_km": return max(0, base - 0.6 * cruiseKmh * hours)
            default: break
            }
        } else if scene == .charging {
            // The stock charger's family current at the least (Android's 2.3 A), as the charge model gives it.
            let amps = max(chargeAmps, 2.3)
            switch key {
            case "battery_percent": return max(5, base - amps * hours / Self.ratedAh * 100)
            case "voltage_v": return max(45.6 + 5 * 0.078, base - 0.078 * amps * hours / Self.ratedAh * 100)
            case "current_a", "power_w": return base
            default: break
            }
        }
        return StatsChartRules.simulationValue(key, base: base, fraction: fraction)
    }

    private func refreshReplies() {
        var replies = SimulatedScooter.standardReplies(serial: scooterSerial)
        // The settings the scooter holds (writes the session sent and the simulator applied) stay: it starts locked,
        // with the scene's charge limit, and a charge limit written from Controls moves where charging stops.
        if let kept = scooter.replies[.vehicle] { replies[.vehicle] = kept }
        var battery = [UInt8](repeating: 0, count: 37)
        battery[2] = UInt8(batteryPercent)
        put32(&battery, 3, UInt32(millivolts))
        put32(&battery, 7, currentField)
        battery[11] = 97 // health
        battery[12] = 19 // temperature
        battery[13] = charging ? 1 : 0 // charging state
        battery[14] = 0x2a; battery[15] = 0x00 // 42 charges (little-endian at data 13)
        battery[24] = 0x05; battery[25] = 0x14 // rated 13.00 Ah (big-endian hundredths)
        replies[.battery] = battery
        // The current's separate sign state (0x79's second byte): 1 while charging, else 0, as Android's simulation
        // (ScooterSimulation.signState), so a ride's draw reads positive and its regen negative (sign bit 31).
        replies[.batteryExtra] = [0, 0, charging ? 1 : 0]
        scooter.replies = replies
    }

    /// Whole tenths, never a tenth short from binary rounding (707.1 × 10 is 7070.999…).
    static func tenths(_ value: Double) -> Int { Int((value * 10 + 1e-6).rounded(.down)) }

    private func put16(_ d: inout [UInt8], _ at: Int, _ value: Int) {
        d[at] = UInt8(value & 255); d[at + 1] = UInt8((value >> 8) & 255)
    }

    private func put32(_ d: inout [UInt8], _ at: Int, _ value: UInt32) {
        for i in 0..<4 { d[at + i] = UInt8((value >> (8 * UInt32(i))) & 255) }
    }
}
