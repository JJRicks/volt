// Replays the "evidence" scripts of ios/Parity/charging-views-v1.json (tests/ParityExportChargingViews.java) through
// ChargeEvidence on scripted clocks, flushed after every step as the Java is: each scooter's file (its length and CRC
// after every step, and every byte where the script dumps it), and whether its book is loaded and healthy. The scripts
// cover the timeline and its flapping bound, intentions with their moments and plan changes, tests and operations, a
// restart (a last reading saved, a test still running), changes Volt did not make (its own writes, a lost confirmation,
// a refused write, a simulated session), two scooters with open, prune and forget, damaged files, version 1 and 2 files,
// and the dense windows. Damaged files are Java's own bytes, written where the script damages one.
import Foundation
import XCTest
@testable import VoltKit

final class ChargeEvidenceParityTests: XCTestCase {
    static let A = "0b0c5e9e-2d1f-4c3a-9a51-7f5b2e8d1c00", B = "9f8e7d6c-5b4a-4321-8fed-cba987654321"
    static func scope(_ s: String) -> String { s == "A" ? A : s == "B" ? B : s }
    static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
    static func bytes(_ hex: String) -> Data {
        var out = Data(); var i = hex.startIndex
        while i < hex.endIndex { let j = hex.index(i, offsetBy: 2); out.append(UInt8(hex[i..<j], radix: 16)!); i = j }
        return out
    }

    final class Rig {
        var wall: Int64 = 1_792_026_000_000, elapsed: Int64 = 1_000_000
        var log: [ChargeEvidence.LogRecord] = []
        var records: [String: String] = [:]
        let dir: URL
        var evidence: ChargeEvidence!
        init() throws {
            dir = FileManager.default.temporaryDirectory.appendingPathComponent("charge-evidence-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            open()
        }
        func open() {
            evidence = ChargeEvidence(dir: dir, commands: { [unowned self] in self.log }, wall: { [unowned self] in self.wall },
                                      elapsed: { [unowned self] in self.elapsed })
        }
        func state(_ scope: String) -> String {
            let file = dir.appendingPathComponent(scope)
            let snap = evidence.snapshot(scope)
            var fileState = "-"
            if let data = try? Data(contentsOf: file) { fileState = "\(data.count):" + ChargeEvidenceParityTests.hex(data.suffix(8)) }
            return fileState + " " + (snap.loaded ? "1" : "0") + (snap.book.healthy ? "1" : "0")
        }
        func offer(_ p: [String]) {
            func v(_ t: String) -> Int64 { t == "-" ? ChargeEvidence.NONE : Int64(t)! }
            var s = [Int64](repeating: ChargeEvidence.NONE, count: ChargeEvidence.S_COLUMNS)
            s[ChargeEvidence.S_WALL] = wall; s[ChargeEvidence.S_ELAPSED] = elapsed; s[ChargeEvidence.S_GENERATION] = Int64(p[2])!
            let charging: Int64? = p[3] == "-" ? nil : Int64(p[3])!
            if let charging { s[ChargeEvidence.S_CHARGING] = charging }
            s[ChargeEvidence.S_SOC] = Int64(p[8])!; s[ChargeEvidence.S_MV] = 50_400; s[ChargeEvidence.S_MA] = charging == 1 ? 3_000 : 0
            s[ChargeEvidence.S_W] = 151; s[ChargeEvidence.S_TEMP] = 24; s[ChargeEvidence.S_ENABLED] = v(p[4]); s[ChargeEvidence.S_WIRE] = v(p[5])
            s[ChargeEvidence.S_LOCK] = v(p[6]); s[ChargeEvidence.S_LIMIT] = v(p[7]); s[ChargeEvidence.S_VISIBLE] = 0
            evidence.offer(ChargeEvidenceParityTests.scope(p[1]), s, pending: p.count > 9 ? p[9] : nil, pendingValue: p.count > 10 ? Int64(p[10])! : nil)
        }
    }

