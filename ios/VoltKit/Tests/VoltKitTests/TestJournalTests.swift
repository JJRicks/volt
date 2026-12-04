// The tries journal (TestJournal.swift) against TestJournal.java: tests/ParityExportTestJournal.java's scripts replayed
// step by step (ios/Parity/test-journal-v1.json), then the file storage on disk. Synthetic data only.
import Foundation
import XCTest
@testable import VoltKit

/// GuidedTestTest.Memory: a storage in memory that can fail its reads or writes.
private final class Memory: TestJournalStorage {
    var text: String?
    var writes = 0
    var failWrites = false, failReads = false
    func read() throws -> String? {
        if failReads { throw TestJournalError.storage("unreadable") }
        return text
    }
    func writeAtomic(_ text: String) throws {
        if failWrites { throw TestJournalError.storage("disk full") }
        self.text = text; writes += 1
    }
}

final class TestJournalTests: XCTestCase {
    /// An entry from its line's fields, each value as TestJournal.line writes it (an invalid one too).
    private func entry(_ f: [String: String]) throws -> TestJournal.Entry {
        var e = TestJournal.Entry()
        func s(_ k: String) throws -> String { try XCTUnwrap(f[k], k) }
        func i(_ k: String) throws -> Int32 { try XCTUnwrap(Int32(s(k)), k) }
        func l(_ k: String) throws -> Int64 { try XCTUnwrap(Int64(s(k)), k) }
        e.testId = try s("id"); e.profileId = try s("profile"); e.feature = try s("feature"); e.variantId = try s("variant")
        e.pidPrefix = try s("pid_prefix"); e.pidSource = try s("pid_source"); e.meterFw = try s("meter")
        e.registryVersion = try i("registry"); e.baseline = try i("baseline"); e.target = try i("target"); e.related = try i("related")
        e.phase = try s("phase"); e.effect = try s("effect"); e.restoration = try s("restoration"); e.resolution = try s("resolution")
        let outcomes = try s("outcomes"), elapsed = try s("elapsed")
        e.outcomes = outcomes.isEmpty ? [] : outcomes.components(separatedBy: ",")
        e.elapsedMs = elapsed.isEmpty ? [] : try elapsed.components(separatedBy: ",").map { try XCTUnwrap(Int64($0)) }
        e.createdWall = try l("created"); e.updatedWall = try l("updated")
        e.resolved = try s("resolved") == "1"; e.kind = try s("kind"); e.layer = try s("layer"); e.reported = try s("reported") == "1"
        return e
    }

    private func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    func testEveryScriptStepMatchesJava() throws {
        let json = try Parity.load("test-journal-v1.json")
        let scripts = try XCTUnwrap(json["scripts"] as? [[String: Any]])
        XCTAssertEqual(scripts.count, 13)
        var steps = 0
        for script in scripts {
            let name = try XCTUnwrap(script["name"] as? String)
            let m = Memory()
            var j = TestJournal(m)
            for (n, step) in try XCTUnwrap(script["steps"] as? [[String: Any]]).enumerated() {
                let op = try XCTUnwrap(step["op"] as? String), at = "\(name) step \(n) (\(op))"
                var outcome = "ok", returned = -1
                do {
                    switch op {
                    case "commit": try j.commit(entry(try XCTUnwrap(step["entry"] as? [String: String], at)))
                    case "resolve":
                        try j.resolve(step["id"] as! String, how: step["how"] as! String, note: step["note"] as? String,
                                      wallMs: Int64(step["wall"] as! Int))
                    case "markReported": try j.markReported(step["revisions"] as! [String], wallMs: Int64(step["wall"] as! Int))
                    case "clearTries": returned = try j.clearTries(step["profile"] as! String)
                    case "failWrites": m.failWrites = step["on"] as! Bool
                    case "failReads": m.failReads = step["on"] as! Bool
                    case "store": m.text = step["text"] as? String
                    case "reopen": j = TestJournal(m)
                    default: XCTFail("unknown op " + at)
                    }
                } catch TestJournalError.storage { outcome = "io"; returned = -1 } catch TestJournalError.invalid { outcome = "arg"; returned = -1 }
                let x = try XCTUnwrap(step["expect"] as? [String: Any], at)
                XCTAssertEqual(outcome, x["outcome"] as? String, at)
                XCTAssertEqual(returned, x["returned"] as? Int, at)
                if let text = x["text"] {
                    XCTAssertEqual(m.text, text as? String, at)
                } else if let sum = x["textSha256"] as? String {
                    XCTAssertEqual(hex(TestJournal.sha256(Array((m.text ?? "").utf8))), sum, at)
                } else {
                    XCTAssertEqual(x["textSame"] as? Bool, true, at)
                }
                XCTAssertEqual(m.writes, x["writes"] as? Int, at)
                XCTAssertEqual(j.healthy, x["healthy"] as? Bool, at)
                XCTAssertEqual(j.dropped, x["dropped"] as? Int, at)
                XCTAssertEqual(j.canStart, x["canStart"] as? Bool, at)
                if let lines = x["lines"] as? [String] { XCTAssertEqual(j.ids().compactMap { j.find($0) }.map(TestJournal.line), lines, at) }
                XCTAssertEqual(j.ids(), x["ids"] as? [String], at)
                XCTAssertEqual(j.unresolved().map(\.testId), x["unresolved"] as? [String], at)
                XCTAssertEqual(j.revisions("owner-1"), x["revisions"] as? [String], at)
                XCTAssertEqual(j.triedList(), x["tried"] as? [String], at)
                let questions = [("owner-1", "turn_sound"), ("owner-1", "start_speed"), ("owner-1", "traction_control"), ("owner-1", "range_algorithm"),
                                 ("other", "turn_sound")]
                let latest = try XCTUnwrap(x["latest"] as? [Any], at)
                XCTAssertEqual(questions.map { j.latestTry($0.0, $0.1)?.testId ?? "-" }, latest.map { ($0 as? String) ?? "-" }, at)
                XCTAssertEqual(questions.map { j.triedBefore($0.0, $0.1) }, x["triedBefore"] as? [Bool], at)
                steps += 1
            }
        }
        XCTAssertGreaterThan(steps, 200)
    }

