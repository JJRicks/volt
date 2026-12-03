// Android's OdometerCarry (src/com/jjricks/volt/OdometerCarry.java): each scooter's lifetime odometer record, kept so a
// reset can't take the distance away. A confirmed reset carries `last saved - first reading after the drop` over; a
// confirmed wrap adds a turn of the field (no carry-over). A drop counts only once two valid readings in a row, from
// separate frames, are both below the last saved one; the shown total holds until then. Whole-km (8-bit) and tenths
// (16/32-bit) fields: no change of field may erase the record, drop its carry-overs or lower its shown total. Only the
// odometer Volt shows the rider adds `offsetKm`; everything else keeps the raw readings. Only real scooters feed it.
// Stored as Android's text (OdometerRecord.encode/read, the restore's merge). Cases: tests/ParityExportOdometerCarry.java.

import Foundation

public final class OdometerCarry {
    public static let freshnessWriteMs: Int64 = 5 * 60 * 1000
    public static let maxCarries = OdometerRecord.MAX_CARRIES

    /// app_settings `odometer_record` + profile id.
    public static func key(_ profileId: String) -> String { OdometerRecord.key(profileId) }

    public enum Step: String, Sendable { case IGNORED, FIRST, SWITCHED, FORWARD, SAME, JITTER, PENDING, WRAP, CARRIED }

    /// One carry-over: when, and the last saved and first new readings it bridged. `seen`: the rider opened its explanation.
    public struct Carry: Equatable, Sendable {
        public let wall: Int64
        public let fromKm, toKm: Double
        public var seen: Bool
        public var km: Double { MaintenanceDistance.round(fromKm - toKm) }
        func same(_ o: Carry) -> Bool { wall == o.wall && fromKm == o.fromKm && toKm == o.toKm }
    }

    public private(set) var lastRawKm = Double.nan
    public private(set) var bits = MaintenanceDistance.bitsUnknown
    public private(set) var lastWall: Int64 = 0
    public private(set) var wrappedKm = 0.0
    public private(set) var carries: [Carry] = []
    public private(set) var leftOutKm = Double.nan

    // An unconfirmed drop: in memory only, never written.
    private var dropKm = Double.nan
    private var dropFrame: Int64 = 0
    private var dropKind: MaintenanceDistance.Kind?
    private var dropBits = MaintenanceDistance.bitsUnknown

    public init() {}

    public func copy() -> OdometerCarry {
        let c = OdometerCarry()
        c.lastRawKm = lastRawKm; c.bits = bits; c.lastWall = lastWall; c.wrappedKm = wrappedKm; c.leftOutKm = leftOutKm
        c.carries = carries
        c.dropKm = dropKm; c.dropFrame = dropFrame; c.dropKind = dropKind; c.dropBits = dropBits
        return c
    }

    public var hasBaseline: Bool { !lastRawKm.isNaN }
    public var dropPending: Bool { !dropKm.isNaN }

    /// All the distance carried over from before resets.
    public var carriedKm: Double { MaintenanceDistance.round(carries.reduce(0) { $0 + $1.km }) }

    /// What the shown odometer adds to the raw reading.
    public var offsetKm: Double { MaintenanceDistance.round(wrappedKm + carriedKm) }

    /// The total at the record's own last reading; NaN without one.
    public var totalKm: Double { hasBaseline ? MaintenanceDistance.round(lastRawKm + offsetKm) : .nan }

    /// The odometer to show for a raw reading: held at the last saved value while a drop is unconfirmed.
    public func displayKm(_ rawKm: Double) -> Double {
        let raw = dropPending && hasBaseline ? lastRawKm : rawKm
        return MaintenanceDistance.round(raw + offsetKm)
    }

    /// A live reading from a report of this field: one the record leaves out shows the record's own last reading.
    public func displayKm(_ rawKm: Double, bits readingBits: Int, extended: Bool) -> Double {
        displayKm(leavesOut(rawKm, bits: readingBits, extended: extended) || leftOut(rawKm) ? lastRawKm : rawKm)
    }

