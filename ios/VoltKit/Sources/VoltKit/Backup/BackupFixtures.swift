// Test doubles for the three answers staging asks of the app, as tests/BackupTestStore.java gives them to the Java tests:
// a small text "history database" ("VOLTTESTDB" then pid,key,wall,value rows; a real SQLite file is accepted and reads as
// no profiles), and a layout reader for "volt-dashboard-layouts" version 1 files. The replay kit's digest and the golden
// cases use them on both sides, so both read the same files the same way. The app's own answers come with its history
// database and dashboard screens.
import Foundation

public struct FixtureHistoryDatabase: HistoryDatabase {
    public static let FAKE_DB = "VOLTTESTDB\n"
    public init() {}
    public func validate(_ database: URL) throws {
        let head = (try? ByteSource(file: database).readUpTo(16)) ?? []
        guard head.starts(with: Array(Self.FAKE_DB.utf8)) || head.starts(with: Array("SQLite format 3".utf8) + [0]) else {
            throw BackupError.io("Bad fixture database")
        }
    }
    public func profiles(_ database: URL) throws -> [String] {
        try validate(database)
        guard let data = try? Data(contentsOf: database), data.starts(with: Array(Self.FAKE_DB.utf8)) else { return [] }
        var result: [String] = []
        for line in String(decoding: data, as: UTF8.self).components(separatedBy: "\n") where !line.isEmpty && line != "VOLTTESTDB" {
            let id = String(line.split(separator: ",", omittingEmptySubsequences: false)[0])
            if !result.contains(id) { result.append(id) }
        }
        return result
    }
    /// BackupTestStore.mergeHistory: rows are pid,key,wall,value, unique on pid,key,wall; this phone's row wins.
    public func merge(live: URL?, incoming: URL, mapping: [String: String], out: URL) throws {
        var merged = OrderedMap<String>()
        if let live { for row in try rows(live) { let f = row.components(separatedBy: ","); merged.put(f[0] + "," + f[1] + "," + f[2], row) } }
        for row in try rows(incoming) {
            let f = row.components(separatedBy: ",")
            guard let target = mapping[f[0]] else { continue }
            let key = target + "," + f[1] + "," + f[2]
            if !merged.contains(key) { merged.put(key, key + "," + f[3]) }
        }
        var text = Self.FAKE_DB
        for row in merged.keys.map({ merged[$0]! }) { text += row + "\n" }
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: out)
    }
    public func rename(_ database: URL, _ map: [String: String]) throws {
        var text = Self.FAKE_DB
        for row in try rows(database) {
            var f = row.components(separatedBy: ",")
            if let to = map[f[0]] { f[0] = to }
            text += f.joined(separator: ",") + "\n"
        }
        try Data(text.utf8).write(to: database)
    }
    private func rows(_ database: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: database.path) else { return [] }
        let text = String(decoding: try Data(contentsOf: database), as: UTF8.self)
        return text.components(separatedBy: "\n").filter { !$0.isEmpty && $0 != "VOLTTESTDB" }
    }
}

public struct FixtureLayoutReader: DashboardLayoutReader {
    public init() {}
    public func layout(_ json: String) throws -> [String?]? {
        let data = try BackupJson.object(BackupJson.parse(json, 12))
        guard data["format"] == .string("volt-dashboard-layouts"), data["version"] == .long(1) else { throw BackupError.io("Not a dashboard layout file") }
        guard case let .array(slots)? = data["slots"], slots.count == 3, case .array? = data["widgets"] else { throw BackupError.io("Expected three saved slots") }
        var result: [String?] = [Self.json(data["widgets"]!), Self.valueOf(data["columns"]), nil, nil, nil]
        for i in 0..<3 { result[2 + i] = slots[i] == .null ? nil : Self.json(slots[i]) }
        return result
    }
    /// String.valueOf of a parsed value: text as it is, "null" when missing, anything else as JSON.
    static func valueOf(_ value: BackupJsonValue?) -> String {
        guard let value else { return "null" }
        if case let .string(s) = value { return s }
        return json(value)
    }
    /// BackupTestStore.json: the value written back as JSON (numbers in Java's own spelling).
    static func json(_ value: BackupJsonValue) -> String {
        switch value {
        case let .string(s): return BackupJson.quote(s)
        case let .object(map): return "{" + map.entries.map { BackupJson.quote($0.key) + ":" + json($0.value) }.joined(separator: ",") + "}"
        case let .array(items): return "[" + items.map(json).joined(separator: ",") + "]"
        case let .long(v): return String(v)
        case let .double(v): return RideJournal.javaDouble(v)
        case let .bool(v): return v ? "true" : "false"
        case .null: return "null"
        }
    }
}

/// A staging place for tools and tests: work/ holds the staging folders; nothing live is read.
public struct FixtureBackupStorage: BackupStorage {
    public let root: URL
    public var versionCode: Int32
    public var files: URL { root.appendingPathComponent("files") }
    public var database: URL { root.appendingPathComponent("databases/telemetry-history.db") }
    public var work: URL { root.appendingPathComponent("no_backup/app-data-transfer") }
    public var history: HistoryDatabase { FixtureHistoryDatabase() }
    public var layouts: DashboardLayoutReader { FixtureLayoutReader() }
    public init(root: URL, versionCode: Int32 = .max) { self.root = root; self.versionCode = versionCode }
}
