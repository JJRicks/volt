// The ride journal's file format, as RideStore.java writes and reads it: one CSV file per ride, named <uuid>.csv, with
// a fixed 15-column header and one row per event (START, BEGIN/SENSOR/COMMIT for each committed sample, GAP,
// HEARTBEAT, RECOVER, STOP, DIRECTION, NOTE, RENAME, CHARGE). The writer gives Java's bytes (Double.toString for
// numbers, SimpleDateFormat's UTC stamp, RFC 4180 quoting only where needed); the reader is RideStore.read's state
// machine, so a damaged or half-written journal reads the same on both phones. Parity: ios/Parity/rides-recorder-v1.json.
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum RideJournal {
    public static let schemaVersion = 1
    public static let header = "schema_version,event,recorded_utc,wall_ms,monotonic_ms,frame,key,numeric,text,unit,source_command,sensor_updated_monotonic_ms,sensor_age_ms,current_direction,details\n"
    /// The most readings one sample keeps (RideStore.MAX_METRICS).
    static let maxMetrics = 160
    /// A record longer than this (in UTF-16 units) makes the journal unreadable (csvRecord).
    static let maxRecordUnits = 65536
    /// RideStore.timeZoneDetail's prefix (RideExportEverything.TIME_ZONE_DETAIL).
    public static let timeZoneDetailPrefix = "time_zone="

    public enum Failure: Error, Equatable { case recordTooLarge, invalidRideId, rideExists, missing, unreadable(String) }

    /// One reading as the journal keeps it (RideStore.Sample with its text and unit): a number that isn't finite is none,
    /// the text is at most 4,096 UTF-16 units and the unit 80 (nil is "").
    public struct Reading: Equatable, Sendable {
        public let number: Double?
        public let text: String
        public let unit: String
        public let sourceCmd: Int
        public let updatedMonoMs: Int64
        public init(number: Double?, text: String? = nil, unit: String? = nil, sourceCmd: Int = -1, updatedMonoMs: Int64) {
            self.number = RideJava.finite(number) ? number : nil
            self.text = RideJava.trim(text, 4096); self.unit = RideJava.trim(unit, 80)
            self.sourceCmd = sourceCmd; self.updatedMonoMs = updatedMonoMs
        }
        /// A Telemetry reading as ScooterService records it: its number, its shown text, an empty unit, its source and time.
        public init(metric: Metric) {
            self.init(number: metric.numericValue, text: metric.value, unit: "", sourceCmd: metric.sourceCmd, updatedMonoMs: metric.updatedMs)
        }
        var sample: RideStore.Sample { RideStore.Sample(number: number, sourceCmd: sourceCmd, updatedMonoMs: updatedMonoMs) }
    }

    // ---------------------------------------------------------------- writing

    /// One journal row (RideStore.row).
    static func row(_ event: String, _ wall: Int64, _ mono: Int64, frame: String = "", key: String = "", value: String = "",
                    text: String? = "", unit: String? = "", cmd: String = "", updated: String = "", age: String = "",
                    direction: String = "", details: String = "") -> String {
        csvRow([String(schemaVersion), event, utc(wall), String(wall), String(mono), frame, key, value, text, unit, cmd, updated, age,
                direction, details])
    }

    /// RideStore.csvRow: a field is quoted only when it holds a comma, a quote, a line feed or a carriage return.
    static func csvRow(_ values: [String?]) -> String {
        var out = ""
        for value in values {
            // Java appends the comma only after something: leading empty fields lose theirs (a journal row starts with "1").
            if !out.isEmpty { out.append(",") }
            let v = value ?? ""
            if v.utf16.contains(where: { $0 == 0x2C || $0 == 0x22 || $0 == 0x0A || $0 == 0x0D }) {
                out.append("\"")
                out.append(v.replacingOccurrences(of: "\"", with: "\"\""))
                out.append("\"")
            } else { out.append(v) }
        }
        out.append("\n")
        return out
    }

    /// The recorded_utc column: SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'") in UTC, proleptic Gregorian (the same as
    /// Java's for every date after 1582).
    static func utc(_ millis: Int64) -> String {
        let (days, ms) = floorDivide(millis, 86_400_000)
        // Howard Hinnant's civil_from_days.
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        var year = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        if month <= 2 { year += 1 }
        func pad(_ n: Int64, _ width: Int) -> String {
            let digits = String(n)
            return digits.count >= width ? digits : String(repeating: "0", count: width - digits.count) + digits
        }
        // SimpleDateFormat writes the year of era: year 0 is 1 BC. Never reached by a real ride.
        let shownYear = year > 0 ? year : 1 - year
        return pad(shownYear, 4) + "-" + pad(month, 2) + "-" + pad(day, 2) + "T" + pad(ms / 3_600_000, 2) + ":"
            + pad(ms / 60_000 % 60, 2) + ":" + pad(ms / 1000 % 60, 2) + "." + pad(ms % 1000, 3) + "Z"
    }
    private static func floorDivide(_ a: Int64, _ b: Int64) -> (Int64, Int64) {
        let q = a / b, r = a % b
        return r < 0 ? (q - 1, r + b) : (q, r)
    }

    /// Java's Double.toString: the shortest digits that read back as the same double, written plainly from 10^-3 up to
    /// 10^7 ("12.5", "0.001", "1234567.0") and as computerized scientific notation outside it ("1.0E-4", "1.2345678E7").
    /// Java 11's FloatingDecimal can print one digit more than the shortest for rare doubles; see rides-recorder-v1.json's
    /// "doubles" cases for what is held to it.
    public static func javaDouble(_ value: Double) -> String { ChargeJava.double(value) }

    // ---------------------------------------------------------------- reading numbers as Java does

    /// Double.valueOf for the forms a journal holds: decimal and scientific notation with an optional sign and an optional
    /// f/F/d/D suffix, "NaN" and "[+-]Infinity", surrounded by any characters up to a space (Java trims them). Nil where
    /// Java throws. Java's hexadecimal floating-point form is not read (no journal writes it).
    static func javaParseDouble(_ raw: String) -> Double? {
        var units = Substring(raw)
        while let first = units.unicodeScalars.first, first.value <= 0x20 { units = units.dropFirst() }
        while let last = units.unicodeScalars.last, last.value <= 0x20 { units = units.dropLast() }
        var body = String(units)
        if body == "NaN" || body == "+NaN" || body == "-NaN" { return .nan }
        if body == "Infinity" || body == "+Infinity" { return .infinity }
        if body == "-Infinity" { return -.infinity }
        if let last = body.last, "fFdD".contains(last) { body.removeLast() }
        var chars = Substring(body)
        if chars.first == "+" || chars.first == "-" { chars = chars.dropFirst() }
        var mantissaDigits = 0, sawPoint = false, index = chars.startIndex
        while index < chars.endIndex {
            let c = chars[index]
            if c.isASCII && c.isNumber { mantissaDigits += 1 } else if c == "." && !sawPoint { sawPoint = true } else { break }
            index = chars.index(after: index)
        }
        guard mantissaDigits > 0 else { return nil }
        if index < chars.endIndex {
            guard chars[index] == "e" || chars[index] == "E" else { return nil }
            var exponent = chars[chars.index(after: index)...]
            if exponent.first == "+" || exponent.first == "-" { exponent = exponent.dropFirst() }
            guard !exponent.isEmpty, exponent.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        }
        return Double(body.hasPrefix("+") ? String(body.dropFirst()) : body)
    }

    /// Integer.parseInt: an optional sign and ASCII digits, within the int range.
    static func javaParseInt(_ text: String) -> Int? {
        guard let value = javaParseLong(text), value >= Int64(Int32.min), value <= Int64(Int32.max) else { return nil }
        return Int(value)
    }
    /// Long.parseLong: an optional sign and ASCII digits, within the long range.
    static func javaParseLong(_ text: String) -> Int64? {
        var digits = Substring(text)
        if digits.first == "+" || digits.first == "-" { digits = digits.dropFirst() }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int64(text)
    }

    // ---------------------------------------------------------------- reading records

    /// RideStore.csvRecord, one record at a time: RFC 4180, a carriage return outside quotes ignored, and a final record
    /// without its line feed never emitted. Throws when one record is longer than 65,536 UTF-16 units, as Java does. The
    /// state carries across fed chunks, so a file is read in pieces.
    struct RecordReader {
        private var record: [String] = []
        private var field: [UInt16] = []
        private var quoted = false, afterQuote = false
        private var size = 0
        mutating func feed<S: Sequence>(_ units: S, _ emit: ([String]) throws -> Void) throws where S.Element == UInt16 {
            for c in units {
                size += 1
                if size > maxRecordUnits { throw Failure.recordTooLarge }
                if quoted {
                    if c == 0x22 { quoted = false; afterQuote = true } else { field.append(c) }
                } else if afterQuote && c == 0x22 { field.append(c); quoted = true; afterQuote = false }
                else if c == 0x2C { record.append(String(decoding: field, as: UTF16.self)); field.removeAll(keepingCapacity: true); afterQuote = false }
                else if c == 0x0A {
                    record.append(String(decoding: field, as: UTF16.self))
                    let done = record
                    record = []; field.removeAll(keepingCapacity: true); quoted = false; afterQuote = false; size = 0
                    try emit(done)
                } else if c == 0x0D { /* CRLF; a CR inside quotes was kept above. */ }
                else if c == 0x22 && field.isEmpty && !afterQuote { quoted = true }
                else { field.append(c); afterQuote = false }
            }
        }
    }

    /// Every record of a text, in order.
    static func forEachRecord(in text: String, _ body: ([String]) throws -> Void) throws {
        var reader = RecordReader()
        try reader.feed(text.utf16, body)
    }

    /// Every record of a journal file, read in 1 MiB pieces (never the whole file at once). Each piece is decoded up to its
    /// last line feed, which is never inside a UTF-8 sequence, so the text is what decoding the whole file gives.
    static func forEachRecord(in file: URL, _ body: ([String]) throws -> Void) throws {
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: file) } catch { throw Failure.unreadable(file.lastPathComponent) }
        defer { try? handle.close() }
        var reader = RecordReader()
        var carry = Data()
        var done = false
        while !done {
            // Each piece in its own autorelease pool: FileHandle's reads are autoreleased, and a whole journal's pieces
            // would otherwise stay alive until the caller's pool drains.
            try autoreleasepool {
                let piece: Data
                do { piece = try handle.read(upToCount: 1 << 20) ?? Data() } catch { throw Failure.unreadable(file.lastPathComponent) }
                if piece.isEmpty { done = true; return }
                carry.append(piece)
                guard let last = carry.lastIndex(of: 0x0A) else { return }
                let whole = carry[carry.startIndex...last]
                try reader.feed(decode(Data(whole)).utf16, body)
                carry = Data(carry[carry.index(after: last)...])
            }
        }
        if !carry.isEmpty { try reader.feed(decode(carry).utf16, body) }
    }

    /// Every record of a text at once (small texts and tests).
    static func records(_ text: String) throws -> [[String]] {
        var result: [[String]] = []
        try forEachRecord(in: text) { result.append($0) }
        return result
    }

    /// Java's InputStreamReader("UTF-8"): malformed bytes become U+FFFD.
    static func decode(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// Whether a record is a START with readable clocks (RideStore.acceptedStartRecord). Any number is taken, as on
    /// Android: a start no phone could have written (Int64.min, past year 9999) still reads, so a restore never refuses
    /// or skips that ride (#846 r1); the replay reads its time as unset (replayStartWall).
    static func acceptedStart(_ r: [String]) -> Bool {
        r.count == 15 && r[0] == "1" && r[1] == "START" && javaParseLong(r[3]) != nil && javaParseLong(r[4]) != nil
    }

    /// The START wall time a replay keeps: one DisplayTime.shows rejects (Int64.min, past year 9999, before 1970) is read
    /// as 0, the unset clock every path already handles: shown "—", no overflow where Java would wrap (an age, the
    /// learned range's end − start, the Live Activity's clock), never the newest in recovery, listed last (#867 r1).
    /// Android keeps the raw number. The journal's own START (RideJournal.start, a restore's identity) stays raw.
    static func replayStartWall(_ raw: Int64) -> Int64 { DisplayTime.shows(raw) ? raw : 0 }

    /// RideStore.read's state machine, one record at a time: rows before the first START are skipped; a sample counts
    /// only as a whole BEGIN/SENSOR/COMMIT frame with matching frame number, clocks and counts; a row with an unreadable
    /// number is skipped and drops the frame being read. GAP rows never carry the switch-off mark (Android's replay
    /// doesn't read it back either).
    ///
    /// FAST rows (2.0.9, RideStore+Fast.swift): placement first, then their own parse. Every record but a FAST row closes
    /// the FAST rows after a COMMIT; a FAST row read while they are open (right after an accepted COMMIT, nothing else
    /// since) becomes a `.fast` row, and Accumulator.fast decides whether it counts. A FAST row never touches the frame
    /// being read (as builds before 2.0.9 leave it for an event they don't know), and one that doesn't parse is ignored
    /// on its own (Android #1053 r1, F08).
    struct RowReader {
        private var started = false
        private var fastOpen = false
        private var pending: [String: Reading]?
        private var pendingFrame = ""
        private var pendingWall: Int64 = 0, pendingMono: Int64 = 0
        private var expectedSensors = -1

        mutating func take(_ r: [String]) -> RideStore.Row? {
            if r.count == 15 && r[0] == "1" && r[1] == RideStore.fastRow { return fast(r) }
            fastOpen = false
            if r.count != 15 || r[0] != "1" { pending = nil; return nil }
            let event = r[1]
            guard let wall = javaParseLong(r[3]), let mono = javaParseLong(r[4]) else { pending = nil; return nil }
            if !started {
                guard acceptedStart(r) else { return nil }
                started = true
                return .start(wallMs: replayStartWall(wall), monoMs: mono, scooterId: r[6], label: r[8], direction: r[13])
            }
            switch event {
            case "RENAME": return .rename(r[14])
            case "BEGIN":
                if r[7].isEmpty { expectedSensors = -1 } else {
                    guard let n = javaParseInt(r[7]) else { pending = nil; return nil }
                    expectedSensors = n
                }
                pending = [:]; pendingFrame = r[5]; pendingWall = wall; pendingMono = mono
                return nil
            case "SENSOR" where pending != nil && pendingFrame == r[5] && pendingWall == wall && pendingMono == mono
                && pending!.count < maxMetrics:
                var value: Double?
                if !r[7].isEmpty {
                    guard let parsed = javaParseDouble(r[7]) else { pending = nil; return nil }
                    value = parsed
                }
                guard let cmd = javaParseInt(r[10]), let updated = javaParseLong(r[11]) else { pending = nil; return nil }
                pending![r[6]] = Reading(number: value, text: r[8], unit: r[9], sourceCmd: cmd, updatedMonoMs: updated)
                return nil
            case "COMMIT" where pending != nil && pendingFrame == r[5] && pendingWall == wall && pendingMono == mono
                && (expectedSensors < 0 || expectedSensors == pending!.count):
                if !r[7].isEmpty {
                    guard let n = javaParseInt(r[7]) else { pending = nil; return nil }
                    if n != pending!.count { return nil }
                }
                let values = pending!.mapValues { $0.sample }
                pending = nil
                fastOpen = true
                return .sample(wallMs: wall, monoMs: mono, values: values, frame: r[5])
            case "GAP": pending = nil; return .gap(wallMs: wall, monoMs: mono)
            case "HEARTBEAT": pending = nil; return .heartbeat(wallMs: wall, monoMs: mono)
            case "RECOVER": pending = nil; return .recover
            case "STOP": pending = nil; return .stop(wallMs: wall, monoMs: mono, details: r[14])
            case "NOTE": return .note(r[14])
            case "CHARGE": return .charge(r[14])
            case "DIRECTION": return .direction(r[13])
            default: return nil
            }
        }
        /// A FAST row (RideStore.read's FAST branch): only one right after a COMMIT can count; its value and sensor clock
        /// must be there and every number parse, else it is ignored on its own. Its wall time is never read.
        private func fast(_ r: [String]) -> RideStore.Row? {
            guard started, fastOpen, !r[7].isEmpty, !r[11].isEmpty, let value = javaParseDouble(r[7]), let command = javaParseInt(r[10]),
                  let mono = javaParseLong(r[4]), let updated = javaParseLong(r[11]) else { return nil }
            return .fast(frame: r[5], key: r[6], value: value, command: command, monoMs: mono, updatedMs: updated)
        }
    }

    /// The journal's events as RideStore.read takes them (RowReader over every record). Throws when a record is too large.
    public static func rows(_ text: String) throws -> [RideStore.Row] {
        var rows: [RideStore.Row] = []
        var reader = RowReader()
        try forEachRecord(in: text) { if let row = reader.take($0) { rows.append(row) } }
        return rows
    }

    /// Feeds rows to a replay as RideStore.replay does: nothing before START, then every row to the accumulator.
    private struct Replayer {
        let id: String, keepAllPoints: Bool, inspector: LearnedRangeEstimate.Inspector?
        var reader = RowReader()
        var accumulator: RideStore.Accumulator?
        mutating func take(_ record: [String]) {
            guard let row = reader.take(record) else { return }
            if let accumulator { accumulator.apply(row); return }
            accumulator = RideStore.replay([row], id: id, keepAllPoints: keepAllPoints, inspector: inspector)
        }
    }

    /// RideStore.finishedStop: the STOP row's columns when the journal ends with a STOP followed only by whole RENAME rows
    /// (the only rows Volt appends after STOP), read from its last 16 KB; nil otherwise (quotes, carriage returns, a
    /// partial last row or any other event), and then the caller replays.
    static func finishedStop(_ file: URL) -> [String]? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let length = try? handle.seekToEnd(), length > 0 else { return nil }
        let window = Swift.min(length, 16384)
        guard (try? handle.seek(toOffset: length - window)) != nil, let tail = try? handle.read(upToCount: Int(window)),
              tail.count == Int(window) else { return nil }
        let text = decode(tail)
        guard text.hasSuffix("\n") else { return nil }
        let lines = text.dropLast().split(separator: "\n", omittingEmptySubsequences: false)
        // The window's first line may start mid-row; it is never trusted.
        let first = window < length ? 1 : 0
        var i = lines.count - 1
        while i >= first {
            let line = lines[i]
            if line.contains("\"") || line.contains("\r") { return nil }
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if f.count != 15 || f[0] != "1" { return nil }
            if f[1] == "RENAME" { i -= 1; continue }
            if f[1] != "STOP" { return nil }
            guard javaParseLong(f[3]) != nil, javaParseLong(f[4]) != nil else { return nil }
            return f
        }
        return nil
    }

    /// A journal read and replayed (RideStore.read): nil without a START row.
    static func replay(_ text: String, id: String, keepAllPoints: Bool = false) throws -> RideStore.Accumulator? {
        var replayer = Replayer(id: id, keepAllPoints: keepAllPoints, inspector: nil)
        try forEachRecord(in: text) { replayer.take($0) }
        return replayer.accumulator
    }

    /// replay(file:) for a restore's own checks (2.0.9; Android's RideStore.inspectStaged): the same records, read as
    /// UTF-8 bytes in 1 MiB blocks with no text decoded but each field, so a staged journal replays several times
    /// faster. Gives exactly what replay(file:) gives: a byte that isn't valid UTF-8 (which replay would read as U+FFFD)
    /// throws `StagedRead.notUTF8` before anything depends on it, and the caller replays the usual way.
    enum StagedRead: Error { case notUTF8 }
    static func replayStaged(file: URL, id: String) throws -> RideStore.Accumulator? {
        var replayer = Replayer(id: id, keepAllPoints: false, inspector: nil)
        try forEachStagedRecord(in: file) { replayer.take($0) }
        return replayer.accumulator
    }
    /// forEachRecord(in: file) over UTF-8 bytes (see replayStaged). The delimiters are ASCII, which never occur inside a
    /// UTF-8 sequence, so each field holds the same characters; a record's size counts UTF-16 units as Java does.
    static func forEachStagedRecord(in file: URL, _ body: ([String]) throws -> Void) throws {
        let fd = open(file.path, O_RDONLY)
        guard fd >= 0 else { throw Failure.unreadable(file.lastPathComponent) }
        defer { close(fd) }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 1)
        defer { buffer.deallocate() }
        var utf8 = StrictUTF8()
        var record: [String] = [], field: [UInt8] = []
        var quoted = false, afterQuote = false, size = 0
        field.reserveCapacity(256)
        while true {
            let n = read(fd, buffer.baseAddress, buffer.count)
            if n < 0 { throw Failure.unreadable(file.lastPathComponent) }
            if n == 0 { break }
            for c in UnsafeRawBufferPointer(rebasing: buffer[0..<n]) {
                if c >= 0x80 || !utf8.idle {
                    guard utf8.feed(c, { _ in }) else { throw StagedRead.notUTF8 }
                    // A UTF-16 unit for each character's first byte, two for a 4-byte one.
                    if c & 0xC0 != 0x80 { size += c >= 0xF0 ? 2 : 1 }
                } else { size += 1 }
                if size > maxRecordUnits { throw utf8.idle ? Failure.recordTooLarge : StagedRead.notUTF8 }
                if quoted {
                    if c == 0x22 { quoted = false; afterQuote = true } else { field.append(c) }
                } else if afterQuote && c == 0x22 { field.append(c); quoted = true; afterQuote = false }
                else if c == 0x2C { record.append(String(decoding: field, as: UTF8.self)); field.removeAll(keepingCapacity: true); afterQuote = false }
                else if c == 0x0A {
                    record.append(String(decoding: field, as: UTF8.self))
                    let done = record
                    record = []; record.reserveCapacity(15); field.removeAll(keepingCapacity: true); quoted = false; afterQuote = false; size = 0
                    try body(done)
                } else if c == 0x0D { /* CRLF; a CR inside quotes was kept above. */ }
                else if c == 0x22 && field.isEmpty && !afterQuote { quoted = true }
                else { field.append(c); afterQuote = false }
            }
        }
        if !utf8.idle { throw StagedRead.notUTF8 }
    }

    /// A journal file read and replayed one record at a time, as RideStore.read streams it: memory stays at one record
    /// plus the replay's sums and (bounded, unless keepAllPoints) points, whatever the file's size.
    static func replay(file: URL, id: String, keepAllPoints: Bool = false, inspector: LearnedRangeEstimate.Inspector? = nil) throws
        -> RideStore.Accumulator? {
        var replayer = Replayer(id: id, keepAllPoints: keepAllPoints, inspector: inspector)
        try forEachRecord(in: file) { replayer.take($0) }
        return replayer.accumulator
    }

    /// A journal's scooter and START clocks from its first four records, or nil (RideStore.start): with the scooter, the
    /// two clocks identify one recording even under another id.
    public struct Start: Equatable, Sendable { public let scooterId: String; public let wallMs, monotonicMs: Int64 }
    public static func start(_ text: String) -> Start? {
        guard let records = try? records(String(text.prefix(4 * maxRecordUnits))) else { return nil }
        for r in records.prefix(4) where acceptedStart(r) {
            return Start(scooterId: r[6], wallMs: javaParseLong(r[3])!, monotonicMs: javaParseLong(r[4])!)
        }
        return nil
    }

    /// RideStore.repairTail: the journal rewritten without an unfinished trailing frame, before appending after a crash.
    /// Records that aren't 15 columns go; every other record is written again as csvRow writes it.
    static func repaired(_ text: String) throws -> String {
        var out = ""
        var pending: [[String]]?
        for row in try records(text) {
            if row.count != 15 { continue }
            // A FAST row inside a frame (never written by Volt) is dropped and the frame kept, as a replay ignores it and
            // keeps the frame (Android #1053 r2, F04). Other rows Volt doesn't know still end the frame.
            if pending != nil && row[0] == "1" && row[1] == RideStore.fastRow { continue }
            switch row[1] {
            case "BEGIN": pending = [row]
            case "SENSOR": if pending != nil && pending!.count <= maxMetrics { pending!.append(row) }
            case "COMMIT":
                if let frame = pending, frame[0][5] == row[5] {
                    for r in frame { out += csvRow(r) }
                    out += csvRow(row)
                }
                pending = nil
            default: pending = nil; out += csvRow(row)
            }
        }
        return out
    }

    /// RideStore.repairTail on a file, one record at a time: the same output as `repaired`, written through a buffer to
    /// "<name>.repair" and moved over the journal. Memory stays at one record, the frame being read (at most 161 rows)
    /// and the write buffer, whatever the journal's size.
    static func repair(file: URL) throws {
        let temporary = file.deletingLastPathComponent().appendingPathComponent(file.lastPathComponent + ".repair")
        let manager = FileManager.default
        try? manager.removeItem(at: temporary)
        guard manager.createFile(atPath: temporary.path, contents: nil), let out = try? FileHandle(forWritingTo: temporary) else {
            throw Failure.unreadable(temporary.lastPathComponent)
        }
        var buffer = Data()
        func put(_ row: [String]) throws {
            buffer.append(contentsOf: csvRow(row).utf8)
            if buffer.count >= 1 << 16 { try autoreleasepool { try out.write(contentsOf: buffer) }; buffer.removeAll(keepingCapacity: true) }
        }
        do {
            var pending: [[String]]?
            try forEachRecord(in: file) { row in
                if row.count != 15 { return }
                if pending != nil && row[0] == "1" && row[1] == RideStore.fastRow { return }
                switch row[1] {
                case "BEGIN": pending = [row]
                case "SENSOR": if pending != nil && pending!.count <= maxMetrics { pending!.append(row) }
                case "COMMIT":
                    if let frame = pending, frame[0][5] == row[5] { for r in frame { try put(r) }; try put(row) }
                    pending = nil
                default: pending = nil; try put(row)
                }
            }
            if !buffer.isEmpty { try out.write(contentsOf: buffer) }
            try out.synchronize()
            try out.close()
        } catch { try? out.close(); try? manager.removeItem(at: temporary); throw error }
        #if canImport(Darwin)
        do { _ = try manager.replaceItemAt(file, withItemAt: temporary) }
        catch { try? manager.removeItem(at: temporary); throw Failure.unreadable(file.lastPathComponent) }
        #else
        guard LinuxTestFiles.replace(file, with: temporary) else {   // Linux CI only
            try? manager.removeItem(at: temporary); throw Failure.unreadable(file.lastPathComponent)
        }
        #endif
    }

    /// Whether a sample key is one the journal never keeps (RideStore.isSecret).
    static func isSecret(_ key: String) -> Bool {
        let lower = key.lowercased()
        return lower.contains("password") || lower.contains("token") || lower.contains("credential")
            || lower.contains("owner_identity") || lower.contains("auth_identity") || lower == "pin"
    }

    /// RideStore.timeZoneDetail: START's details for a time zone id, empty unless it looks like one.
    static func timeZoneDetail(_ timeZone: String?) -> String {
        guard let timeZone, (1...64).contains(timeZone.utf16.count),
              timeZone.unicodeScalars.allSatisfy({ ($0.isASCII && (CharacterSet.alphanumerics.contains($0))) || "_+/-".unicodeScalars.contains($0) })
        else { return "" }
        return timeZoneDetailPrefix + timeZone
    }
}
