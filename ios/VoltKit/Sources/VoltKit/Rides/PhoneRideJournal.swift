// The phone journal's writer (Android's PhoneRideStore: start, appendBatch, stop, delete, repairTail and row), byte for
// byte: <id>-phone.csv (START, GPS, PRESSURE, TELEMETRY, MOTION, GAP, STOP rows) and <id>-motion.csv (one line per motion
// sample), beside the ride's own journal and never mixed into it. Held to the Java by ios/Parity/phone-journal-v1.json.
// The reader is PhoneRideStore.load's port (PhoneTrack, the export lane).
//
// Not thread-safe by itself: the app's recorder calls it from its one serial queue (Android's synchronized methods).

import Foundation

/// One value in a phone row, typed as Java's row(...) prints it: Double.toString, a long, an int, a string; nil prints
/// nothing (Java's null).
public enum PhoneValue: Equatable, Sendable {
    case double(Double)
    case long(Int64)
    case int(Int)
    case string(String)

    var text: String {
        switch self {
        case .double(let d): return ChargeJava.double(d)
        case .long(let n): return String(n)
        case .int(let n): return String(n)
        case .string(let s): return s
        }
    }
}

public final class PhoneRideJournal {
    /// PhoneRideStore.HEADER.
    public static let header = "event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j\n"
    /// The motion file's header (PhoneRideStore.start).
    public static let motionHeader = "monotonic_ms,raw_x_mps2,raw_y_mps2,raw_z_mps2,linear_x_mps2,linear_y_mps2,linear_z_mps2,"
        + "earth_east_mps2,earth_north_mps2,earth_up_mps2,rotation_x,rotation_y,rotation_z,rotation_w,accuracy\n"

    public let directory: URL

    /// PhoneRideStore(File): the folder is made if needed.
    public init(directory: URL) throws {
        self.directory = directory
        var isDirectory: ObjCBool = false
        if !(FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory) && isDirectory.boolValue) {
            do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            catch { throw StoreError("Cannot create phone ride folder") }
        }
    }

    public struct StoreError: Error, Equatable { public let message: String; init(_ m: String) { message = m } }

    /// The ride id's rule ([a-zA-Z0-9-]{1,80}), else Android's "Invalid ride ID".
    public static func valid(_ id: String) -> Bool {
        guard (1...80).contains(id.utf8.count) else { return false }
        return id.utf8.allSatisfy { c in (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x2D }
    }

    private func file(_ id: String, _ suffix: String) throws -> URL {
        guard Self.valid(id) else { throw StoreError("Invalid ride ID") }
        return directory.appendingPathComponent(id + suffix)
    }

    public func rawURL(_ id: String) throws -> URL { try file(id, "-phone.csv") }
    public func motionURL(_ id: String) throws -> URL { try file(id, "-motion.csv") }

    /// A new journal (header, START with the old placement column left empty) or, for one already there (Volt was ended
    /// and the ride goes on), its torn tail cut back to the last whole line and a GAP; the motion file likewise.
    public func start(_ id: String, wallMs: Int64, monoMs: Int64) throws {
        let raw = try rawURL(id)
        if exists(raw) { try Self.repairTail(raw) }
        if size(raw) == 0 { try append(raw, Self.header + Self.row("START", wallMs, monoMs, [.string("")])) }
        else { try append(raw, Self.row("GAP", wallMs, monoMs)) }
        let motion = try motionURL(id)
        if exists(motion) { try Self.repairTail(motion) }
        if size(motion) == 0 { try append(motion, Self.motionHeader) }
    }

    /// A ride ended without its phone recording going on (a recovery that finishes it at launch, iPhone-only): each
    /// journal's torn last row cut back to the last whole line, as start does for one that goes on, so a later backup
    /// can read it. A journal left empty (Volt ended while its header was being written) gets its header again, as start
    /// writes it, so a restore doesn't skip the ride as unreadable (council #1028 r2 F06); a journal with any whole line
    /// is never touched beyond its tail, and an absent one stays absent.
    public func repairTails(_ id: String) throws {
        let raw = try rawURL(id), motion = try motionURL(id)
        for (url, header) in [(raw, Self.header), (motion, Self.motionHeader)] where exists(url) {
            try Self.repairTail(url)
            if size(url) == 0 { try append(url, header) }
        }
    }

    public func appendBatch(_ id: String, journal: String, motion: String) throws {
        if !journal.isEmpty { try append(try rawURL(id), journal) }
        if !motion.isEmpty { try append(try motionURL(id), motion) }
    }

    public func stop(_ id: String, wallMs: Int64, monoMs: Int64) throws {
        try append(try rawURL(id), Self.row("STOP", wallMs, monoMs))
    }

    public func delete(_ id: String) throws {
        for url in [try rawURL(id), try motionURL(id)] where exists(url) {
            do { try FileManager.default.removeItem(at: url) } catch { throw StoreError("Cannot delete phone ride") }
        }
    }

    /// PhoneRideStore.row: the event, wall and monotonic times, then each value (nil empty), one line.
    public static func row(_ event: String, _ wallMs: Int64, _ monoMs: Int64, _ values: [PhoneValue?] = []) -> String {
        var b = event + "," + String(wallMs) + "," + String(monoMs)
        for v in values { b += "," + (v?.text ?? "") }
        return b + "\n"
    }

    /// PhoneRideRecorder's motion line: the values joined by commas, nil empty.
    public static func motionLine(_ values: [PhoneValue?]) -> String {
        values.map { $0?.text ?? "" }.joined(separator: ",") + "\n"
    }

    /// PhoneRideStore.repairTail: an interrupted last line (no newline) is cut back to the last whole one.
    static func repairTail(_ url: URL) throws {
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        guard end > 0 else { return }
        // Read backwards in blocks until a newline.
        var at = end
        let block: UInt64 = 4096
        while at > 0 {
            let from = at >= block ? at - block : 0
            try handle.seek(toOffset: from)
            let data = try handle.read(upToCount: Int(at - from)) ?? Data()
            if at == end, data.last == 0x0A { return }
            if let i = data.lastIndex(of: 0x0A) {
                try handle.truncate(atOffset: from + UInt64(data.distance(from: data.startIndex, to: i)) + 1)
                return
            }
            at = from
        }
        try handle.truncate(atOffset: 0)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private func size(_ url: URL) -> UInt64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.uint64Value ?? 0
    }

    private func append(_ url: URL, _ text: String) throws {
        let data = Data(text.utf8)
        if !exists(url) { guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw StoreError("Cannot write phone ride") } }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }
}
