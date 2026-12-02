// Replays ios/Parity/charge-schedule-v1.json (tests/ParityExportChargeSchedule.java) against VoltKit's
// ChargeScheduleController: every script step's writes, answers, confirmed starts, journal, test results, view and saved
// records (byte for byte); plan() and nextOccurrence() across zones; every saved record Java decodes; Double.toString;
// ChargeScheduleText; and the enums saved by ordinal, so a change to Java's lists fails here. Every comparison is exact.
import Foundation
import XCTest
@testable import VoltKit

enum ChargeScheduleParity {
    typealias K = ChargeScheduleController
    static func load() throws -> [String: Any] { try Parity.load("charge-schedule-v1.json") }

    static func view(_ v: K.View) -> [String] {
        func o<T>(_ x: T?) -> String { x.map { "\($0)" } ?? "null" }
        let m = v.missed.map { "\($0.doneBy),\($0.test),\($0.shown),\($0.startWallMs),\($0.soc),\($0.armedSoc)" } ?? "null"
        return ["\(v.manualEnabled)", "\(v.doneByEnabled)", "\(v.busy)", "\(v.chargerConnected)", "\(v.busySinceMs)", o(v.busyManualTarget), m,
                "\(v.doneByMinuteOfDay)", "\(v.startWallMs)", "\(v.manualStartWallMs)", "\(v.doneByWallMs)", o(v.manualBlockedReason),
                o(v.manualTimeBlockedReason), o(v.doneByBlockedReason), o(v.timeBlockedReason), o(v.testBlockedReason), v.status,
                o(v.testPhase?.rawValue), "\(v.testStartWallMs)", v.lastTest.rawValue, o(v.lastTestOffsetSeconds)]
    }
    static func testResult(_ r: K.TestResult) -> String {
        func o<T>(_ x: T?) -> String { x.map { "\($0)" } ?? "null" }
        return "\(r.outcome.rawValue),\(r.startWallMs),\(o(r.offsetSeconds)),\(r.paused),\(r.scheduleOff),\(o(r.failure)),\(o(r.cleanup))"
    }
    static func set(_ c: inout K.Context, _ key: String, _ v: String) {
        let none = v == "null"
        switch key {
        case "scope": c.scope = v
        case "ready": c.ready = JavaText.parseBoolean(v)
        case "linked": c.linked = JavaText.parseBoolean(v)
        case "settingsLive": c.settingsLive = JavaText.parseBoolean(v)
        case "wholeHours": c.wholeHours = JavaText.parseBoolean(v)
        case "statusStale": c.statusStale = JavaText.parseBoolean(v)
        case "generation": c.generation = Int(v)!
        case "now": c.now = Int64(v)!
        case "mono": c.mono = Int64(v)!
        case "sampleMs": c.sampleMs = Int64(v)!
        case "charging": c.charging = none ? nil : Int(v)!
        case "enabled": c.enabled = none ? nil : Int(v)!
        case "wireStart": c.wireStart = none ? nil : Int64(v)!
        case "soc": c.soc = none ? nil : JavaText.parseDouble(v)!
        case "target": c.target = none ? nil : JavaText.parseDouble(v)!
        case "estimateMinutes": c.estimateMinutes = none ? nil : JavaText.parseDouble(v)!
        case "timeReason": c.timeReason = none ? nil : v
        case "toggleReason": c.toggleReason = none ? nil : v
        case "estimateUnavailableReason": c.estimateUnavailableReason = none ? nil : v
        case "zone": c.zone = TimeZone(identifier: v)!
        default: XCTFail("Unknown context field \(key)")
        }
    }

    /// One replay of a script: the simulator plus what the Java Rig records beside it.
    final class Run {
        let sim = ChargeScheduleSimulator()
        var results: [String?] = [], heard: [Int64] = [], tests: [String] = [], allWrites: [String] = []
        var k: K { sim.controller }

