// Replays automatic copies' golden cases (ride-export-v1.json "auto", from RideAutoExport.java): the waiting list, the
// settings row, when a failure posts its notice, the folder's label, the names, the retired switch, and scripted passes
// over a folder (written, left alone, replaced, a temporary swept, no folder, a folder gone, failing writes), each with
// the folder's calls in order and its files after.
import Foundation
import XCTest
@testable import VoltKit

final class RideAutoExportParityTests: XCTestCase {
    private func auto() throws -> [String: Any] {
        let json = try Parity.load("ride-export-v1.json")
        return json["auto"] as! [String: Any]
    }
    private func opt(_ v: Any?) -> String? { v is NSNull ? nil : v as? String }
    private var zone: TimeZone { TimeZone(identifier: "America/Denver")! }

    func testListsRowsNoticesNamesMatchJava() throws {
        let a = try auto()
        for c in a["lists"] as! [[Any]] {
            let st = opt(c[0])
            XCTAssertEqual(RideAutoExport.parse(st), c[1] as? [String], "\(String(describing: st))")
            XCTAssertEqual(RideAutoExport.add(st, "new-1"), c[2] as? String)
            XCTAssertEqual(RideAutoExport.add(st, "a"), c[3] as? String)
            XCTAssertEqual(RideAutoExport.add(st, nil), c[4] as? String)
            XCTAssertEqual(RideAutoExport.add(st, "bad id"), c[5] as? String)
            XCTAssertEqual(RideAutoExport.remove(st, ["a", "zz"]), c[6] as? String)
        }
        let many = (0..<RideAutoExport.maxPending).map { "r\($0)" }.joined(separator: ",")
        let full = RideAutoExport.parse(RideAutoExport.add(many, "last"))
        let f = a["full"] as! [Any]
        XCTAssertEqual([String(full.count), full[0], full[RideAutoExport.maxPending - 1]],
                       [String((f[0] as! NSNumber).intValue), f[1] as! String, f[2] as! String])
        for r in a["rows"] as! [[Any]] {
            let p = RideAutoExport.Problem(rawValue: r[3] as! String)!
            XCTAssertEqual(RideAutoExport.rowState(on: r[0] as! Bool, folderStored: r[1] as! Bool, granted: r[2] as! Bool, problem: p).rawValue,
                           r[4] as? String, "\(r)")
        }
        for n in a["notices"] as! [[Any]] {
            let b = RideAutoExport.Problem(rawValue: n[0] as! String)!, af = RideAutoExport.Problem(rawValue: n[1] as! String)!
            let k = RideAutoExport.Problem(rawValue: n[2] as! String)!, visible = n[3] as! Bool
            XCTAssertEqual(RideAutoExport.notifies(before: b, after: af, notified: k, visible: visible), n[4] as? Bool, "\(n)")
            XCTAssertEqual(RideAutoExport.notifiedAfter(before: b, after: af, notified: k, visible: visible).rawValue, n[5] as? String, "\(n)")
        }
        for p in a["problems"] as! [[Any]] { XCTAssertEqual(RideAutoExport.Problem.of(opt(p[0])).rawValue, p[1] as? String) }
        for l in a["labels"] as! [[Any]] { XCTAssertEqual(RideAutoExport.folderLabel(opt(l[0])), opt(l[1]), "\(l)") }
        for n in a["names"] as! [[Any]] {
            let name = RideAutoExport.everythingName(n[0] as! String, (n[1] as! NSNumber).int64Value, zone: zone)
            XCTAssertEqual(name, n[2] as? String)
            XCTAssertEqual(RideAutoExport.temporaryName(name), n[3] as? String)
        }
        for c in a["normalize"] as! [[Any]] {
            var settings: [String: Any] = [:]
            switch c[0] as! String {
            case "TRUE": settings[RideAutoExport.legacyRouteCsv] = true
            case "FALSE": settings[RideAutoExport.legacyRouteCsv] = false
            case "string true": settings[RideAutoExport.legacyRouteCsv] = "true"
            default: break
            }
            if c[1] as! String == "false" { settings[RideAutoExport.on] = false }
            XCTAssertEqual(RideAutoExport.normalize(&settings), c[2] as? Bool, "\(c)")
            XCTAssertEqual(settings[RideAutoExport.on].map { "\($0)" } ?? "null", c[3] as? String, "\(c)")
            XCTAssertEqual(settings[RideAutoExport.legacyRouteCsv].map { "\($0)" } ?? "null", c[4] as? String, "\(c)")
        }
    }

