// Replays ios/Parity/backup-v1.json (tests/ParityExportBackup.java): the iPhone opens Android's backup files exactly as
// Volt's Java does (every kind, every refusal, every staged byte), derives the same record key from every shape of
// password, seals the same records, encodes settings to the same bytes, and writes a backup whose manifest and entries
// are Java's byte for byte. All data is synthetic.
import XCTest
@testable import VoltKit

/// Linux test builds have no backup encryption (BackupPlatform.swift's LinuxTestPlatform): the cases that need the key
/// skip there, and the Mac job and the coordinator's Mac check run them.
let backupCryptoSkip = "Linux test build: no backup encryption (BackupPlatform.swift); the Mac runs this"
func skipWithoutBackupCrypto() throws {
    #if !(canImport(CommonCrypto) && canImport(CryptoKit))
    throw XCTSkip(backupCryptoSkip)
    #endif
}
var hasBackupCrypto: Bool {
    #if canImport(CommonCrypto) && canImport(CryptoKit)
    return true
    #else
    return false
    #endif
}

final class BackupParityTests: XCTestCase {
    static var golden: [String: Any] = try! Parity.load("backup-v1.json")
    var json: [String: Any] { Self.golden }
    var password: String { json["password"] as! String }
    var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("volt-backup-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
    static func bytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []; var i = hex.startIndex
        while i < hex.endIndex { let j = hex.index(i, offsetBy: 2); out.append(UInt8(hex[i..<j], radix: 16)!); i = j }
        return out
    }
    static func sha(_ bytes: [UInt8]) -> String { let h = Backup.platform.sha256(); bytes.withUnsafeBytes { h.update($0) }; return hex(h.finish()) }
    static func pattern(_ length: Int) -> [UInt8] { (0..<length).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ ($0 >> 8)) } }
    func refusal(_ error: Error) -> String {
        guard let e = error as? BackupError else { return "not a BackupError: \(error)" }
        return e.javaClass + ": " + e.english
    }

    // MARK: - the password, the key and the records

    func testPasswordsDeriveJavasKeyAndRecords() throws {
        try skipWithoutBackupCrypto()
        let header = Self.bytes(json["header"] as! String)
        let cases = json["passwords"] as! [[String: Any]]
        XCTAssertEqual(cases.count, 10)
        for item in cases {
            let pw = item["password"] as! String
            let label = "password of \(pw.utf16.count) UTF-16 units"   // never the password itself in a failure
            if item["accepted"] as! Bool {
                XCTAssertNoThrow(try BackupContainer.requirePassword(pw), label)
                XCTAssertEqual(Self.hex(try BackupContainer.key(pw, header)), item["key"] as! String, label)
                for (key, value) in item where key.hasPrefix("records") {
                    let length = Int(key.dropFirst("records".count))!
                    let sink = MemorySink()
                    let writer = try RecordWriter(sink, password: pw, header: header)
                    try Self.pattern(length).withUnsafeBytes { try writer.write($0) }
                    try writer.finish()
                    XCTAssertEqual(Self.sha(sink.bytes) + " \(sink.bytes.count)", value as! String, "\(label), \(length) plain bytes")
                    // And it opens again to the same plain bytes.
                    let plain = MemorySink()
                    try BackupContainer.decrypt(ByteSource(bytes: sink.bytes), plain, password: pw)
                    XCTAssertEqual(plain.bytes, Self.pattern(length), label)
                }
            } else {
                XCTAssertThrowsError(try BackupContainer.requirePassword(pw), label) { XCTAssertEqual(self.refusal($0), item["refusal"] as! String) }
            }
        }
    }

    // MARK: - preferences

    func typed(_ prefs: BackupPrefs) -> [String: [[Any]]] {
        var out: [String: [[Any]]] = [:]
        for (name, values) in prefs.entries {
            out[name] = values.entries.map { key, value -> [Any] in
                switch value {
                case let .string(v): return [key, "string", v]
                case let .boolean(v): return [key, "boolean", v ? "true" : "false"]
                case let .int(v): return [key, "int", String(v)]
                case let .long(v): return [key, "long", String(v)]
                case let .float(v): return [key, "float", String(format: "%08x", v.bitPattern)]
                case let .stringSet(v): return [key, "stringSet", v]
                }
            }
        }
        return out
    }
    func same(_ a: Any, _ b: Any) -> Bool { canon(a) == canon(b) }
    /// One spelling for a JSON value on Apple platforms and Linux (whose JSONSerialization types numbers and booleans
    /// differently): objects by sorted key, booleans as 1/0 like NSNumber, numbers as their digits.
    func canon(_ x: Any) -> String {
        switch x {
        case let s as String: return "s:" + s
        case let d as [String: Any]: return "{" + d.keys.sorted().map { $0 + "=" + canon(d[$0]!) }.joined(separator: ",") + "}"
        case let a as [Any]: return "[" + a.map(canon).joined(separator: ",") + "]"
        case let b as Bool: return b ? "n:1" : "n:0"
        case let n as NSNumber: return "n:" + n.stringValue
        default: return "n:\(x)"
        }
    }

    func testPreferencesDecodeAndEncodeToJavasBytes() throws {
        let cases = json["preferences"] as! [[String: Any]]
        XCTAssertEqual(cases.count, 2)
        for item in cases {
            let bytes = [UInt8](Data(base64Encoded: item["bytes"] as! String)!)
            let decoded = try BackupPreferences.decode(bytes)
            XCTAssertTrue(same(typed(decoded), item["decoded"]!), "decoded settings differ")
            XCTAssertEqual(try BackupPreferences.encode(decoded), bytes, "encoded settings are not Java's bytes")
        }
    }

    func testPreferenceRefusalsMatchJava() throws {
        let cases = json["preferenceRefusals"] as! [[String: Any]]
        XCTAssertGreaterThan(cases.count, 800)
        var refused = 0
        for (n, item) in cases.enumerated() {
            let bytes = [UInt8](Data(base64Encoded: item["bytes"] as! String)!)
            let subset = item["subset"] as! Bool
            do {
                let decoded = try BackupPreferences.decode(bytes, subset: subset)
                XCTAssertNil(item["refusal"], "case \(n): accepted, Java refused")
                if let expect = item["decoded"] { XCTAssertTrue(same(typed(decoded), expect), "case \(n)") }
            } catch {
                refused += 1
                XCTAssertEqual(refusal(error), item["refusal"] as? String, "case \(n)")
            }
        }
        XCTAssertGreaterThan(refused, 700)
    }

    // MARK: - staging every kind of file

    func describe(_ p: BackupPrepared) throws -> [String: Any] {
        var data: [[String]] = []
        let root = p.data.resolvingSymlinksInPath().path + "/"
        if let walker = FileManager.default.enumerator(at: p.data, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                let bytes = [UInt8](try Data(contentsOf: url))
                data.append([String(url.resolvingSymlinksInPath().path.dropFirst(root.count)), "\(bytes.count) " + Self.sha(bytes)])
            }
        }
        data.sort { JavaText.javaLess($0[0], $1[0]) }
        func recordings(_ list: [BackupRecording]) -> [[String: Any]] {
            list.map { ["id": $0.id, "path": $0.path, "profile": $0.profile, "wall": $0.wall, "mono": $0.mono, "readable": $0.readable, "group": $0.group] }
        }
        return ["kind": p.kind, "createdAtMs": p.createdAtMs, "complete": p.complete, "appVersionCode": Int(p.appVersionCode), "fileCount": p.fileCount,
                "totalBytes": p.totalBytes, "preferenceCount": p.preferenceCount,
                "categories": p.categories.entries.map { [$0.key, $0.value] as [Any] },
                "sources": p.sources.map { [$0.id, $0.name, $0.serial] },
                "preferences": typed(p.preferences),
                "profiles": p.profiles.map { [$0.id, $0.name, $0.identity, $0.mac, $0.serial, $0.role] as [Any] },
                "rides": recordings(p.rides), "charges": recordings(p.charges), "orphans": p.orphans, "history": p.history, "data": data]
    }

    func stage(_ bytes: [UInt8], versionCode: Int32 = 36, name: String) throws -> (FixtureBackupStorage, Result<BackupPrepared, Error>) {
        let storage = FixtureBackupStorage(root: scratch.appendingPathComponent("store-" + name + "-\(versionCode)"), versionCode: versionCode)
        let file = scratch.appendingPathComponent("in-" + name)
        try Data(bytes).write(to: file)
        return (storage, Result { try BackupArchive.stage(storage, file: file, password: password) })
    }
    func leftInWork(_ storage: FixtureBackupStorage) -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: storage.work.path)) ?? []).count }

    func check(_ item: [String: Any], versionCode: Int32 = 36) throws {
        let name = item["name"] as! String
        let bytes = [UInt8](Data(base64Encoded: item["base64"] as! String)!)
        if let sniff = item["sniff"] as? Int { XCTAssertEqual(BackupArchive.sniff(Array(bytes.prefix(64))).rawValue, sniff, name) }
        let (storage, result) = try stage(bytes, versionCode: versionCode, name: name)
        switch result {
        case let .success(prepared):
            XCTAssertNil(item["refusal"], "\(name): staged, Java refused with \(item["refusal"] ?? "")")
            let mine = try describe(prepared), java = item["staged"] as! [String: Any]
            for key in java.keys.sorted() { XCTAssertTrue(same(mine[key] ?? "(missing)", java[key]!), "\(name) v\(versionCode): \(key) differs") }
            try BackupArchive.discard(storage, prepared)
            XCTAssertTrue(prepared.consumed)
        case let .failure(error):
            XCTAssertEqual(refusal(error), item["refusal"] as? String, "\(name) v\(versionCode)")
        }
        // A failed staging leaves nothing; a finished one is gone after discard.
        XCTAssertEqual(leftInWork(storage), item["leftInWork"] as! Int, name)
    }

    func testEveryJavaFileStagesAsJavaStagesIt() throws {
        let files = json["files"] as! [[String: Any]]
        XCTAssertGreaterThanOrEqual(files.count, 40)
        var skipped = 0
        for item in files {
            // Encrypted files need the key: on Linux only the ride, layout, owner and other files run.
            if !hasBackupCrypto && item["sniff"] as? Int == BackupArchive.Kind.encrypted.rawValue { skipped += 1; continue }
            try check(item, versionCode: Int32(item["versionCode"] as! Int))
        }
        if skipped > 0 { print("BackupParityTests: \(skipped) encrypted files skipped (\(backupCryptoSkip))") }
    }

    func testCraftedArchivesAreRefusedAsJavaRefusesThem() throws {
        try skipWithoutBackupCrypto()
        let cases = json["crafted"] as! [[String: Any]]
        XCTAssertGreaterThanOrEqual(cases.count, 36)
        for item in cases { try check(item) }
    }

    /// Android's file names are case-sensitive; the iPhone's are not. Two entries that differ only in case would share
    /// one file here, so the iPhone refuses them as a repeated entry (Java on Android keeps two rides, or refuses the
    /// repeated charge). See "Differences from Android".
    func testNamesDifferingOnlyInCaseAreRefused() throws {
        try skipWithoutBackupCrypto()
        for item in json["caseOnly"] as! [[String: Any]] {
            let bytes = [UInt8](Data(base64Encoded: item["base64"] as! String)!)
            let (storage, result) = try stage(bytes, name: item["name"] as! String)
            XCTAssertThrowsError(try result.get()) {
                XCTAssertEqual(self.refusal($0), "BackupException: " + TextCatalog.render("backup_engine_backup_contains_unsupported_duplicate", language: "en"))
            }
            XCTAssertEqual(leftInWork(storage), 0)
        }
    }

    // MARK: - damage anywhere

    func goldenFile(_ name: String) -> [UInt8] {
        let item = (json["files"] as! [[String: Any]]).first { $0["name"] as! String == name }!
        return [UInt8](Data(base64Encoded: item["base64"] as! String)!)
    }

    /// A file cut short at any byte is refused (EOFException, as Java's readFully), never half-accepted.
    func testCutShortAtEveryByteIsRefused() throws {
        try skipWithoutBackupCrypto()
        let file = goldenFile("complete.voltbackup")
        let header = Array(file[0..<32]), key = try BackupContainer.key(password, header)
        for cut in 0..<file.count {
            let input = ByteSource(bytes: Array(file[0..<cut]))
            XCTAssertThrowsError(try { _ = try input.readFully(32); try BackupContainer.records(input, MemorySink(), header: header, key: key) }(), "cut at \(cut)") {
                XCTAssertEqual(self.refusal($0), "EOFException: ", "cut at \(cut)")
            }
        }
        XCTAssertNoThrow(try BackupContainer.records({ let s = ByteSource(bytes: file); _ = try! s.readFully(32); return s }(), MemorySink(), header: header, key: key))
        // Through staging, at a sample of cuts: refused, and no staging folder is left.
        for cut in stride(from: 0, to: file.count, by: 701) {
            let (storage, result) = try stage(Array(file[0..<cut]), name: "cut-\(cut)")
            XCTAssertThrowsError(try result.get(), "cut at \(cut)")
            XCTAssertEqual(leftInWork(storage), 0, "cut at \(cut)")
        }
    }

    /// A flipped bit anywhere after the magic, a record moved, repeated or left out, or bytes after the end: refused.
    func testDamagedRecordsAreRefused() throws {
        try skipWithoutBackupCrypto()
        let file = goldenFile("complete.voltbackup")
        let header = Array(file[0..<32]), key = try BackupContainer.key(password, header)
        func open(_ bytes: [UInt8]) throws {
            let input = ByteSource(bytes: bytes)
            let h = try input.readFully(32)
            guard h == header else { throw BackupError("backup_engine_choose_volt_encrypted_app") }   // a changed salt or nonce: another key
            try BackupContainer.records(input, MemorySink(), header: header, key: key)
        }
        for at in 8..<file.count {
            var damaged = file; damaged[at] ^= 0x01
            XCTAssertThrowsError(try open(damaged), "flip at \(at)")
        }
        // Split the records: [length][sealed] ...
        var records: [[UInt8]] = [], at = 32
        while at < file.count {
            var length = 0
            for i in 0..<4 { length = length << 8 | Int(file[at + i]) }
            records.append(Array(file[at..<(at + 4 + length + 16)])); at += 4 + length + 16
        }
        XCTAssertGreaterThanOrEqual(records.count, 2)
        let joined = { (list: [[UInt8]]) in header + list.flatMap { $0 } }
        XCTAssertNoThrow(try open(joined(records)))
        if records.count >= 3 {
            var swapped = records; swapped.swapAt(0, 1)
            XCTAssertThrowsError(try open(joined(swapped))) { XCTAssertEqual(self.refusal($0), "IOException: The password is incorrect or the backup is damaged.") }
        }
        XCTAssertThrowsError(try open(joined([records[0]] + records))) { XCTAssertEqual(self.refusal($0), "IOException: The password is incorrect or the backup is damaged.") }
        XCTAssertThrowsError(try open(joined(Array(records.dropFirst())))) { XCTAssertEqual(self.refusal($0), "IOException: The password is incorrect or the backup is damaged.") }
        XCTAssertThrowsError(try open(joined(Array(records.dropLast())))) { XCTAssertEqual(self.refusal($0), "EOFException: ") }
        XCTAssertThrowsError(try open(joined(records) + [0])) {
            XCTAssertEqual(self.refusal($0), "BackupException: " + TextCatalog.render("backup_engine_backup_unexpected_trailing_data", language: "en"))
        }
        XCTAssertThrowsError(try open(joined(records) + records.last!)) {
            XCTAssertEqual(self.refusal($0), "BackupException: " + TextCatalog.render("backup_engine_backup_unexpected_trailing_data", language: "en"))
        }
    }

    // MARK: - the iPhone writes Java's bytes

    /// Stage Java's complete backup, write it again with the iPhone's writer at the same time and app version: the
    /// manifest and every entry (settings files, recordings, the database) are Java's bytes. Only the ZIP's compressed
    /// form and the random salt may differ, and Java reads the result (tools/ios/replay-check.sh, "the iPhone wrote them").
    func testWrittenBackupMatchesJavasEntriesByteForByte() throws {
        try skipWithoutBackupCrypto()
        // A partial backup's manifest names the phone's scooters from its live settings, which the file itself doesn't
        // carry: the live settings are the complete backup's (made from the same synthetic phone).
        let (liveStorage, liveResult) = try stage(goldenFile("complete.voltbackup"), name: "live")
        let live = try liveResult.get()
        defer { try? BackupArchive.discard(liveStorage, live) }
        for name in ["complete.voltbackup", "rides-and-settings.voltbackup", "scooters.voltbackup", "history-charges.voltbackup",
                     "dashboards-scooter-preferences.voltbackup"] {
            let java = goldenFile(name)
            let (storage, result) = try stage(java, name: name)
            let prepared = try result.get()
            let sink = MemorySink()
            try BackupArchive.write(sink, password: password, categories: prepared.categories.keys, preferences: live.preferences,
                                    sources: BackupSourceFiles(files: prepared.data.appendingPathComponent("files"),
                                                               database: prepared.data.appendingPathComponent(BackupArchive.DATABASE)),
                                    versionCode: prepared.appVersionCode, now: Date(timeIntervalSince1970: Double(prepared.createdAtMs) / 1000))
            try BackupArchive.discard(storage, prepared)
            XCTAssertEqual(try entries(sink.bytes).map(\.0), try entries(java).map(\.0), name)
            for (mine, theirs) in zip(try entries(sink.bytes), try entries(java)) { XCTAssertEqual(mine.1, theirs.1, "\(name): \(mine.0) differs") }
            // And the iPhone stages its own file to the same description.
            let (again, second) = try stage(sink.bytes, name: name + "-again")
            let restaged = try second.get()
            let a = try describe(restaged), b = try describe(try stage(java, name: name + "-java").1.get())
            for key in ["categories", "sources", "preferences", "profiles", "rides", "charges", "orphans", "history", "data", "fileCount", "totalBytes", "createdAtMs"] {
                XCTAssertTrue(same(a[key]!, b[key]!), "\(name): \(key)")
            }
            try BackupArchive.discard(again, restaged)
        }
    }
    func entries(_ file: [UInt8]) throws -> [(String, [UInt8])] {
        let plain = MemorySink()
        try BackupContainer.decrypt(ByteSource(bytes: file), plain, password: password)
        let zip = ZipReader(ByteSource(bytes: plain.bytes))
        var out: [(String, [UInt8])] = []
        while let entry = try zip.nextEntry() { out.append((entry.name, try BackupFiles.readBounded(zip, 64 << 20))) }
        return out
    }

    /// RideArchive.write's .voltrides file stages again with the same rides and files.
    func testRideFileWrittenByTheIPhoneStagesAgain() throws {
        let java = goldenFile("rides.voltrides")
        let (storage, result) = try stage(java, name: "rides")
        let prepared = try result.get()
        let sink = MemorySink()
        var names: [String: String] = [:]
        for s in prepared.sources { names[s.id] = s.name }
        XCTAssertEqual(try RideArchive.write(files: prepared.data.appendingPathComponent("files"), sink, profileNames: names), 3)
        let (_, second) = try stage(sink.bytes, name: "rides-again")
        let a = try describe(try second.get()), b = try describe(prepared)
        // RideArchive.write names the scooters in the folder's listing order (Java's listFiles too), which differs by file system.
        let sortedSources = { (p: [String: Any]) in (p["sources"] as! [[String]]).sorted { $0[0] < $1[0] } }
        XCTAssertEqual(sortedSources(a), sortedSources(b))
        for key in ["categories", "rides", "orphans", "data", "fileCount", "totalBytes"] {
            XCTAssertTrue(same(a[key]!, b[key]!), "\(key): \(canon(a[key]!)) vs \(canon(b[key]!))")
        }
        try BackupArchive.discard(storage, prepared)
    }
}
