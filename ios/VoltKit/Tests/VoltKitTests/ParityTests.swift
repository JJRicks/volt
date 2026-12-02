// Replays the parity kit's golden cases (ios/Parity/*.json, written from Volt's Java by tests/ParityExport.java)
// byte for byte against the Swift port.
import Foundation
import XCTest
@testable import VoltKit

enum Parity {
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Parity")

    static func load(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: folder.appendingPathComponent(name))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["format"] as? String, "volt-parity")
        XCTAssertEqual(json["version"] as? Int, 1)
        return json
    }

    static func bytes(_ value: Any?) -> [UInt8] { Hex.bytes(value as! String)! }

    /// Numbers travel as the hex of their IEEE 754 bits.
    static func double(_ value: Any?) -> Double? {
        guard let text = value as? String else { return nil }
        return Double(bitPattern: UInt64(text, radix: 16)!)
    }
}

final class ParityFrameTests: XCTestCase {
    func testOutboundFramesMatchJava() throws {
        let json = try Parity.load("frames-v1.json")
        var checked = 0
        for item in json["outbound"] as! [[String: Any]] {
            let expect = item["expect"] as! String
            switch item["kind"] as! String {
            case "frame":
                let cmd = item["cmd"] as! Int, payload = Parity.bytes(item["payload"])
                if cmd == Opcode.lock {
                    XCTAssertEqual(Hex.string(Wire.lock(payload == [1])), expect)
                } else if let read = ReadCommand(rawValue: UInt8(cmd)) {
                    XCTAssertTrue(payload.isEmpty)
                    XCTAssertEqual(Hex.string(Wire.read(read)), expect)
                    XCTAssertEqual(Hex.string(OutboundFrame.read(read).bytes), expect)
                } else {
                    // Only the PIN read: deliberately not buildable in phase 0.
                    XCTAssertEqual(cmd, 0x7a)
                    continue
                }
            case "auth":
                let bytes = try Wire.auth(identity: Parity.bytes(item["identity"]), keyIndex: item["keyIndex"] as! Int,
                                          role: item["role"] as! Int, encrypted: item["encrypted"] as! Bool)
                XCTAssertEqual(Hex.string(bytes), expect)
                if item["keyIndex"] as! Int == Session.keyIndex && !(item["encrypted"] as! Bool) {
                    let owner = try XCTUnwrap(OwnerIdentity(hex: item["identity"] as! String))
                    let frame = OutboundFrame.ownerCheck(owner, role: OwnerRole(rawValue: item["role"] as! Int)!)
                    XCTAssertEqual(Hex.string(frame.bytes), expect)
                }
            default: XCTFail("unknown kind")
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 40)
    }

    func testChallengeRepliesMatchJava() throws {
        let json = try Parity.load("frames-v1.json")
        let cases = json["challenge"] as! [[String: Any]]
        XCTAssertGreaterThan(cases.count, 100)
        for item in cases {
            let frame = try Wire.parse(Parity.bytes(item["notification"]))
            let key = item["keyIndex"] as! Int
            if let expect = item["expect"] as? String {
                XCTAssertEqual(Hex.string(try Wire.challengeResponse(frame, keyIndex: key)), expect)
            } else {
                XCTAssertThrowsError(try Wire.challengeResponse(frame, keyIndex: key))
            }
        }
    }

    func testParsingMatchesJava() throws {
        let json = try Parity.load("frames-v1.json")
        for item in json["parse"] as! [[String: Any]] {
            let packet = Parity.bytes(item["packet"])
            if let expect = item["expect"] as? [String: Any] {
                let frame = try Wire.parse(packet)
                assertFrame(frame, expect)
            } else {
                XCTAssertThrowsError(try Wire.parse(packet), Hex.string(packet))
            }
        }
    }

    func testStreamDecoderMatchesJava() throws {
        let json = try Parity.load("frames-v1.json")
        let streams = json["decoder"] as! [[[String: Any]]]
        XCTAssertGreaterThan(streams.count, 15)
        for stream in streams {
            var decoder = FrameDecoder()
            for step in stream {
                let frames = decoder.feed(Parity.bytes(step["chunk"]))
                let expect = step["expect"] as! [String: Any]
                let wanted = expect["frames"] as! [[String: Any]]
                XCTAssertEqual(frames.count, wanted.count)
                for (frame, want) in zip(frames, wanted) { assertFrame(frame, want) }
                XCTAssertEqual(decoder.bufferedBytes, expect["buffered"] as! Int)
                XCTAssertEqual(decoder.rejectedBytes, Int64(expect["rejected"] as! Int))
                XCTAssertEqual(decoder.invalidFrames, Int64(expect["invalid"] as! Int))
                XCTAssertEqual(decoder.checksum?.rawValue, expect["checksum"] as? String)
            }
        }
    }

    private func assertFrame(_ frame: Frame, _ expect: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(frame.cmd, expect["cmd"] as! Int, file: file, line: line)
        XCTAssertEqual(frame.flag, expect["flag"] as! Int, file: file, line: line)
        XCTAssertEqual(Hex.string(frame.data), expect["data"] as! String, file: file, line: line)
        XCTAssertEqual(frame.checksum.rawValue, expect["checksum"] as! String, file: file, line: line)
    }
}

final class ParityReadingTests: XCTestCase {
    func testCatalogueMatchesJava() throws {
        let json = try Parity.load("readings-v1.json")
        let catalog = json["catalog"] as! [[String]]
        let metrics = Telemetry().metrics
        XCTAssertEqual(metrics.count, catalog.count)
        for (metric, row) in zip(metrics, catalog) {
            XCTAssertEqual([metric.group, metric.key, metric.label], row)
        }
    }

