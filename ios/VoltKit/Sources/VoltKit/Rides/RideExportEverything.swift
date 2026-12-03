// Port of RideExportEverything.java: the Everything (JSON) ride export, one UTF-8 file with everything Volt recorded
// for one ride (docs/ride-export-everything.md), byte for byte Android's. Written as a stream: the phone journal and
// the motion file are copied row by row, and only the scooter readings are held (as JSON text, once per change) until
// the scooter part is written. Leaves out the readings DiagnosticsBundle.WITHHELD names and the Volt scooter profile id.
// English and locale-independent; it never reads the text catalog.
import Foundation

enum RideExportEverything {
    static let format = "volt-ride-everything"
    static let version = 1
    static let timeZoneDetail = "time_zone="
    /// DiagnosticsBundle.WITHHELD: readings that identify the scooter or battery, or are raw payload bytes.
    static let withheld: Set<String> = ["scooter_serial", "battery_serial_raw", "ride_read_raw", "fault_history_raw"]

    private static let SCHEMA = 0, EVENT = 1, WALL = 3, MONO = 4, FRAME = 5, KEY = 6, NUMERIC = 7, TEXT = 8, UNIT = 9, CMD = 10,
                       UPDATED = 11, DIRECTION = 13, DETAILS = 14, COLUMNS = 15
    private static let maxLine = 65536

    private static let phoneEvents: [[String]] = [
        ["START", "wall_ms", "monotonic_ms", "placement"],
        ["GPS", "fix_time_utc_ms", "fix_monotonic_ms", "latitude", "longitude", "accuracy_m", "speed_mps",
         "speed_accuracy_mps", "altitude_m", "vertical_accuracy_m"],
        ["PRESSURE", "wall_ms", "sensor_monotonic_ms", "pressure_hpa"],
        ["TELEMETRY", "wall_ms", "monotonic_ms", "speed_kmh", "power_w", "battery_percent",
         "speed_updated_monotonic_ms", "power_updated_monotonic_ms", "battery_updated_monotonic_ms"],
        ["MOTION", "wall_ms", "monotonic_ms", "motion_rows", "peak_linear_mps2"],
        ["GAP", "wall_ms", "monotonic_ms"],
        ["STOP", "wall_ms", "monotonic_ms"]]
    private static let otherPhoneEvent = ["", "wall_ms", "monotonic_ms", "a", "b", "c", "d", "e", "f", "g", "h", "i", "j"]

    struct Failure: Error { let message: String }

