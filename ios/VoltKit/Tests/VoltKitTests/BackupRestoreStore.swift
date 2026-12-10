// A temporary app data folder for the restore tests, as tests/BackupTestStore.java: real files and flushes, all settings
// in one file (shared_prefs.bin, committed one namespace at a time like Android), the text history "database", and
// faults: an error or a process death at a named boundary, at a settings namespace, at the n-th folder flush, a failing
// flush of one folder, little free space. A death parks the working thread for good, so no clean-up code of the
// restore runs; the test then reopens the folder from disk, as a new process would.
import Foundation
import XCTest
@testable import VoltKit

class BackupRestoreStore: BackupRestoreStorage {
    let root: URL
    var versionCode: Int32 = 36
    var usable: Int64 = .max
    var failStep: String?, crashStep: String?, failPrefsAt: String?, crashPrefsAt: String?, failSync: String?
    var failPrefsAlways = false
    /// The wait a test follows (RestoreProgressTests); none by default.
    var progress = RestoreProgress.none
    /// A death at the n-th folder flush (1-based), to interrupt recovery at each of its boundaries.
    var crashAtSync: Int?
    private(set) var syncs = 0
    private(set) var events: [String] = []
    /// Signalled when a death parks the working thread.
    let died = DispatchSemaphore(value: 0)

