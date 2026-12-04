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

    /// RideChartData.build's phone series (GPS speed, elevation, GPS acceleration) for the scripts' tracks against a
    /// scooter ride on the same boot, none, and one on another boot; preview and full detail; km and miles.
    func testThePhoneChartSeriesMatchJava() throws {
        let json = try Parity.load("phone-journal-v1.json")
        var cases = 0
        for script in json["scripts"] as! [[String: Any]] {
            guard let charts = script["charts"] as? [[String: Any]], let text = script["phone"] as? String else { continue }
            let id = script["id"] as! String
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("phone-chart-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let raw = folder.appendingPathComponent(id + "-phone.csv")
            try Data(text.utf8).write(to: raw)
            let track = try PhoneTrack.load(id: id, raw: raw)
            for c in charts {
                let scooter = (c["scooter"] as! [[Any]]).map { r in
                    RideStore.Point(wallMs: Int64(r[0] as! Int), monotonicMs: Int64(r[1] as! Int), elapsedMs: Int64(r[2] as! Int), segment: r[3] as! Int,
                                    speedCoverageMs: 0, voltageV: nil, powerW: nil, speedKmh: nil, batteryPercent: nil, odometerKm: nil, chargingState: nil)
                }
                let built = RideChartData.build(scooter, phone: track, miles: c["miles"] as! Bool, fullDetail: c["full"] as! Bool)
                let name = "\(script["name"]!) \(c["variant"]!) full=\(c["full"]!) miles=\(c["miles"]!)"
                for (k, expect) in zip([2, 5, 6], c["series"] as! [[String: Any]]) {
                    let line = built[k]
                    XCTAssertEqual(line.key, expect["key"] as? String, name)
                    XCTAssertEqual(line.unit, expect["unit"] as? String, name)
                    let values = expect["values"] as! [[Any]]
                    XCTAssertEqual(line.values.count, values.count, "\(name) \(line.key)")
                    for (v, e) in zip(line.values, values) {
                        XCTAssertEqual(v.time, Int64(e[0] as! Int), "\(name) \(line.key)")
                        XCTAssertEqual(v.value.map { String($0.bitPattern, radix: 16) }, (e[1] as? String).map { String(UInt64($0, radix: 16)!, radix: 16) },
                                       "\(name) \(line.key) at \(v.time)")
                        XCTAssertEqual(v.segment, e[2] as! Int, "\(name) \(line.key)")
                    }
                }
                // forRide's own two lines: GPS accuracy and the distance (the GPS track's: this ride has no odometer).
                let lines = RideChartData.forRide(scooter, phone: track, miles: c["miles"] as! Bool, fullDetail: c["full"] as! Bool)
                func bits(_ x: Double?) -> String? { x.map { String($0.bitPattern, radix: 16) } }
                func javaBits(_ any: Any?) -> String? { (any as? String).map { String(UInt64($0, radix: 16)!, radix: 16) } }
                for (k, expect) in zip([8, 9], c["forRide"] as! [[String: Any]]) {
                    let line = lines[k]
                    XCTAssertEqual(line.key, expect["key"] as? String, name)
                    XCTAssertEqual(line.label, expect["label"] as? String, name)
                    XCTAssertEqual(line.unit, expect["unit"] as? String, name)
                    XCTAssertEqual(line.index, expect["index"] as? Int, name)
                    XCTAssertEqual(bits(line.min), javaBits(expect["min"]), "\(name) \(line.key) min")
                    XCTAssertEqual(bits(line.max), javaBits(expect["max"]), "\(name) \(line.key) max")
                    let values = expect["values"] as! [[Any]]
                    XCTAssertEqual(line.values.count, values.count, "\(name) \(line.key)")
                    for (v, e) in zip(line.values, values) {
                        XCTAssertEqual(v.time, Int64(e[0] as! Int), "\(name) \(line.key)")
                        XCTAssertEqual(bits(v.value), javaBits(e[1]), "\(name) \(line.key) at \(v.time)")
                        XCTAssertEqual(v.segment, e[2] as! Int, "\(name) \(line.key)")
                    }
                }
                cases += 1
            }
        }
        XCTAssertEqual(cases, 36, "three tracks, three scooter rides, preview and full, km and miles")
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
