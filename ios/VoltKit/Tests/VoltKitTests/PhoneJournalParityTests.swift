// Replays ios/Parity/phone-journal-v1.json (tests/ParityExportPhoneJournal.java): PhoneRideJournal writes Android's
// PhoneRideStore files byte for byte (rows, a ride, a lost fix and a gap, a wall clock jump, one fix, an empty ride, a
// restart after a crash with torn tails, a storage failure's boundary, delete).
import Foundation
import XCTest
@testable import VoltKit

final class PhoneJournalParityTests: XCTestCase {
    private func value(_ any: Any) -> PhoneValue? {
        guard let v = any as? [String: Any] else { return nil }
        if let bits = v["d"] as? String { return .double(Double(bitPattern: UInt64(bits, radix: 16)!)) }
        if let n = v["l"] as? Int { return .long(Int64(n)) }
        if let n = v["i"] as? Int { return .int(n) }
        if let s = v["s"] as? String { return .string(s) }
        return nil
    }

    private func values(_ any: Any?) -> [PhoneValue?] { (any as? [Any] ?? []).map(value) }

    func testRowsMatchJava() throws {
        let json = try Parity.load("phone-journal-v1.json")
        let rows = json["rows"] as! [[String: Any]]
        XCTAssertGreaterThanOrEqual(rows.count, 12)
        for r in rows {
            let text = PhoneRideJournal.row(r["event"] as! String, Int64(r["wall"] as! Int), Int64(r["mono"] as! Int), values(r["values"]))
            XCTAssertEqual(text, r["expect"] as! String)
        }
    }

    func testScriptsWriteJavasFilesByteForByte() throws {
        let json = try Parity.load("phone-journal-v1.json")
        let scripts = json["scripts"] as! [[String: Any]]
        XCTAssertGreaterThanOrEqual(scripts.count, 8)
        for s in scripts {
            let name = s["name"] as! String, id = s["id"] as! String
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("phone-parity-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let journal = try PhoneRideJournal(directory: folder)
            for op in s["ops"] as! [[String: Any]] {
                switch op["op"] as! String {
                case "start": try journal.start(id, wallMs: Int64(op["wall"] as! Int), monoMs: Int64(op["mono"] as! Int))
                case "stop": try journal.stop(id, wallMs: Int64(op["wall"] as! Int), monoMs: Int64(op["mono"] as! Int))
                case "delete": try journal.delete(id)
                case "torn":
                    try appendRaw(try journal.rawURL(id), op["phone"] as! String)
                    try appendRaw(try journal.motionURL(id), op["motion"] as! String)
                case "batch":
                    var text = ""
                    if op["blankGap"] as! Bool {
                        text = "\n" + PhoneRideJournal.row("GAP", Int64(op["gapWall"] as! Int), Int64(op["gapMono"] as! Int))
                    }
                    for r in op["rows"] as! [[String: Any]] {
                        text += PhoneRideJournal.row(r["event"] as! String, Int64(r["wall"] as! Int), Int64(r["mono"] as! Int), values(r["values"]))
                    }
                    let motion = (op["motion"] as! [Any]).map { PhoneRideJournal.motionLine(values($0)) }.joined()
                    try journal.appendBatch(id, journal: text, motion: motion)
                default: XCTFail("op \(op)")
                }
            }
            XCTAssertEqual(try read(try journal.rawURL(id)), s["phone"] as? String, name)
            XCTAssertEqual(try read(try journal.motionURL(id)), s["motionFile"] as? String, name)
        }
    }

    func testAnInvalidIdIsRefusedAsAndroidRefusesIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("phone-parity-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = try PhoneRideJournal(directory: folder)
        for bad in ["", "../x", "a b", String(repeating: "a", count: 81), "é"] {
            XCTAssertThrowsError(try journal.rawURL(bad)) { XCTAssertEqual(($0 as? PhoneRideJournal.StoreError)?.message, "Invalid ride ID") }
        }
        XCTAssertNoThrow(try journal.rawURL(String(repeating: "a", count: 80)))
    }

    private func read(_ url: URL) throws -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    private func appendRaw(_ url: URL, _ text: String) throws {
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }
        try h.seekToEnd()
        try h.write(contentsOf: Data(text.utf8))
    }
}