    func testScripts() throws {
        let list = try XCTUnwrap(try Parity.load("charging-views-v1.json")["evidence"] as? [[String: Any]])
        XCTAssertEqual(list.count, 9)
        var dumps = 0
        for c in list {
            let ops = c["in"] as! [String], expected = c["out"] as! [String]
            let r = try Rig()
            defer { try? FileManager.default.removeItem(at: r.dir) }
            for (index, op) in ops.enumerated() {
                let p = op.split(separator: " ").map(String.init)
                var result = ""
                switch p[0] {
                case "adv": r.wall += Int64(p[1])!; r.elapsed += Int64(p[1])!
                case "offer": r.offer(p)
                case "flap":
                    for i in 0..<Int(p[2])! { r.wall += 1000; r.elapsed += 1000; r.offer(["offer", p[1], "1", i % 2 == 0 ? "1" : "0", "1", "-", "1", "90", "60"]) }
                case "dense":
                    for i in 0..<Int(p[2])! {
                        r.wall += Int64(p[3])!; r.elapsed += Int64(p[3])!
                        r.offer(["offer", p[1], "1", "1", "1", "-", "1", "90", String(60 + i % 7)])
                    }
                case "unlinked": r.evidence.unlinked(Self.scope(p[1]))
                case "saved": r.evidence.saved(Self.scope(p[1]), ChargeScheduleController.diagnostics(p[2], generation: Int(p[3])!))
                case "record": r.records[Self.scope(p[1])] = p[2]
                case "open": r.evidence.open(p[1].split(separator: ",").map { Self.scope(String($0)) }, records: { r.records[$0] })
                case "operation":
                    r.evidence.operation(Self.scope(p[1]), ChargeScheduleController.Op(rawValue: p[2])!, ChargeScheduleController.Result(rawValue: p[3])!,
                                         p[4] == "-" ? nil : ChargeScheduleController.Interruption(rawValue: p[4])!, Int64(p[5])!, Int64(p[6])!,
                                         p[7] == "-" ? nil : ChargeScheduleTest.Outcome(rawValue: p[7])!)
                case "log":
                    if p[1] == "session" { r.log.append(.session(wallMs: r.wall, simulated: p[2] == "1")) } else {
                        r.log.append(.command(ChargeEvidence.Command(wallMs: r.wall + Int64(p[2])!, read: p[3] == "READ", key: p[4],
                                                                      value: p[5] == "-" ? nil : Int64(p[5])!, time: p[6] == "-" ? nil : Int64(p[6])!,
                                                                      outcome: ChargeEvidence.CommandOutcome(rawValue: p[7])!)))
                    }
                case "prefetch": r.evidence.prefetch(Self.scope(p[1]))
                case "forget": r.evidence.forget(Self.scope(p[1]))
                case "prune": r.evidence.prune(p[1].split(separator: ",").map { Self.scope(String($0)) })
                case "restart": r.evidence.flush(); r.open()
                case "damage":
                    // Java's damaged bytes, written where the script damages the file.
                    let javaBytes = String(expected[index].split(separator: "|", omittingEmptySubsequences: false)[0])
                    try Self.bytes(javaBytes).write(to: r.dir.appendingPathComponent(Self.scope(p[1])))
                    result = javaBytes
                case "dump":
                    dumps += 1
                    result = (try? Data(contentsOf: r.dir.appendingPathComponent(Self.scope(p[1])))).map(Self.hex) ?? "-"
                default: XCTFail(op)
                }
                r.evidence.flush()
                let actual = result + "|" + r.state(Self.A) + "|" + r.state(Self.B)
                if actual != expected[index] {
                    XCTFail("step \(index) \(op.prefix(80)):\n expected \(expected[index].prefix(400))\n actual   \(actual.prefix(400))")
                    break
                }
            }
        }
        XCTAssertEqual(dumps, 9)
    }

    /// Writes wait for writeDue() at Java's spacing: an event at once, then no sooner than 5 s after the last write.
    func testWriteSpacing() throws {
        let r = try Rig()
        defer { try? FileManager.default.removeItem(at: r.dir) }
        r.offer(["offer", "A", "1", "0", "1", "-", "1", "90", "60"])
        XCTAssertEqual(r.evidence.nextWrite(), r.elapsed)
        r.evidence.writeDue()
        XCTAssertNil(r.evidence.nextWrite())
        r.elapsed += 1000; r.wall += 1000
        r.offer(["offer", "A", "1", "1", "1", "-", "1", "90", "60"])
        XCTAssertEqual(r.evidence.nextWrite(), r.elapsed - 1000 + ChargeEvidence.SPACING_MS, "no sooner than 5 s after the last write")
        r.evidence.writeDue()
        XCTAssertNotNil(r.evidence.nextWrite(), "not due yet")
        r.elapsed += 4000; r.wall += 4000
        r.evidence.writeDue()
        XCTAssertNil(r.evidence.nextWrite())
        // An unchanged reading only refreshes the last-seen reading: within 5 minutes.
        r.elapsed += 10_000; r.wall += 10_000
        r.offer(["offer", "A", "1", "1", "1", "-", "1", "90", "60"])
        XCTAssertEqual(r.evidence.nextWrite(), r.elapsed + ChargeEvidence.LAST_SEEN_WRITE_MS)
        XCTAssertFalse(ChargeEvidence.scope("simulation:one"))
        XCTAssertTrue(ChargeEvidence.scope(Self.A))
    }
}