    public func shownKm(_ rawKm: Double, capturedWallMs: Int64, live: Bool, bits readingBits: Int, extended: Bool) -> Double {
        if live && leavesOut(rawKm, bits: readingBits, extended: extended) { return displayKm(lastRawKm) }
        return shownKm(rawKm, capturedWallMs: capturedWallMs, live: live)
    }

    /// The odometer Home shows for a reading it holds: a cached one older than the record's last reading shows the
    /// record's own, so a carry-over is never added to a number from before it.
    public func shownKm(_ rawKm: Double, capturedWallMs: Int64, live: Bool) -> Double {
        if showsOwnReading(capturedWallMs, live) || leftOut(rawKm) { return displayKm(lastRawKm) }
        return displayKm(rawKm)
    }

    public func shownWallMs(_ capturedWallMs: Int64, live: Bool) -> Int64 { showsOwnReading(capturedWallMs, live) ? lastWall : capturedWallMs }

    public func shownWallMs(_ rawKm: Double, capturedWallMs: Int64, live: Bool) -> Int64 {
        !live && leftOut(rawKm) ? lastWall : shownWallMs(capturedWallMs, live: live)
    }

    public func leftOut(_ rawKm: Double) -> Bool { hasBaseline && !leftOutKm.isNaN && abs(rawKm - leftOutKm) < 0.05 }

    private func showsOwnReading(_ capturedWallMs: Int64, _ live: Bool) -> Bool { !live && hasBaseline && capturedWallMs < lastWall }

    public var last: Carry? { carries.last }

    /// A carry-over the rider hasn't opened the explanation of yet.
    public var unacknowledged: Bool { carries.contains { !$0.seen } }

    /// The rider opened the explanation: every carry-over so far counts as seen. Whether anything changed.
    @discardableResult
    public func acknowledge() -> Bool {
        var changed = false
        for i in carries.indices where !carries[i].seen { carries[i].seen = true; changed = true }
        return changed
    }

    /// Remove: the latest carry-over goes, so the total is exactly what it was before it. Whether there was one.
    @discardableResult
    public func undo() -> Bool {
        guard !carries.isEmpty else { return false }
        carries.removeLast()
        return true
    }

    /// Feeds one reading. `frame` tells frames apart; `extended`: the v1 report carried the 32-bit odometer bytes.
    @discardableResult
    public func observe(_ rawKm: Double, bits inBits: Int, extended: Bool = true, frame: Int64, wall: Int64) -> Step {
        var readingBits = inBits
        if rawKm.isNaN || rawKm.isInfinite || rawKm < 0 || !Self.known(readingBits) { return .IGNORED }
        if hasBaseline {
            if !Self.known(bits) { bits = readingBits }
            if leavesOut(rawKm, bits: readingBits, extended: extended) { leftOutKm = rawKm; return .IGNORED }
            if bits == MaintenanceDistance.bits8 && Self.tenths(readingBits) { return fromWholeKm(rawKm, readingBits, frame, wall) }
            if readingBits == MaintenanceDistance.bits32 && bits == MaintenanceDistance.bits16 { widen() }
        }
        readingBits = Self.effectiveBits(bits, readingBits)
        if !hasBaseline {
            baseline(rawKm, readingBits, wall)
            return .FIRST
        }
        let kind = MaintenanceDistance.step(lastRawKm, bits, rawKm)
        if kind == .forward || kind == .same {
            baseline(rawKm, bits, wall)
            return kind == .same ? .SAME : .FORWARD
        }
        if kind == .ignored {
            clearDrop(); lastWall = max(lastWall, wall)
            return .JITTER
        }
        if !dropPending { pending(rawKm, frame, kind, bits); return .PENDING }
        if frame == dropFrame { return .PENDING }
        if abs(MaintenanceDistance.round(rawKm - dropKm)) > MaintenanceDistance.jitterKm { pending(rawKm, frame, kind, bits); return .PENDING }
        let step: Step
        if dropKind == .wrap {
            wrappedKm = MaintenanceDistance.round(wrappedKm + MaintenanceDistance.period(bits))
            step = .WRAP
        } else {
            carry(wall, lastRawKm, dropKm)
            step = .CARRIED
        }
        baseline(rawKm, bits, wall)
        return step
    }

