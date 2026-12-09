// Ports of NightSchedule.java, NightPlaces.java, NightFade.java and NightVision.java: when riding mode turns red at
// night (off, on, or scheduled by sunset and sunrise or by custom times), where the sun is reckoned from (the last
// ride's area rounded to 0.1°, used only once the rider has agreed, else the zone's reference city from tz_coords.txt),
// and the red filter's matrix and fade. Everything takes the wall clock and zone as parameters.
import Foundation

public enum NightSchedule {
    public static let MODE_KEY = "riding_night_vision", OFF = "off", ON = "on", SCHEDULED = "scheduled"
    public static let SCHEDULE_KEY = "riding_night_schedule", SUN = "sun", CUSTOM = "custom"
    public static let START_KEY = "riding_night_start_min", END_KEY = "riding_night_end_min"
    public static let START_DEFAULT = 20 * 60, END_DEFAULT = 7 * 60
    public static let AREA_KEY = "riding_night_ride_area", AREA_ALLOW = "allow", AREA_DECLINE = "decline"

    public enum Source: String, Sendable { case RIDE, ZONE, CUSTOM, NONE }

    /// Where the sun is reckoned from, rounded to 0.1°.
    public struct Place: Sendable, Equatable {
        public let latitude, longitude: Double
        public let source: Source
        public init(_ latitude: Double, _ longitude: Double, _ source: Source) {
            self.latitude = NightSchedule.round(latitude); self.longitude = NightSchedule.round(longitude); self.source = source
        }
    }

    public static func round(_ degrees: Double) -> Double { Double(RidingValues.round(degrees * 10)) / 10.0 }

    public static func mode(_ stored: String?) -> String { stored == ON || stored == SCHEDULED ? stored! : OFF }
    public static func schedule(_ stored: String?) -> String { stored == CUSTOM ? CUSTOM : SUN }
    public static func minutes(_ stored: Int, _ fallback: Int) -> Int { stored >= 0 && stored < 24 * 60 ? stored : fallback }

    public struct State: Sendable, Equatable {
        public let night: Bool
        /// The next switch, or -1 for none in sight.
        public let nextMs: Int64
        public let source: Source?
        public let today: SunTimes.Day.Kind?
    }

    public static func state(mode stored: String?, schedule: String?, startMin: Int, endMin: Int, place: Place?, zone: TimeZone, nowMs: Int64) -> State {
        let m = mode(stored)
        if m == OFF { return State(night: false, nextMs: -1, source: nil, today: nil) }
        if m == ON { return State(night: true, nextMs: -1, source: nil, today: nil) }
        let sunSchedule = self.schedule(schedule) == SUN
        let sun = sunSchedule && place != nil
        let source: Source = sun ? place!.source : sunSchedule ? .NONE : .CUSTOM
        let today = RidingTime.epochDay(nowMs, zone)
        var nights: [[Int64]] = []
        var kind: SunTimes.Day.Kind?
        if let place, sun {
            kind = SunTimes.day(today, zone, place.latitude, place.longitude).kind
            let from = RidingTime.startOfDay(today - 1, zone), to = RidingTime.startOfDay(today + 4, zone)
            nights += SunTimes.nights(from, to, place.latitude, place.longitude)
        }
        if !sun {
            for offset in -1...3 {
                let date = today + Int64(offset)
                let start = RidingTime.startOfDay(date, zone), end = RidingTime.startOfDay(date + 1, zone)
                let from = minutes(startMin, START_DEFAULT), to = minutes(endMin, END_DEFAULT)
                let at = time(date, from, zone), until = time(date, to, zone)
                if from > to { add(&nights, start, until); add(&nights, at, end) }
                else if from < to { add(&nights, at, until) }
            }
        }
        let merged = merge(nights)
        var night = false
        var next: Int64 = -1
        for span in merged {
            if span[0] <= nowMs && nowMs < span[1] { night = true; next = span[1]; break }
            if span[0] > nowMs { next = span[0]; break }
        }
        let edge = RidingTime.startOfDay(today + 4, zone)
        if next >= edge { next = -1 }
        return State(night: night, nextMs: next, source: source, today: kind)
    }

