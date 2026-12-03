// Replays maintenance reminders' golden cases (ios/Parity/maintenance-v1.json, from tests/ParityExportMaintenance.java):
// every script step by step through MaintenanceKeeper, with the stored document's exact text, each reminder's status
// and texts, the lists, the notices owed and the bookkeeping; then the manual table and the number texts. Doubles are
// compared as Java's Double.toString text, so they match exactly.
import Foundation
import XCTest
@testable import VoltKit

final class MaintenanceParityTests: XCTestCase {
    private func json() throws -> [String: Any] { try Parity.load("maintenance-v1.json") }

    private final class Prefs: MaintenanceKeeper.Storage {
        var values: [String: String] = [:]
        func read(_ key: String) -> String? { values[key] }
        func write(_ key: String, _ value: String) { values[key] = value }
        func remove(_ key: String) { values[key] = nil }
    }

    private final class Poster: MaintenanceNotify.Poster {
        var log: [String] = []
        func post(_ scope: String, _ due: [MaintenancePolicy.Reminder]) { log.append("post " + scope + " " + due.map(\.id).joined(separator: ",")) }
        func cancel(_ scope: String) { log.append("cancel " + scope) }
    }

    private func d(_ v: Double) -> String { v.isNaN ? "NaN" : ChargeJava.double(v) }
    private func none(_ t: String) -> String? { t == "-" ? nil : t }
    private func name(_ t: String) -> String? { t == "-" ? nil : t.replacingOccurrences(of: "_", with: " ") }
    private func km(_ t: String) -> Double? { t == "-" ? nil : Double(t) }
    private func raw(_ t: String) -> Double { t == "NaN" ? .nan : Double(t)! }

