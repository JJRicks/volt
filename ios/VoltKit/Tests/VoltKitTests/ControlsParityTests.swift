// Replays ios/Parity/controls-v1.json (tests/ParityExportControls.java): the model catalogue, the control gating, the
// builders and the write gate, case for case against the Swift port. No value here passes through exp/log/pow/sqrt,
// so every comparison is exact.
//
// Deliberate differences, each asserted: Swift refuses to build 0x61 (proximity unlock), 0x63 (the PIN) and 0x7A
// (the PIN read) frames where Java's builders would make them (WireCommands' WriteOpcode has no case for them).
import Foundation
import XCTest
@testable import VoltKit

private enum Controls {
    static let json: [String: Any] = try! Parity.load("controls-v1.json")
    static let strings = json["strings"] as! [String]
    static func s(_ i: Any?) -> String { strings[i as! Int] }
    static func row(_ i: Any?) -> [Int] { s(i).split(separator: " ").map { Int($0)! } }
    static let keys = json["keys"] as! [String]
    static let statusOrder = ["unlocked", "locked", "odd", "short", "rejected"]

    static let descriptors: [DeviceDescriptor] = (json["descriptors"] as! [[String: Any]]).map(build)

    static func build(_ spec: [String: Any]) -> DeviceDescriptor {
        let pid = spec["pid"] as? String
        if spec["kind"] as! String == "sim" {
            return DeviceDescriptor.simulated(pid, role: spec["role"] as! Int, region: spec["region"] as? String)
        }
        var d = DeviceDescriptor.of(serial: spec["serial"] as? String, advertisedPid: pid, advertisedWallMs: Int64(spec["wall"] as! Int),
                                    transport: TransportKind(rawValue: spec["transport"] as! String)!, role: spec["role"] as! Int)
        if let meter = spec["meter"] as? String {
            d = d.withFirmware(.init(meter: meter, controller: nil, bms: nil, screen: nil, uwb: nil, observedMs: 500),
                               thisSession: spec["fwThis"] as! Bool)
        }
        if let owner = spec["owner"] as? String, !owner.isEmpty { d = d.withOwnerModel(owner) }
        return d
    }

    static func statusFrame(_ name: String) -> Frame {
        let data = Hex.bytes((json["statuses"] as! [String: String])[name]!)!
        return try! Wire.parse(Wire.encode(cmd: 0x70, data: data, lengthPresent: true, flag: 0))
    }
    static func status(_ name: String) -> StatusFields { StatusFields.of(statusFrame(name), observedMs: 10_000) }

    static func runtime(_ name: String) -> CapabilityResolver.Runtime {
        let j = (json["runtimes"] as! [String: [String: Any]])[name]!
        var rt = CapabilityResolver.Runtime()
        rt.simulation = j["simulation"] as! Bool; rt.ready = j["ready"] as! Bool; rt.busy = j["busy"] as! Bool
        rt.stationary = j["stationary"] as! Bool; rt.motionSeen = j["motionSeen"] as! Bool; rt.warningActive = j["warningActive"] as! Bool
        rt.owner = j["owner"] as! Bool; rt.bonded = j["bonded"] as! Bool; rt.pinEnabledFresh = j["pinEnabledFresh"] as! Bool
        rt.discovery = j["discovery"] as! Bool; rt.test = j["test"] as! Bool; rt.testFeature = j["testFeature"] as! String
        rt.recording = j["recording"] as! Bool; rt.parkedConfirmed = j["parkedConfirmed"] as! Bool; rt.testTry = j["testTry"] as! Bool
        rt.scooterOff = j["scooterOff"] as! Bool; rt.offWordsSuspended = j["offWordsSuspended"] as! Bool; rt.nowMs = Int64(j["nowMs"] as! Int)
        return rt
    }

