// Port of RideExportFiles.java: the files one ride can export from ride details (Export ride data): each format's id,
// file name, MIME type and content, which formats a ride offers and why not, the remembered choice
// (ride_export_choice), and the staging folder a several-file export writes before the folder is picked. Every file's
// bytes are Android's (ride-export-v1.json). English and locale-independent; nothing here reads the text catalog.
import Foundation

public enum RideExportFiles {
    /// The remembered choice: format ids, comma-separated (Android's setting name).
    public static let choiceKey = "ride_export_choice"
    /// Staging folders in the cache: this prefix plus the time they were made.
    static let stagingPrefix = "ride-export-"
    /// A staging folder older than this was left by a save that never finished (the app was ended).
    public static let staleMs: Int64 = 24 * 60 * 60 * 1000
    /// The sheet lists Everything first and checks it by default.
    public static let everythingOnSheet = true
    /// Stored with a choice that leaves Everything unchecked; never a format id.
    public static let everythingOff = "everything_json_off"

    /// One export, in the order the sheet lists them: Everything first, then the scooter's two files, then the phone's five.
    public enum Format: String, CaseIterable, Sendable {
        case EVERYTHING_JSON, SENSOR_CSV, ANALYSIS_JSON, ROUTE_CSV, GPX, PHONE_RAW, MOTION_RAW, COMBINED_JSON
        public var id: String {
            switch self {
            case .EVERYTHING_JSON: return "everything_json"
            case .SENSOR_CSV: return "sensor_csv"
            case .ANALYSIS_JSON: return "analysis_json"
            case .ROUTE_CSV: return "route_csv"
            case .GPX: return "gpx"
            case .PHONE_RAW: return "phone_raw"
            case .MOTION_RAW: return "motion_raw"
            case .COMBINED_JSON: return "combined_json"
            }
        }
        public var suffix: String {
            switch self {
            case .EVERYTHING_JSON: return "-everything.json"
            case .SENSOR_CSV: return "-sensors.csv"
            case .ANALYSIS_JSON: return "-analysis.json"
            case .ROUTE_CSV: return "-route.csv"
            case .GPX: return ".gpx"
            case .PHONE_RAW: return "-phone.csv"
            case .MOTION_RAW: return "-motion.csv"
            case .COMBINED_JSON: return "-combined.json"
            }
        }
        public var mime: String {
            switch self {
            case .SENSOR_CSV, .ROUTE_CSV, .PHONE_RAW, .MOTION_RAW: return "text/csv"
            case .GPX: return "application/gpx+xml"
            default: return "application/json"
            }
        }
        /// True for the five that come from the phone's recording.
        public var phone: Bool { self == .ROUTE_CSV || self == .GPX || self == .PHONE_RAW || self == .MOTION_RAW || self == .COMBINED_JSON }
        /// The sheet's group: 0 for Everything on its own, 1 for the scooter's files, 2 for the phone's.
        public var section: Int { self == .EVERYTHING_JSON ? 0 : phone ? 2 : 1 }
        public static func of(_ id: String) -> Format? { allCases.first { $0.id == id } }
    }

    /// Why a format is not offered for this ride.
    public enum Unavailable: String, Sendable { case NONE, NO_PHONE, SAVING, NO_FIXES, UNREADABLE, NOT_RECORDED }

    /// What the phone recording looks like when the sheet opens (RideExportFiles.Phone).
    public struct Phone {
        public let saving, journal, motion, unreadable: Bool
        public let track: PhoneTrack?
        public init(saving: Bool, journal: Bool, motion: Bool, track: PhoneTrack?, unreadable: Bool) {
            self.saving = saving; self.journal = journal; self.motion = motion; self.track = track; self.unreadable = unreadable
        }
        /// Ride details showed phone data for it: files, and a recording with a fix or a motion sample (or unreadable).
        public var recorded: Bool {
            if !journal && !motion { return false }
            if saving || unreadable { return true }
            guard let track else { return false }
            return track.locationCount > 0 || track.motionSampleCount > 0
        }
    }

