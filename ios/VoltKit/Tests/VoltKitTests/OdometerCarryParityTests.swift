// Replays the odometer carry-over's golden cases (ios/Parity/odometer-carry-v1.json, written from Volt's Java by
// tests/ParityExportOdometerCarry.java): OdometerCarry fed reading by reading over hand-written timelines and seeded
// random walks, with the record and the shown numbers after each; sameCounter; worthSaving; the stored text. Doubles
// travel as their bits and must match exactly (NaN as NaN).

import Foundation
import XCTest
@testable import VoltKit

final class OdometerCarryParityTests: XCTestCase {
    private func json() throws -> [String: Any] { try Parity.load("odometer-carry-v1.json") }

    private func same(_ a: Double, _ b: Double?, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let b else { return XCTFail("\(what): missing", file: file, line: line) }
        if a.isNaN && b.isNaN { return }
        XCTAssertEqual(a.bitPattern, b.bitPattern, "\(what): \(a) vs \(b)", file: file, line: line)
    }

    private func int64(_ v: Any?) -> Int64 { (v as! NSNumber).int64Value }

    private func checkRecord(_ c: OdometerCarry, _ s: [String: Any], _ at: String) {
        same(c.lastRawKm, Parity.double(s["lastRawKm"]), "\(at) lastRawKm")
        XCTAssertEqual(c.bits, s["recordBits"] as? Int, "\(at) bits")
        XCTAssertEqual(c.lastWall, int64(s["lastWall"]), "\(at) lastWall")
        same(c.wrappedKm, Parity.double(s["wrappedKm"]), "\(at) wrappedKm")
        same(c.carriedKm, Parity.double(s["carriedKm"]), "\(at) carriedKm")
        same(c.offsetKm, Parity.double(s["offsetKm"]), "\(at) offsetKm")
        same(c.totalKm, Parity.double(s["totalKm"]), "\(at) totalKm")
        XCTAssertEqual(c.dropPending, s["dropPending"] as? Bool, "\(at) dropPending")
        same(c.leftOutKm, Parity.double(s["leftOutKm"]), "\(at) leftOutKm")
        XCTAssertEqual(c.unacknowledged, s["unacknowledged"] as? Bool, "\(at) unacknowledged")
        let carries = s["carries"] as! [[Any]]
        XCTAssertEqual(c.carries.count, carries.count, "\(at) carries")
        for (x, e) in zip(c.carries, carries) {
            XCTAssertEqual(x.wall, int64(e[0]), at)
            same(x.fromKm, Parity.double(e[1]), "\(at) fromKm")
            same(x.toKm, Parity.double(e[2]), "\(at) toKm")
            XCTAssertEqual(x.seen, e[3] as? Bool, at)
        }
    }

    func testEveryTimelineStepByStep() throws {
        let timelines = try XCTUnwrap(try json()["timelines"] as? [[String: Any]])
        XCTAssertGreaterThan(timelines.count, 50)
        var steps = 0
        for t in timelines {
            let name = t["name"] as! String
            let c = OdometerCarry()
            for (i, s) in (t["steps"] as! [[String: Any]]).enumerated() {
                let at = "\(name) #\(i)"
                if let action = s["action"] as? String {
                    let result = action == "undo" ? c.undo() : c.acknowledge()
                    XCTAssertEqual(result, s["result"] as? Bool, at)
                } else {
                    let raw = Parity.double(s["raw"])!, bits = s["bits"] as! Int, extended = s["extended"] as! Bool
                    let frame = int64(s["frame"]), wall = int64(s["wall"])
                    XCTAssertEqual(c.leavesOut(raw, bits: bits, extended: extended), s["leavesOutBefore"] as? Bool, "\(at) leavesOut")
                    let step = c.observe(raw, bits: bits, extended: extended, frame: frame, wall: wall)
                    XCTAssertEqual(step.rawValue, s["step"] as? String, "\(at) step")
                    same(c.displayKm(raw), Parity.double(s["display"]), "\(at) display")
                    same(c.displayKm(raw, bits: bits, extended: extended), Parity.double(s["displayField"]), "\(at) displayField")
                    same(c.shownKm(raw, capturedWallMs: wall, live: true, bits: bits, extended: extended), Parity.double(s["shownLive"]), "\(at) shownLive")
                    same(c.shownKm(raw, capturedWallMs: wall - 5000, live: false), Parity.double(s["shownCachedOlder"]), "\(at) shownCachedOlder")
                    XCTAssertEqual(c.shownWallMs(raw, capturedWallMs: wall - 5000, live: false), int64(s["shownWallCachedOlder"]), "\(at) shownWall")
                }
                checkRecord(c, s, at)
                steps += 1
            }
        }
        XCTAssertGreaterThan(steps, 1000)
    }

    func testSameCounter() throws {
        for c in try XCTUnwrap(try json()["sameCounter"] as? [[Any]]) {
            let t = Parity.double(c[0])!, raw = Parity.double(c[1])!, total = Parity.double(c[2])!
            XCTAssertEqual(OdometerCarry.sameCounter(t, wholeRawKm: raw, wholeTotalKm: total), c[3] as? Bool, "\(t) \(raw) \(total)")
        }
    }

    func testWorthSavingAndTheStoredText() throws {
        let j = try json()
        for w in try XCTUnwrap(j["worthSaving"] as? [[String: Any]]) {
            let record = OdometerCarry.decode(w["record"] as? String)
            let saved = (w["saved"] as? String).flatMap { OdometerCarry.read($0) }
            XCTAssertEqual(record.worthSaving(saved), w["worthSaving"] as? Bool, w["name"] as! String)
        }
        for s in try XCTUnwrap(j["stored"] as? [[String: Any]]) {
            let text = s["text"] as? String
            let c = OdometerCarry.read(text)
            XCTAssertEqual(c != nil, s["readable"] as? Bool, text ?? "nil")
            if let c {
                checkRecord(c, s, text ?? "")
                XCTAssertEqual(OdometerCarry.encode(c), s["encoded"] as? String)
            }
        }
    }
}