    func testScripts() throws {
        let scripts = try XCTUnwrap(try json()["scripts"] as? [[String: Any]])
        XCTAssertEqual(scripts.count, 8)
        var steps = 0
        for script in scripts {
            let label = script["name"] as! String
            let zone = TimeZone(identifier: script["zone"] as! String)!
            let prefs = Prefs(), poster = Poster()
            let keeper = MaintenanceKeeper(prefs)
            var scope = ""
            var clock: Int64 = 1_772_000_000_000   // the exporter's T0
            for step in script["steps"] as! [[String: Any]] {
                steps += 1
                let line = step["step"] as! String
                let p = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
                var result = ""
                poster.log = []
                switch p[0] {
                case "scope": scope = p[1]
                case "at": clock = Int64(p[1])!
                case "on":
                    let on = p[1] == "1"; clock = Int64(p[2])!
                    keeper.update(scope) { $0.on = on }
                case "add":
                    let task = none(p[1]) ?? "", nm = name(p[2]) ?? "", k = km(p[3])
                    let days = Int(p[4])!, months = Int(p[5])!, notify = p[6] == "1", base = Int64(p[7])!, r = raw(p[8]), now = Int64(p[9])!
                    clock = now
                    var why = "saved"
                    keeper.update(scope) { x in
                        let valid = self.addable(x, task: task, name: nm, km: k, days: days, months: months, base: base, now: now)
                        if !valid { why = "invalid"; return }
                        if let b = MaintenanceView.add(&x, task: task, name: nm, km: k, days: days, months: months, notify: notify,
                                                       baseWall: base, typedRawKm: r, nowWall: now) { why = b.rawValue }
                    }
                    result = why
                case "obs":
                    let wall = Int64(p[3])!; clock = wall
                    let o = keeper.observe(scope, raw(p[1]), Int(p[2])!, wall)
                    result = o.map { $0.kind.rawValue + " " + d($0.addedKm) } ?? "off"
                case "done":
                    let id = p[1], doneWall = Int64(p[2])!, r = raw(p[3]), now = Int64(p[4])!; clock = now
                    var why = "missing"
                    keeper.update(scope) { x in
                        guard let i = x.index(id) else { return }
                        let at = MaintenanceView.baseline(x.distance, r)
                        if at.kind != .ok { why = at.kind.rawValue; return }
                        MaintenancePolicy.markDone(&x.reminders[i], doneWall: doneWall, accKmThen: at.accKm, nowWall: now); why = "done"
                    }
                    result = why
                case "snooze":
                    let id = p[1], days = Int(p[2])!, now = Int64(p[3])!; clock = now
                    var why = "missing"
                    keeper.update(scope) { x in
                        guard let i = x.index(id) else { return }
                        let acc: Double = x.distance.everRead ? x.distance.accumulatedKm : .nan
                        why = MaintenancePolicy.snooze(&x.reminders[i], days: days, nowWall: now, accKmNow: acc, zone: zone) ? "snoozed" : "invalid"
                    }
                    result = why
                case "edit":
                    let id = p[1], task = none(p[2]) ?? "", nm = name(p[3]) ?? "", k = km(p[4])
                    let days = Int(p[5])!, months = Int(p[6])!, notify = p[7] == "1"
                    keeper.update(scope) { MaintenanceView.edit(&$0, id: id, task: task, name: nm, km: k, days: days, months: months, notify: notify) }
                case "del":
                    let id = p[1]
                    keeper.update(scope) { x in x.reminders.removeAll { $0.id == id } }
                case "check":
                    clock = Int64(p[2])!
                    result = MaintenanceNotify.check(keeper, scope, clock, zone, quiet: p[1] == "1", live: { true }, poster: poster) ? "true" : "false"
                case "job":
                    clock = Int64(p[1])!
                    result = MaintenanceNotify.replan(keeper, [scope], clock, zone, live: { true }, poster: poster) ? "true" : "false"
                case "flush": keeper.flush(scope)
                case "forget": keeper.forget(p[1])
                case "move":
                    let key = MaintenanceStore.key(scope)
                    if let v = prefs.values[key] { prefs.values[key] = MaintenanceStore.movedToAnotherScooter(key, v) }
                case "raw":
                    prefs.values[MaintenanceStore.key(scope)] = String(line.dropFirst(4)).replacingOccurrences(of: "\u{1}", with: " ")
                default: XCTFail(line)
                }
                let at = label + ": " + line
                XCTAssertEqual(result, step["result"] as? String, at)
                XCTAssertEqual(clock, (step["now"] as! NSNumber).int64Value, at)
                XCTAssertEqual(poster.log, step["notices"] as? [String], at)
                let stored: String? = MaintenanceKeeper.simulation(scope) ? nil : prefs.values[MaintenanceStore.key(scope)]
                XCTAssertEqual(stored, step["stored"] as? String, at)
                XCTAssertEqual(keeper.seen(scope), step["seen"] as? String, at)
                XCTAssertEqual(keeper.unwritten(scope), step["unwritten"] as? Bool, at)
                let s = keeper.load(scope)
                XCTAssertEqual(MaintenanceStore.encode(s), step["encoded"] as? String, at)
                let sum = MaintenanceView.summary(s, clock, zone)
                XCTAssertEqual("\(sum.on) \(sum.total) \(sum.due) \(sum.soon) " + MaintenanceView.rowValue(sum), step["summary"] as? String, at)
                XCTAssertEqual(MaintenanceView.dueNow(s, clock, zone).map(\.id), step["dueNow"] as? [String], at)
                XCTAssertEqual(MaintenanceView.comingUp(s, clock, zone).map(\.id), step["comingUp"] as? [String], at)
                XCTAssertEqual(MaintenanceNotify.needsJob(s, clock), step["needsJob"] as? Bool, at)
                let expected = step["reminders"] as! [[String: Any]]
                XCTAssertEqual(s.reminders.count, expected.count, at)
                for (r, e) in zip(s.reminders, expected) {
                    let st = MaintenanceView.status(s, r, clock, zone)
                    let who = at + " " + r.id
                    XCTAssertEqual(r.id, e["id"] as? String, who)
                    XCTAssertEqual(MaintenanceView.name(r), e["name"] as? String, who)
                    XCTAssertEqual(st.state.rawValue, e["state"] as? String, who)
                    XCTAssertEqual(d(st.fraction), e["fraction"] as? String, who)
                    XCTAssertEqual(d(st.kmLeft), e["kmLeft"] as? String, who)
                    XCTAssertEqual(st.dueWall, (e["dueWall"] as! NSNumber).int64Value, who)
                    XCTAssertEqual(st.daysLeft, e["daysLeft"] as? Int, who)
                    XCTAssertEqual(d(MaintenanceView.dueOdometer(s, st)), e["dueOdometer"] as? String, who)
                    XCTAssertEqual(MaintenanceView.distanceNote(s.distance, r, clock).rawValue, e["note"] as? String, who)
                    var texts: [String] = []
                    for units in ["mi", "km", "dual"] {
                        texts.append(MaintenanceView.interval(r, units))
                        texts.append(MaintenanceView.left(r, st, units, clock) { "W\($0)" })
                    }
                    XCTAssertEqual(texts, e["text"] as? [String], who)
                    let history = MaintenanceView.history(r).map { "\($0.type) \($0.wall) " + d($0.kmSincePreviousDone) + " " + MaintenanceView.eventName($0.type) }
                    XCTAssertEqual(history, e["history"] as? [String], who)
                }
                let odo = s.distance.hasBaseline ? MaintenanceView.odometer(s.distance.lastRawKm, "dual") : ""
                XCTAssertEqual(odo, step["odometer"] as? String, at)
            }
        }
        XCTAssertGreaterThan(steps, 150)
    }

