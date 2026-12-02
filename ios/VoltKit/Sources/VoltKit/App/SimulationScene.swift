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
    public var locked = true

    public init(scheduler: SessionScheduler) {
        scooter = SimulatedScooter(owner: SimulationScene.ownerKey, style: .aes, serial: SimulationScene.serial, scheduler: scheduler)
        // One notification per frame: pushes and poll replies sent at the same moment must not interleave their chunks.
        scooter.chunkSize = 255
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
        var status = replies[.vehicle]!
        status[3] = locked ? 1 : 0
        replies[.vehicle] = status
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