        func lastTime() -> (Int64, Int64) {
            let write = allWrites.last { $0.hasPrefix("time ") }!.split(separator: " ")
            return (Int64(write[1])!, Int64(write[2])!)
        }
        func resolve(_ raw: [String]) -> [String] {
            var out = raw
            for i in 1..<max(out.count, 1) {
                switch out[i] {
                case "WIRE", "TWIRE": let (wall, offset) = lastTime(); out[i] = "\(wall / 1000 + offset)"
                case "START": out[i] = "\(k.view().startWallMs)"
                case "TSTART": out[i] = "\(k.view().testStartWallMs)"
                case "MONO_AT_START": out[i] = "\(sim.c.mono + (k.view().testStartWallMs - sim.c.now))"
                default: break
                }
            }
            return out
        }
        /// Runs one step; nil when the step answers nothing.
        func step(_ s: [String]) -> Any? {
            let done: (String?) -> Void = { [unowned self] in results.append($0) }
            let confirmed: (Int64) -> Void = { [unowned self] in heard.append($0) }
            switch s[0] {
            case "set": for i in stride(from: 1, to: s.count, by: 2) { set(&sim.c, s[i], s[i + 1]) }
            case "advance":
                let ms = Int64(s[1])!; sim.c.now += ms; sim.c.sampleMs += ms; if sim.c.mono > 0 { sim.c.mono += ms }
            case "seed": sim.saved[s[1]] = s[2]
            case "recreate": sim.recreate()
            case "journal": k.journal(sim)
            case "doneOn": k.setDoneEnabled(true, done, confirmed: confirmed)
            case "doneOff": k.setDoneEnabled(false, done, confirmed: confirmed)
            case "doneTime": k.setDoneTime(Int(s[1])!, Int(s[2])!, done, confirmed: confirmed)
            case "manualOn": k.setManualEnabled(true, done, confirmed: confirmed)
            case "manualOff": k.setManualEnabled(false, done, confirmed: confirmed)
            case "manualStart": k.setManualStart(Int64(s[1])!, done, confirmed: confirmed)
            case "turnOffMissed": k.turnOffMissed(done)
            case "missedShown": k.missedShown()
            case "acknowledgeMissed": k.acknowledgeMissed()
            case "takeUnshownMissed": return k.takeUnshownMissed().map { "\($0.doneBy),\($0.test),\($0.shown),\($0.startWallMs),\($0.soc),\($0.armedSoc)" } ?? "null"
            case "startTest": return k.startTest { [unowned self] in tests.append(testResult($0)) } ?? "null"
            case "cancelTest": k.cancelTest()
            case "observe": k.observe()
            case "view": return view(k.view())
            case "diagnostics": return k.diagnostics()?.line ?? "null"
            case "stillPlanned": return "\(k.startStillPlanned(s[1], Int64(s[2])!))"
            case "cancel": if s.count > 1 { k.cancel(K.Interruption(rawValue: s[1])!) } else { k.cancel() }
            case "reply", "replySent":
                if !sim.pending { sim.writes.append("NO_PENDING") } else { sim.reply(s[1] == "true", frameSent: s[0] == "replySent") }
            case "drop": sim.drop()
            default: XCTFail("Unknown step \(s[0])")
            }
            return nil
        }
    }
}

final class ChargeScheduleParityTests: XCTestCase {
    typealias K = ChargeScheduleController

    func testScriptsMatchJava() throws {
        let json = try ChargeScheduleParity.load()
        var steps = 0
        for script in json["scripts"] as! [[String: Any]] {
            let name = script["name"] as! String
            let run = ChargeScheduleParity.Run()
            for (index, step) in (script["steps"] as! [[String: Any]]).enumerated() {
                let expected = step["do"] as! [String]
                let raw = step["raw"] as? [String] ?? expected
                let s = run.resolve(raw)
                let at = "\(name) step \(index) \(s.prefix(3).joined(separator: " "))"
                XCTAssertEqual(s, expected, at)
                run.sim.writes = []; run.sim.journal = []; run.results = []; run.heard = []; run.tests = []
                let value = run.step(s)
                run.allWrites += run.sim.writes
                XCTAssertEqual(run.sim.writes, step["writes"] as! [String], "writes: \(at)")
                XCTAssertEqual(run.results, (step["results"] as! [Any]).map { $0 as? String }, "results: \(at)")
                XCTAssertEqual(run.heard, (step["heard"] as! [NSNumber]).map(\.int64Value), "heard: \(at)")
                XCTAssertEqual(run.sim.journal, step["journal"] as! [String], "journal: \(at)")
                XCTAssertEqual(run.tests, step["tests"] as! [String], "tests: \(at)")
                if let expect = step["value"] {
                    if let list = expect as? [String] { XCTAssertEqual(value as? [String], list, "value: \(at)") }
                    else { XCTAssertEqual(value as? String, expect as? String, "value: \(at)") }
                } else { XCTAssertNil(value, at) }
                XCTAssertEqual(run.k.busy(), step["busy"] as! Bool, "busy: \(at)")
                XCTAssertEqual(run.k.testing(), step["testing"] as! Bool, "testing: \(at)")
                let store = (step["store"] as! [[String]]).map { [$0[0], $0[1]] }
                XCTAssertEqual(run.sim.saved.sorted { $0.key < $1.key }.map { [$0.key, $0.value] }, store, "store: \(at)")
                steps += 1
            }
        }
        XCTAssertGreaterThan(steps, 500)
    }