    /// Writes the file. `journal`: the scooter sensor journal (nil or missing for a phone-only recording); `summary` its
    /// analysis; `phoneRaw` and `motion` the phone files (nil or missing when not recorded); `track` the loaded phone
    /// recording. `atExport` is the phone's time zone id now; `cancelled` is checked between rows.
    static func write(to output: URL, rideId: String, appVersion: String?, journal: URL?, summary: RideStore.Summary?,
                      phoneRaw: URL?, motion: URL?, track: PhoneTrack?, atExport: String, cancelled: () -> Bool = { false }) throws {
        let scooter: Scooter? = try journal.flatMap { isFile($0) ? try Scooter.scan($0, cancelled) : nil }
        guard FileManager.default.createFile(atPath: output.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: output) else { throw Failure(message: "Could not create the export") }
        let out = Out(handle)
        defer { try? handle.close() }
        var anchors: [[String]] = []
        out.write("{\"format\":"); out.write(RideExportText.quote(format))
        out.write(",\"formatVersion\":"); out.write(String(version))
        out.write(",\"rideId\":"); out.write(RideExportText.quote(rideId))
        out.write(",\"app\":{\"version\":"); out.write(RideExportText.quote(appVersion.map { $0.isEmpty ? "unknown" : $0 } ?? "unknown"))
        out.write("},\"timeZone\":{\"recorded\":")
        out.write(scooter?.timeZone.map(RideExportText.quote) ?? "null")
        out.write(",\"atExport\":"); out.write(RideExportText.quote(atExport))
        out.write("},\"scooter\":")
        if scooter == nil && summary == nil { out.write("null") }
        else {
            out.write("{\"summary\":"); out.write(try summary.map(withoutProfile) ?? "null")
            if let scooter { scooter.write(out, &anchors) }
            else { out.write(",\"frames\":null,\"readings\":null,\"events\":null,\"directions\":null") }
            out.write("}")
        }
        let raw = phoneRaw.map(isFile) ?? false, moving = motion.map(isFile) ?? false
        out.write(",\"phone\":")
        if !raw && !moving && track == nil { out.write("null") }
        else {
            out.write("{\"journal\":")
            if raw { try phoneJournal(out, phoneRaw!, &anchors, cancelled) } else { out.write("null") }
            out.write(",\"motion\":")
            if moving { try motionRows(out, motion!, cancelled) } else { out.write("null") }
            out.write(",\"track\":"); out.write(track?.json() ?? "null")
            out.write("}")
        }
        out.write(",\"clock\":{\"anchors\":{\"columns\":[\"source\",\"event\",\"wall_ms\",\"monotonic_ms\"],\"rows\":[")
        for (i, a) in anchors.enumerated() {
            if i > 0 { out.write(",") }
            out.write("["); out.write(RideExportText.quote(a[0])); out.write(","); out.write(RideExportText.quote(a[1])); out.write(",")
            out.write(RideExportText.value(a[2])); out.write(","); out.write(RideExportText.value(a[3])); out.write("]")
        }
        out.write("]}},\"privacy\":{\"withheldKeys\":[")
        if let scooter {
            for (i, key) in scooter.withheldKeys.sorted(by: javaOrder).enumerated() { if i > 0 { out.write(",") }; out.write(RideExportText.quote(key)) }
        }
        out.write("],\"withheldRows\":"); out.write(String(scooter?.withheldRows ?? 0))
        out.write(",\"withheldFields\":[\"scooter.summary.scooterId\",\"scooter.events.START.key\"]}}")
        try out.flush()
    }

    /// The analysis as Summary.toJson writes it, with the Volt scooter profile id replaced by null.
    static func withoutProfile(_ summary: RideStore.Summary) throws -> String {
        let json = RideExportText.summaryJson(summary)
        let field = "\"scooterId\":" + RideExportText.quote(summary.scooterId)
        guard let range = json.range(of: field) else { throw Failure(message: "The ride analysis has no scooter profile field") }
        return json.replacingCharacters(in: range, with: "\"scooterId\":null")
    }

    /// String.compareTo's order (UTF-16 code units), TreeSet's.
    static func javaOrder(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }
    private static func isFile(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && !directory.boolValue
    }

    /// A buffered UTF-8 writer (Java's BufferedWriter of 64 KB). A chunk that fails to write fails the export: the
    /// first error is kept, nothing more is written, and flush() throws it (Java's BufferedWriter throws on write).
    final class Out {
        private let handle: FileHandle
        private var buffer = Data()
        private(set) var failure: Error?
        /// The chunk writer; a test swaps in one that fails.
        var writeChunk: (FileHandle, Data) throws -> Void = { try $0.write(contentsOf: $1) }
        init(_ handle: FileHandle) { self.handle = handle; buffer.reserveCapacity(1 << 16) }
        func write(_ text: String) {
            if failure != nil { return }
            buffer.append(contentsOf: text.utf8)
            if buffer.count >= 1 << 16 { drain() }
        }
        private func drain() {
            do { try writeChunk(handle, buffer) } catch { failure = error }
            buffer.removeAll(keepingCapacity: true)
        }
        func flush() throws {
            if failure == nil { drain() }
            if let failure { throw failure }
            try handle.synchronize()
        }
    }

    // MARK: the scooter sensor journal

    /// One key's readings: each distinct reading once, with the first and last frame (by index) of its run.
    private final class Readings {
        var rows = ""
        var numeric = "", text = "", unit = "", cmd = "", updated = ""
        var first = -1, last = -1
        func same(_ r: [String]) -> Bool {
            r[NUMERIC] == numeric && r[TEXT] == text && r[UNIT] == unit && r[CMD] == cmd && r[UPDATED] == updated
        }
        func flush() {
            if first < 0 { return }
            if !rows.isEmpty { rows += "," }
            rows += "[" + RideExportText.value(updated) + "," + RideExportText.value(numeric) + "," + RideExportText.quote(text) + ","
                + RideExportText.quote(unit) + "," + RideExportText.value(cmd) + "," + String(first) + "," + String(last) + "]"
            first = -1
        }
    }

