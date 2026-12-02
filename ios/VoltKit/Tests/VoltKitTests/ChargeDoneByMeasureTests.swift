// ChargeDoneByMeasure (ScooterService's Charge done by measuring paths) on the simulated scooter: offered only for a
// charge Volt did not see begin on the stock pack model, armed once the age is known, never silent when it can't arm.
import Foundation
import XCTest
@testable import VoltKit

final class ChargeDoneByMeasureTests: XCTestCase {
    final class Env: ChargeDoneByMeasure.Environment {
        var usable = true, profileId = "owner-A", notificationsAllowed = true, visible = false, stockPackModel = true
        var progressValue: ChargeProgressTracker.Progress? = ChargeProgressTracker.Progress(30, 50, false, false)
        var nowWall: Int64 = 0, nowMono: Int64 = 5_000_000
        var ops: [ChargeScheduleController.Op] = []
        func progress(_ profile: String, _ mono: Int64) -> ChargeProgressTracker.Progress? { progressValue }
        func measured(_ op: ChargeScheduleController.Op) { ops.append(op) }
    }
    func rig() -> (ChargeScheduleSimulator, Env, ChargeDoneByMeasure, [ChargeDoneByMeasure.Notice]) {
        let s = ChargeScheduleSimulator()
        s.c.scope = "owner-A"; s.c.ready = true; s.c.linked = true; s.c.generation = 1; s.c.now = 1_792_472_400_000; s.c.zone = TimeZone(identifier: "America/Boise")!
        s.c.charging = 1; s.c.enabled = 0; s.c.soc = 50; s.c.target = 100; s.c.estimateMinutes = 120; s.c.sampleMs = 1
        let env = Env(); env.nowWall = s.c.now
        return (s, env, ChargeDoneByMeasure(controller: s.controller, driver: s, environment: env), [])
    }

    func testMeasuresThenArmsWhenTheAgeIsKnown() {
        var (s, env, m, notices) = rig(); m.notice = { notices.append($0) }
        XCTAssertTrue(m.offered()); XCTAssertTrue(m.start()); XCTAssertTrue(m.measuring()); XCTAssertEqual(m.minutesLeft(), 12)
        XCTAssertFalse(m.offered(), "one window at a time")
        env.nowMono += 60_000; m.update(); XCTAssertTrue(m.measuring() && s.writes.isEmpty, "waiting while the age is unknown")
        env.progressValue = ChargeProgressTracker.Progress(30, 50, false, true); env.nowMono += 30_000; m.update()
        XCTAssertTrue(m.arming()); XCTAssertEqual(s.writes, ["clock"])
        s.reply(true); s.reply(true); s.c.enabled = 1; s.reply(true)
        XCTAssertFalse(m.measuring()); XCTAssertTrue(s.controller.view().doneByEnabled)
        let v = s.controller.view()
        XCTAssertEqual(notices, [.armed(measured: true, startWallMs: v.startWallMs, doneByWallMs: v.doneByWallMs, confirmedStart: v.startWallMs)])
        XCTAssertEqual(env.ops, [.measureStart, .measureArm])
    }

    func testNotOfferedOrNotSet() {
        var (s, env, m, notices) = rig(); m.notice = { notices.append($0) }
        env.progressValue = ChargeProgressTracker.Progress(30, 50, true, false); XCTAssertFalse(m.offered(), "a charge Volt saw begin needs no window")
        env.progressValue = ChargeProgressTracker.Progress(30, 50, false, false); env.stockPackModel = false; XCTAssertFalse(m.offered(), "only the stock pack model")
        env.stockPackModel = true; env.notificationsAllowed = false; XCTAssertFalse(m.offered()); env.notificationsAllowed = true
        s.c.charging = 0; XCTAssertFalse(m.offered(), "no charger, no plan"); s.c.charging = 1
        XCTAssertTrue(m.start()); s.c.charging = 0; m.update()
        XCTAssertEqual(notices, [.notSet(.chargingStopped)]); XCTAssertTrue(s.writes.isEmpty); XCTAssertEqual(env.ops, [.measureStart, .measureNotSet])
        XCTAssertTrue({ s.c.charging = 1; return m.start() }()); m.cancel(); XCTAssertFalse(m.measuring()); XCTAssertEqual(notices.count, 1, "Stop measuring is silent")
    }

    func testScheduleNowArmsCautiously() {
        var (s, _, m, notices) = rig(); m.notice = { notices.append($0) }
        XCTAssertTrue(m.start()); m.scheduleNow(); XCTAssertTrue(m.arming())
        s.reply(true); s.reply(false)
        XCTAssertEqual(notices, [.result(TextCatalog.string("charging_schedule_start_not_confirmed"))]); XCTAssertFalse(m.measuring())
    }

    /// Volt closing with a window arming (#710 review): the controller is cancelled first (no answer), then the window is
    /// finished and the owner told it closed; a late confirmation then arms nothing and says nothing.
    func testClosedWhileArming() {
        var (s, _, m, notices) = rig(); m.notice = { notices.append($0) }
        XCTAssertTrue(m.start()); m.scheduleNow(); XCTAssertTrue(m.arming()); s.reply(true)
        s.controller.cancel(.serviceEnded); m.close()
        XCTAssertEqual(notices, [.closed]); XCTAssertFalse(m.measuring())
        s.reply(true); XCTAssertEqual(notices, [.closed]); XCTAssertEqual(s.writes.count, 2); XCTAssertTrue(s.writes[1].hasPrefix("time "))
        m.close(); XCTAssertEqual(notices, [.closed], "closing again says nothing")
        // Closing with a window open (not arming) is said too; with none, nothing.
        var (_, _, open, said) = rig(); open.notice = { said.append($0) }
        XCTAssertTrue(open.start()); open.close(); XCTAssertEqual(said, [.closed])
    }

    /// On screen, a confirmed start is the short "start sent" line; a start that passed during its confirmation is not.
    func testStartSentOnScreenOnly() {
        var (s, env, m, notices) = rig(); m.notice = { notices.append($0) }; env.visible = true
        XCTAssertTrue(m.start()); m.scheduleNow(); s.reply(true); s.reply(true); s.c.enabled = 1; s.reply(true)
        XCTAssertEqual(notices, [.startSent(startWallMs: s.controller.view().startWallMs)])
    }
}

