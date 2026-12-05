// Port of RideAutoExport.java, the pure part of automatic copies: the settings' keys, the waiting list, the row's state,
// when a failure posts its notice, the file's name, and one pass that writes each waiting ride's Everything file into
// the chosen folder (hidden temporary name, then renamed; the same bytes left alone; never a "name (1)" copy). The app
// supplies the folder (a security-scoped bookmark on the iPhone) and the source (the ride stores).
import Foundation

public enum RideAutoExport {
    /// The one switch (Everything for each ride). Backed up with App preferences; default off.
    public static let on = "ride_auto_export_json"
    /// The retired Route CSV switch: still read (either on means on), written false whenever the switch is set.
    public static let legacyRouteCsv = "ride_auto_export_route_csv"
    /// The chosen folder (on the iPhone: its bookmark). Never backed up.
    public static let folder = "ride_auto_export_folder"
    /// Ride ids still to export, oldest first, comma-separated. Never backed up.
    public static let pending = "ride_auto_export_pending"
    /// Why the last pass left rides waiting: a Problem id, or absent. Never backed up.
    public static let problem = "ride_auto_export_problem"
    /// Past this the oldest waiting ride is dropped.
    public static let maxPending = 4000

    public enum Problem: String, CaseIterable, Sendable {
        case NONE, FOLDER, SAVE
        public var id: String {
            switch self {
            case .NONE: return ""
            case .FOLDER: return "folder"
            case .SAVE: return "save"
            }
        }
        /// The stored id read back; anything unknown is NONE.
        public static func of(_ stored: String?) -> Problem { allCases.first { $0.id == stored } ?? .NONE }
    }

    public enum RowState: String, Sendable { case OFF, CHOOSE_FOLDER, FOLDER_PROBLEM, SAVE_PROBLEM, SAVING }

    public static func rowState(on: Bool, folderStored: Bool, granted: Bool, problem: Problem) -> RowState {
        if !on { return .OFF }
        if !folderStored { return .CHOOSE_FOLDER }
        if !granted || problem == .FOLDER { return .FOLDER_PROBLEM }
        if problem == .SAVE { return .SAVE_PROBLEM }
        return .SAVING
    }

    /// Whether a pass's failure posts the notice: never while Volt is visible, once per run of one stored failure kind.
    public static func notifies(before: Problem, after: Problem, notified: Problem, visible: Bool) -> Bool {
        if after == .NONE || visible { return false }
        return before == .NONE || after != notified
    }
    /// The posted kind to keep after a pass.
    public static func notifiedAfter(before: Problem, after: Problem, notified: Problem, visible: Bool) -> Problem {
        if after == .NONE { return .NONE }
        if notifies(before: before, after: after, notified: notified, visible: visible) { return after }
        return after != before ? .NONE : notified
    }

    /// The sheet's Everything (JSON) name for a ride that started at startWallMs, in the phone's time zone now.
    public static func everythingName(_ rideId: String, _ startWallMs: Int64, zone: TimeZone = .current) -> String {
        RideExportFiles.fileName(.EVERYTHING_JSON, RideExportFiles.stem(rideId, startWallMs, zone))
    }
    /// Hidden while it is written; renamed to the final name only once complete.
    public static func temporaryName(_ name: String) -> String { "." + name + ".partial" }

    public static func isOn(stored: Bool, legacyRouteCsv: Bool) -> Bool { stored || legacyRouteCsv }

    /// Moves the retired Route CSV switch onto the switch's key; true when it changed the values.
    public static func normalize(_ settings: inout [String: Any]) -> Bool {
        guard (settings[legacyRouteCsv] as? Bool) == true else { return false }
        settings[on] = true
        settings[legacyRouteCsv] = false
        return true
    }