    // Java's string forms of the same values.
    static func opt<T>(_ v: T?) -> String { v.map { "\($0)" } ?? "null" }
    static func ints(_ v: [Int]) -> String { v.map(String.init).joined(separator: "/") }
    static func pre(_ p: Set<CapabilityResolver.Precondition>) -> String {
        CapabilityResolver.Precondition.allCases.filter(p.contains).map(\.rawValue).joined(separator: "+")
    }
    static func vid(_ v: FeatureVariant?) -> String {
        guard let v else { return "-" }
        seen[v.id] = v
        return v.id
    }
    nonisolated(unsafe) static var seen: [String: FeatureVariant] = [:]
    static func rule(_ r: ModelRegistry.Rule) -> String {
        "\(r.support.rawValue),\(r.reason.rawValue),\(r.evidence.rawValue),\(vid(r.variant)),\(pre(r.preconditions)),\(r.oemNote)"
    }
    static func decision(_ d: CapabilityResolver.Decision) -> String {
        [d.support.rawValue, d.reason.rawValue, d.evidence.rawValue, vid(d.variant), pre(d.preconditions), d.layer.rawValue, "\(d.switchedOff)",
         "\(d.available)", "\(d.experimental)", "\(d.blockedByRide)", "\(d.parkedOnly)", "\(d.rowTappable)", ints(d.values), opt(d.current),
         opt(d.offValue), "\(d.registryVersion)", opt(d.rowRefusal), d.labels.joined(separator: "/"), d.oemNote].joined(separator: ",")
    }
    static func describe(_ v: FeatureVariant) -> String {
        ["\(v.feature)", "\(v.cmd)", ints(v.selector), ints(v.values), v.labels.joined(separator: "/"), v.unit, "\(v.min)", "\(v.max)", "\(v.step)",
         "\(v.offset)", "\(v.mask)", "\(v.shift)", v.decode.rawValue, "\(v.parked)", "\(v.owner)", "\(v.lab)", "\(v.dynamicChoices)",
         "\(v.readable)", "\(v.sentinel)", v.sentinelLabel + (v.sentinelShort.isEmpty ? "" : "|" + v.sentinelShort),
         "\(v.valueMask)"].joined(separator: ",")
    }
    /// A frame's hex or "!" and the refusal; nil when Swift refuses an opcode Java builds (0x61, 0x63).
    static func built(_ body: () throws -> [UInt8]) -> String {
        do { return Hex.string(try body()) } catch let e as ControlRefusal { return "!" + e.message } catch { return "!?" }
    }
    /// Java's expected builder output, adjusted for the opcodes Swift deliberately can't build.
    static func expectBuilt(_ java: String, _ swift: String, file: StaticString = #filePath, line: UInt = #line) {
        if !java.hasPrefix("!"), let bytes = Hex.bytes(java), bytes.count > 3, [0x61, 0x63, 0x7a].contains(Int(bytes[3])) {
            XCTAssertTrue(swift.hasPrefix("!"), "Swift must refuse \(java)", file: file, line: line)
        } else {
            XCTAssertEqual(swift, java, file: file, line: line)
        }
    }
    static func frameFor(_ d: CapabilityResolver.Decision, _ key: String, _ value: Int, _ status: Frame?) -> String {
        guard d.available, let v = d.variant else { return "-" }
        return built { v.decode == .ut5Feature ? try ScooterCommands.set(key, value, vehicleStatus: status) : try v.encode(value) }
    }
}