    /// One pass over the journal; what it found is written by write().
    final class Scooter {
        var frames = "", events = "", directions = ""
        private var readings: [String: Readings] = [:]
        private var readingOrder: [String] = []
        var withheldKeys = Set<String>()
        var anchors: [[String]] = []
        var withheldRows: Int64 = 0, uncommittedRows: Int64 = 0, unreadableRows: Int64 = 0
        var frameCount = 0
        var timeZone: String?

        static func scan(_ journal: URL, _ cancelled: () -> Bool) throws -> Scooter {
            let s = Scooter()
            var pending: [[String]]?
            var header = true, started = false
            try RideExportCSV.records(journal) { r in
                if cancelled() { throw CancellationError() }
                if header { header = false; if !r.isEmpty && r[0] == "schema_version" { return } }
                if r.count != COLUMNS || r[SCHEMA] != "1" {
                    s.unreadableRows += 1
                    if let p = pending { s.uncommittedRows += Int64(p.count); pending = nil }
                    return
                }
                let event = r[EVENT]
                if event == "BEGIN" {
                    if let p = pending { s.uncommittedRows += Int64(p.count) }
                    pending = [r]
                } else if event == "SENSOR" {
                    if pending != nil && sameFrame(pending![0], r) { pending!.append(r) } else { s.uncommittedRows += 1 }
                } else if event == "COMMIT" {
                    if let p = pending, sameFrame(p[0], r), counts(p, r) { s.commit(p) }
                    else { s.uncommittedRows += Int64(pending?.count ?? 0) + 1 }
                    pending = nil
                } else {
                    if let p = pending { s.uncommittedRows += Int64(p.count); pending = nil }
                    if event == "START" && !started {
                        started = true
                        let details = r[DETAILS]
                        if details.hasPrefix(timeZoneDetail) { s.timeZone = String(details.dropFirst(timeZoneDetail.count)) }
                    }
                    s.event(r)
                }
            }
            if let p = pending { s.uncommittedRows += Int64(p.count) }
            for key in s.readingOrder { s.readings[key]!.flush() }
            return s
        }
        private static func sameFrame(_ begin: [String], _ r: [String]) -> Bool {
            begin[FRAME] == r[FRAME] && begin[WALL] == r[WALL] && begin[MONO] == r[MONO]
        }
        private static func counts(_ pending: [[String]], _ commit: [String]) -> Bool {
            let size = String(pending.count - 1), begun = pending[0][NUMERIC], ended = commit[NUMERIC]
            return (begun.isEmpty || begun == size) && (ended.isEmpty || ended == size)
        }
        private func commit(_ pending: [[String]]) {
            let begin = pending[0]
            let index = frameCount
            frameCount += 1
            if !frames.isEmpty { frames += "," }
            frames += "[" + RideExportText.value(begin[FRAME]) + "," + RideExportText.value(begin[WALL]) + ","
                + RideExportText.value(begin[MONO]) + "," + RideExportText.value(begin[NUMERIC]) + "]"
            for r in pending.dropFirst() {
                let key = r[KEY]
                if RideExportEverything.withheld.contains(key) { withheldKeys.insert(key); withheldRows += 1; continue }
                let k: Readings
                if let existing = readings[key] { k = existing } else { k = Readings(); readings[key] = k; readingOrder.append(key) }
                if k.first >= 0 && k.last == index - 1 && k.same(r) { k.last = index; continue }
                k.flush()
                k.numeric = r[NUMERIC]; k.text = r[TEXT]; k.unit = r[UNIT]; k.cmd = r[CMD]; k.updated = r[UPDATED]
                k.first = index; k.last = index
            }
        }
        private func event(_ r: [String]) {
            let event = r[EVENT]
            if !events.isEmpty { events += "," }
            events += "[" + String(frameCount - 1) + "," + RideExportText.quote(event)
            for c in WALL..<COLUMNS {
                events += ","
                if c == KEY && event == "START" { events += "null" }
                else if c == WALL || c == MONO || c == FRAME || c == NUMERIC || c == CMD || c == UPDATED || c == UPDATED + 1 {
                    events += RideExportText.value(r[c])
                } else { events += RideExportText.quote(r[c]) }
            }
            events += "]"
            if event == "START" || event == "DIRECTION" {
                if !directions.isEmpty { directions += "," }
                directions += "[" + RideExportText.value(r[MONO]) + "," + RideExportText.quote(r[DIRECTION]) + "]"
            }
            if event == "START" || event == "GAP" || event == "RECOVER" || event == "STOP" {
                anchors.append(["scooter", event, r[WALL], r[MONO]])
            }
        }

