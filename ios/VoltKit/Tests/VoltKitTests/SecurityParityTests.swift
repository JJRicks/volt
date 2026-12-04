// Replays ios/Parity/security-v1.json (tests/ParityExportSecurity.java): the Security page's gate kinds and its frames
// give Java's answers, case by case and byte for byte. The models, statuses and runtimes are controls-v1.json's (the
// same lists ParityExportControls exports). Every comparison here is exact.
import XCTest
@testable import VoltKit

final class SecurityParityTests: XCTestCase {
    private static let security: [String: Any] = try! Parity.load("security-v1.json")
    private static let controls: [String: Any] = try! Parity.load("controls-v1.json")
    private static let descriptors: [DeviceDescriptor] = (controls["descriptors"] as! [[String: Any]]).map(build)
    private static let strings = security["strings"] as! [String]

    private static func build(_ spec: [String: Any]) -> DeviceDescriptor {
        let pid = spec["pid"] as? String
        if spec["kind"] as! String == "sim" { return DeviceDescriptor.simulated(pid, role: spec["role"] as! Int, region: spec["region"] as? String) }
        var d = DeviceDescriptor.of(serial: spec["serial"] as? String, advertisedPid: pid, advertisedWallMs: Int64(spec["wall"] as! Int),
                                    transport: TransportKind(rawValue: spec["transport"] as! String)!, role: spec["role"] as! Int)
        if let meter = spec["meter"] as? String {
            d = d.withFirmware(.init(meter: meter, controller: nil, bms: nil, screen: nil, uwb: nil, observedMs: 500), thisSession: spec["fwThis"] as! Bool)
        }
        if let owner = spec["owner"] as? String, !owner.isEmpty { d = d.withOwnerModel(owner) }
        return d
    }

    private static func status(_ name: String) -> StatusFields {
        let data = Hex.bytes((controls["statuses"] as! [String: String])[name]!)!
        return StatusFields.of(try! Wire.parse(Wire.encode(cmd: 0x70, data: data, lengthPresent: true, flag: 0)), observedMs: 10_000)
    }

    private static func runtime(_ name: String) -> CapabilityResolver.Runtime {
        let j = (controls["runtimes"] as! [String: [String: Any]])[name]!
        var rt = CapabilityResolver.Runtime()
        rt.simulation = j["simulation"] as! Bool; rt.ready = j["ready"] as! Bool; rt.busy = j["busy"] as! Bool
        rt.stationary = j["stationary"] as! Bool; rt.motionSeen = j["motionSeen"] as! Bool; rt.warningActive = j["warningActive"] as! Bool
        rt.owner = j["owner"] as! Bool; rt.bonded = j["bonded"] as! Bool; rt.pinEnabledFresh = j["pinEnabledFresh"] as! Bool
        rt.discovery = j["discovery"] as! Bool; rt.test = j["test"] as! Bool; rt.testFeature = j["testFeature"] as! String
        rt.recording = j["recording"] as! Bool; rt.parkedConfirmed = j["parkedConfirmed"] as! Bool; rt.testTry = j["testTry"] as! Bool
        rt.scooterOff = j["scooterOff"] as! Bool; rt.offWordsSuspended = j["offWordsSuspended"] as! Bool; rt.nowMs = Int64(j["nowMs"] as! Int)
        return rt
    }

    private static func request(_ line: String) -> MutationGate.Request {
        let p = line.split(separator: " ").map(String.init)
        return MutationGate.Request(MutationGate.Kind(rawValue: p[0])!, p[1], Int(p[2])!, MutationGate.Origin(rawValue: p[3])!)
    }

    /// Java's EnumSet's toString: [A, B] in declaration order.
    private static func javaSet(_ p: Set<CapabilityResolver.Precondition>) -> String {
        "[" + CapabilityResolver.Precondition.allCases.filter(p.contains).map(\.rawValue).joined(separator: ", ") + "]"
    }