    /// Whether the record leaves a valid reading of this field out: whole km once it has seen tenths, a short report's
    /// 16 bits on a 32-bit record, and on a whole-km record unless they are the same counter.
    public func leavesOut(_ rawKm: Double, bits readingBits: Int, extended: Bool) -> Bool {
        if !hasBaseline || rawKm.isNaN || rawKm.isInfinite || rawKm < 0 || !Self.known(readingBits) { return false }
        let record = Self.known(bits) ? bits : readingBits
        if readingBits == MaintenanceDistance.bits8 && (Self.tenths(record) || dropPending && Self.tenths(dropBits)) { return true }
        if readingBits != MaintenanceDistance.bits16 || extended { return false }
        if record == MaintenanceDistance.bits32 { return true }
        return record == MaintenanceDistance.bits8
            && !Self.sameCounter(rawKm, wholeRawKm: lastRawKm, wholeTotalKm: MaintenanceDistance.round(lastRawKm + wrappedKm))
    }

    private func fromWholeKm(_ rawKm: Double, _ readingBits: Int, _ frame: Int64, _ wall: Int64) -> Step {
        let whole = MaintenanceDistance.round(lastRawKm + wrappedKm)
        if Self.sameCounter(rawKm, wholeRawKm: lastRawKm, wholeTotalKm: whole) {
            wrappedKm = max(0, MaintenanceDistance.round(whole - rawKm))
            baseline(rawKm, readingBits, wall)
            return .SWITCHED
        }
        let waiting = dropPending && Self.tenths(dropBits)
        if waiting && frame == dropFrame { return .PENDING }
        if !waiting || abs(MaintenanceDistance.round(rawKm - dropKm)) > MaintenanceDistance.jitterKm {
            pending(rawKm, frame, .reset, readingBits)
            return .PENDING
        }
        carry(wall, whole, dropKm)
        wrappedKm = 0
        baseline(rawKm, readingBits, wall)
        return .CARRIED
    }

    public static func sameCounter(_ tenthsKm: Double, wholeRawKm: Double, wholeTotalKm: Double) -> Bool {
        if tenthsKm >= wholeTotalKm - 1 { return true }
        if tenthsKm < wholeRawKm - 1 { return false }
        let diff = Int64((tenthsKm + 1e-6).rounded(.down)) - Int64(maintenanceJavaRound(wholeRawKm))
        let apart = ((diff % 256) + 256) % 256
        return apart <= 1 || apart >= 255
    }

    private func carry(_ wall: Int64, _ fromKm: Double, _ toKm: Double) {
        carries.append(Carry(wall: wall, fromKm: fromKm, toKm: toKm, seen: false))
        while carries.count > Self.maxCarries {
            let a = carries.removeFirst(), b = carries.removeFirst()
            carries.insert(Carry(wall: b.wall, fromKm: MaintenanceDistance.round(a.km + b.km), toKm: 0, seen: a.seen && b.seen), at: 0)
        }
    }

    private static func known(_ bits: Int) -> Bool {
        bits == MaintenanceDistance.bits8 || bits == MaintenanceDistance.bits16 || bits == MaintenanceDistance.bits32
    }

    private static func tenths(_ bits: Int) -> Bool { bits == MaintenanceDistance.bits16 || bits == MaintenanceDistance.bits32 }

    private func baseline(_ rawKm: Double, _ readingBits: Int, _ wall: Int64) {
        lastRawKm = rawKm; bits = readingBits; lastWall = max(lastWall, wall); clearDrop(); leftOutKm = .nan
    }

    private func clearDrop() { dropKm = .nan; dropFrame = 0; dropKind = nil; dropBits = MaintenanceDistance.bitsUnknown }

    private func pending(_ rawKm: Double, _ frame: Int64, _ kind: MaintenanceDistance.Kind, _ readingBits: Int) {
        dropKm = rawKm; dropFrame = frame; dropKind = kind; dropBits = readingBits
    }

    public static func effectiveBits(_ recordBits: Int, _ readingBits: Int) -> Int {
        if recordBits == MaintenanceDistance.bits32 && readingBits == MaintenanceDistance.bits16 { return MaintenanceDistance.bits32 }
        return readingBits
    }