    /// Java's create throws for out-of-range values; the Swift port returns nil. The add sheet never offers them.
    private func addable(_ x: MaintenanceStore.Settings, task: String, name: String, km: Double?, days: Int, months: Int, base: Int64, now: Int64) -> Bool {
        var r = MaintenancePolicy.Reminder()
        r.id = "probe"; r.task = task; r.name = MaintenancePolicy.cut(name); r.km = km; r.days = days; r.months = months
        r.baseWall = min(base, now); r.baseAccKm = 0
        return MaintenancePolicy.valid(r)
    }

    func testManualTableIsAndroids() throws {
        let j = try json()
        XCTAssertEqual(j["tasks"] as? [String], MaintenanceDefaults.tasks.map { $0 + " " + MaintenanceView.taskName($0) })
        let table = try XCTUnwrap(j["table"] as? [[String: Any]])
        XCTAssertEqual(table.count, MaintenanceDefaults.table.count, "Android's table changed: port the new lines")
        for (i, e) in zip(MaintenanceDefaults.table, table) {
            let spec = MaintenanceDefaults.spec(i)
            let suggestion = MaintenanceView.suggestion(i)
            XCTAssertEqual(i.model, e["model"] as? String)
            XCTAssertEqual(i.task, e["task"] as? String, i.model)
            XCTAssertEqual(i.km.map { d($0) } ?? "-", e["km"] as? String, i.model)
            XCTAssertEqual(i.days, e["days"] as? Int, i.model)
            XCTAssertEqual(i.months, e["months"] as? Int, i.model)
            XCTAssertEqual(MaintenanceView.source(i.source), e["source"] as? String, i.model)
            XCTAssertEqual(MaintenanceView.interval(suggestion, "mi") + " | " + MaintenanceView.interval(suggestion, "km"), e["interval"] as? String)
            let specText = spec.map { $0.instruction.rawValue + " | " + MaintenanceView.instruction($0.instruction) + " | " + MaintenanceView.specValue($0) } ?? "-"
            XCTAssertEqual(specText, e["spec"] as? String, i.model + " " + i.task)
        }
        for line in try XCTUnwrap(j["models"] as? [String]) {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            let r = MaintenanceDefaults.forModel(parts[0])
            XCTAssertEqual(r.kind.rawValue + "|\(r.intervals.count)", parts[1] + "|" + parts[2], line)
        }
        XCTAssertEqual(MaintenanceDefaults.sheetKeys, j["sheetKeys"] as? [String])
        var numbers: [String] = []
        for v in [0, 0.04, 0.05, 0.95, 1, 1.25, 12.5, 99.94, 99.96, 100.4, 160.9344, 482.8032, 999.5, 1234.5678, 1609.344, 123456.7, -3.25] {
            for units in ["mi", "km", "dual"] {
                numbers.append(MaintenanceView.distance(v, units) + " | " + MaintenanceView.odometer(v, units) + " | " + MaintenanceView.editNumber(v))
            }
        }
        XCTAssertEqual(numbers, j["numbers"] as? [String])
    }
}