    /// A folder in memory, as the Java pass's, logging each call.
    final class MemoryFolder: RideAutoExport.Folder {
        var files: [String: Data]
        var log: [String] = []
        let failure: String, failAt: String?
        let scratch: URL
        init(_ files: [String: Data], failure: String, failAt: String?, scratch: URL) {
            self.files = files; self.failure = failure; self.failAt = failAt; self.scratch = scratch
        }
        func open(_ name: String) throws -> FileHandle? {
            log.append("open " + name)
            if failure.hasPrefix("open:") && name == failAt { throw RideAutoExport.Unavailable("gone") }
            guard let data = files[name] else { return nil }
            let url = scratch.appendingPathComponent(UUID().uuidString)
            try data.write(to: url)
            return try FileHandle(forReadingFrom: url)
        }
        func delete(_ name: String) throws { log.append("delete " + name); files[name] = nil }
        func create(_ name: String, from data: URL) throws -> String {
            log.append("create " + name)
            struct Full: Error {}
            if failure.hasPrefix("create:") && name == failAt { throw Full() }
            files[name] = try Data(contentsOf: data); return name
        }
        func rename(_ from: String, to: String) throws {
            log.append("rename " + from + " " + to)
            struct Refused: Error {}
            if failure.hasPrefix("rename:") && from == failAt { throw Refused() }
            files[to] = files.removeValue(forKey: from)
        }
    }

    private func name(_ spec: String) -> String {
        let start: Int64 = 1_800_000_000_000
        if spec.hasPrefix("N(") { return RideAutoExport.everythingName(String(spec.dropFirst(2).dropLast()), start, zone: zone) }
        if spec.hasPrefix("T(") { return RideAutoExport.temporaryName(RideAutoExport.everythingName(String(spec.dropFirst(2).dropLast()), start, zone: zone)) }
        return spec
    }
    private func pairs(_ spec: String) -> [(String, String)] {
        var out: [(String, String)] = []
        for kv in spec.split(separator: ";") {
            let parts = kv.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            out.append((String(parts[0]), parts.count > 1 ? String(parts[1]) : ""))
        }
        return out
    }

    func testScriptedPassesMatchJava() throws {
        var count = 0
        for pass in try auto()["passes"] as! [[String: Any]] {
            let label = pass["name"] as! String
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-auto-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let cache = root.appendingPathComponent("cache", isDirectory: true), scratch = root.appendingPathComponent("scratch", isDirectory: true)
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let rides = Dictionary(uniqueKeysWithValues: pairs(pass["rides"] as! String))
            var before: [String: Data] = [:]
            for (k, v) in pairs(pass["before"] as! String) { before[name(k)] = Data(v.utf8) }
            let failure = pass["failure"] as! String
            let failAt = failure.contains(":") ? name(String(failure[failure.index(after: failure.firstIndex(of: ":")!)...])) : nil
            struct Unreadable: Error {}
            let source: RideAutoExport.Source = { id in
                guard let content = rides[id], content != "-" else { return nil }
                if content == "!" { throw Unreadable() }
                let staging = try RideExportFiles.newStaging(cache, now: 1_800_000_000_000)
                let file = staging.appendingPathComponent(RideAutoExport.everythingName(id, 1_800_000_000_000, zone: self.zone))
                try Data(content.utf8).write(to: file)
                return RideAutoExport.Output(name: file.lastPathComponent, file: file, owned: staging)
            }
            let folder = failure == "none" ? nil : MemoryFolder(before, failure: failure, failAt: failAt, scratch: scratch)
            let result = RideAutoExport.run(RideAutoExport.parse(pass["pending"] as? String), source: source, folder: folder)
            XCTAssertEqual(result.finished, pass["finished"] as? [String], label)
            XCTAssertEqual(result.saved, pass["saved"] as? [String], label)
            XCTAssertEqual(result.problem.rawValue, pass["problem"] as? String, label)
            XCTAssertEqual(folder?.log ?? [], pass["log"] as? [String], label)
            let after = (folder?.files ?? before).sorted { $0.key < $1.key }.map { [$0.key, String(decoding: $0.value, as: UTF8.self)] }
            XCTAssertEqual(after, pass["after"] as? [[String]], label)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.path).count, (pass["stagingLeft"] as! NSNumber).intValue, label)
            count += 1
        }
        XCTAssertEqual(count, 11)
    }

    /// The auto-save folder's bookmark is this phone's own (Android: "Never backed up"): no backup category and no
    /// unassigned entry carries it, and a restore keeps this phone's value, whatever a backup holds.
    func testTheFolderIsNeverBackedUpAndARestoreKeepsThisPhones() {
        func prefs(_ folder: String) -> BackupPrefs {
            var all = BackupPrefs()
            for name in BackupPreferences.namespaces { all.put(name, OrderedMap()) }
            var app = OrderedMap<BackupValue>()
            app.put(RideAutoExport.folder, .string(folder))
            app.put(RideAutoExport.on, .boolean(true))
            all.put("app_settings", app)
            return all
        }
        let mine = prefs("bWluZQ=="), theirs = prefs("dGhlaXJz")
        for category in PrefCategory.allCases {
            XCTAssertNil(BackupArchive.subset(mine, category.rawValue)["app_settings"]?[RideAutoExport.folder], category.rawValue)
        }
        XCTAssertNil(BackupArchive.unassigned(mine)["app_settings"]?[RideAutoExport.folder])
        XCTAssertEqual(BackupArchive.subset(mine, "preferences")["app_settings"]?[RideAutoExport.on], .boolean(true), "the switch is backed up")
        XCTAssertEqual(BackupArchive.replacement(mine, theirs)["app_settings"]?[RideAutoExport.folder], BackupValue.string("bWluZQ=="))
    }
}
