// Developer options › Simulated model on the iPhone's protocol-level simulator: the scene answers as the chosen model
// (SimulatorModels.Entry) does. Android's ScooterSimulation keeps values and hands them to the screens; the iPhone's
// simulator answers with frames, so each value is written into the status reply where that model's FeatureVariant reads
// it (offset, mask and shift, or the speed cap's enable bit), and a change the session sends is kept the same way.
// ScooterSimulation.conform's rule decides the values: a value the model's ordinary variant or its Experimental try
// variant offers is kept; another becomes the nearest the ordinary variant offers, else the try's (the lower on a tie).

import Foundation

public enum SimulatedModel {
    /// The UT5 MAX simulator's advertised model ID (the scene's default).
    public static let ut5Pid = SimulationScene.advertisedPid

    /// The advertised model ID the scene sends for an entry: the UT5 MAX simulator's for "", else the entry's own.
    public static func advertisedPid(_ entry: SimulatorModels.Entry) -> String { entry.pid.isEmpty ? ut5Pid : entry.pid }

    /// A made-up serial (no real scooter's) with the entry's serial region at characters 8-9 (US when it has none; the
    /// session judges by the entry's own rules, SimulatedScooter.simulatedRules, so a region-less entry stays so): the
    /// UT5 MAX simulator's "N2538…" for the UT5 MAX entries; for any other model one whose characters 1-4 aren't digits,
    /// so the serial names no model (DeviceDescriptor.simulated's serialPid "").
    public static func serial(_ entry: SimulatorModels.Entry) -> String {
        let region = entry.region ?? "US"
        return entry.pid.isEmpty ? "N2538000" + region + "0000001" : "NSIMU000" + region + "0000001"
    }

    /// The variant a screen offers for this control on this model (ScooterSimulation.offeredVariant): the ordinary
    /// rule's, else the Experimental try rule's, or nil.
    static func ordinaryVariant(_ key: String, _ d: DeviceDescriptor) -> FeatureVariant? {
        let decision = CapabilityResolver.decide(key, d, StatusFields.empty, nil)
        return decision.support == .knownEncoding ? decision.variant : nil
    }
    static func tryVariant(_ key: String, _ d: DeviceDescriptor) -> FeatureVariant? {
        let decision = CapabilityResolver.decideTry(key, d, StatusFields.empty, nil)
        return decision.support == .knownEncoding ? decision.variant : nil
    }

    /// The offered value nearest to this one (a slider's range clamped and stepped), or nil (ScooterSimulation.nearest).
    static func nearest(_ v: FeatureVariant, _ value: Int?) -> Int? {
        var candidates = v.values, low = v.min, high = v.max, step = max(1, v.step)
        if candidates.isEmpty && v.decode == .ut5Feature {
            let f = ScooterCommands.find(v.feature)
            candidates = f.optionValues; low = f.min; high = f.max; step = max(1, f.step)
        }
        let target = value ?? Int.min
        if !candidates.isEmpty {
            var best: Int?
            for c in candidates where v.allows(c) {
                if best == nil || value != nil && abs(Int64(c) - Int64(target)) < abs(Int64(best!) - Int64(target)) { best = c }
            }
            return best
        }
        if low > high { return nil }
        let clamped = Int64(max(low, min(high, target == Int.min ? low : target)))
        let stepped = Int(Int64(low) + (clamped - Int64(low)) / Int64(step) * Int64(step))
        var c = stepped
        while c >= low { if v.allows(c) { return c }; c -= step }
        return nil
    }

    /// Writes one value into the status reply (status byte first) where the variant reads it back.
    static func encode(_ status: inout [UInt8], _ v: FeatureVariant, _ value: Int) {
        if v.decode == .ut5Feature {
            let f = ScooterCommands.find(v.feature)
            let at = f.payloadOffset + 1
            guard f.payloadOffset >= 0, at < status.count else { return }
            let raw = f.zeroIsOff ? (value == 0 ? 0 : 128 | value) : (Int(status[at]) & ~f.readbackMask) | ((value << f.readbackShift) & f.readbackMask)
            status[at] = UInt8(raw & 255)
            return
        }
        let at = v.offset + 1
        guard v.readable, v.offset >= 0, at < status.count else { return }
        switch v.decode {
        case .masked: status[at] = UInt8(((Int(status[at]) & ~v.mask) | ((value << v.shift) & v.mask)) & 255)
        case .cap7: status[at] = UInt8(value == 0 ? 0 : (128 | (value & 127)))
        case .exact: status[at] = UInt8(value & 255)
        case .be32, .ut5Feature: break
        }
    }

    /// ScooterSimulation.conform over the status reply: every control the model has gets a value it offers, starting
    /// from what the simulator held (its UT5 MAX-shaped status); a control the model doesn't have keeps its bytes.
    public static func conform(_ status: inout [UInt8], _ d: DeviceDescriptor) {
        let frame = Frame(cmd: 0x70, flag: 0, data: status, checksum: .standard)
        // The values the simulator holds, read first, so writing one field never changes another's starting value.
        let features = ScooterCommands.catalog() + ScooterCommands.oemOnly()
        var held: [String: Int?] = [:]
        for f in features { held[f.key] = f.readback(frame) }
        for f in features {
            let ordinary = ordinaryVariant(f.key, d), tried = tryVariant(f.key, d)
            guard let v = ordinary ?? tried, v.readable else { continue }
            let value = held[f.key] ?? nil
            if let value, ordinary?.allows(value) == true || tried?.allows(value) == true {
                encode(&status, v, value)
                continue
            }
            guard let next = nearest(v, value) else { continue }
            encode(&status, v, next)
        }
    }

    /// A drive mode as the simulated model names it (MoreScreen.driveModeName); where the model gives two codes one name
    /// (the GT5 Max family's Sport, 3 and 5), the code too, so the choices differ.
    public static func driveModeName(_ d: DeviceDescriptor, _ code: Int) -> String {
        let product = ModelRegistry.driveModeLabelProduct(d)
        let name = Telemetry.drivingModeLabel(productId: product, code: Double(code))
        for other in SimulatorModels.driveModes(d) where other != code && name == Telemetry.drivingModeLabel(productId: product, code: Double(other)) {
            return TextCatalog.string("more_dev_simulation_drive_mode_code", name, code)
        }
        return name
    }

    /// A change the session sent, kept as the model keeps it: the variant the write was built for, at its offset.
    /// False when the frame carries no variant of its own (the UT5 MAX catalogue's path keeps it).
    static func apply(_ status: inout [UInt8], _ change: MutationFrame) -> Bool {
        guard let v = change.variant, v.decode != .ut5Feature, v.readable else { return false }
        encode(&status, v, change.target)
        return true
    }
}
