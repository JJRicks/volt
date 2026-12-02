// The ride journal's file format, as RideStore.java writes and reads it: one CSV file per ride, named <uuid>.csv, with
// a fixed 15-column header and one row per event (START, BEGIN/SENSOR/COMMIT for each committed sample, GAP,
// HEARTBEAT, RECOVER, STOP, DIRECTION, NOTE, RENAME, CHARGE). The writer gives Java's bytes (Double.toString for
// numbers, SimpleDateFormat's UTC stamp, RFC 4180 quoting only where needed); the reader is RideStore.read's state
// machine, so a damaged or half-written journal reads the same on both phones. Parity: ios/Parity/rides-recorder-v1.json.
import Foundation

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

    /// One reading as the journal keeps it (RideStore.Sample with its text and unit). The number is kept as given, NaN
    /// included, because Java writes it as it is; the summary maths reads only finite, fresh numbers.
    public struct Reading: Equatable, Sendable {
        public let number: Double?
        public let text: String?
        public let unit: String?
        public let sourceCmd: Int
        public let updatedMonoMs: Int64
        public init(number: Double?, text: String? = nil, unit: String? = nil, sourceCmd: Int = -1, updatedMonoMs: Int64) {
            self.number = number; self.text = text; self.unit = unit; self.sourceCmd = sourceCmd; self.updatedMonoMs = updatedMonoMs
        }
        /// A Telemetry reading as ScooterService records it: its number, its shown text, an empty unit, its source and time.
        public init(metric: Metric) {
            self.init(number: metric.numericValue, text: metric.value, unit: "", sourceCmd: metric.sourceCmd, updatedMonoMs: metric.updatedMs)
        }
        public static func == (a: Reading, b: Reading) -> Bool {
            let numbers: Bool
            switch (a.number, b.number) {
            case (nil, nil): numbers = true
            case let (x?, y?): numbers = x.bitPattern == y.bitPattern || x.isNaN && y.isNaN
            default: numbers = false
            }
            return numbers && a.text == b.text && a.unit == b.unit && a.sourceCmd == b.sourceCmd && a.updatedMonoMs == b.updatedMonoMs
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
        for (index, value) in values.enumerated() {
            if index > 0 { out.append(",") }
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
    public static func javaDouble(_ value: Double) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
        if value == 0 { return value.sign == .minus ? "-0.0" : "0.0" }
        let (digits, exponent) = shortestDigits(abs(value))
        let sign = value < 0 ? "-" : ""
        // value = 0.d1d2d3... x 10^exponent
        if exponent > 0 && exponent < 8 {
            let count = digits.count
            if count <= exponent {
                return sign + String(digits) + String(repeating: "0", count: exponent - count) + ".0"
            }
            return sign + String(digits.prefix(exponent)) + "." + String(digits.dropFirst(exponent))
        }
        if exponent <= 0 && exponent > -3 {
            return sign + "0." + String(repeating: "0", count: -exponent) + String(digits)
        }
        let rest = digits.dropFirst()
        return sign + String(digits.first!) + "." + (rest.isEmpty ? "0" : String(rest)) + "E" + String(exponent - 1)
    }

    /// The shortest round-trip digits of a positive finite double (Swift's description gives them) and the exponent e
    /// with value = 0.digits x 10^e.
    private static func shortestDigits(_ value: Double) -> ([Character], Int) {
        let text = value.description
        var mantissa = Substring(text)
        var exponent = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            mantissa = text[..<e]
            exponent = Int(text[text.index(after: e)...])!
        }
        var digits: [Character] = []
        var pointAt: Int?
        for c in mantissa {
            if c == "." { pointAt = digits.count } else { digits.append(c) }
        }
        var point = pointAt ?? digits.count
        while digits.first == "0" { digits.removeFirst(); point -= 1 }
        while digits.last == "0" { digits.removeLast() }
        return (digits, point + exponent)
    }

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

    /// RideStore.csvRecord over a whole journal: RFC 4180, a carriage return outside quotes ignored, and a final record
    /// without its line feed dropped. Throws when one record is longer than 65,536 UTF-16 units, as Java does.
    static func records(_ text: String) throws -> [[String]] {
        var result: [[String]] = []
        var record: [String] = []
        var field: [UInt16] = []
        var quoted = false, afterQuote = false
        var size = 0
        for c in text.utf16 {
            size += 1
            if size > maxRecordUnits { throw Failure.recordTooLarge }
            if quoted {
                if c == 0x22 { quoted = false; afterQuote = true } else { field.append(c) }
            } else if afterQuote && c == 0x22 { field.append(c); quoted = true; afterQuote = false }
            else if c == 0x2C { record.append(String(decoding: field, as: UTF16.self)); field.removeAll(keepingCapacity: true); afterQuote = false }
            else if c == 0x0A {
                record.append(String(decoding: field, as: UTF16.self))
                result.append(record)
                record = []; field.removeAll(keepingCapacity: true); quoted = false; afterQuote = false; size = 0
            } else if c == 0x0D { /* CRLF; a CR inside quotes was kept above. */ }
            else if c == 0x22 && field.isEmpty && !afterQuote { quoted = true }
            else { field.append(c); afterQuote = false }
        }
        return result
    }

    /// Java's InputStreamReader("UTF-8"): malformed bytes become U+FFFD.
    static func decode(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// Whether a record is a START with readable clocks (RideStore.acceptedStartRecord).
    static func acceptedStart(_ r: [String]) -> Bool {
        r.count == 15 && r[0] == "1" && r[1] == "START" && javaParseLong(r[3]) != nil && javaParseLong(r[4]) != nil
    }

    /// The journal's events as RideStore.read takes them: rows before the first START are skipped; a sample counts only
    /// as a whole BEGIN/SENSOR/COMMIT frame with matching frame number, clocks and counts; a row with an unreadable number
    /// is skipped and drops the frame being read. GAP rows never carry the switch-off mark (Android's replay doesn't
    /// read it back either). Throws when a record is too large.
    public static func rows(_ text: String) throws -> [RideStore.Row] {
        var rows: [RideStore.Row] = []
        var started = false
        var pending: [String: Reading]?
        var pendingFrame = ""
        var pendingWall: Int64 = 0, pendingMono: Int64 = 0
        var expectedSensors = -1
        for r in try records(text) {
            if r.count != 15 || r[0] != "1" { pending = nil; continue }
            let event = r[1]
            guard let wall = javaParseLong(r[3]), let mono = javaParseLong(r[4]) else { pending = nil; continue }
            if !started {
                if acceptedStart(r) {
                    rows.append(.start(wallMs: wall, monoMs: mono, scooterId: r[6], label: r[8], direction: r[13]))
                    started = true
                }
                continue
            }
            switch event {
            case "RENAME": rows.append(.rename(r[14]))
            case "BEGIN":
                if r[7].isEmpty { expectedSensors = -1 } else {
                    guard let n = javaParseInt(r[7]) else { pending = nil; continue }
                    expectedSensors = n
                }
                pending = [:]; pendingFrame = r[5]; pendingWall = wall; pendingMono = mono
            case "SENSOR" where pending != nil && pendingFrame == r[5] && pendingWall == wall && pendingMono == mono
                && pending!.count < maxMetrics:
                var value: Double?
                if !r[7].isEmpty {
                    guard let parsed = javaParseDouble(r[7]) else { pending = nil; continue }
                    value = parsed
                }
                guard let cmd = javaParseInt(r[10]), let updated = javaParseLong(r[11]) else { pending = nil; continue }
                pending![r[6]] = Reading(number: value, text: r[8], unit: r[9], sourceCmd: cmd, updatedMonoMs: updated)
            case "COMMIT" where pending != nil && pendingFrame == r[5] && pendingWall == wall && pendingMono == mono
                && (expectedSensors < 0 || expectedSensors == pending!.count):
                if !r[7].isEmpty {
                    guard let n = javaParseInt(r[7]) else { pending = nil; continue }
                    if n != pending!.count { continue }
                }
                rows.append(.sample(wallMs: wall, monoMs: mono, values: pending!.mapValues { $0.sample }))
                pending = nil
            case "GAP": rows.append(.gap(wallMs: wall, monoMs: mono)); pending = nil
            case "HEARTBEAT": rows.append(.heartbeat(wallMs: wall, monoMs: mono)); pending = nil
            case "RECOVER": rows.append(.recover); pending = nil
            case "STOP": rows.append(.stop(wallMs: wall, monoMs: mono, details: r[14])); pending = nil
            case "NOTE": rows.append(.note(r[14]))
            case "CHARGE": rows.append(.charge(r[14]))
            case "DIRECTION": rows.append(.direction(r[13]))
            default: break
            }
        }
        return rows
    }

    /// A journal read and replayed (RideStore.read): nil without a START row.
    static func replay(_ text: String, id: String, keepAllPoints: Bool = false) throws -> RideStore.Accumulator? {
        RideStore.replay(try rows(text), id: id, keepAllPoints: keepAllPoints)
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
