// DiagnosticsProvider.java's snapshots: each prepared report's file is its own copy, Caches/diagnostics/<id>/
// volt-diagnostics.json with a random 128-bit id, written once and never changed, so a Mail draft or share opened late
// still gets the file the owner previewed. Older than a day, or past the newest ten, they go.
import Foundation

public enum DiagnosticsSnapshots {
    public static let DIRECTORY = "diagnostics", NAME = "volt-diagnostics.json", TYPE = "application/json"
    public static let KEEP_MS: Int64 = 24 * 60 * 60 * 1000
    public static let KEEP = 10
    static let ID = "[0-9a-f]{32}"

    /// Writes this file as a new snapshot that never changes, prunes old ones, and returns its URL.
    public static func write(_ json: String, in caches: URL, nowMs: Int64) throws -> URL {
        let directory = caches.appendingPathComponent(DIRECTORY, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        prune(directory, nowMs: nowMs)
        var random = [UInt8](repeating: 0, count: 16)
        for i in random.indices { random[i] = UInt8.random(in: 0...255) }
        let id = random.map { String(format: "%02x", $0) }.joined()
        let folder = directory.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent(NAME)
        // A fresh folder with a random name, so the file can't exist yet. One option only: Foundation traps on
        // .atomic together with .withoutOverwriting (try can't catch it).
        try Data(json.utf8).write(to: file, options: .withoutOverwriting)
        return file
    }

    /// Drops snapshots older than a day and all but the newest KEEP; anything else in the folder goes too.
    public static func prune(_ directory: URL, nowMs: Int64) {
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        var snapshots: [(URL, Int64)] = []
        for item in items {
            guard JavaRegex.matches(item.lastPathComponent, ID) else { try? FileManager.default.removeItem(at: item); continue }
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
            snapshots.append((item, modified))
        }
        snapshots.sort { $0.1 > $1.1 }
        for (i, s) in snapshots.enumerated() where i >= KEEP || nowMs - s.1 > KEEP_MS { try? FileManager.default.removeItem(at: s.0) }
    }
}
