// Which reads a session sends, ported from Volt's src/com/jjricks/volt/ReadPolicy.java. The UT5 MAX layer (and a
// scooter with no identity evidence yet) keeps Volt's bundle and battery poll exactly. Other layers send the core
// reads, the optional reads while they keep answering, and each probe once; an optional or probe read that is
// rejected, or silent twice, is not requested again this session. 0x7A (PIN) is never part of any policy.

public final class ReadPolicy {
    enum Cls { case core, optional, probe, passive }
    static let silenceMs: Int64 = 2500
    static let silencesToSuppress = 2
    static let core: [ReadCommand] = [.serial, .vehicle, .firmware]
    static let optional: [ReadCommand] = [.battery, .history, .faults]
    static let probes: [ReadCommand] = [.drive, .batterySerial, .batteryExtra]
    /// ScooterCommands.diagnosticReads(): the UT5 MAX bundle after the owner check.
    static let legacyAfterAuth: [ReadCommand] = [.vehicle, .drive, .battery, .firmware, .serial, .batterySerial, .history,
                                                 .batteryExtra, .faults]
    static let legacyBattery: [ReadCommand] = [.battery, .batteryExtra]

    public private(set) var isLegacy: Bool
    private var outstanding: [ReadCommand: Int64] = [:]
    private var silences: [ReadCommand: Int] = [:]
    private var answered = Set<ReadCommand>(), suppressedSet = Set<ReadCommand>(), probed = Set<ReadCommand>()
    private var quiet = Set<ReadCommand>()

    init(legacy: Bool) { isLegacy = legacy }

    /// UT5 MAX keeps Volt's arrays; every other layer is adaptive.
    public static func forLayer(_ layer: ModelLayer) -> ReadPolicy { ReadPolicy(legacy: layer == .ut5Max) }
    /// Volt's bundle and poll, for a scooter whose model is not known yet.
    public static func legacy() -> ReadPolicy { ReadPolicy(legacy: true) }
    /// Switches the layer in place; this session's observations carry over.
    public func layer(_ layer: ModelLayer, identified: Bool) { isLegacy = !identified || layer == .ut5Max }

    static func cls(_ cmd: Int) -> Cls? {
        if core.contains(where: { Int($0.rawValue) == cmd }) { return .core }
        if optional.contains(where: { Int($0.rawValue) == cmd }) { return .optional }
        if probes.contains(where: { Int($0.rawValue) == cmd }) { return .probe }
        return cmd == 0x90 || cmd == 0x91 || cmd == 0x92 ? .passive : nil
    }

    public func afterAuth() -> [ReadCommand] {
        if isLegacy { return ReadPolicy.legacyAfterAuth }
        var out = ReadPolicy.core
        for c in ReadPolicy.optional where allowed(c) { out.append(c) }
        for c in ReadPolicy.probes where allowed(c) && !probed.contains(c) { out.append(c); probed.insert(c) }
        return out
    }

    public func periodicBattery() -> [ReadCommand] {
        if isLegacy { return ReadPolicy.legacyBattery }
        let battery = allowed(.battery), sign = answered.contains(.batteryExtra) && allowed(.batteryExtra)
        return battery && sign ? [.battery, .batteryExtra] : battery ? [.battery] : sign ? [.batteryExtra] : []
    }

    public func requested(_ command: ReadCommand, nowMs: Int64, quietly: Bool = false) {
        guard let c = ReadPolicy.cls(Int(command.rawValue)), c != .passive else { return }
        tick(nowMs: nowMs)
        if c == .probe { probed.insert(command) }
        if !quietly && quiet.remove(command) != nil { outstanding[command] = nil }
        if outstanding[command] == nil { outstanding[command] = nowMs; if quietly { quiet.insert(command) } }
    }

    /// Any reply; dataLength is the length after the status byte.
    public func responded(cmd: Int, status: Int, dataLength: Int, nowMs: Int64) {
        guard let c = ReadPolicy.cls(cmd), c != .passive, let command = ReadCommand(rawValue: UInt8(cmd)) else { return }
        outstanding[command] = nil
        quiet.remove(command)
        if status != 0 { if c != .core { suppressedSet.insert(command) }; return }
        if dataLength <= 0 { return }
        answered.insert(command)
        silences[command] = nil
    }

    public func tick(nowMs: Int64) {
        for (command, since) in outstanding where nowMs - since >= ReadPolicy.silenceMs {
            outstanding[command] = nil
            if quiet.remove(command) != nil || ReadPolicy.cls(Int(command.rawValue)) == .core { continue }
            let n = (silences[command] ?? 0) + 1
            silences[command] = n
            if n >= ReadPolicy.silencesToSuppress { suppressedSet.insert(command) }
        }
    }

    /// The compatibility check had no reply on any attempt: an optional read or probe stops for this session.
    public func unanswered(_ command: ReadCommand) {
        let c = ReadPolicy.cls(Int(command.rawValue))
        if c == .optional || c == .probe { suppressedSet.insert(command) }
    }

    public func allowed(_ command: ReadCommand) -> Bool {
        guard let c = ReadPolicy.cls(Int(command.rawValue)), c != .passive else { return false }
        if isLegacy || c == .core { return true }
        return !suppressedSet.contains(command)
    }

    public var suppressed: Set<ReadCommand> { suppressedSet }
    public func answered(_ command: ReadCommand) -> Bool { answered.contains(command) }
}