    func testOutcomeTokensAsJavaParsesThem() throws {
        let json = try Parity.load("test-journal-v1.json")
        for c in try XCTUnwrap(json["outcomes"] as? [[String: Any]]) {
            let token = c["token"] as! String
            XCTAssertEqual(TestJournal.outcomeValid(token), c["valid"] as? Bool, token)
        }
    }

    func testAppendKeepsTheFirstAndLatestSteps() throws {
        let json = try Parity.load("test-journal-v1.json")
        var e = TestJournal.Entry()
        for (i, c) in try XCTUnwrap(json["append"] as? [[String: Any]]).enumerated() {
            TestJournal.append(&e, i % 2 == 0 ? "setting_confirmed" : "rejected_\(i)", Int64(100 * i))
            XCTAssertEqual(e.outcomes.joined(separator: ","), c["outcomes"] as? String, "step \(i)")
            XCTAssertEqual(e.elapsedMs.map(String.init).joined(separator: ","), c["elapsed"] as? String, "step \(i)")
        }
    }

    // MARK: The file (TestJournalTest.fileStorage)

    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("volt-journal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func sample(_ id: String) -> TestJournal.Entry {
        var e = TestJournal.Entry()
        e.testId = id; e.profileId = "owner-1"; e.feature = "display_units"; e.variantId = "display_units.ut5"; e.pidPrefix = "2538"
        e.pidSource = "serial"; e.meterFw = "2.0.3.1"; e.registryVersion = 19; e.baseline = 1; e.target = 0; e.phase = "OUTSTANDING"
        e.effect = "observed"; e.createdWall = 1_700_000_000_000; e.updatedWall = e.createdWall
        return e
    }

    func testTheFileIsWrittenWholeAndReadBack() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("compat-tests")
        let storage = TestJournal.file(file)
        XCTAssertNil(try storage.read(), "a missing file reads as nothing")
        let j = TestJournal(storage)
        try j.commit(sample("0000000000000001"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + ".tmp"), "renamed into place, no temporary left")
        XCTAssertNotNil(TestJournal(TestJournal.file(file)).find("0000000000000001"), "read back from disk")
        try j.commit(sample("0000000000000002"))
        XCTAssertEqual(TestJournal(TestJournal.file(file)).all("owner-1").count, 2, "replaced whole")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), TestJournal.serialize(j.ids().compactMap { j.find($0) }))
        #if canImport(Darwin)
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true, "kept out of device backups")
        #endif
    }

    func testAFileOverTheLimitIsUnreadable() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("compat-tests")
        let line = TestJournal.header + "\n"
        try Data((line + String(repeating: "\n", count: TestJournal.maxFileBytes - line.utf8.count)).utf8).write(to: file)
        XCTAssertTrue(TestJournal(TestJournal.file(file)).healthy, "exactly 256 KiB is read")
        try Data((line + String(repeating: "\n", count: TestJournal.maxFileBytes - line.utf8.count + 1)).utf8).write(to: file)
        let j = TestJournal(TestJournal.file(file))
        XCTAssertFalse(j.healthy, "past 256 KiB: unavailable")
        XCTAssertThrowsError(try j.commit(sample("0000000000000001")), "and never overwritten")
        XCTAssertEqual(try Data(contentsOf: file).count, TestJournal.maxFileBytes + 1)
    }
}
