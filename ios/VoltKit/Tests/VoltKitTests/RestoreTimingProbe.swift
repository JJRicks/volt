// Times each pass of a restore over a big synthetic backup (synthetic data only), as tests/RestoreTimingProbe.java does
// for Android: the numbers in the iPhone's 2.0.9 restore progress pull request. Not a test: it runs only when
// VOLT_RESTORE_PROBE names an empty folder, and it means something only in release:
//   VOLT_RESTORE_PROBE=<empty folder> swift test -c release -Xswiftc -enable-testing --filter RestoreTimingProbe
// 156 rides of about 3.65 MB (VOLT_RESTORE_PROBE_RIDES, VOLT_RESTORE_PROBE_MB), 300 phone files and 20 charges by
// default: the size of a real full backup. Its profile IDs are Android's lower-case spelling, as the owner's file was.
import XCTest
@testable import VoltKit

final class RestoreTimingProbe: XCTestCase {
    static let A = "a0000000-0000-4000-8000-00000000000a", C = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
    static let password = "synthetic probe password"
    var suites: [String] = []
    var lines: [String] = []
    var out: URL?

    override func tearDown() { for s in suites { UserDefaults().removePersistentDomain(forName: s) } }

    func testProbe() throws {
        guard let path = ProcessInfo.processInfo.environment["VOLT_RESTORE_PROBE"] else { throw XCTSkip("run by hand: VOLT_RESTORE_PROBE=<empty folder>") }
        try skipWithoutBackupCrypto()
        let root = URL(fileURLWithPath: path, isDirectory: true)
        if let names = try? FileManager.default.contentsOfDirectory(atPath: root.path), !names.isEmpty { XCTFail("use an empty folder"); return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        out = root.appendingPathComponent("probe.txt")
        let env = ProcessInfo.processInfo.environment
        let rides = Int(env["VOLT_RESTORE_PROBE_RIDES"] ?? "") ?? 156, mb = Double(env["VOLT_RESTORE_PROBE_MB"] ?? "") ?? 3.65

        var t = now()
        let source = root.appendingPathComponent("source")
        let journalBytes = try Self.fill(source, rides: rides, mb: mb)
        let backup = root.appendingPathComponent("big.voltbackup")
        let sink = try FileSink(creating: backup)
        try BackupArchive.write(sink, password: Self.password, categories: BackupArchive.CATEGORIES, preferences: Self.prefs(),
                                sources: BackupSourceFiles(files: source.appendingPathComponent("files"), database: source.appendingPathComponent("history.db")),
                                versionCode: 36)
        try sink.close()
        print(String(format: "setup: %d rides (%.0f MB of journals), %d files below files/, backup %.0f MB, built in %@", rides, Double(journalBytes) / 1e6,
                     count(source.appendingPathComponent("files")), Double(BackupArchive.size(backup)) / 1e6, ms(t)))
        try FileManager.default.removeItem(at: source)

        // Replace everything on a new phone.
        var p = try phone(root, "fresh")
        var prepared = try stage(p, backup, "replace")
        var plan = try watched("replace/review (plan)") { try AppBackup.plan(p, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil, progress: $0) }
        try watched("replace/apply") { try AppBackup.apply(p, plan, progress: $0) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: p.files.appendingPathComponent("rides").path).count, rides)
        try FileManager.default.removeItem(at: p.root)

        // Add to a phone that knows the same scooter under its own ID: every ride and charge is re-associated.
        p = try phone(root, "other", withC: true)
        prepared = try stage(p, backup, "merge")
        let chosen = try destinations(p, prepared)
        print("merge/destinations: \(chosen.entries.map(\.value))")
        plan = try watched("merge/review (plan)", stage: prepared.directory) { try AppBackup.plan(p, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen, progress: $0) }
        try watched("merge/apply") { try AppBackup.apply(p, plan, progress: $0) }
        print("merge: \(try FileManager.default.contentsOfDirectory(atPath: p.files.appendingPathComponent("rides").path).count) rides here after")

        // The same file again onto that phone: every ride is already here (each compared by digest).
        prepared = try stage(p, backup, "again")
        plan = try watched("again/review (plan)", stage: prepared.directory) { try AppBackup.plan(p, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen, progress: $0) }
        print("again/review lines: \(plan.lines)")
        // The owner's way (Dec 9): a merge review first, then Replace everything chosen instead, and restored.
        plan = try watched("again/review, Replace everything after the merge review", stage: prepared.directory) { try AppBackup.plan(p, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil, progress: $0) }
        try watched("again/apply, Replace everything") { try AppBackup.apply(p, plan, progress: $0) }
        try FileManager.default.removeItem(at: p.root)

        // A merge review on a phone that has none of these rides yet, then Replace everything chosen instead (#1042 r1:
        // the stage's size through each review, and what Replace does with the rides the review wrote).
        p = try phone(root, "first", withC: true)
        prepared = try stage(p, backup, "first")
        plan = try watched("first/review (plan)", stage: prepared.directory) { try AppBackup.plan(p, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen, progress: $0) }
        plan = try watched("first/review, Replace everything after the merge review", stage: prepared.directory) { try AppBackup.plan(p, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil, progress: $0) }
        try BackupArchive.discard(p, prepared)
        try FileManager.default.removeItem(at: p.root)

        // The passes inside staging, one at a time, on the backup's own files.
        p = try phone(root, "parts")
        t = now()
        let plain = root.appendingPathComponent("payload.zip"), plainSink = try FileSink(creating: plain)
        try BackupContainer.decrypt(try ByteSource(file: backup), plainSink, password: Self.password); try plainSink.close()
        print(String(format: "parts/decrypt to payload.zip (+1 full flush): %@, %.0f MB", ms(t), Double(BackupArchive.size(plain)) / 1e6))
        try FileManager.default.removeItem(at: plain)
        prepared = try BackupArchive.stage(p, file: backup, password: Self.password)
        let files = prepared.data.appendingPathComponent("files")
        var all: [URL] = []
        for folder in ["rides", "phone-rides", "charge-recordings"] {
            all += try FileManager.default.contentsOfDirectory(atPath: files.appendingPathComponent(folder).path).sorted().map { files.appendingPathComponent(folder + "/" + $0) }
        }
        let journals = all.filter { $0.deletingLastPathComponent().lastPathComponent == "rides" }
        t = now(); var bytes = 0
        for f in all { bytes += try Data(contentsOf: f).count }
        print(String(format: "parts/read every staged file once (raw bytes): %@, %.0f MB", ms(t), Double(bytes) / 1e6))
        t = now()
        for f in all where f.deletingLastPathComponent().lastPathComponent != "charge-recordings" {
            try RideArchive.validateText(f, scooter: f.deletingLastPathComponent().lastPathComponent == "rides", motion: f.lastPathComponent.hasSuffix("-motion.csv"))
        }
        print("parts/validateText every ride file: " + ms(t))
        t = now(); for f in journals { _ = try RideArchive.inspectJournal(f) }; print("parts/inspectJournal every journal: " + ms(t))
        t = now(); for f in journals { _ = try RideArchive.inspectStaged(f) }; print("parts/inspectStaged every journal (bytes, one at a time): " + ms(t))
        t = now(); for f in journals { _ = BackupArchive.rideStart(f) }; print("parts/rideStart every journal: " + ms(t))
        t = now(); for f in all { try Durable.syncFile(f) }; print("parts/full flush every staged file (\(all.count)): " + ms(t))
        t = now()
        for f in all { let fd = open(f.path, O_RDONLY); _ = fsync(fd); close(fd) }
        print("parts/fsync every staged file (\(all.count)): " + ms(t))
        t = now(); for f in journals { try RideArchive.reassignJournal(f, Self.C.uuidString) }; print("parts/reassignJournal every journal: " + ms(t))
        t = now(); for f in all { _ = try RideArchive.digest(f) }; print("parts/digest every file: " + ms(t))
        try BackupArchive.discard(p, prepared)
        try FileManager.default.removeItem(at: p.root)
    }

