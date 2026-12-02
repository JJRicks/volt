// The brief's failure modes for scheduled charging, each as its own check on the simulated scooter (the golden scripts in
// ChargeScheduleParityTests show the same against Java step by step): nothing is sent on load, no operation stays busy or
// is reported done without its confirmation, a second tap never interleaves writes, a zone or offset change mid-operation
// interrupts it, and a newer Android's record loads as Java loads it.
import Foundation
import XCTest
@testable import VoltKit

final class ChargeScheduleSafetyTests: XCTestCase {
    typealias K = ChargeScheduleController
    let T0: Int64 = 1_792_472_400_000 // 2026-10-20T05:00:00Z, 11 PM in Boise
    let nine: Int64 = 1_792_508_400_000 // 2026-10-20T15:00:00Z, 9 AM in Boise

    func simulator() -> ChargeScheduleSimulator {
        let s = ChargeScheduleSimulator()
        s.c.scope = "owner-A"; s.c.ready = true; s.c.generation = 1; s.c.now = T0; s.c.zone = TimeZone(identifier: "America/Boise")!
        s.c.charging = 1; s.c.enabled = 0; s.c.soc = 79; s.c.target = 100; s.c.estimateMinutes = 90; s.c.sampleMs = 100_000
        return s
    }
    /// A Volt-armed manual record for 9 AM, as another phone (or a backup) would carry it.
    var armedRecord: String {
        "5|1|480|\(nine)|\(nine / 1000 - 6 * 3600)|\(nine + 86_400_000)|\(T0)|100.0|0.0|false|\(nine)|0|-1.0|79.0|0|0|0|-1.0|0|-1|-1|0|-1.0|false|0|0|0|0|-1|false"
    }

    func testNeverSendsOnLoad() {
        // Restored from another phone, a start ahead, a start long passed, another scooter's record, a newer Android's
        // record, a running test the process lost: load, look and reconcile under many readings; nothing is ever sent.
        let records: [(String, String)] = [("owner-A", armedRecord), ("owner-B", armedRecord),
                                           ("owner-A", armedRecord.replacingOccurrences(of: "5|1|", with: "6|1|")),
                                           ("owner-A", armedRecord.replacingOccurrences(of: "|0|0|0|0|-1|false", with: "|\(T0)|\(T0 + 120_000)|0|1|-1|false"))]
        for (scope, record) in records {
            for later: Int64 in [0, 3_600_000, 10 * 3_600_000, 30 * 3_600_000] {
                for charging in [nil, 0, 1] as [Int?] {
                    let s = simulator(); s.saved[scope] = record
                    s.c.now = T0 + later; s.c.charging = charging; s.c.enabled = 1; s.c.wireStart = nine / 1000 - 6 * 3600
                    for step in 0..<6 {
                        if step == 3 { s.recreate() }
                        if step == 4 { s.c.scope = scope == "owner-A" ? "owner-B" : "owner-A" }
                        if step == 5 { s.c.wireStart = nine / 1000 - 5 * 3600; s.c.soc = 100 }
                        s.controller.observe(); _ = s.controller.view(); _ = s.controller.diagnostics(); _ = s.controller.takeUnshownMissed()
                        _ = s.controller.startStillPlanned(scope, nine)
                    }
                    XCTAssertEqual(s.writes, [], "\(scope) +\(later) charging \(String(describing: charging))")
                    XCTAssertFalse(s.controller.busy())
                }
            }
        }
    }