    /// The moon button's choice, until the next switch.
    public struct Override: Sendable, Equatable {
        public let night: Bool
        public let untilMs: Int64
    }
    public static func tap(_ state: State, shown: Bool) -> Override { Override(night: !shown, untilMs: state.nextMs < 0 ? Int64.max : state.nextMs) }
    public static func shown(_ state: State, _ override: Override?, _ nowMs: Int64) -> Bool {
        if let override, nowMs < override.untilMs { return override.night }
        return state.night
    }
    /// When riding mode must look again: the next switch, or the override's end when sooner.
    public static func wake(_ state: State, _ override: Override?, _ nowMs: Int64) -> Int64 {
        var next = state.nextMs
        if let override, nowMs < override.untilMs, override.untilMs != Int64.max {
            next = next < 0 ? override.untilMs : Swift.min(next, override.untilMs)
        }
        return next
    }

    static func time(_ epochDay: Int64, _ minutes: Int, _ zone: TimeZone) -> Int64 {
        RidingTime.instant(epochDay * 86_400_000 + Int64(minutes / 60) * 3_600_000 + Int64(minutes % 60) * 60_000, zone)
    }
    static func add(_ spans: inout [[Int64]], _ from: Int64, _ to: Int64) { if to > from { spans.append([from, to]) } }
    static func merge(_ spans: [[Int64]]) -> [[Int64]] {
        // List.sort is stable; so is this (by start, then original order).
        let sorted = spans.enumerated().sorted { $0.element[0] != $1.element[0] ? $0.element[0] < $1.element[0] : $0.offset < $1.offset }.map(\.element)
        var out: [[Int64]] = []
        for span in sorted {
            if let last = out.last, span[0] <= last[1] { out[out.count - 1][1] = Swift.max(last[1], span[1]) }
            else { out.append([span[0], span[1]]) }
        }
        return out
    }
}

public enum NightPlaces {
    public static let JOURNAL_DIR = "phone-rides"
    public static let JOURNALS = 5, READ_BYTES = 256 * 1024
    static let ACCURACY_M = 200.0

    /// tz_coords.txt as VoltKit ships it (Android's res/raw/tz_coords.txt, byte for byte).
    public static func bundledText() -> String? {
        guard let url = Bundle.module.url(forResource: "tz_coords", withExtension: "txt"), let data = try? Data(contentsOf: url) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The zone table: zone id to (latitude, longitude). Comments, blank lines and malformed rows are skipped.
    public static func zones(_ source: String) -> [String: [Double]] {
        var out: [String: [Double]] = [:]
        for raw in source.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            let line = RidingChipFit.javaTrim(String(raw))
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{0B}" || $0 == "\u{0C}" }).map(String.init)
            if parts.count != 3 { continue }
            guard let latitude = JavaText.parseDouble(parts[1]), let longitude = JavaText.parseDouble(parts[2]) else { continue }
            if Swift.abs(latitude) <= 90 && Swift.abs(longitude) <= 180 { out[parts[0]] = [latitude, longitude] }
        }
        return out
    }

    public static func zone(_ table: [String: [Double]], _ id: String?) -> NightSchedule.Place? {
        guard let id, let place = table[id] else { return nil }
        return NightSchedule.Place(place[0], place[1], .ZONE)
    }