final class ControlsParityTests: XCTestCase {
    func testCatalogueAndBuilders() throws {
        let cases = Controls.json["catalogue"] as! [[String: Any]]
        let features = ScooterCommands.catalog() + ScooterCommands.oemOnly()
        XCTAssertEqual(features.map(\.key), cases.map { $0["key"] as! String })
        var checked = 0
        for (f, c) in zip(features, cases) {
            XCTAssertEqual(ScooterCommands.oemOnly(f.key), c["oemOnly"] as! Bool)
            XCTAssertEqual(f.label, c["label"] as! String); XCTAssertEqual(f.group, c["group"] as! String)
            XCTAssertEqual(f.description, c["description"] as! String); XCTAssertEqual(f.keywords, c["keywords"] as! String)
            XCTAssertEqual(f.unit, c["unit"] as! String); XCTAssertEqual(f.type.rawValue, c["type"] as! String)
            XCTAssertEqual([f.cmd, f.min, f.max, f.step, f.payloadOffset, f.readbackMask, f.readbackShift, f.readbackCmd],
                           ["cmd", "min", "max", "step", "offset", "mask", "shift", "readbackCmd"].map { c[$0] as! Int }, f.key)
            XCTAssertEqual(f.readbackKey, c["readbackKey"] as! String); XCTAssertEqual(f.capability, c["capability"] as! String)
            XCTAssertEqual(f.options, c["options"] as! [String]); XCTAssertEqual(f.optionValues, c["values"] as! [Int])
            XCTAssertEqual(f.selector, c["selector"] as! [Int])
            XCTAssertEqual([f.sensitive, f.requiresParked, f.experimental, f.requiresBond, f.zeroIsOff, ModelRegistry.experimentalKey(f.key)],
                           ["sensitive", "parked", "experimental", "bond", "zeroIsOff", "experimentalKey"].map { c[$0] as! Bool }, f.key)
            XCTAssertEqual(f.offValue, c["offValue"] as? Int)
            XCTAssertEqual(ScooterCommands.followUpReads(f.key), c["followUp"] as! [Int])
            XCTAssertEqual((c["probes"] as! [Int]).count, (c["expect"] as! [String]).count)
            for (v, expect) in zip(c["probes"] as! [Int], c["expect"] as! [String]) {
                let parts = expect.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                XCTAssertEqual(f.allows(v) ? "1" : "0", parts[0], "\(f.key) \(v)")
                XCTAssertEqual(f.valueLabel(v), parts[1], "\(f.key) \(v)")
                Controls.expectBuilt(parts[2], Controls.built { try ScooterCommands.set(f.key, v) })
                checked += 1
            }
        }
        for c in Controls.json["rangeChoices"] as! [[String: Any]] {
            let frame = try Wire.parse(Wire.encode(cmd: 0x70, data: Parity.bytes(c["status"]), lengthPresent: true, flag: 0))
            XCTAssertEqual(ScooterCommands.choiceValues("range_algorithm", frame), c["expect"] as! [Int])
            for (v, expect) in zip(-1...5, c["gated"] as! [String]) {
                XCTAssertEqual(Controls.built { try ScooterCommands.set("range_algorithm", v, vehicleStatus: frame) }, expect)
                checked += 1
            }
        }
        for c in Controls.json["localTime"] as! [[String: Any]] {
            let seconds = Int64(c["seconds"] as! Int), offset = c["offset"] as! Int, expect = c["expect"] as! [String]
            XCTAssertEqual(Controls.built { try ScooterCommands.setChargeStart(seconds, offset) }, expect[0])
            XCTAssertEqual(Controls.built { try ScooterCommands.setClock(seconds, offset) }, expect[1])
            checked += 1
        }
        for c in Controls.json["chargeStartAllowed"] as! [[String: Any]] {
            XCTAssertEqual(ModelRegistry.chargeStartAllowed(ModelLayer(rawValue: c["layer"] as! String)!, Int64(c["seconds"] as! Int),
                                                            c["offset"] as! Int, Int64(c["now"] as! Int)), c["expect"] as! Bool)
            checked += 1
        }
        XCTAssertEqual((0..<256).filter(ScooterCommands.sensitiveCommand), Controls.json["sensitiveCommands"] as! [Int])
        print("controls parity: \(checked) catalogue and builder cases")
    }

    /// validPayload over every opcode and every 0-, 1- and 2-byte payload, and 0x6d's three-byte form.
    func testValidPayloadExhaustively() throws {
        var listed: [Int: [String: Any]] = [:]
        for c in Controls.json["payloads"] as! [[String: Any]] { listed[c["cmd"] as! Int] = c }
        for cmd in 0..<256 {
            var one = "", two = "", three = ""
            let empty = ScooterCommands.validPayload(cmd: cmd, [])
            for a in 0..<256 {
                if ScooterCommands.validPayload(cmd: cmd, [UInt8(a)]) { one += String(format: "%02x", a) }
                for b in 0..<256 where ScooterCommands.validPayload(cmd: cmd, [UInt8(a), UInt8(b)]) { two += String(format: "%02x%02x", a, b) }
            }
            for a in 0..<8 { for b in 0..<8 { for c in 0..<256 where ScooterCommands.validPayload(cmd: cmd, [UInt8(a), UInt8(b), UInt8(c)]) {
                three += String(format: "%02x%02x%02x", a, b, c)
            } } }
            let expect = listed[cmd]
            XCTAssertEqual(empty, expect?["empty"] as? Bool ?? false, "cmd \(cmd)")
            XCTAssertEqual(one, expect?["one"] as? String ?? "", "cmd \(cmd)")
            XCTAssertEqual(two, expect?["two"] as? String ?? "", "cmd \(cmd)")
            XCTAssertEqual(three, expect?["three"] as? String ?? "", "cmd \(cmd)")
        }
        XCTAssertNil(ScooterCommands.validPayload(cmd: 0x51, nil) ? 1 : nil)
        for c in Controls.json["frames"] as! [[String: Any]] {
            let cmd = c["cmd"] as! Int, payload = Parity.bytes(c["payload"]), expect = c["expect"] as! String
            XCTAssertEqual(ScooterCommands.validPayload(cmd: cmd, payload), c["valid"] as! Bool)
            let swift = (try? WireCommands.write(cmd, payload)).map(Hex.string) ?? "!"
            if [0x61, 0x63, 0x7a, 0x50].contains(cmd) { XCTAssertEqual(swift, "!", "Swift never builds opcode \(cmd)") }
            else { XCTAssertEqual(swift, expect, "cmd \(cmd) \(Hex.string(payload))") }
        }
    }

