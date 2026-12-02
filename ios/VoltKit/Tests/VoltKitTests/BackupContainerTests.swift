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
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }
}