    /// The first GPS fix of a phone ride's journal (its first READ_BYTES), if accurate enough.
    public static func firstFix(_ journal: String) -> NightSchedule.Place? {
        var read = 0
        for raw in journal.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            if read >= READ_BYTES { break }
            let line = String(raw)
            read += line.utf16.count + 1
            if !line.hasPrefix("GPS,") { continue }
            let v = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if v.count < 6 { continue }
            guard let latitude = JavaText.parseDouble(v[3]), let longitude = JavaText.parseDouble(v[4]), let accuracy = JavaText.parseDouble(v[5]) else { continue }
            // NaN passes every range test below (and rounds to 0), so a fix must be finite first (Android since 2.0.8, #958).
            if !latitude.isFinite || !longitude.isFinite { continue }
            if Swift.abs(latitude) > 90 || Swift.abs(longitude) > 180 || !(accuracy >= 0) || accuracy > ACCURACY_M { continue }
            if latitude == 0 && longitude == 0 { continue }
            return NightSchedule.Place(latitude, longitude, .RIDE)
        }
        return nil
    }

    /// The last ride's area: the first good fix of the newest of the last five phone-ride journals that has one. Newest
    /// by the journal's own START time, not its file date: a restore doesn't keep phone journals' dates. A journal with
    /// no readable START (a torn first write) is placed by its first fix's time, and only without one by its file date
    /// (which a restore resets): Android's NightPlaces.lastRide (#958, #985 2b).
    public static func lastRide(_ directory: URL?) -> NightSchedule.Place? {
        guard let directory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return nil }
        let journals = names.filter { $0.hasSuffix("-phone.csv") }
        let dated = journals.map { name -> (url: URL, name: String, key: Int64, modified: Int64) in
            let url = directory.appendingPathComponent(name)
            let modified: Int64 = RideFileTime.of(url)?.modified ?? 0
            let start: Int64? = startWall(url) ?? firstFixWall(url)
            return (url, name, start ?? modified, modified)
        }.sorted { a, b in
            if a.key != b.key { return a.key > b.key }
            if a.modified != b.modified { return a.modified > b.modified }
            return a.name < b.name
        }.map(\.url)
        for url in dated.prefix(JOURNALS) {
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: READ_BYTES + 4096) else { continue }
            if let place = firstFix(String(decoding: data, as: UTF8.self)) { return place }
        }
        return nil
    }

    /// How much of a journal's start is read for its START row (the header line, then START).
    static let START_BYTES = 1024

    /// A phone journal's START wall time (PhoneRideStore.start: the header line, then START,wall,mono,…), or nil when
    /// its first lines hold no readable one (Android's Long.MIN_VALUE).
    static func startWall(_ journal: URL) -> Int64? {
        guard let handle = try? FileHandle(forReadingFrom: journal) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: START_BYTES) else { return nil }
        let lines = head.split(separator: 0x0a, omittingEmptySubsequences: false)
        // The last piece may be cut off by the read; only whole lines count.
        for i in 0..<Swift.max(0, Swift.min(3, lines.count - 1)) {
            var line = String(decoding: lines[i], as: UTF8.self)
            if line.hasSuffix("\r") { line.removeLast() }
            if !line.hasPrefix("START,") { continue }
            let v = line.split(separator: ",", omittingEmptySubsequences: false)
            guard let wall = ChargeJava.parseLong(String(v[1])) else { return nil }
            return wall > 0 ? wall : nil
        }
        return nil
    }

    /// How much of a line firstFixWall keeps: the start, which holds the wall time.
    static let FIX_LINE_KEPT = 64

    /// The wall time of a phone journal's first GPS row (GPS,wall,…) within READ_BYTES, or nil when none has a readable
    /// one: when START is unreadable, the ride's own time, which a restore keeps (Android's NightPlaces.firstFixWall,
    /// #985 2b). Read within the budget, keeping only each line's first 64 bytes, so a corrupt journal's one huge line is
    /// never read whole (#1000 F03). Android counts the budget in characters, this in bytes: the same for the ASCII rows
    /// a journal's GPS lines are.
    static func firstFixWall(_ journal: URL) -> Int64? {
        guard let handle = try? FileHandle(forReadingFrom: journal) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: READ_BYTES) else { return nil }
        var line: [UInt8] = []
        line.reserveCapacity(FIX_LINE_KEPT)
        for byte in data {
            if byte != 0x0a { if line.count < FIX_LINE_KEPT { line.append(byte) }; continue }
            if let wall = gpsWall(line) { return wall }
            line.removeAll(keepingCapacity: true)
        }
        // The last line, unended or cut by the budget, may be a torn write: its wall time counts only if a comma ends it.
        return gpsWall(line)
    }

    /// A GPS line's wall time (GPS,wall,…) when a comma ends it and it is above 0, else nil.
    private static func gpsWall(_ line: [UInt8]) -> Int64? {
        let prefix: [UInt8] = Array("GPS,".utf8)
        guard line.count > prefix.count, Array(line[0..<prefix.count]) == prefix,
              let end = line[prefix.count...].firstIndex(of: 0x2c) else { return nil }
        guard let wall = ChargeJava.parseLong(String(decoding: line[prefix.count..<end], as: UTF8.self)), wall > 0 else { return nil }
        return wall
    }
}