    /// Model catalogue facts and resolve, per descriptor: every official-app model ID and every named one, by serial,
    /// region, firmware, transport, role and the owner's answer, mismatches included.
    func testDescriptorsAndModelFacts() {
        let cases = Controls.json["descriptors"] as! [[String: Any]]
        XCTAssertEqual(cases.count, Controls.descriptors.count)
        for (c, d) in zip(cases, Controls.descriptors) {
            let expect = (c["expect"] as! [Int]).map { Controls.strings[$0] }
            let r = ModelRegistry.resolve(d), h = ModelRegistry.unlockHandlebar(d)
            let got: [String] = [
                d.advertisedPid, "\(d.advertisedWallMs)", d.serialPid, Controls.opt(d.region), Controls.opt(d.firmware.meter), "\(d.firmwareThisSession)",
                d.transport.rawValue, d.ownerModel, d.pidSource.rawValue, d.family, "\(d.conflict)", "\(d.fullPid)", "\(d.variantDigit)",
                Controls.opt(d.oemArea), d.sku, r.layer.rawValue, r.matchedPrefix, "\(r.conflict)", "\(ModelRegistry.ut5Max(d))",
                ModelRegistry.modelName(d), ModelRegistry.photo(d), "\(ModelRegistry.showsPhoto(d))", ModelRegistry.modelLine(d),
                ModelRegistry.modelLineWithId(d), ModelRegistry.ownerModel(d), h?.rawValue ?? "null", "\(ModelRegistry.twoBrakeLevers(h))",
                Controls.opt(ModelRegistry.ratedWh(d)), "\(ModelRegistry.reported(d))", "\(ModelRegistry.chargeReferenceProduct(d))",
                "\(ModelRegistry.chargeFinishProduct(d))", "\(ModelRegistry.driveModeLabelProduct(d))", "\(ModelRegistry.settingsByteIsAcceleration(d))",
                "\(ModelRegistry.rangeFollowProduct(d))", "\(ModelRegistry.noChargeLimit(d))", "\(ModelRegistry.topSpeedBeforeRegionRule(d))",
                "\(ModelRegistry.lowStartBesideOrdinary(d))", ModelRegistry.verifiable(d).joined(separator: ","),
                ModelRegistry.experimental(d).joined(separator: ","), "\(ModelRegistry.unconfirmed(d, "maximum_speed"))", d.description,
            ]
            XCTAssertEqual(got, expect, "\(c)")
        }
        print("controls parity: \(cases.count) descriptors")
    }

    /// The model line stays in English whatever language is shown (Android's modelLine), for Report an issue (#770 r1 F10).
    func testTheModelLineIsAlwaysEnglish() {
        let unknown = DeviceDescriptor.of(serial: nil, advertisedPid: "39991", advertisedWallMs: 1)
        let unconfirmed = DeviceDescriptor.of(serial: "N3999000US0000001", advertisedPid: nil)
        TextCatalog.withLanguage("es") {
            XCTAssertEqual(TextCatalog.string("controls_model_line", "39991"), "Modelo 39991", "the shown language is Spanish")
            XCTAssertEqual(ModelRegistry.modelLine(unknown), "Model 39991")
            XCTAssertEqual(ModelRegistry.modelLineWithId(unknown), "Model 39991")
            XCTAssertEqual(ModelRegistry.modelLine(unconfirmed), "Model 3999 (unconfirmed)")
        }
    }

    /// Every descriptor × every control: the rule, the guided-test rule, the experimental rule and the Help verify rule.
    func testRules() {
        let rows = Controls.json["rules"] as! [Int]
        XCTAssertEqual(rows.count, Controls.descriptors.count)
        XCTAssertEqual(Controls.keys, ScooterCommands.catalog().map(\.key) + ScooterCommands.oemOnly().map(\.key) + ["clock_sync"])
        var checked = 0
        for (d, rowIndex) in zip(Controls.descriptors, rows) {
            let expect = Controls.row(rowIndex), r = ModelRegistry.resolve(d)
            var got: [String] = []
            for k in Controls.keys {
                got.append(Controls.rule(ModelRegistry.rule(k, d, r, .empty)))
                got.append(Controls.rule(ModelRegistry.testRule(k, d, r, .empty)))
                got.append(Controls.rule(ModelRegistry.experimentalRule(k, d, r, .empty)))
                got.append(Controls.rule(ModelRegistry.verifyRule(k, d, r, .empty)))
            }
            XCTAssertEqual(got, expect.map { Controls.strings[$0] }, d.description)
            checked += got.count
        }
        print("controls parity: \(checked) rules")
    }