        func write(_ out: Out, _ clock: inout [[String]]) {
            clock.append(contentsOf: anchors)
            out.write(",\"frames\":{\"columns\":[\"frame\",\"wall_ms\",\"monotonic_ms\",\"sensor_rows\"],\"rows\":[")
            out.write(frames)
            out.write("]},\"readings\":{\"columns\":[\"sensor_updated_monotonic_ms\",\"numeric\",\"text\",\"unit\",\"source_command\",\"first_frame\",\"last_frame\"],\"keys\":{")
            for (i, key) in readingOrder.enumerated() {
                if i > 0 { out.write(",") }
                out.write(RideExportText.quote(key)); out.write(":["); out.write(readings[key]!.rows); out.write("]")
            }
            out.write("}},\"events\":{\"columns\":[\"after_frame\",\"event\",\"wall_ms\",\"monotonic_ms\",\"frame\",\"key\",\"numeric\",\"text\",\"unit\",\"source_command\",\"sensor_updated_monotonic_ms\",\"sensor_age_ms\",\"current_direction\",\"details\"],\"rows\":[")
            out.write(events)
            out.write("]},\"directions\":{\"columns\":[\"monotonic_ms\",\"current_direction\"],\"rows\":[")
            out.write(directions)
            out.write("]},\"uncommittedRows\":"); out.write(String(uncommittedRows))
            out.write(",\"unreadableRows\":"); out.write(String(unreadableRows))
        }
    }

    // MARK: the phone files

    /// Calls `each` for every newline-ended line after the header (1-based line numbers); returns the lines skipped as
    /// too long.
    private static func lines(_ url: URL, skipHeader: Bool, _ each: (Int, [String]) throws -> Void) throws -> Int64 {
        var skipped: Int64 = 0, number = 0
        try RideExportLines.each(url, cap: maxLine) { bytes, tooLong in
            number += 1
            if number == 1 && skipHeader { return }
            if tooLong { skipped += 1; return }
            if bytes.isEmpty { return }
            try each(number, String(decoding: bytes, as: UTF8.self).components(separatedBy: ","))
        }
        return skipped
    }

    private static func phoneJournal(_ out: Out, _ raw: URL, _ clock: inout [[String]], _ cancelled: () -> Bool) throws {
        let known = Set(phoneEvents.map { $0[0] })
        var others = Set<String>()
        var tooShort: Int64 = 0
        let skipped = try lines(raw, skipHeader: true) { _, v in
            if v.count < 3 { tooShort += 1 } else if !known.contains(v[0]) { others.insert(v[0]) }
        }
        var tables = phoneEvents
        for event in others.sorted(by: javaOrder) { var columns = otherPhoneEvent; columns[0] = event; tables.append(columns) }
        out.write("{\"events\":{")
        for (t, table) in tables.enumerated() {
            let event = table[0]
            if t > 0 { out.write(",") }
            out.write(RideExportText.quote(event)); out.write(":{\"columns\":[\"line\"")
            for c in table.dropFirst() { out.write(","); out.write(RideExportText.quote(c)) }
            out.write("],\"rows\":[")
            var first = true
            let anchor = event == "START" || event == "GAP" || event == "STOP"
            _ = try lines(raw, skipHeader: true) { n, v in
                if cancelled() { throw CancellationError() }
                if v.count < 3 || v[0] != event { return }
                if !first { out.write(",") }
                first = false
                out.write("["); out.write(String(n))
                for field in v.dropFirst() { out.write(","); out.write(RideExportText.value(field)) }
                out.write("]")
                if anchor { clock.append(["phone", event, v[1], v[2]]) }
            }
            out.write("]}")
        }
        out.write("},\"skippedLines\":"); out.write(String(skipped + tooShort)); out.write("}")
    }