    func testPlansMatchJava() throws {
        let json = try ChargeScheduleParity.load()
        var checked = 0
        for item in json["plans"] as! [[String: Any]] {
            let zone = TimeZone(identifier: item["zone"] as! String)!
            let now = (item["now"] as! NSNumber).int64Value, minute = item["minute"] as! Int
            let at = "\(item["zone"]!) \(now) minute \(minute)"
            if let plans = item["plans"] as? [String] {
                let next = try? K.nextOccurrence(now, minute, zone)
                XCTAssertEqual(next, (item["next"] as? NSNumber)?.int64Value, "next: \(at)")
                XCTAssertEqual(ChargeScheduleClock.offsetMs(zone, now), (item["offset"] as! NSNumber).int64Value, "offset: \(at)")
                var got: [String] = []
                for est in [1.0, 45.5, 90.0, 333.3, 600.0] { for whole in [false, true] {
                    if let p = try? K.plan(now, minute, est, zone, whole) {
                        got.append("\(JavaText.double(est)) \(whole) \(p.deadlineWallMs) \(p.startWallMs) \(p.offsetSeconds) \(p.startNow)")
                    } else { got.append("\(JavaText.double(est)) \(whole) invalid") }
                } }
                XCTAssertEqual(got, plans, at)
            } else {
                let est = Parity.double(item["estimate"])!
                let p = try? K.plan(now, minute, est, zone, false)
                XCTAssertEqual(p.map { "\($0.deadlineWallMs) \($0.startWallMs) \($0.offsetSeconds) \($0.startNow)" } ?? "invalid", item["plan"] as? String, at)
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 400)
    }

    func testRecordsMatchJava() throws {
        let json = try ChargeScheduleParity.load()
        var checked = 0
        for item in json["records"] as! [[String: Any]] {
            if let encoded = item["encoded"] as? String, item["double"] != nil {
                let s = K.State(); s.estimate = Parity.double(item["double"])!
                XCTAssertEqual(K.encode(s), encoded, "Double.toString of \(s.estimate)")
            } else {
                let text = item["text"] as? String
                XCTAssertEqual(K.encode(K.decode(text)), item["encoded"] as! String, "decode \(text ?? "null")")
                XCTAssertEqual(K.diagnostics(text).line, item["diagnostics"] as! String, "diagnostics \(text ?? "null")")
                XCTAssertEqual(K.diagnostics(text, generation: 7).line, item["live"] as! String, "live diagnostics \(text ?? "null")")
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 50)
    }

    func testTextsMatchJava() throws {
        let json = try ChargeScheduleParity.load()
        for item in json["texts"] as! [[String: Any]] {
            XCTAssertEqual(ChargeScheduleText.shown(item["id"] as? String), item["shown"] as? String)
        }
    }

    /// The enums Android saves by ordinal or reports by name: a change to Java's lists fails here.
    func testEnumsMatchJava() throws {
        let json = try ChargeScheduleParity.load()
        let enums = json["enums"] as! [String: [String]]
        XCTAssertEqual(K.Outcome.allCases.map(\.rawValue), enums["Outcome"])
        XCTAssertEqual(K.Op.allCases.map(\.rawValue), enums["Op"])
        XCTAssertEqual(K.Result.allCases.map(\.rawValue), enums["Result"])
        XCTAssertEqual(K.Interruption.allCases.map(\.rawValue), enums["Interruption"])
        XCTAssertEqual(ChargeScheduleTest.Outcome.allCases.map(\.rawValue), enums["TestOutcome"])
        XCTAssertEqual(ChargeScheduleTest.Phase.allCases.map(\.rawValue), enums["TestPhase"])
        for (i, o) in K.Outcome.allCases.enumerated() { XCTAssertEqual(o.ordinal, i); XCTAssertEqual(K.Outcome(ordinal: i), o) }
        XCTAssertNil(K.Outcome(ordinal: K.Outcome.allCases.count))
    }
}