    func testScenariosMatchJavaAfterEveryReply() throws {
        let json = try Parity.load("readings-v1.json")
        let scenarios = json["scenarios"] as! [[String: Any]]
        var steps = 0
        for scenario in scenarios {
            let name = scenario["name"] as! String
            let model = Telemetry()
            var before = snapshot(model)
            for step in scenario["steps"] as! [[String: Any]] {
                switch step["op"] as! String {
                case "clear": model.clear()
                case "acceleration": model.setSettingsByteIsAcceleration(step["value"] as! Bool)
                default:
                    let data = (step["data"] as? String).map { Hex.bytes($0)! }
                    model.accept(cmd: step["cmd"] as! Int, dataWithStatus: data, elapsedMs: Int64(step["ms"] as! Int))
                }
                let after = snapshot(model)
                var changed: [String: Metric] = [:]
                for (key, metric) in after where before[key] != metric { changed[key] = metric }
                let expected = step["changed"] as! [String: [Any]]
                XCTAssertEqual(Set(changed.keys), Set(expected.keys), "\(name), step \(steps)")
                for (key, row) in expected { assertMetric(after[key], row, "\(name) \(key)") }
                before = after
                steps += 1
            }
            let final = scenario["final"] as! [String: [Any]]
            for metric in model.metrics where metric.value != nil || metric.updatedMs != -1 {
                XCTAssertNotNil(final[metric.key], "\(name): unexpected \(metric.key)")
            }
            for (key, row) in final { assertMetric(model.metric(key), row, "\(name) final \(key)") }
            let statuses = scenario["statuses"] as! [String: Int]
            XCTAssertEqual(model.statuses.count, statuses.count, name)
            for (cmd, status) in model.statuses { XCTAssertEqual(statuses[Telemetry.hex2(cmd)], status, name) }
            XCTAssertEqual(model.odometerBits, scenario["odometerBits"] as! Int, name)
            XCTAssertEqual(model.odometerExtended, scenario["odometerExtended"] as! Bool, name)
        }
        XCTAssertGreaterThan(steps, 400)
    }

    func testDrivingModeLabelsMatchJava() throws {
        let json = try Parity.load("readings-v1.json")
        for item in json["drivingModeLabels"] as! [[String: Any]] {
            XCTAssertEqual(Telemetry.drivingModeLabel(productId: item["productId"] as! Int, code: Parity.double(item["code"])),
                           item["expect"] as! String)
        }
    }

    func testNumberFormattingMatchesJava() throws {
        let json = try Parity.load("readings-v1.json")
        let cases = json["formats"] as! [[String: Any]]
        XCTAssertGreaterThan(cases.count, 800)
        for item in cases {
            let value = Parity.double(item["value"])!, decimals = item["decimals"] as! Int
            XCTAssertEqual(JavaFormat.fixed(value, decimals), item["expect"] as! String, "\(value) to \(decimals)")
        }
    }

    private func snapshot(_ model: Telemetry) -> [String: Metric] {
        Dictionary(uniqueKeysWithValues: model.metrics.map { ($0.key, $0) })
    }

    private func assertMetric(_ metric: Metric?, _ row: [Any], _ context: String) {
        guard let metric else { XCTFail("missing \(context)"); return }
        XCTAssertEqual(metric.value, row[0] as? String, context)
        XCTAssertEqual(metric.numericValue?.bitPattern, Parity.double(row[1])?.bitPattern, context)
        XCTAssertEqual(metric.sourceCmd, row[2] as! Int, context)
        XCTAssertEqual(metric.updatedMs, Int64(row[3] as! Int), context)
    }
}

final class ParityModelTests: XCTestCase {
    func testAdvertisedModelIdMatchesJava() throws {
        let json = try Parity.load("models-v1.json")
        for item in json["advertised"] as! [[String: Any]] {
            let expect = item["expect"] as! [String: Any]
            let result = try XCTUnwrap(AdvertisedIdentity.parse(manufacturerData: Parity.bytes(item["manufacturerData"])))
            XCTAssertEqual(result.pid, expect["pid"] as! String)
            XCTAssertEqual(result.marker, expect["marker"] as! Int)
            XCTAssertEqual(result.transport.rawValue, expect["transport"] as! String)
        }
        XCTAssertNil(AdvertisedIdentity.parse(manufacturerData: [1, 2]))
    }

    func testModelLayersMatchJava() throws {
        let json = try Parity.load("models-v1.json")
        let cases = json["layers"] as! [[String: Any]]
        XCTAssertGreaterThan(cases.count, 100)
        for item in cases {
            let expect = item["expect"] as! [String: Any]
            let identity = DeviceIdentity(serial: item["serial"] as? String, advertisedPid: item["advertisedPid"] as? String,
                                          transport: TransportKind(rawValue: item["transport"] as! String)!)
            let resolution = ModelRegistry.resolve(identity)
            let context = "\(item["serial"]!) / \(item["advertisedPid"]!) / \(item["transport"]!)"
            XCTAssertEqual(resolution.layer.rawValue, expect["layer"] as! String, context)
            XCTAssertEqual(resolution.matchedPrefix, expect["prefix"] as! String, context)
            XCTAssertEqual(resolution.conflict, expect["conflict"] as! Bool, context)
        }
    }
}