    private static func motionRows(_ out: Out, _ motion: URL, _ cancelled: () -> Bool) throws {
        let header = try firstLine(motion).map { $0.utf16.count < maxLine ? $0.components(separatedBy: ",") : [] } ?? []
        out.write("{\"columns\":[")
        for (c, name) in header.enumerated() { if c > 0 { out.write(",") }; out.write(RideExportText.quote(name)) }
        out.write("],\"rows\":[")
        var first = true
        let skipped = try lines(motion, skipHeader: true) { _, v in
            if cancelled() { throw CancellationError() }
            if !first { out.write(",") }
            first = false
            out.write("[")
            for (c, field) in v.enumerated() { if c > 0 { out.write(",") }; out.write(RideExportText.value(field)) }
            out.write("]")
        }
        out.write("],\"skippedLines\":"); out.write(String(skipped)); out.write("}")
    }

    /// BufferedReader.readLine's first line (ended by \n, \r or \r\n, or the end of the file), its length in UTF-16 units.
    private static func firstLine(_ url: URL) throws -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var bytes: [UInt8] = []
        var sawAny = false
        while true {
            let chunk = try handle.read(upToCount: 1 << 16) ?? Data()
            if chunk.isEmpty { break }
            sawAny = true
            if let end = chunk.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                bytes.append(contentsOf: chunk[chunk.startIndex..<end]); return String(decoding: bytes, as: UTF8.self)
            }
            bytes.append(contentsOf: chunk)
        }
        return sawAny ? String(decoding: bytes, as: UTF8.self) : nil
    }
}

/// RideStore.csvRecord over a journal file, streamed: quoted fields, "" inside quotes, CR outside quotes dropped, a
/// record over 65,536 characters refused (Java's IOException), and a last record without a newline ignored.
enum RideExportCSV {
    struct TooLarge: Error {}

    static func records(_ url: URL, _ each: ([String]) throws -> Void) throws {
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw CocoaError(.fileReadNoSuchFile) }
        defer { try? handle.close() }
        var result: [String] = []
        var field: [UInt16] = []
        var quoted = false, afterQuote = false
        var size = 0
        var carry = Data()
        while true {
            let chunk = try handle.read(upToCount: 1 << 18) ?? Data()
            let atEnd = chunk.isEmpty
            // Fresh buffers, never a slice appended to: iOS's Foundation traps appending to a Data slice of a
            // larger buffer (seen on the simulator with a carried line).
            var data = Data(capacity: carry.count + chunk.count)
            data.append(contentsOf: [UInt8](carry)); data.append(contentsOf: [UInt8](chunk))
            carry = Data()
            // Decode only whole lines (a newline byte never sits inside a UTF-8 sequence), so every chunk decodes as the
            // whole file would.
            if !atEnd {
                guard let lastNewline = data.lastIndex(of: 0x0A) else { carry = data; continue }
                carry = Data([UInt8](data[data.index(after: lastNewline)...]))
                data = Data([UInt8](data[data.startIndex...lastNewline]))
            }
            if data.isEmpty { if atEnd { break } else { continue } }
            let text = String(decoding: data, as: UTF8.self)
            for c in text.utf16 {
                size += 1
                if size > 65536 { throw TooLarge() }
                if quoted {
                    if c == 0x22 { quoted = false; afterQuote = true } else { field.append(c) }
                } else if afterQuote && c == 0x22 { field.append(c); quoted = true; afterQuote = false }
                else if c == 0x2C { result.append(String(decoding: field, as: UTF16.self)); field.removeAll(keepingCapacity: true); afterQuote = false }
                else if c == 0x0A {
                    result.append(String(decoding: field, as: UTF16.self)); field.removeAll(keepingCapacity: true)
                    try each(result)
                    result = []; quoted = false; afterQuote = false; size = 0
                }
                else if c == 0x0D { }
                else if c == 0x22 && field.isEmpty && !afterQuote { quoted = true }
                else { field.append(c); afterQuote = false }
            }
            if atEnd { break }
        }
    }
}