    public static func why(_ format: Format, _ phone: Phone?) -> Unavailable {
        if format == .EVERYTHING_JSON { return phone.map { $0.recorded && $0.saving } == true ? .SAVING : .NONE }
        if !format.phone { return .NONE }
        guard let phone, phone.recorded else { return .NO_PHONE }
        if phone.saving { return .SAVING }
        switch format {
        case .PHONE_RAW: return phone.journal ? .NONE : .NOT_RECORDED
        case .MOTION_RAW: return phone.motion ? .NONE : .NOT_RECORDED
        default:
            guard !phone.unreadable, let track = phone.track else { return .UNREADABLE }
            if (format == .ROUTE_CSV || format == .GPX) && track.locationCount == 0 { return .NO_FIXES }
            return .NONE
        }
    }

    /// The formats the sheet lists for this ride (offered or disabled with a reason), in order; hidden ones left out.
    public static func listed(_ phone: Phone?) -> [Format] {
        Format.allCases.filter { why($0, phone) != .NO_PHONE && ($0 != .EVERYTHING_JSON || everythingOnSheet) }
    }

    public static func defaults(everything: Bool) -> Set<Format> { everything ? [.EVERYTHING_JSON] : [.SENSOR_CSV, .ANALYSIS_JSON] }

    /// The remembered choice; absent is the default, unknown ids are dropped (RideExportFiles.parse).
    public static func parse(_ stored: String?, everything: Bool = everythingOnSheet) -> Set<Format> {
        guard let stored else { return defaults(everything: everything) }
        var out = Set<Format>()
        var off = false
        for id in javaSplitComma(stored) { if let f = Format.of(id) { out.insert(f) }; off = off || id == everythingOff }
        if !everything { out.remove(.EVERYTHING_JSON) } else if !off { out.insert(.EVERYTHING_JSON) }
        return out
    }
    /// Format ids in sheet order; a sheet that lists Everything adds everything_json_off when it was left unchecked.
    public static func format(_ chosen: Set<Format>, everything: Bool = everythingOnSheet) -> String {
        var parts = Format.allCases.filter { chosen.contains($0) && (everything || $0 != .EVERYTHING_JSON) }.map(\.id)
        if everything && !chosen.contains(.EVERYTHING_JSON) { parts.append(everythingOff) }
        return parts.joined(separator: ",")
    }
    /// The boxes checked when the sheet opens: the remembered formats this ride offers.
    public static func initial(_ remembered: Set<Format>, _ phone: Phone?) -> Set<Format> {
        remembered.filter { why($0, phone) == .NONE }
    }
    /// What to remember after an export: the boxes as they were for each format offered, the earlier choice for the rest.
    public static func remember(_ previous: Set<Format>, _ phone: Phone?, _ checked: Set<Format>) -> Set<Format> {
        Set(Format.allCases.filter { why($0, phone) == .NONE ? checked.contains($0) : previous.contains($0) })
    }
    /// String.split(",") as Java does it: trailing empty parts dropped; an empty string gives one empty part.
    static func javaSplitComma(_ s: String) -> [String] {
        var parts = s.components(separatedBy: ",")
        if s.isEmpty { return [""] }
        while let last = parts.last, last.isEmpty { parts.removeLast() }
        return parts
    }

    // MARK: names

    /// The start every file of a ride is named after: the analysis's, or 0 without one.
    public static func start(_ summary: RideStore.Summary?) -> Int64 { summary?.startWallMs ?? 0 }
    /// ride-<yyyy-MM-dd>_<HH-mm>-<first 8 characters of the id>, or without a usable start ride-<first 8>. ASCII digits,
    /// the Gregorian calendar, in `zone`.
    public static func stem(_ rideId: String, _ startWallMs: Int64, _ zone: TimeZone) -> String {
        let id = String(String.UnicodeScalarView(rideId.unicodeScalars.prefix(8)))
        if startWallMs <= 0 { return "ride-" + id }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd_HH-mm"
        return "ride-" + formatter.string(from: Date(timeIntervalSince1970: Double(startWallMs) / 1000)) + "-" + id
    }
    public static func stem(_ rideId: String, _ summary: RideStore.Summary?, zone: TimeZone = .current) -> String {
        stem(rideId, start(summary), zone)
    }
    public static func fileName(_ format: Format, _ stem: String) -> String { stem + format.suffix }
    /// The name as the sheet shows it: invisible break points after the date and before the ending. Display only.
    public static func shownName(_ format: Format, _ stem: String) -> String {
        let ending = format.suffix.hasPrefix("-") ? "-\u{200B}" + format.suffix.dropFirst() : format.suffix
        return stem.replacingOccurrences(of: "_", with: "_\u{200B}") + ending
    }