    /// Every distinct model × every control × boundary values: the decision, admit's and the write gate's verdicts, the
    /// frame bytes when admitted, and the cautions.
    func testAdmitSweep() {
        let probes = Controls.json["probes"] as! [String: [Int]]
        let s = Controls.status("unlocked"), frame = Controls.statusFrame("unlocked"), rt = Controls.runtime("ideal")
        var checked = 0
        for c in Controls.json["admit"] as! [[String: Any]] {
            let d = Controls.descriptors[c["d"] as! Int]
            XCTAssertEqual((c["expect"] as! [Int]).count, Controls.keys.count)
            for (k, rowIndex) in zip(Controls.keys, c["expect"] as! [Int]) {
                let expect = Controls.row(rowIndex).map { Controls.strings[$0] }
                let decided = CapabilityResolver.decide(k, d, s, rt)
                XCTAssertEqual(Controls.decision(decided), expect[0], "\(d) \(k)")
                XCTAssertEqual(expect.count, probes[k]!.count + 1)
                for (v, e) in zip(probes[k]!, expect.dropFirst()) {
                    let admitted = CapabilityResolver.admit(k, v, d, s, rt)
                    let gated = MutationGate.check(.init(.set, k, v, .user), d, s, rt)
                    let javaParts = e.split(separator: ",", maxSplits: 2).map(String.init)
                    XCTAssertEqual(admitted.reason.rawValue, javaParts[0], "\(d) \(k)=\(v)")
                    XCTAssertEqual(gated.reason.rawValue, javaParts[1], "\(d) \(k)=\(v)")
                    let tail = "\(Controls.frameFor(gated, k, v, frame)),\(Controls.opt(ModelRegistry.caution(decided, v))),"
                        + Controls.opt(ModelRegistry.experimentalCaution(k, v, d))
                    XCTAssertEqual(tail, javaParts[2], "\(d) \(k)=\(v)")
                    checked += 1
                }
            }
        }
        print("controls parity: \(checked) admissions")
    }

    /// Chosen models × every control × runtimes and statuses: decide, admit, the test, experimental and try decisions.
    func testRuntimeScenarios() {
        var checked = 0
        for c in Controls.json["scenarios"] as! [[String: Any]] {
            let d = Controls.descriptors[c["d"] as! Int], s = Controls.status(c["status"] as! String)
            for (k, rowIndex) in zip(Controls.keys, c["expect"] as! [Int]) {
                var rt = Controls.runtime(c["runtime"] as! String)
                if rt.test && rt.testFeature.isEmpty { rt.testFeature = k }
                let decided = CapabilityResolver.decide(k, d, s, rt), v = firstValue(decided)
                let tried = CapabilityResolver.decideTry(k, d, s, rt)
                let got = [Controls.decision(decided), "\(v);" + Controls.decision(CapabilityResolver.admit(k, v, d, s, rt)),
                           Controls.decision(CapabilityResolver.admit(k, 0, d, s, rt)), Controls.decision(CapabilityResolver.decideTest(k, d, s, rt)),
                           Controls.decision(CapabilityResolver.decideExperimental(k, d, s, rt)), Controls.decision(tried),
                           Controls.decision(CapabilityResolver.admitTry(k, firstValue(tried), d, s, rt))]
                XCTAssertEqual(got, Controls.row(rowIndex).map { Controls.strings[$0] }, "\(d) \(k) \(c["status"]!) \(c["runtime"]!)")
                checked += got.count
            }
        }
        for c in Controls.json["all"] as! [[String: Any]] {
            let d = Controls.descriptors[c["d"] as! Int]
            XCTAssertEqual(CapabilityResolver.all(d, Controls.status("unlocked"), Controls.runtime("ideal")).map(\.feature), c["expect"] as! [String])
        }
        print("controls parity: \(checked) runtime decisions")
    }