public enum NightVision {
    /// The red filter, a 4 x 5 colour matrix (Android's ColorMatrix layout).
    public static let MATRIX: [Float] = [0.60, 0.35, 0.10, 0, 0,
                                         0.05, 0.03, 0, 0, 0,
                                         0, 0, 0, 0, 0,
                                         0, 0, 0, 1, 0]
    public static let FLOOR: Float = 0.01, CEILING: Float = 0.35

    /// The screen's brightness at night for a day level (negative: the system's own, kept).
    public static func level(_ day: Float) -> Float {
        if day < 0 || day.isNaN { return day }
        let clamped = BrightnessCurve.clamp(day)
        return FLOOR + (clamped - BrightnessCurve.FLOOR) / (1 - BrightnessCurve.FLOOR) * (CEILING - FLOOR)
    }

    public static func filter(_ red: Int, _ green: Int, _ blue: Int) -> [Int] {
        let r: Float = MATRIX[0] * Float(red) + MATRIX[1] * Float(green) + MATRIX[2] * Float(blue)
        let g: Float = MATRIX[5] * Float(red) + MATRIX[6] * Float(green)
        return [Swift.min(255, RidingFocus.round(r)), Swift.min(255, RidingFocus.round(g)), 0]
    }
}

public enum NightFade {
    public static let FADE_MS: Int64 = 450
    static let IDENTITY: [Float] = [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]

    public static func clamp(_ amount: Float) -> Float {
        if amount.isNaN || amount <= 0 { return 0 }
        return Swift.min(1, amount)
    }
    public static func matrix(_ amount: Float) -> [Float] {
        let a = clamp(amount)
        return (0..<20).map { IDENTITY[$0] * (1 - a) + NightVision.MATRIX[$0] * a }
    }
    public static func level(_ day: Float, _ amount: Float) -> Float {
        if day < 0 || day.isNaN { return day }
        let a = clamp(amount)
        if a == 0 { return day }
        let night = NightVision.level(day)
        if a == 1 { return night }
        return day + (night - day) * a
    }
    public static func instant(_ animatorScale: Float) -> Bool { !(animatorScale > 0) || animatorScale.isInfinite }
    public static func between(_ from: Float, _ to: Float, _ progress: Float) -> Float {
        let p = clamp(progress)
        return clamp(from) + (clamp(to) - clamp(from)) * p
    }
}

/// The rules inside RidingNight.java that aren't drawing: where the sun is reckoned from, and the schedule's state from
/// the stored settings (Android's names and defaults).
public enum RidingNight {
    /// The rider agreed to the last ride's area being used.
    public static func usesRideArea(_ stored: String?) -> Bool { stored == NightSchedule.AREA_ALLOW }

    /// The ride's area once the rider agreed and a ride has one, else the time zone's reference city, else nil. Android
    /// also tries ICU's canonical id for an alias the table lacks; Foundation has no such call (STATE.md).
    public static func place(rideArea: NightSchedule.Place?, areaSetting: String?, zoneId: String, table: [String: [Double]]) -> NightSchedule.Place? {
        if let rideArea, usesRideArea(areaSetting) { return rideArea }
        return NightPlaces.zone(table, zoneId)
    }

    /// The schedule's state from the stored values (nil: absent, read as Android's defaults).
    public static func state(mode: String?, schedule: String?, startMin: Int?, endMin: Int?, place: NightSchedule.Place?, zone: TimeZone,
                             nowMs: Int64) -> NightSchedule.State {
        NightSchedule.state(mode: mode ?? NightSchedule.OFF, schedule: schedule ?? NightSchedule.SUN,
                            startMin: startMin ?? NightSchedule.START_DEFAULT, endMin: endMin ?? NightSchedule.END_DEFAULT,
                            place: place, zone: zone, nowMs: nowMs)
    }
}