    func testNoOperationStaysBusyOrClaimsAnUnconfirmedChange() {
        // The answer never comes; the link then drops: released, answered once as interrupted.
        var answers: [String?] = []
        let s = simulator(); s.controller.setDoneEnabled(true, { answers.append($0) })
        XCTAssertTrue(s.controller.busy()); s.reply(true); s.drop()
        s.c.ready = false; s.c.linked = false; s.controller.observe()
        XCTAssertFalse(s.controller.busy()); XCTAssertEqual(answers.count, 1); XCTAssertNotNil(answers[0])
        XCTAssertFalse(s.controller.view().doneByEnabled)
        // The service ends while a write waits: released, never answered, and a late reply does nothing.
        let ended = simulator(); var none: [String?] = []
        ended.controller.setManualStart(nine, { none.append($0) }); ended.controller.cancel(.serviceEnded)
        XCTAssertFalse(ended.controller.busy()); ended.reply(true); XCTAssertEqual(ended.writes, ["clock"]); XCTAssertEqual(none.count, 0)
        // A confirmation that arrives after the link changed is not taken as done.
        let late = simulator(); var said: [String?] = []
        late.controller.setDoneEnabled(true, { said.append($0) }); late.reply(true); late.reply(true)
        late.c.generation = 2; late.c.enabled = 1; late.reply(true)
        XCTAssertEqual(said, [TextCatalog.string("charging_schedule_connection_changed")]); XCTAssertFalse(late.controller.view().doneByEnabled)
    }

    func testSecondTapNeverInterleaves() {
        let s = simulator(); var answers: [String?] = []
        s.controller.setDoneEnabled(true, { answers.append($0) })
        s.controller.setManualEnabled(true, { answers.append($0) }); s.controller.setManualStart(nine, { answers.append($0) })
        s.controller.setDoneTime(9, 0, { answers.append($0) }); XCTAssertNotNil(s.controller.startTest { _ in })
        XCTAssertEqual(s.writes, ["clock"]); XCTAssertEqual(answers.count, 3); XCTAssertFalse(s.writes.contains("OVERLAP"))
        XCTAssertTrue(answers.allSatisfy { $0 == TextCatalog.string("common_wait_current_change") })
    }

    func testZoneAndOffsetChangesInterrupt() {
        for change in 0..<2 {
            let s = simulator(); let j = Journal(); s.controller.journal(j); var answers: [String?] = []
            if change == 1 { s.c.now = 1_762_070_340_000 } // 2025-11-02T07:59:00Z, a minute before Boise falls back
            s.controller.setManualStart(change == 0 ? nine : 1_762_095_600_000, { answers.append($0) })
            if change == 0 { s.c.zone = TimeZone(identifier: "America/Denver")! } else { s.c.now += 120_000 }
            s.reply(true)
            XCTAssertEqual(s.writes, ["clock"], "nothing more is sent"); XCTAssertEqual(answers.count, 1)
            XCTAssertEqual(j.ops.last, change == 0 ? "MANUAL_TIME INTERRUPTED TIME_ZONE_CHANGED" : "MANUAL_TIME INTERRUPTED UTC_OFFSET_CHANGED")
        }
    }

    func testNewerRecordLoadsAsJavaLoadsIt() {
        // Java loads a record it can't read as a fresh one and leaves the saved text alone until a change is saved.
        let s = simulator(); let newer = armedRecord.replacingOccurrences(of: "5|1|", with: "6|1|") + "|more"
        s.saved["owner-A"] = newer; s.c.target = 80
        let v = s.controller.view(); s.controller.observe()
        XCTAssertFalse(v.manualEnabled); XCTAssertEqual(v.doneByMinuteOfDay, 480); XCTAssertEqual(s.saved["owner-A"], newer)
    }

    final class Journal: ChargeScheduleController.Journal {
        var ops: [String] = []
        func saved(_ scope: String, _ record: ChargeScheduleController.Diagnostics) {}
        func operation(_ scope: String, _ op: K.Op, _ result: K.Result, _ why: K.Interruption?, _ durationMs: Int64, _ testWallMs: Int64, _ testOutcome: ChargeScheduleTest.Outcome?) {
            ops.append("\(op.rawValue) \(result.rawValue)" + (why.map { " \($0.rawValue)" } ?? ""))
        }
    }
}