    func testWriteGateByOrigin() {
        var checked = 0
        for c in Controls.json["gate"] as! [[String: Any]] {
            let d = Controls.descriptors[c["d"] as! Int], s = Controls.status(c["status"] as! String), tryRunning = c["testTry"] as! Bool
            for (k, rowIndex) in zip(Controls.keys, c["expect"] as! [Int]) {
                var rt = Controls.runtime(c["runtime"] as! String)
                if tryRunning { rt.testTry = true; rt.test = true; rt.testFeature = k }
                let v = firstValue(CapabilityResolver.decide(k, d, s, rt))
                var got: [String] = []
                // The setting, charge start and clock kinds (the Security page's kinds: security-v1.json).
                for kind in MutationGate.Kind.plain {
                    for origin in MutationGate.Origin.allCases where kind == .set || origin == .user || origin == .automaticKeepOn {
                        let req = MutationGate.Request(kind, k, kind == .set ? v : 0, origin)
                        let g = MutationGate.check(req, d, s, rt)
                        got.append("\(req.feature);\(g.reason.rawValue);\(g.support.rawValue);\(Controls.vid(g.variant));\(g.switchedOff)")
                    }
                }
                let lock = CapabilityResolver.decide(KeepOnCharging.feature, d, s, rt)
                got.append("\(KeepOnCharging.confirmed(lock, false));\(KeepOnCharging.offered(lock, false));\(KeepOnCharging.confirmed(lock, true))")
                XCTAssertEqual(got, Controls.row(rowIndex).map { Controls.strings[$0] }, "\(d) \(k) \(c["runtime"]!) try \(tryRunning)")
                checked += got.count
            }
        }
        for c in Controls.json["transmit"] as! [[String: Any]] {
            let frame = (c["frame"] as? String).map { Hex.bytes($0)! }, admitted = (c["admitted"] as? String).map { Hex.bytes($0)! }
            XCTAssertEqual(MutationGate.mayTransmit(frame, admitted), c["expect"] as! Bool)
            checked += 1
        }
        print("controls parity: \(checked) gate cases")
    }