    private func widen() {
        lastRawKm = MaintenanceDistance.round(lastRawKm + wrappedKm)
        wrappedKm = 0
        bits = MaintenanceDistance.bits32
        clearDrop()
    }

    /// Whether this differs enough from the saved record for a write: 0.1 km, a new baseline, a carry-over, a wrap, or 5 min.
    public func worthSaving(_ saved: OdometerCarry?) -> Bool {
        guard let saved else { return true }
        if saved.bits != bits || saved.hasBaseline != hasBaseline || saved.wrappedKm != wrappedKm || saved.carries != carries { return true }
        if lastWall - saved.lastWall >= Self.freshnessWriteMs { return true }
        return hasBaseline && abs(lastRawKm - saved.lastRawKm) >= MaintenanceDistance.writeStepKm - 1e-9
    }

    // MARK: the stored text (Android's, shared with the restore's merge)

    public static func encode(_ c: OdometerCarry) -> String {
        OdometerRecord.encode(OdometerRecord.Record(lastRawKm: c.lastRawKm, bits: Int64(c.bits), lastWall: c.lastWall, wrappedKm: c.wrappedKm,
                                                    leftOutKm: c.leftOutKm,
                                                    carries: c.carries.map { OdometerRecord.Carry(wall: $0.wall, fromKm: $0.fromKm, toKm: $0.toKm, seen: $0.seen) }))
    }

    /// The record in this text, or nil when there is none or it can't be read.
    public static func read(_ text: String?) -> OdometerCarry? {
        guard let r = OdometerRecord.read(text) else { return nil }
        let c = OdometerCarry()
        c.lastRawKm = r.lastRawKm; c.bits = Int(r.bits); c.lastWall = r.lastWall; c.wrappedKm = r.wrappedKm; c.leftOutKm = r.leftOutKm
        c.carries = r.carries.map { Carry(wall: $0.wall, fromKm: $0.fromKm, toKm: $0.toKm, seen: $0.seen) }
        return c
    }

    /// The record in this text, or a fresh one.
    public static func decode(_ text: String?) -> OdometerCarry { read(text) ?? OdometerCarry() }
}

extension OdometerCarry {
    /// A forgotten profile's record, by the scooter's serial (Keeper.forget): device only, never backed up.
    public static func keptKey(_ serial: String) -> String { "odometer_kept" + serial }

    /// Android's OdometerCarry.Keeper: reads and writes the records. Each reading updates the record in memory; it is
    /// written when worthSaving says so, and by flush when the connection ends. Simulation scopes never write.
    public final class Keeper {
        private let storage: MaintenanceKeeper.Storage
        private var memory: [String: OdometerCarry] = [:]
        /// The stored text each memory copy was made on: a record replaced meanwhile (a restore) drops the copy.
        private var memoryOn: [String: String?] = [:]
        private var unwrittenIds: Set<String> = []

        public init(_ storage: MaintenanceKeeper.Storage) { self.storage = storage }

        private static func real(_ profileId: String?) -> Bool {
            guard let profileId else { return false }
            return !profileId.isEmpty && !MaintenanceKeeper.simulation(profileId)
        }

        /// The latest record for a profile, with what was counted since the last write. A copy.
        public func load(_ profileId: String?) -> OdometerCarry {
            guard Self.real(profileId), let profileId else { return OdometerCarry() }
            let text = storage.read(OdometerCarry.key(profileId))
            if let kept = memory[profileId], let on = memoryOn[profileId], on == text { return kept.copy() }
            drop(profileId)
            return OdometerCarry.decode(text)
        }

        /// One reading for a real scooter's profile; nil (and nothing written) for a simulation scope.
        @discardableResult
        public func observe(_ profileId: String?, _ rawKm: Double, bits: Int, extended: Bool = true, frame: Int64, wall: Int64) -> Step? {
            guard Self.real(profileId), let profileId else { return nil }
            let text = storage.read(OdometerCarry.key(profileId))
            let c = load(profileId)
            let step = c.observe(rawKm, bits: bits, extended: extended, frame: frame, wall: wall)
            if c.worthSaving(OdometerCarry.read(text)) { store(profileId, c) } else {
                memory[profileId] = c; memoryOn[profileId] = text; unwrittenIds.insert(profileId)
            }
            return step
        }

