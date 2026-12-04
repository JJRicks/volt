// CrashRecord.java: the last crash, for the report diagnostics file only. Android keeps the exception's class, its
// causes' classes and Volt's own stack frames; never a message (a message can carry any text) and never another
// package's frame. The iPhone keeps the same file ("volt-crash-v1"): the Objective-C exception's name or the signal
// that ended Volt, and Volt's own frames as offsets into the app ("Volt+0x1a2b3c", matched to code with the build's
// symbols), never another library's. One small file, written once as the process dies, read only when a report is built;
// a later crash replaces it. No third-party crash reporter.
import Foundation

public struct CrashRecord: Equatable, Sendable {
    public static let FORMAT = "volt-crash-v1"
    /// Own frames kept per throwable and in all, and causes kept below the top one.
    public static let MAX_FRAMES = 24, MAX_TOTAL_FRAMES = 48, MAX_CAUSES = 4
    /// A file larger than this is not one of ours.
    public static let MAX_FILE_BYTES = 16 * 1024
    public static let FILE_NAME = "last-crash.txt"
    /// A class or exception name; anything else (a message, a path) never reaches the record.
    static let CLASS = "[A-Za-z_$][A-Za-z0-9_$]*(\\.[A-Za-z_$][A-Za-z0-9_$]*){0,12}"
    /// Android's own frame (Class.method:line) or the iPhone's (Volt+0x offset into the app's image).
    static let FRAME = "[A-Za-z_$][A-Za-z0-9_$]{0,63}\\.[A-Za-z_$<>][A-Za-z0-9_$<>]{0,47}:-?[0-9]{1,6}|Volt\\+0x[0-9a-f]{1,12}"

    public struct Thrown: Equatable, Sendable {
        public let exception: String
        public let frames: [String]
        public let otherFrames: Int
    }
    public let wallMs: Int64
    public let appVersion: String
    /// The thrown exception first, then its causes (at most MAX_CAUSES).
    public let chain: [Thrown]

    /// What ended Volt, before it is written: a name and the frames' return addresses.
    public struct Crash {
        public let name: String
        /// Return addresses, innermost first.
        public let addresses: [UInt]
        public init(name: String, addresses: [UInt]) { self.name = name; self.addresses = addresses }
    }

    /// The file's text: one fact per line, every value checked by its pattern. `own` turns an address into Volt's own
    /// frame ("Volt+0x…"), or nil for another library's.
    public static func encode(_ crash: Crash, appVersion: String?, wallMs: Int64, own: (UInt) -> String?) -> String {
        var out = FORMAT + "\n"
        out += "wall=\(max(0, wallMs))\n"
        out += "version=\(version(appVersion))\n"
        out += "exception=\(className(crash.name))\n"
        var kept = 0, other = 0
        for address in crash.addresses {
            if let frame = own(address), JavaRegex.matches(frame, FRAME), kept < MAX_FRAMES { out += "at=\(frame)\n"; kept += 1 } else { other += 1 }
        }
        out += "other=\(other)\n"
        return out
    }

    /// A saved file's record, or nil when it is not one. Lines that fail their pattern are dropped.
    public static func decode(_ text: String?) -> CrashRecord? {
        guard let text, text.hasPrefix(FORMAT + "\n") else { return nil }
        var wall: Int64 = 0
        var version = "unknown"
        var chain: [Thrown] = []
        var exception: String?
        var frames: [String] = []
        var other = 0, total = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]), value = String(line[line.index(after: eq)...])
            switch key {
            case "wall": wall = number(value)
            case "version": version = Self.version(value)
            case "exception":
                if let exception { chain.append(Thrown(exception: exception, frames: frames, otherFrames: other)) }
                if chain.count > MAX_CAUSES { exception = nil; break }
                exception = className(value); frames = []; other = 0
            case "at":
                if exception != nil && frames.count < MAX_FRAMES && total < MAX_TOTAL_FRAMES && JavaRegex.matches(value, FRAME) { frames.append(value); total += 1 }
            case "other":
                if exception != nil { other = Int(min(100_000, number(value))) }
            default: break
            }
        }
        if let exception, chain.count <= MAX_CAUSES { chain.append(Thrown(exception: exception, frames: frames, otherFrames: other)) }
        return chain.isEmpty ? nil : CrashRecord(wallMs: wall, appVersion: version, chain: chain)
    }

    /// The saved record, or nil: none, unreadable or too large. Never throws.
    public static func read(_ file: URL?) -> CrashRecord? {
        guard let file, let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: MAX_FILE_BYTES + 1), data.count <= MAX_FILE_BYTES else { return nil }
        return decode(String(decoding: data, as: UTF8.self))
    }

    /// Writes through a temporary file and a rename, so a half-written record is never read.
    @discardableResult
    public static func write(_ file: URL, _ text: String) -> Bool {
        let temp = file.appendingPathExtension("tmp")
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: temp)
            if FileManager.default.fileExists(atPath: file.path) { _ = try FileManager.default.replaceItemAt(file, withItemAt: temp) }
            else { try FileManager.default.moveItem(at: temp, to: file) }
            return true
        } catch { try? FileManager.default.removeItem(at: temp); return false }
    }

    static func className(_ name: String?) -> String {
        guard let name, name.count <= 200, JavaRegex.matches(name, CLASS) else { return "unknown" }
        return name
    }
    public static func version(_ v: String?) -> String { v.map { JavaRegex.matches($0, CommandLog.APP_VERSION) ? $0 : "unknown" } ?? "unknown" }
    static func number(_ v: String) -> Int64 { max(0, Int64(v.trimmingCharacters(in: .whitespaces)) ?? 0) }
}