    /// Java's id.matches("[a-zA-Z0-9-]{1,80}").
    static func isId(_ id: String) -> Bool {
        let units = Array(id.utf16)
        guard (1...80).contains(units.count) else { return false }
        return units.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2D }
    }
    public static func parse(_ stored: String?) -> [String] {
        guard let stored else { return [] }
        var ids: [String] = []
        for id in RideExportFiles.javaSplitComma(stored) where isId(id) && !ids.contains(id) { ids.append(id) }
        return ids
    }
    public static func format(_ ids: [String]) -> String { ids.joined(separator: ",") }
    /// Adds a finished ride once, at the end; an id already waiting keeps its place.
    public static func add(_ stored: String?, _ id: String?) -> String {
        var ids = parse(stored)
        guard let id, isId(id), !ids.contains(id) else { return format(ids) }
        ids.append(id)
        while ids.count > maxPending { ids.removeFirst() }
        return format(ids)
    }
    /// The stored list without the rides a pass finished; rides added meanwhile stay.
    public static func remove(_ stored: String?, _ finished: [String]) -> String {
        format(parse(stored).filter { !finished.contains($0) })
    }

    /// A short label for an Android tree document id ("primary:Download/VoltRides" is "Download/VoltRides"), or nil.
    public static func folderLabel(_ treeDocumentId: String?) -> String? {
        guard let id = treeDocumentId, let colon = id.firstIndex(of: ":") else { return nil }
        var path = String(id[id.index(after: colon)...])
        while path.hasSuffix("/") { path.removeLast() }
        return path.isEmpty || path.utf16.count > 120 ? nil : path
    }

    /// One ride's file, written in the cache: its final name and the staging folder that holds it.
    public struct Output {
        public let name: String
        public let file: URL
        let owned: URL?
        public init(name: String, file: URL, owned: URL?) { self.name = name; self.file = file; self.owned = owned }
        public func discard() { RideExportFiles.remove(owned) }
    }
    /// The phone's saved ride data: the ride's Everything file written now, or nil when the ride is deleted.
    public typealias Source = (String) throws -> Output?

    /// One folder, addressed by file name.
    public protocol Folder {
        /// The named file's bytes, or nil when there is none.
        func open(_ name: String) throws -> FileHandle?
        func delete(_ name: String) throws
        /// Writes a new, complete file with data's bytes; returns the name the folder gave it.
        func create(_ name: String, from data: URL) throws -> String
        /// Renames from to to; to does not exist.
        func rename(_ from: String, to: String) throws
        /// Whether the named file holds exactly data's bytes; nil when there is no such file. The default opens and
        /// compares; a folder that coordinates its reads compares inside the claim.
        func same(_ name: String, as data: URL) throws -> Bool?
    }
}

public extension RideAutoExport.Folder {
    func same(_ name: String, as data: URL) throws -> Bool? {
        guard let existing = try open(name) else { return nil }
        defer { try? existing.close() }
        return try RideAutoExport.same(existing, data)
    }
}

public extension RideAutoExport {
    /// The folder itself cannot be reached: none chosen, deleted, unmounted or its access gone.
    public struct Unavailable: Error { public let message: String; public init(_ message: String) { self.message = message } }

    public enum Outcome: String, Sendable { case SAVED, UNCHANGED }

    /// Writes one file under a hidden temporary name, then renames it; the same bytes are left alone, a different
    /// file of the name is replaced; never a "name (1)" copy.
    public static func save(_ folder: Folder, _ name: String, _ data: URL) throws -> Outcome {
        let temporary = temporaryName(name)
        let same = try folder.same(name, as: data)
        // A temporary file left by an interrupted pass would make the folder pick another name.
        try folder.delete(temporary)
        if same == true { return .UNCHANGED }
        let written = try folder.create(temporary, from: data)
        do {
            if same != nil { try folder.delete(name) }
            try folder.rename(written, to: name)
        } catch {
            try? folder.delete(written)
            throw error
        }
        return .SAVED
    }
    /// Whether the handle holds exactly the file's bytes, compared in chunks as both are read.
    public static func same(_ existing: FileHandle, _ data: URL) throws -> Bool {
        let mine = try FileHandle(forReadingFrom: data)
        defer { try? mine.close() }
        var a = Data(), b = Data()
        while true {
            if a.isEmpty { a = try mine.read(upToCount: 1 << 16) ?? Data() }
            if b.isEmpty { b = try existing.read(upToCount: 1 << 16) ?? Data() }
            if a.isEmpty || b.isEmpty { return a.isEmpty && b.isEmpty }
            let n = Swift.min(a.count, b.count)
            if a.prefix(n) != b.prefix(n) { return false }
            a = Data(a.dropFirst(n)); b = Data(b.dropFirst(n))
        }
    }

    /// What one pass did.
    public struct Result {
        /// Rides that need nothing more: written, already there, or nothing to write.
        public var finished: [String] = []
        /// Names of the files written (not those left alone).
        public var saved: [String] = []
        public var problem: Problem = .NONE
    }

    /// Exports the waiting rides in order. No folder, or one that can't be reached, stops the pass at the first ride
    /// with a file and keeps every remaining ride waiting; any other failure keeps that ride waiting and moves on.
    public static func run(_ pending: [String], source: Source, folder: Folder?) -> Result {
        var result = Result()
        for id in pending {
            var file: Output?
            defer { file?.discard() }
            do {
                file = try source(id)
                if let file {
                    guard let folder else { throw Unavailable("No folder chosen") }
                    if try save(folder, file.name, file.file) == .SAVED { result.saved.append(file.name) }
                }
                result.finished.append(id)
            } catch is Unavailable {
                result.problem = .FOLDER
                break
            } catch {
                result.problem = .SAVE
            }
        }
        return result
    }
}
