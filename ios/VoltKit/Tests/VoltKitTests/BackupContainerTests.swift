// The backup container's own checks beyond the golden cases: the digest tools' path rules, streaming memory on a large
// backup (VOLT_BIG_BACKUP=1, about a minute), and keys and passwords kept out of error text.
import XCTest
@testable import VoltKit

final class BackupContainerTests: XCTestCase {
    var scratch: URL!
    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("volt-backup-container-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    /// volt-digest (and RealDataDigest.java, checked in tools/ios/replay-check.sh) never creates its output over an
    /// existing file or inside the input folder, and checks before creating anything.
    func testDigestPathsAreCheckedFirst() throws {
        let input = scratch.appendingPathComponent("in"), outside = scratch.appendingPathComponent("out.jsonl")
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        let existing = input.appendingPathComponent("rides.voltrides")
        try Data("keep".utf8).write(to: existing)
        let work = { (out: URL) in URL(fileURLWithPath: out.path + ".swift-work") }
        XCTAssertNil(DigestPaths.problem(folder: input, output: outside, work: work(outside)))
        XCTAssertNotNil(DigestPaths.problem(folder: input, output: existing, work: work(existing)), "an input file as the output")
        let inside = input.appendingPathComponent("new.jsonl")
        XCTAssertNotNil(DigestPaths.problem(folder: input, output: inside, work: work(inside)), "an output inside the input folder")
        XCTAssertNotNil(DigestPaths.problem(folder: input, output: input.appendingPathComponent("sub/../x.jsonl"), work: work(outside)))
        try Data().write(to: outside)
        XCTAssertNotNil(DigestPaths.problem(folder: input, output: outside, work: work(outside)), "an existing output")
        XCTAssertEqual(try Data(contentsOf: existing), Data("keep".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: inside.path))
    }

    /// No refusal carries the password or any byte of the file.
    func testRefusalsNeverCarryThePasswordOrContents() throws {
        try skipWithoutBackupCrypto()
        let password = "secret-password-\u{1F6F4}-1234"
        let sink = MemorySink()
        let writer = try RecordWriter(sink, password: password)
        try Array("SERIAL-XYZ 0a1b2c3d4e5f".utf8).withUnsafeBytes { try writer.write($0) }
        try writer.finish()
        var damaged = sink.bytes; damaged[40] ^= 1
        for (bytes, pw) in [(sink.bytes, "another password"), (damaged, password), (Array(sink.bytes.dropLast(5)), password)] {
            XCTAssertThrowsError(try BackupContainer.decrypt(ByteSource(bytes: bytes), MemorySink(), password: pw)) { error in
                let text = "\(error) \((error as? BackupError)?.message ?? "")"
                XCTAssertFalse(text.contains("secret") || text.contains("SERIAL") || text.contains("0a1b2c"), "a refusal leaked text")
            }
        }
    }

    /// A 200 MB backup (four 50 MB recordings) stages with memory bounded by the 64 KiB blocks, not the file's size.
    func testLargeBackupStagesInBoundedMemory() throws {
        try skipWithoutBackupCrypto()
        try XCTSkipUnless(ProcessInfo.processInfo.environment["VOLT_BIG_BACKUP"] == "1", "set VOLT_BIG_BACKUP=1 (about a minute)")
        let files = scratch.appendingPathComponent("files/rides")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        var generator = SystemRandomNumberGenerator()
        for n in 1...4 {
            let url = files.appendingPathComponent(String(format: "%08x-0000-4000-8000-000000000000.csv", n))
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            for _ in 0..<(50 * 16) { try handle.write(contentsOf: Data((0..<65536).map { _ in UInt8.random(in: 0...255, using: &generator) })) }
            try handle.close()
        }
        let backup = scratch.appendingPathComponent("big.voltbackup")
        let out = OutputStream(url: backup, append: false)!
        try BackupArchive.write(to: out, password: "a long backup password", categories: ["rides"], preferences: BackupPrefs(),
                                sources: BackupSourceFiles(files: scratch.appendingPathComponent("files"), database: nil), versionCode: 36)
        out.close()
        try FileManager.default.removeItem(at: files)
        let size = (try FileManager.default.attributesOfItem(atPath: backup.path)[.size] as! NSNumber).int64Value
        XCTAssertGreaterThan(size, 200_000_000)
        let before = Self.footprint()
        var peak = before
        let sampling = DispatchQueue(label: "footprint")
        var running = true
        let lock = NSLock()
        sampling.async { while lock.withLock({ running }) { let now = Self.footprint(); lock.withLock { peak = max(peak, now) }; usleep(2000) } }
        let storage = FixtureBackupStorage(root: scratch.appendingPathComponent("store"))
        let started = Date()
        let prepared = try BackupArchive.stage(storage, file: backup, password: "a long backup password")
        let seconds = Date().timeIntervalSince(started)
        lock.withLock { running = false }
        sampling.sync {}
        XCTAssertEqual(prepared.rides.count, 4)
        XCTAssertEqual(prepared.totalBytes, 4 * 50 * 1024 * 1024)
        try BackupArchive.discard(storage, prepared)
        let grew = lock.withLock { peak } - before
        print(String(format: "backup-memory: staged a %.1f MB backup in %.1f s; footprint grew %.1f MB at its peak", Double(size) / 1_048_576, seconds, Double(grew) / 1_048_576))
        XCTAssertLessThan(grew, 64 * 1024 * 1024)
    }

    static func footprint() -> Int64 {
        #if !canImport(Darwin)
        return 0
        #else
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
        #endif
    }

    // MARK: - review fixes (F01, F02, F03, F05)

    /// F02: a recordings folder that exists but can't be listed refuses the backup (Java's collect); an absent one is empty.
    func testUnlistableRecordingsFolderIsRefused() throws {
        let files = scratch.appendingPathComponent("files")
        let rides = files.appendingPathComponent("rides")
        try FileManager.default.createDirectory(at: rides, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: rides.appendingPathComponent("0000000a-0000-4000-8000-000000000001.csv"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: rides.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rides.path) }
        try XCTSkipIf((try? FileManager.default.contentsOfDirectory(atPath: rides.path)) != nil, "this user can list a mode-000 folder (root)")
        for categories in [["rides"], ["rides", "charges"]] {
            XCTAssertThrowsError(try BackupArchive.write(MemorySink(), password: "a long backup password", categories: categories, preferences: BackupPrefs(),
                                                         sources: BackupSourceFiles(files: files, database: nil), versionCode: 36)) {
                XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_recording_folder_could_not_read")
            }
        }
        XCTAssertThrowsError(try RideArchive.write(files: files, MemorySink(), profileNames: [:])) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_ride_storage_cannot_read")
        }
        // An absent folder is an empty one: charges alone get past collecting (and on to the key).
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rides.path)
        try FileManager.default.removeItem(at: rides)
        XCTAssertThrowsError(try RideArchive.write(files: files, MemorySink(), profileNames: [:])) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_there_no_saved_rides")
        }
        if hasBackupCrypto {
            XCTAssertNoThrow(try BackupArchive.write(MemorySink(), password: "a long backup password", categories: ["charges"], preferences: BackupPrefs(),
                                                     sources: BackupSourceFiles(files: files, database: nil), versionCode: 36))
        }
    }

    /// F05: a sink that fails on its first write leaves the ZIP writer safe to release (no deflateEnd on an unset stream).
    func testZipWriterSurvivesAFailingFirstWrite() throws {
        final class Failing: ByteSink { func write(_ bytes: UnsafeRawBufferPointer) throws { throw BackupError("backup_engine_there_not_enough_available") } }
        for _ in 0..<3 {
            var zip: ZipWriter? = ZipWriter(Failing())
            XCTAssertThrowsError(try zip!.putNextEntry("manifest.bin"))
            XCTAssertThrowsError(try zip!.putNextEntry("again.bin"))
            zip = nil
        }
        let sink = MemorySink()
        let zip = ZipWriter(sink)
        try zip.putNextEntry("a.txt"); try zip.write(Array("hello".utf8)); try zip.finish()
        let reader = ZipReader(ByteSource(bytes: sink.bytes))
        XCTAssertEqual(try reader.nextEntry()?.name, "a.txt")
        XCTAssertEqual(try BackupFiles.readBounded(reader, 100), Array("hello".utf8))
    }

    /// A compressed charge journal inflating past ChargeSessionStore.MAX_FILE_BYTES + 1024 is "too large" for Java's open:
    /// plainLength gives up (-1) and the file travels as it is; one at the bound is measured.
    func testCompressedChargeLengthIsBoundedAsJava() throws {
        let bound = Int(ChargeSessionStore.MAX_FILE_BYTES) + 1024
        for (size, expect) in [(bound, Int64(bound)), (bound + 1, Int64(-1)), (bound + 70000, Int64(-1))] {
            let plain = Data(repeating: 0x61, count: size)
            let gz = try XCTUnwrap(ChargeGzip.write(plain, comment: ""))
            let url = scratch.appendingPathComponent("charge-\(size).csv")
            try gz.write(to: url)
            XCTAssertEqual(BackupArchive.plainLength(url), expect, "\(size) plain bytes")
            if expect < 0 {
                XCTAssertThrowsError(try BackupFiles.copy(try GzipSource(file: url), MemorySink(), limit: .max)) {
                    XCTAssertEqual("\($0)", "ZipException: Charge journal too large")
                }
            }
        }
    }

    /// F01: a failed rewrite (volt-digest rewrite) removes its work folder and leaves no output.
    func testFailedRewriteRemovesItsWorkFolder() throws {
        let input = scratch.appendingPathComponent("notes.txt"), output = scratch.appendingPathComponent("out.voltbackup")
        let work = scratch.appendingPathComponent("out.voltbackup.swift-work")
        try Data("not a backup\n".utf8).write(to: input)
        XCTAssertThrowsError(try BackupRewrite.rewrite(input, to: output, work: work, password: "a long backup password")) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_choose_volt_backup_file")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    /// F03: 300 compressed charge journals are measured and inflated as they're written, never held whole in memory;
    /// they travel plain, and a corrupt one travels as it is.
    func testCompressedChargesStreamIntoTheBackup() throws {
        try skipWithoutBackupCrypto()
        let folder = scratch.appendingPathComponent("files/charge-recordings")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var plainTotal: Int64 = 0
        for n in 1...300 {
            var text = "charge-v2,p-synthetic,STOCK,1760000000000,1000\n"
            for i in 0..<6000 { text += "s,\(1760000000000 + i * 1000),\(1000 + i * 1000),\(40 + i % 50),\(i % 7),12.5,\(n)\n" }
            text += "end,STOPPED\n"
            let plain = Data(text.utf8)
            plainTotal += Int64(plain.count)
            let gz = try XCTUnwrap(ChargeGzip.write(plain, comment: ""))
            try gz.write(to: folder.appendingPathComponent(String(format: "%08x-0000-4000-8000-000000000000.csv", n)))
        }
        let corrupt = folder.appendingPathComponent("00000fff-0000-4000-8000-000000000000.csv")
        try Data([0x1f, 0x8b, 8, 0, 1, 2, 3]).write(to: corrupt)
        let backup = scratch.appendingPathComponent("charges.voltbackup")
        let before = Self.footprint()
        var peak = before
        let lock = NSLock(); var running = true
        let sampling = DispatchQueue(label: "footprint")
        sampling.async { while lock.withLock({ running }) { let now = Self.footprint(); lock.withLock { peak = max(peak, now) }; usleep(2000) } }
        let out = OutputStream(url: backup, append: false)!
        try BackupArchive.write(to: out, password: "a long backup password", categories: ["charges"], preferences: BackupPrefs(),
                                sources: BackupSourceFiles(files: scratch.appendingPathComponent("files"), database: nil), versionCode: 36)
        out.close()
        lock.withLock { running = false }
        sampling.sync {}
        let grew = lock.withLock { peak } - before
        print(String(format: "backup-memory: wrote 300 compressed charges (%.1f MB plain) with the footprint growing %.1f MB at its peak",
                     Double(plainTotal) / 1_048_576, Double(grew) / 1_048_576))
        let storage = FixtureBackupStorage(root: scratch.appendingPathComponent("store"))
        let prepared = try BackupArchive.stage(storage, file: backup, password: "a long backup password")
        XCTAssertEqual(prepared.charges.count, 301)
        // Each staged journal is the plain text (the synthetic lines aren't a real charge, so they read as unreadable).
        let first = prepared.data.appendingPathComponent("files/charge-recordings/00000001-0000-4000-8000-000000000000.csv")
        XCTAssertTrue(try String(contentsOf: first, encoding: .utf8).hasPrefix("charge-v2,p-synthetic"))
        XCTAssertEqual(prepared.totalBytes, plainTotal + 7)
        try BackupArchive.discard(storage, prepared)
        if before > 0 { XCTAssertLessThan(grew, 32 * 1024 * 1024) }
    }
}