    init(_ root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: work.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: prefsFile.path) { try write(Self.empty()) }
    }
    var files: URL { root.appendingPathComponent("files") }
    var database: URL { root.appendingPathComponent("databases/telemetry-history.db") }
    var work: URL { root.appendingPathComponent("no_backup/app-data-transfer") }
    var rideWork: URL { root.appendingPathComponent("no_backup/ride-transfer") }
    var prefsFile: URL { root.appendingPathComponent("shared_prefs.bin") }
    var history: HistoryDatabase { FixtureHistoryDatabase() }
    var layouts: DashboardLayoutReader { FixtureLayoutReader() }

    static func empty() -> BackupPrefs {
        var all = BackupPrefs()
        for name in BackupPreferences.namespaces { all.put(name, OrderedMap()) }
        return all
    }
    func write(_ all: BackupPrefs) throws {
        let bytes = try BackupPreferences.encode(all)
        let temporary = root.appendingPathComponent("shared_prefs.tmp")
        try Data(bytes).write(to: temporary)
        guard rename(temporary.path, prefsFile.path) == 0 else { throw BackupError.io("prefs") }
    }
    func preferences() throws -> BackupPrefs { try BackupPreferences.decode([UInt8](try Data(contentsOf: prefsFile))) }
    func setPreferences(_ value: BackupPrefs) throws {
        for (name, values) in value.entries {
            if failPrefsAlways || name == failPrefsAt { failPrefsAt = nil; throw BackupError.io("Injected preference commit failure") }
            var all = try preferences()
            all.put(name, values)
            try write(all)
            events.append("prefs:" + name)
            if name == crashPrefsAt { crashPrefsAt = nil; die() }
        }
    }
    func syncDirectory(_ directory: URL) throws {
        let path = String(directory.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
        if path == failSync { failSync = nil; throw BackupError.io("Injected directory sync failure") }
        syncs += 1
        if let n = crashAtSync, syncs == n { crashAtSync = nil; die() }
        events.append("sync:" + path)
        try Durable.syncDirectory(directory)
    }
    func usableSpace(_ directory: URL) -> Int64 { usable }
    func step(_ boundary: String) throws {
        events.append(boundary)
        if boundary == failStep { failStep = nil; throw BackupError.io("Injected failure at " + boundary) }
        if boundary == crashStep { crashStep = nil; die() }
    }
    /// The ride-only restore's view: the same files, its own work folder, boundaries named "copied:<path>".
    var rides: RideRestoreStorage { RideView(store: self) }
    struct RideView: RideRestoreStorage {
        let store: BackupRestoreStore
        var files: URL { store.files }
        var work: URL { store.rideWork }
        func sync(_ directory: URL) throws { try store.syncDirectory(directory) }
        func copied(_ path: String) throws { try store.step("copied:" + path) }
    }

    /// A process death: the working thread stops here for good.
    private func die() -> Never {
        died.signal()
        while true { sleep(3600) }
    }

    /// Runs `body` on its own thread: .finished, .failed(error), or .died (the thread is abandoned, parked).
    enum Outcome { case finished, failed(Error), died }
    func run(_ body: @escaping () throws -> Void) -> Outcome {
        let done = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var error: Error? }
        let box = Box()
        let thread = Thread { do { try body() } catch { box.error = error }; done.signal() }
        thread.stackSize = 4 << 20
        thread.start()
        while true {
            if done.wait(timeout: .now() + .milliseconds(5)) == .success { return box.error.map { .failed($0) } ?? .finished }
            if died.wait(timeout: .now() + .milliseconds(5)) == .success { return .died }
        }
    }

    // MARK: content

    /// Every file below the root (empty folders as "path/"), by path → SHA-256; the staging name normalised and the
    /// identities in additions.bin / paths.bin written as "path:<path>", as the Java exporter writes them.
    func tree(whole: Bool = true) throws -> [String: String] {
        var out: [String: String] = [:]
        try walk(root, "", &out, whole)
        return out
    }
    private func walk(_ folder: URL, _ prefix: String, _ out: inout [String: String], _ whole: Bool) throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            let shown = BackupFiles.matches(BackupFiles.whole("stage-[a-f0-9-]{36}"), name) ? "stage-00000000-0000-0000-0000-000000000000" : name
            let path = prefix + shown, url = folder.appendingPathComponent(name)
            if !whole && path.hasPrefix("no_backup/") { continue }
            // A stage's kept originals (journals a merge review re-associated, never installed) stay out, as Java's
            // exporter leaves Android's out of the cases (ParityExportBackupPlan.walk).
            if name == BackupArchive.ORIGINALS && BackupTransaction.isDirectory(url)
                && (prefix.isEmpty || prefix.hasSuffix("stage-00000000-0000-0000-0000-000000000000/") || prefix.hasSuffix("transaction/incoming/")) { continue }
            if BackupTransaction.isDirectory(url) {
                try walk(url, path + "/", &out, whole)
                if try FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty { out[path + "/"] = "" }
            } else {
                var bytes = [UInt8](try Data(contentsOf: url))
                if name == "additions.bin" || name == "paths.bin" { bytes = try Self.placeholders(bytes) }
                out[path] = BackupParityTests.sha(bytes)
            }
        }
    }
    /// The store's content: every file below files/ and databases/, and the settings' encoded bytes.
    func state() throws -> [String: String] {
        var out = try tree(whole: false).filter { $0.key.hasPrefix("files/") || $0.key.hasPrefix("databases/") }
        out["(preferences)"] = BackupParityTests.sha(try BackupPreferences.encode(try preferences()))
        return out
    }
    static func placeholders(_ bytes: [UInt8]) throws -> [UInt8] {
        var input = JavaDataReader(bytes), out = JavaDataWriter()
        let count = try input.readInt(); out.writeInt(count)
        for _ in 0..<count { let path = try input.readUTF(); _ = try input.readUTF(); try out.writeUTF(path); try out.writeUTF("path:" + path) }
        return out.bytes
    }
    /// Writes a tree from the golden file (paths → blobs) under the root.
    func materialise(_ pairs: [[String]], blobs: [String: String]) throws {
        for pair in pairs {
            let url = root.appendingPathComponent(pair[0].replacingOccurrences(of: "stage-00000000-0000-0000-0000-000000000000", with: "stage-" + Self.stageId))
            if pair[0].hasSuffix("/") { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(base64Encoded: blobs[pair[1]]!)!.write(to: url)
        }
    }
    static let stageId = "00000000-0000-4000-8000-0000000000ff"
}

/// A planner that returns the plan the golden file holds (Java's), or a changed one on request.
final class GoldenPlanner: BackupPlanner {
    let plan: BackupPlan
    var changed = false
    init(_ plan: BackupPlan) { self.plan = plan }
    func plan(_ storage: BackupRestoreStorage, _ prepared: BackupPrepared, categories: [String], replace: Bool, mapping: OrderedMap<String>) throws -> BackupPlan {
        guard !changed else {
            return BackupPlan(prepared: prepared, categories: plan.categories, replace: plan.replace, mapping: plan.mapping, historyMapping: plan.historyMapping,
                              additions: plan.additions, lines: plan.lines + ["changed"], preferences: plan.preferences, history: plan.history)
        }
        return BackupPlan(prepared: prepared, categories: plan.categories, replace: plan.replace, mapping: plan.mapping, historyMapping: plan.historyMapping,
                          additions: plan.additions, lines: plan.lines, preferences: plan.preferences, history: plan.history)
    }
}