    // MARK: content

    /// The raw file was never written (or was deleted) for this ride.
    public struct Missing: Error { public let name: String }
    public struct Unreadable: Error {}

    /// Where a ride's files are: the scooter journal, and the phone journal and motion file (nil when none).
    public struct Sources {
        public let journal: URL?
        public let phoneRaw: URL?, motion: URL?
        public init(journal: URL?, phoneRaw: URL?, motion: URL?) { self.journal = journal; self.phoneRaw = phoneRaw; self.motion = motion }
    }

    /// Writes one format's content to `output` (RideExportFiles.payload, then saveText or stage). Everything is streamed;
    /// the rest are Android's texts or a copy of the file as it is. Throws Missing as Android does for a raw file or an
    /// analysis that isn't there.
    public static func write(_ format: Format, rideId: String, summary: RideStore.Summary?, sources: Sources, track: PhoneTrack?,
                             appVersion: String?, zone: TimeZone = .current, to output: URL, cancelled: () -> Bool = { false }) throws {
        switch format {
        case .EVERYTHING_JSON:
            try RideExportEverything.write(to: output, rideId: rideId, appVersion: appVersion, journal: sources.journal, summary: summary,
                                           phoneRaw: sources.phoneRaw, motion: sources.motion, track: track, atExport: zone.identifier,
                                           cancelled: cancelled)
        case .SENSOR_CSV:
            guard let journal = sources.journal, isFile(journal) else { throw Unreadable() }
            try copy(journal, to: output)
        case .ANALYSIS_JSON:
            guard let summary else { throw Missing(name: fileName(format, stem(rideId, summary, zone: zone))) }
            try text(RideExportText.summaryJson(summary), output)
        case .ROUTE_CSV: try text(try need(track).csv(), output)
        case .GPX: try text(try need(track).gpx(), output)
        case .COMBINED_JSON:
            let scooter = summary.map(RideExportText.summaryJson) ?? "null"
            try text("{\"scooter\":" + scooter + ",\"phone\":" + (try need(track)).json() + "}", output)
        case .PHONE_RAW, .MOTION_RAW:
            let file = format == .PHONE_RAW ? sources.phoneRaw : sources.motion
            guard let file, isFile(file) else { throw Missing(name: fileName(format, stem(rideId, summary, zone: zone))) }
            try copy(file, to: output)
        }
    }

    private static func need(_ track: PhoneTrack?) throws -> PhoneTrack {
        guard let track else { throw Unreadable() }
        return track
    }
    private static func text(_ text: String, _ output: URL) throws { try Data(text.utf8).write(to: output) }
    private static func isFile(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && !directory.boolValue
    }
    private static func copy(_ source: URL, to output: URL) throws {
        if FileManager.default.fileExists(atPath: output.path) { try FileManager.default.removeItem(at: output) }
        try FileManager.default.copyItem(at: source, to: output)
    }

    // MARK: staging

    /// A new, empty staging folder in `cache`; stale ones a lost save left behind are removed first.
    public static func newStaging(_ cache: URL, now: Int64) throws -> URL {
        removeStale(cache, now: now)
        var dir = cache.appendingPathComponent(stagingPrefix + String(now), isDirectory: true)
        var n = 1
        while FileManager.default.fileExists(atPath: dir.path) {
            dir = cache.appendingPathComponent(stagingPrefix + String(now) + "-" + String(n), isDirectory: true); n += 1
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    /// True for a folder newStaging made (so cleanup never touches anything else in the cache).
    public static func isStaging(_ dir: URL?) -> Bool {
        guard let dir else { return false }
        var directory: ObjCBool = false
        return dir.lastPathComponent.hasPrefix(stagingPrefix) && FileManager.default.fileExists(atPath: dir.path, isDirectory: &directory)
            && directory.boolValue
    }
    /// Removes a staging folder and its files.
    public static func remove(_ staging: URL?) {
        guard let staging, isStaging(staging) else { return }
        try? FileManager.default.removeItem(at: staging)
    }
    /// Removes staging folders older than staleMs; with `all`, every one (at launch nothing is being saved).
    public static func removeStale(_ cache: URL, now: Int64, all: Bool = false) {
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for dir in dirs where isStaging(dir) {
            let modified = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                .map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
            if all || now - modified > staleMs { remove(dir) }
        }
    }
}