    // MARK: helpers

    func stage(_ p: AppBackupStorage, _ backup: URL, _ label: String) throws -> BackupPrepared {
        try watched(label + "/stage (AppBackup.stage: open the file, check it, the iPhone's spelling of scooter IDs)") {
            try AppBackup.stage(p, file: backup, password: Self.password, progress: $0)
        }
    }
    final class WatchBox: @unchecked Sendable { let lock = NSLock(); var done = false; var report = "" }
    static let names = ["idle", "unpacking", "rides", "charges", "history", "matching", "safety copy", "saving"]
    /// Times one wait and watches its bar every 10 ms: each step's time, and the longest the bar held one value. With
    /// `stage`, that folder's size (every file below it) before, at most during (looked at every 50 ms) and after.
    func watched<T>(_ label: String, stage: URL? = nil, _ body: (RestoreProgress) throws -> T) throws -> T {
        let progress = RestoreProgress()
        let box = WatchBox()
        let before = stage.map(Self.bytes) ?? 0
        let peak = PeakBox(before)
        let watcher = Thread {
            var looks = 0
            var serial = -1, step = RestoreProgress.Step.idle, fraction = -1.0
            let start = DispatchTime.now().uptimeNanoseconds
            var stepStart = start, held = start, longest: UInt64 = 0
            var out = ""
            while true {
                box.lock.lock(); let done = box.done; box.lock.unlock()
                let n = progress.now(), at = DispatchTime.now().uptimeNanoseconds
                if n.serial != serial {
                    if serial >= 0 { out += String(format: " %@ %.0f ms;", Self.names[step.rawValue], Double(at - stepStart) / 1e6) }
                    serial = n.serial; step = n.step; stepStart = at
                }
                if n.fraction != fraction { longest = max(longest, at - held); held = at; fraction = n.fraction }
                looks += 1
                if let stage, looks % 5 == 0 { peak.see(Self.bytes(stage)) }
                if done {
                    longest = max(longest, at - held)
                    out += String(format: " %@ %.0f ms | bar held one value at most %.0f ms, ended at %.3f", Self.names[step.rawValue], Double(at - stepStart) / 1e6, Double(longest) / 1e6, n.fraction)
                    box.lock.lock(); box.report = out; box.lock.unlock()
                    return
                }
                usleep(10_000)
            }
        }
        let t = now()
        watcher.start()
        defer {
            box.lock.lock(); box.done = true; box.lock.unlock()
            while true { box.lock.lock(); let r = box.report; box.lock.unlock(); if !r.isEmpty { break }; usleep(1000) }
            print("\(label): \(ms(t))")
            print("  steps:" + box.report)
            if let stage {
                let after = Self.bytes(stage)
                peak.see(after)
                print(String(format: "  stage: %.1f MB before, %.1f MB at most during, %.1f MB after (%@%.1f MB)", Double(before) / 1e6, Double(peak.most) / 1e6,
                             Double(after) / 1e6, after >= before ? "+" : "", Double(after - before) / 1e6))
            }
        }
        return try body(progress)
    }
    func destinations(_ p: AppBackupStorage, _ prepared: BackupPrepared) throws -> OrderedMap<String> {
        var chosen = OrderedMap<String>()
        for d in try AppBackup.destinations(p, prepared, BackupArchive.CATEGORIES) {
            let mine = d.source.lowercased() == Self.A && (d.accountMatches.isEmpty || d.accountMatches.contains(Self.C.uuidString))
            chosen.put(d.source, mine ? Self.C.uuidString : d.suggested ?? BackupArchive.SKIP)
        }
        return chosen
    }
    func phone(_ root: URL, _ name: String, withC: Bool = false) throws -> AppBackupStorage {
        let suite = "volt-probe-" + UUID().uuidString
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        let store = SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults))
        let storage = try AppBackupStorage(root: root.appendingPathComponent(name), defaults: defaults, scooters: store, secrets: InMemorySecretBackend(),
                                           versionCode: 36, history: FixtureHistoryDatabase(), layouts: FixtureLayoutReader())
        if withC {
            // This phone's own record of the same scooter (same key and serial), under another ID.
            try storage.keys.save("ABCDEF012345", for: Self.C)
            storage.scooters.put(SavedScooter(id: Self.C, name: "Same scooter", hardwareAddress: "02:00:00:00:00:C0", serial: "SERIAL-A"))
        }
        return storage
    }
    static func prefs() -> BackupPrefs {
        var all = BackupPrefs()
        for name in BackupPreferences.namespaces { all.put(name, OrderedMap()) }
        var profiles = all["profiles"]!
        profiles.put("items", .string("[{\"id\":\"\(A)\",\"name\":\"Fold UT5\",\"identity\":\"ABCDEF012345\",\"role\":0,\"mac\":\"02:00:00:00:00:A0\",\"serial\":\"SERIAL-A\",\"lastConnected\":5,\"fw_controller\":\"1.2\"}]"))
        profiles.put("active", .string(A))
        all.put("profiles", profiles)
        var app = all["app_settings"]!
        app.put("theme", .string("light")); app.put("units", .string("km"))
        all.put("app_settings", app)
        return all
    }

    /// Big synthetic rides on scooter A (a phone and a motion file for all but 6), 20 charges and a small history
    /// database, as the Java probe's fill. Returns the journals' bytes.
    static func fill(_ root: URL, rides: Int, mb: Double) throws -> Int {
        let files = root.appendingPathComponent("files")
        for folder in ["rides", "phone-rides", "charge-recordings"] { try FileManager.default.createDirectory(at: files.appendingPathComponent(folder), withIntermediateDirectories: true) }
        var random = Random(seed: 209)
        var total = 0
        let frames = max(1, Int(mb * 1e6 / 9000))
        for i in 0..<rides {
            let id = String(format: "%08x-0000-4000-8000-%012x", 0x50000000 + i, i)
            let wall = Int64(1_770_000_000_000) + Int64(i) * 86_400_000, mono = Int64(100_000 + i)
            var text = RideArchive.journalHeader + "\n"
            text += "1,START,2026-02-02T12:00:00.000Z,\(wall),\(mono),,\(Self.A),,\"Probe ride \(i)\",,,,,POSITIVE_IS_DRAW,time_zone=GMT\n"
            var journal = [UInt8](text.utf8)
            journal.reserveCapacity(Int(mb * 1.1e6))
            for f in 1...frames {
                let w = wall + Int64(f) * 1000, m = mono + Int64(f) * 1000
                let head = ",2026-02-02T12:00:00.000Z,\(w),\(m),\(f),"
                journal += Array(("1,BEGIN" + head + ",90,,,,,,,\n").utf8)
                for k in 0..<90 {
                    let value = String(format: "%.2f", Double(random.next() % 100_000) / 100)
                    journal += Array(("1,SENSOR" + head + "metric_\(k),\(value),\(value) u,,114,\(m - 500),500,,\n").utf8)
                }
                journal += Array(("1,COMMIT" + head + ",90,,,,,,,\n").utf8)
            }
            journal += Array("1,STOP,2026-02-02T12:30:00.000Z,\(wall + Int64(frames) * 1000 + 1000),\(mono + Int64(frames) * 1000 + 1000),,,,,,,,,,\n".utf8)
            try Data(journal).write(to: files.appendingPathComponent("rides/\(id).csv"))
            total += journal.count
            if i < rides - 6 {
                var phone = "\(RideArchive.phoneHeader)\nSTART,\(wall),\(mono),pocket\n"
                for r in 0..<2500 { phone += "GPS,\(wall + Int64(r) * 700),\(mono + Int64(r) * 700),40.\(random.next() % 99999),-111.\(random.next() % 99999),3.5,4,5,6,7\n" }
                phone += "STOP,\(wall + 1_800_000),\(mono + 1_800_000)\n"
                try Data(phone.utf8).write(to: files.appendingPathComponent("phone-rides/\(id)-phone.csv"))
                var motion = RideArchive.motionHeader + "\n"
                for r in 0..<4000 { motion += "\(mono + Int64(r) * 50),0.1\(random.next() % 99),0.2,9.8,0.01,0.02,0.03,0.1,0.2,9.7,0.1,0.2,0.3,0.9,3\n" }
                try Data(motion.utf8).write(to: files.appendingPathComponent("phone-rides/\(id)-motion.csv"))
            }
        }
        for i in 0..<20 {
            let id = String(format: "%08x-0000-4000-8000-%012x", 0x60000000 + i, i)
            let wall = Int64(1_771_000_000_000) + Int64(i) * 86_400_000
            try Data("charge-v2,\(Self.A),STOCK,\(wall),\(251_471_428_571 + Int64(i))\nend,STOPPED\n".utf8).write(to: files.appendingPathComponent("charge-recordings/\(id).csv"))
        }
        try Data("VOLTTESTDB\n\(Self.A),speed,1,10\n\(Self.A),speed,2,11\n".utf8).write(to: root.appendingPathComponent("history.db"))
        return total
    }
    struct Random { var state: UInt64; init(seed: UInt64) { state = seed }; mutating func next() -> Int { state = state &* 6364136223846793005 &+ 1442695040888963407; return Int(state >> 33) } }
    final class PeakBox: @unchecked Sendable {
        let lock = NSLock(); private var value: Int64
        init(_ v: Int64) { value = v }
        func see(_ v: Int64) { lock.lock(); value = max(value, v); lock.unlock() }
        var most: Int64 { lock.lock(); defer { lock.unlock() }; return value }
    }
    /// Every file's bytes below a folder (0 once it's gone).
    static func bytes(_ folder: URL) -> Int64 {
        var n: Int64 = 0
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let url = folder.appendingPathComponent(name)
            n += BackupTransaction.isDirectory(url) ? bytes(url) : max(0, BackupArchive.size(url))
        }
        return n
    }
    func count(_ folder: URL) -> Int {
        var n = 0
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let url = folder.appendingPathComponent(name)
            n += BackupTransaction.isDirectory(url) ? count(url) : 1
        }
        return n
    }
    func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
    func ms(_ start: UInt64) -> String { String(format: "%.0f ms", Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
    func print(_ line: String) {
        Swift.print(line)
        lines.append(line)
        if let out { try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: out) }
    }
}