        /// Writes what was counted since the last write (the connection ended).
        public func flush(_ profileId: String?) {
            guard let profileId, unwrittenIds.contains(profileId) else { return }
            let c = load(profileId)
            if unwrittenIds.contains(profileId) { store(profileId, c) }
            unwrittenIds.remove(profileId)
        }

        public func unwritten(_ profileId: String) -> Bool { unwrittenIds.contains(profileId) }

        /// The rider opened the explanation.
        @discardableResult public func acknowledge(_ profileId: String?) -> Bool { change(profileId) { $0.acknowledge() } }

        /// Removes the latest carry-over.
        @discardableResult public func undo(_ profileId: String?) -> Bool { change(profileId) { $0.undo() } }

        private func change(_ profileId: String?, _ edit: (OdometerCarry) -> Bool) -> Bool {
            guard Self.real(profileId), let profileId else { return false }
            let c = load(profileId)
            guard edit(c) else { return false }
            store(profileId, c)
            return true
        }

        /// A forgotten scooter: its record goes; one that has read the odometer is kept under the scooter's serial.
        public func forget(_ profileId: String?, serial: String?) {
            guard Self.real(profileId), let profileId else { return }
            let c = load(profileId)
            if let serial, !serial.isEmpty, c.hasBaseline { storage.write(OdometerCarry.keptKey(serial), OdometerCarry.encode(c)) }
            drop(profileId)
            storage.remove(OdometerCarry.key(profileId))
        }

        /// The connected scooter's serial is matched: a record kept when a profile for the same scooter was forgotten
        /// replaces this profile's own unless the own shows as high a total. The kept copy goes either way.
        @discardableResult
        public func adopt(_ profileId: String?, serial: String?) -> Bool {
            guard Self.real(profileId), let profileId, let serial, !serial.isEmpty,
                  let text = storage.read(OdometerCarry.keptKey(serial)) else { return false }
            let kept = OdometerCarry.read(text)
            storage.remove(OdometerCarry.keptKey(serial))
            guard let kept, !Self.keepsOwn(load(profileId), kept) else { return false }
            store(profileId, kept)
            return true
        }

        /// The owner's rule: the higher total wins; the kept copy only when more than the jitter above the own one's.
        public static func keepsOwn(_ own: OdometerCarry, _ kept: OdometerCarry) -> Bool {
            if !kept.hasBaseline { return own.hasBaseline }
            if !own.hasBaseline { return false }
            return MaintenanceDistance.round(kept.totalKm - own.totalKm) <= MaintenanceDistance.jitterKm
        }

        private func store(_ profileId: String, _ c: OdometerCarry) {
            let text = OdometerCarry.encode(c)
            storage.write(OdometerCarry.key(profileId), text)
            memory[profileId] = c; memoryOn[profileId] = text; unwrittenIds.remove(profileId)
        }

        private func drop(_ profileId: String) { memory[profileId] = nil; memoryOn[profileId] = nil; unwrittenIds.remove(profileId) }
    }
}

/// Android's OdometerAttention: how Home draws attention to an odometer number after a carry-over the rider hasn't
/// opened: a small orange dot at the number's top-end corner with a sonar ring, the still dot with motion off or while
/// the scooter reports speed, nothing in riding mode or off screen.
public enum OdometerAttention {
    public enum Style: String, Sendable { case NONE, SONAR, DOT }
    public static let ringMs: Int64 = 1400
    public static let ringReach: Float = 3

    public static func style(unacknowledged: Bool, opens: Bool, motion: Bool, riding: Bool, moving: Bool) -> Style {
        if !unacknowledged || !opens || riding { return .NONE }
        return motion && !moving ? .SONAR : .DOT
    }

    public static func ring(_ ms: Int64) -> Float { Float(((ms % ringMs) + ringMs) % ringMs) / Float(ringMs) }

    public static func ringRadius(dot: Float, reach: Float, progress: Float) -> Float {
        let p = max(0, min(1, progress)), out = 1 - (1 - p) * (1 - p) * (1 - p)
        return dot + (max(dot, reach) - dot) * out
    }

    public static func ringAlpha(_ progress: Float) -> Float { 1 - max(0, min(1, progress)) }
}