    func testTheGateDecidesEverySecurityKindAsJava() {
        let requests = (SecurityParityTests.security["requests"] as! [String]).map(SecurityParityTests.request)
        XCTAssertEqual(requests.count, 17)
        var checked = 0
        for c in SecurityParityTests.security["gate"] as! [[String: Any]] {
            let d = SecurityParityTests.descriptors[c["d"] as! Int], s = SecurityParityTests.status(c["status"] as! String)
            let rt = SecurityParityTests.runtime(c["runtime"] as! String)
            let expect = (c["expect"] as! [Int]).map { SecurityParityTests.strings[$0] }
            var got: [String] = requests.map { req in
                let g = MutationGate.check(req, d, s, rt)
                return "\(req.feature);\(g.feature);\(g.reason.rawValue);\(g.support.rawValue);\(g.layer.rawValue);\(g.switchedOff);\(g.available);\(g.evidence.rawValue)"
            }
            let release = CapabilityResolver.decideRelease(d, s, rt)
            got.append("release;\(release.reason.rawValue);\(release.support.rawValue);\(release.evidence.rawValue);"
                       + "\(SecurityParityTests.javaSet(release.preconditions));\(release.switchedOff)")
            XCTAssertEqual(got, expect, "\(d) \(c["status"]!) \(c["runtime"]!)")
            checked += got.count
        }
        XCTAssertGreaterThan(checked, 10_000)
        print("security parity: \(checked) gate cases")
    }

    /// Every frame Java builds, VoltKit builds with the same bytes (and refuses what Java refuses), through the same
    /// checks the admit functions make; mayTransmit lets each through only as the admitted change (the PIN read: a read).
    func testFramesMatchJavaByteForByte() throws {
        var built = 0, refused = 0
        for item in SecurityParityTests.security["frames"] as! [[String: Any]] {
            let name = item["name"] as! String
            let parts = name.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            let java = (item["bytes"] as? String).map { Hex.bytes($0)! }
            var swift: [UInt8]?
            switch parts[0] {
            case "setPin":
                let digits = parts.count > 3 ? parts[1..<(parts.count - 1)].joined(separator: " ") : parts[1]
                let owner = parts.last == "true"
                if digits == "null" { swift = nil; break }
                swift = PinRules.setPinRefusal(digits, ownerAuthenticated: owner) == nil ? try? WireCommands.pinSet(digits) : nil
            case "enablePin":
                let enabled = parts[1] == "true", owner = parts[2] == "true", known = parts[3] == "true"
                swift = PinRules.enablePinRefusal(enabled: enabled, ownerAuthenticated: owner, existingPinKnown: known) == nil
                    ? try WireCommands.pinEnable(enabled) : nil
            case "setProximity":
                let enabled = parts[1] == "true", owner = parts[2] == "true", bonded = parts[3] == "true"
                let pin: PinRules.PinState? = try SecurityParityTests.pinState(parts[4])
                swift = PinRules.setProximityRefusal(enabled: enabled, ownerAuthenticated: owner, bonded: bonded, pin: pin) == nil
                    ? try WireCommands.proximity(enabled) : nil
            case "readPin":
                swift = parts[1] == "true" ? WireCommands.pinRead() : nil
                if let swift { XCTAssertEqual(OutboundFrame.pinRead().bytes, swift) }
            case "ownerRelease":
                swift = WireCommands.ownerRelease()
            default:
                XCTFail("unknown frame case \(name)")
            }
            XCTAssertEqual(swift.map(Hex.string), java.map(Hex.string), name)
            if let java {
                built += 1
                XCTAssertEqual(MutationGate.mayTransmit(java, nil), item["mayTransmitUnadmitted"] as! Bool, name)
                XCTAssertEqual(MutationGate.mayTransmit(java, java), item["mayTransmitAdmitted"] as! Bool, name)
            } else {
                refused += 1
            }
        }
        XCTAssertGreaterThan(built, 300)
        XCTAssertGreaterThan(refused, 30)
        print("security parity: \(built) frames built, \(refused) refused")
    }

    private static func pinState(_ name: String) throws -> PinRules.PinState? {
        func reply(_ data: [UInt8]) throws -> PinRules.PinState {
            try PinRules.parsePin(try Wire.parse(Wire.encode(cmd: 0x7a, data: data, lengthPresent: true, flag: 0)), ownerAuthenticated: true)
        }
        switch name {
        case "none": return nil
        case "refused": return try reply([5])
        case "off": return try reply([0, 0, 1, 2, 3, 4])
        case "on": return try reply([0, 1, 1, 2, 3, 4])
        case "onUnset": return try reply([0, 1, 0xff, 2, 3, 4])
        default: XCTFail(name); return nil
        }
    }
}