    /// Every variant the cases met: fields, allows, shows, label, encode, and read and choices per status.
    func testVariants() {
        // Collect the Swift variants the rules reach (the rules test does too; run it here so the order doesn't matter).
        for d in Controls.descriptors {
            let r = ModelRegistry.resolve(d)
            for k in Controls.keys {
                _ = Controls.vid(ModelRegistry.rule(k, d, r, .empty).variant); _ = Controls.vid(ModelRegistry.testRule(k, d, r, .empty).variant)
                _ = Controls.vid(ModelRegistry.experimentalRule(k, d, r, .empty).variant); _ = Controls.vid(ModelRegistry.verifyRule(k, d, r, .empty).variant)
            }
        }
        _ = Controls.vid(ModelRegistry.Ut5.start3_5); _ = Controls.vid(ModelRegistry.KickStartTry.ut5)
        var checked = 0
        for c in Controls.json["variants"] as! [[String: Any]] {
            let id = c["id"] as! String
            guard let v = Controls.seen[id] else { XCTFail("Swift never reached variant \(id)"); continue }
            XCTAssertEqual(Controls.describe(v), c["fields"] as! String, id)
            XCTAssertEqual((c["probes"] as! [Int]).count, (c["expect"] as! [Int]).count)
            for (x, e) in zip(c["probes"] as! [Int], c["expect"] as! [Int]) {
                let java = Controls.s(e).split(separator: ",", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
                XCTAssertEqual(["\(v.allows(x))", "\(v.shows(x))", v.label(x)], Array(java[0..<3]), "\(id) \(x)")
                Controls.expectBuilt(java[3], Controls.built { try v.encode(x) })
                checked += 1
            }
            let reads = c["reads"] as! [Int]
            for (name, e) in zip(Controls.statusOrder, reads) {
                let s = Controls.status(name)
                XCTAssertEqual("\(Controls.opt(v.read(s))),\(Controls.opt(v.readTime(s))),\(Controls.ints(v.choices(s)))", Controls.s(e), "\(id) \(name)")
            }
            XCTAssertEqual("\(Controls.opt(v.read(.empty))),\(Controls.opt(v.readTime(.empty))),\(Controls.ints(v.choices(.empty)))", Controls.s(reads.last!))
        }
        print("controls parity: \(checked) variant probes")
    }

    func testScooterPowerState() {
        for run in Controls.json["power"] as! [[String: Any]] {
            let p = ScooterPowerState()
            var loggedOff = false
            for step in run["steps"] as! [[Any]] {
                let now = Int64(step[0] as! Int), text = step[1] as! String
                let t = text.split(separator: " ").map(String.init)
                var got: String
                switch t[0] {
                case "start": p.start(now); got = "start"
                case "reset": p.reset(); got = "reset"
                case "frame": got = "frame \(t[1]) \(p.frame(Int(t[1])!, now))"
                default:
                    let b = t[1...5].map { $0 == "true" }, pushedNow = t[10] == "true"
                    let r = p.verdict(now, simulation: b[0], ready: b[1], armed: b[2], statusFresh: b[3], charging: b[4])
                    let l = ScooterPowerState.logged(loggedOff, r, pushedNow: pushedNow)
                    if l == .switchedOff { loggedOff = true } else if l != .none { loggedOff = false }
                    got = "verdict \(t[1...5].joined(separator: " ")) \(r) \(p.awaitingPush(r, armed: b[2])) \(p.shownOff(r)) "
                        + "\(ScooterPowerState.shownOff(r, !b[4])) \(pushedNow) \(l.rawValue)"
                }
                XCTAssertEqual(got, text)
                XCTAssertEqual(p.pushed, step[2] as! Bool); XCTAssertEqual(p.lastPush, Int64(step[3] as! Int))
            }
        }
        for line in Controls.json["powerStatic"] as! [String] {
            let t = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            func d(_ s: String) -> Double? { s == "null" ? nil : s == "NaN" ? .nan : Double(s)! }
            switch t[0] {
            case "armed": XCTAssertEqual("\(ScooterPowerState.armed(t[1] == "true", t[2] == "true"))", t[3])
            case "charging":
                XCTAssertEqual("\(ScooterPowerState.charging(d(t[1]), Int64(t[2])!, d(t[3]), Int64(t[4])!))", t[5], line)
            default:
                XCTAssertEqual("\(ScooterPowerState.usableWhileOff(t[0])),\(ScooterPowerState.parkedWaivedWhileOff(t[0]))", "\(t[1]),\(t[2])")
            }
        }
    }

    func testKeepOnCharging() {
        final class Memory: KeepOnCharging.Store {
            var notes: [String: KeepOnCharging.Note] = [:]
            func read(_ profile: String) -> KeepOnCharging.Note? { notes[profile] }
            func write(_ profile: String, _ note: KeepOnCharging.Note?) { notes[profile] = note }
        }
        func note(_ n: KeepOnCharging.Note?) -> String { n.map { $0.encode().joined(separator: " ") } ?? "null" }
        var steps = 0
        for run in Controls.json["keepOn"] as! [[String: Any]] {
            let store = Memory(), k = KeepOnCharging(store: store)
            for step in run["steps"] as! [[String: Any]] {
                let mono = Int64(step["mono"] as! Int), wall = Int64(step["wall"] as! Int), connection = step["connection"] as! Int
                var got = ""
                switch step["op"] as! String {
                case "step":
                    let f = step["facts"] as! [Any]
                    var facts = KeepOnCharging.Facts()
                    facts.profile = f[0] as? String; facts.connected = f[1] as! Bool; facts.connection = f[2] as! Int; facts.enabled = f[3] as! Bool
                    facts.confirmed = f[4] as! Bool; facts.writable = f[5] as! Bool; facts.charging = f[6] as? Bool; facts.locked = f[7] as? Bool
                    facts.value = f[8] as? Int; facts.finished = f[9] as! Bool
                    let s = k.step(facts, mono, wall)
                    got = "\(s.action.rawValue) \(s.target) \(s.event.rawValue)"
                case "raised": got = k.raised(step["ok"] as! Bool).rawValue
                case "restored": got = k.restored(step["ok"] as! Bool, step["connection"] as! Int, mono, wall).rawValue
                case "rider": k.riderChanged(step["profile"] as? String, step["charging"] as? Bool, wall)
                case "forget": k.forget(step["profile"] as? String)
                default: k.dropped()
                }
                XCTAssertEqual(got, step["result"] as! String)
                let after = "\(note(store.read("a")))|\(note(store.read("b")))|\(Controls.opt(k.riderValue("a")))|\(k.writing)|"
                    + "\(k.holdsSleep("a", connection, mono))|\(k.holdEnd("a"))"
                XCTAssertEqual(after, step["after"] as! String)
                steps += 1
            }
        }
        func b(_ s: String) -> Bool? { s == "null" ? nil : s == "true" }
        func i(_ s: String) -> Int? { s == "null" ? nil : Int(s)! }
        for line in Controls.json["keepOnStatic"] as! [String] {
            let t = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            switch t[0] {
            case "suggest":
                let m: Double? = t[7] == "null" ? nil : t[7] == "NaN" ? .nan : Double(t[7])!
                XCTAssertEqual("\(KeepOnCharging.suggest(t[1] == "true", t[2] == "true", t[3] == "true", b(t[4]), b(t[5]), i(t[6]), m))", t[8], line)
            case "finished": XCTAssertEqual("\(KeepOnCharging.finished(b(t[1]), i(t[2]), i(t[3])))", t[4], line)
            case "hours": XCTAssertEqual("\(KeepOnCharging.hours(Int(t[1])!)),\(KeepOnCharging.lockValue(Int(t[1])!))", "\(t[2]),\(t[3])")
            default: XCTAssertEqual("\(KeepOnCharging.tipMayShow(t[1] == "null" ? nil : t[1], t[2] == "true"))", t[3], line)
            }
        }
        for c in Controls.json["keepOnNotes"] as! [[String: Any]] {
            var unique: [String] = []
            for f in c["fields"] as! [String] where !unique.contains(f) { unique.append(f) }
            XCTAssertEqual(note(KeepOnCharging.Note.decode(unique)), c["expect"] as! String)
        }
        print("controls parity: \(steps) KeepOnCharging steps")
    }

    func testLineupSimulatorAndSettings() {
        let lineup = Controls.json["lineup"] as! [String: Any]
        XCTAssertEqual(ScooterModels.all(), lineup["all"] as! [String])
        XCTAssertEqual(ScooterModels.series.map { "\($0.name)|\($0.about)|\($0.models.joined(separator: ","))" }, lineup["series"] as! [String])
        for c in lineup["search"] as! [[String: Any]] {
            XCTAssertEqual(ScooterModels.search(c["query"] as? String).joined(separator: ","), c["expect"] as! String)
        }
        for c in lineup["exact"] as! [[String: Any]] {
            let t = c["text"] as! String, choice = ScooterModels.Choice.typedName(t)
            XCTAssertEqual("\(Controls.opt(ScooterModels.exact(t)))|\(ScooterModels.fold(t))|\(ScooterModels.typed(t))|\(choice.source.rawValue)|"
                           + "\(choice.name)|\(choice.known)", c["expect"] as! String)
        }
        let entries = SimulatorModels.entries.map { e -> String in
            let f = SimulatorModels.facts(e.descriptor)
            return "\(e.pid)|\(Controls.opt(e.region))|\(e.name)|\(e.label)|\(SimulatorModels.shortLabel(e))|\(f[0]),\(f[1]),\(f[2])|"
                + Controls.ints(SimulatorModels.driveModes(e.descriptor))
        }
        XCTAssertEqual(entries, Controls.json["simulator"] as! [String])
        var finds: [String] = []
        for pid in [nil, "", "2547", "24182", "25462", "39991", "11111"] as [String?] {
            for region in [nil, "US", "DE", "ES", "JP", "XX"] as [String?] {
                finds.append("\(Controls.opt(pid))|\(Controls.opt(region))|\(SimulatorModels.find(pid, region).label)")
            }
        }
        XCTAssertEqual(finds, Controls.json["simulatorFind"] as! [String])
        for line in Controls.json["settingsRows"] as! [String] {
            let t = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            switch t[0] {
            case "const":
                XCTAssertEqual([SettingsRows.minHeightDp, SettingsRows.padDp, SettingsRows.valueMaxDp, SettingsRows.valueGapDp, SettingsRows.chevronDp],
                               t[1...].map { Int($0)! })
            case "language": XCTAssertEqual(SettingsRows.languageIndex(Int(t[1])!, Int(t[2])!), Int(t[3])!)
            case "room":
                let a = Float(t[1])!, b = Float(t[2])!
                XCTAssertEqual(SettingsRows.valueRoom(300, a, 10, b), Float(t[3])!)
                XCTAssertEqual(SettingsRows.valueRoom(a, b, -1, 23), Float(t[4])!)
            case "beside": XCTAssertEqual("\(SettingsRows.valueBeside(Float(t[1])!, Float(t[2])!))", t[3])
            default: XCTAssertEqual(SettingsChange.of(t[1] == "null" ? nil : t[1]), Int(t[2])!, line)
            }
        }
    }

    /// settingsByteIsAcceleration per model, and what a 0x70's byte 1 then shows (BleController.feed sets it first).
    func testSettingsByteIsAcceleration() {
        for c in Controls.json["acceleration"] as! [[String: Any]] {
            let d = DeviceDescriptor.of(serial: c["serial"] as? String, advertisedPid: c["pid"] as? String,
                                        advertisedWallMs: (c["pid"] as! String).isEmpty ? 0 : 1)
            let flag = ModelRegistry.settingsByteIsAcceleration(d)
            var shown = ""
            for mode in [2, 3, 5, 11] {
                let t = Telemetry()
                t.setSettingsByteIsAcceleration(flag)
                var data = Hex.bytes((Controls.json["statuses"] as! [String: String])["unlocked"]!)!
                data[2] = UInt8(mode)
                t.accept(cmd: 0x70, dataWithStatus: data, elapsedMs: 100)
                shown += "\(mode)=\(Controls.opt(t.metric("driving_mode")?.value))/\(Controls.opt(t.metric("settings_mode_raw")?.value));"
            }
            XCTAssertEqual("\(flag)|\(shown)", c["expect"] as! String, "\(c)")
        }
    }

    private func firstValue(_ d: CapabilityResolver.Decision) -> Int {
        if let last = d.values.last { return last }
        return d.variant?.min ?? 1
    }
}
