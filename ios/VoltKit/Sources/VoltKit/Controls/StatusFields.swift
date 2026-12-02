// Field-presence view of one 0x70 vehicle-status reply. Ported from Volt's StatusFields.java.
// A missing byte is absent, never zero; a present zero is a real value. Offsets use the official numbering (after the
// status byte), so offset n is Frame.data[n + 1].

public struct StatusFields: Sendable {
    /// Java's StatusFields.NONE, named so it can't be mistaken for Optional.none.
    public static let empty = StatusFields(frame: nil, observedMs: -1)

    public let frame: Frame?
    public let observedMs: Int64

    init(frame: Frame?, observedMs: Int64) { self.frame = frame; self.observedMs = observedMs }

    /// Accepts only a 0x70 frame with status 0; any other frame gives an empty snapshot that is not accepted.
    public static func of(_ frame: Frame?, observedMs: Int64) -> StatusFields {
        if let frame, frame.cmd == 0x70, !frame.data.isEmpty, frame.data[0] == 0 { return StatusFields(frame: frame, observedMs: observedMs) }
        return StatusFields(frame: nil, observedMs: observedMs)
    }

    public var accepted: Bool { frame != nil }
    /// The official data length, without the status byte.
    public var length: Int { frame.map { $0.data.count - 1 } ?? 0 }
    public func has(_ offset: Int, _ length: Int) -> Bool { frame != nil && offset >= 0 && length > 0 && offset + length <= self.length }
    /// nil when absent, never 0-for-absent.
    public func u8(_ offset: Int) -> Int? { has(offset, 1) ? Int(frame!.data[offset + 1]) : nil }
    public func be32(_ offset: Int) -> Int64? {
        guard has(offset, 4), let d = frame?.data else { return nil }
        let o = offset + 1
        return Int64(d[o]) << 24 | Int64(d[o + 1]) << 16 | Int64(d[o + 2]) << 8 | Int64(d[o + 3])
    }
    public func ageMs(_ nowMs: Int64) -> Int64 { frame == nil || observedMs < 0 ? Int64.max : nowMs - observedMs }
    /// Accepted and observed within maxAgeMs (inclusive), never from the future.
    public func fresh(_ nowMs: Int64, _ maxAgeMs: Int64) -> Bool {
        let age = ageMs(nowMs)
        return frame != nil && observedMs > 0 && age >= 0 && age <= maxAgeMs
    }
}
