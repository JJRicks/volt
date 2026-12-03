// Ports of tests/LockTapQueueTest.java and tests/HubRoutesTest.java (HubRoutesTest's moreSections part tests Android's
// More screen, which the iPhone doesn't have).
import Foundation
import XCTest
@testable import VoltKit

final class LockTapQueueTests: XCTestCase {
    private let open = LockTapQueue.Gate.open, wait = LockTapQueue.Gate.wait, refuse = LockTapQueue.Gate.refuse

    func testEarlyTapWaitsThenSendsOnce() {
        let q = LockTapQueue()
        XCTAssertTrue(q.request(confirmed: false, target: true, now: 1000))
        XCTAssertEqual(q.shown(false), true); XCTAssertTrue(q.waiting)
        XCTAssertEqual(q.step(now: 1100, ready: true, confirmed: false, lockPending: false, gate: wait), .none)
        XCTAssertEqual(q.shown(false), true)
        XCTAssertEqual(q.step(now: 1400, ready: true, confirmed: false, lockPending: false, gate: wait), .none)
        XCTAssertEqual(q.step(now: 1600, ready: true, confirmed: false, lockPending: false, gate: open), .send)
        q.sent()
        XCTAssertEqual(q.step(now: 1700, ready: true, confirmed: false, lockPending: true, gate: open), .none)
        XCTAssertEqual(q.shown(false), true)
        XCTAssertEqual(q.step(now: 1900, ready: true, confirmed: true, lockPending: false, gate: open), .none)
        XCTAssertFalse(q.waiting); XCTAssertEqual(q.shown(true), true)
        XCTAssertNil(q.takeFailure())
    }

    func testOpenGateSendsAtOnce() {
        let q = LockTapQueue()
        q.request(confirmed: true, target: false, now: 0)
        XCTAssertEqual(q.step(now: 0, ready: true, confirmed: true, lockPending: false, gate: open), .send)
    }

    func testNoConfirmationPutsBackWithAReasonOnce() {
        let q = LockTapQueue()
        q.request(confirmed: false, target: true, now: 0); _ = q.step(now: 0, ready: true, confirmed: false, lockPending: false, gate: open); q.sent()
        XCTAssertEqual(q.step(now: 3000, ready: true, confirmed: false, lockPending: false, gate: open), .revert)
        XCTAssertFalse(q.waiting); XCTAssertEqual(q.shown(false), false)
        XCTAssertTrue(q.takeFailure()?.contains("didn't confirm") ?? false)
        XCTAssertNil(q.takeFailure())
    }

    func testNeverSentAfterTheHold() {
        var q = LockTapQueue()
        q.request(confirmed: false, target: true, now: 0)
        XCTAssertEqual(q.step(now: LockTapQueue.holdMs, ready: true, confirmed: false, lockPending: false, gate: wait), .none)
        XCTAssertEqual(q.step(now: LockTapQueue.holdMs + 1, ready: true, confirmed: false, lockPending: false, gate: wait), .revert)
        XCTAssertTrue(q.takeFailure()?.contains("wasn't ready") ?? false)
        q = LockTapQueue(); q.request(confirmed: false, target: true, now: 0)
        XCTAssertEqual(q.step(now: 4999, ready: true, confirmed: false, lockPending: false, gate: wait), .none)
        XCTAssertEqual(q.step(now: 6000, ready: true, confirmed: false, lockPending: false, gate: open), .revert)
        XCTAssertTrue(q.takeFailure()?.contains("wasn't ready") ?? false)
    }

    func testRefusingGateSendsSoTheGateExplains() {
        let q = LockTapQueue(); q.request(confirmed: false, target: true, now: 0)
        XCTAssertEqual(q.step(now: 10, ready: true, confirmed: false, lockPending: false, gate: refuse), .send)
        q.refused()
        XCTAssertFalse(q.waiting); XCTAssertEqual(q.shown(false), false)
    }

    func testLostConnectionCancelAndNoState() {
        var q = LockTapQueue(); q.request(confirmed: true, target: false, now: 0)
        XCTAssertEqual(q.step(now: 100, ready: false, confirmed: true, lockPending: false, gate: wait), .revert)
        XCTAssertTrue(q.takeFailure()?.contains("Connection lost") ?? false)
        q = LockTapQueue(); q.request(confirmed: false, target: true, now: 0)
        XCTAssertTrue(q.request(confirmed: false, target: false, now: 100)); XCTAssertFalse(q.waiting)
        XCTAssertEqual(q.step(now: 200, ready: true, confirmed: false, lockPending: false, gate: open), .none)
        q = LockTapQueue(); q.request(confirmed: false, target: true, now: 0)
        XCTAssertEqual(q.step(now: 50, ready: true, confirmed: true, lockPending: false, gate: wait), .none)
        XCTAssertFalse(q.waiting); XCTAssertNil(q.takeFailure())
        XCTAssertFalse(LockTapQueue().request(confirmed: nil, target: true, now: 0))
        XCTAssertFalse(LockTapQueue().request(confirmed: true, target: true, now: 0))
        q = LockTapQueue(); q.request(confirmed: false, target: true, now: 0)
        _ = q.step(now: 0, ready: true, confirmed: false, lockPending: false, gate: open); q.sent()
        XCTAssertFalse(q.request(confirmed: false, target: false, now: 10)); XCTAssertEqual(q.shown(false), true)
    }

    func testGateMapping() {
        func gate(_ a: Bool, _ r: CapabilityResolver.Reason, off: Bool = false, _ p: Bool) -> LockTapQueue.Gate {
            LockTapQueue.gate(availableOnceIdle: a, reasonOnceIdle: r, switchedOff: off, otherWritePending: p)
        }
        XCTAssertEqual(gate(true, .none, false), open)
        XCTAssertEqual(gate(true, .none, true), wait)
        XCTAssertEqual(gate(false, .noMotionReport, true), wait)
        XCTAssertEqual(gate(false, .statusStale, false), wait)
        XCTAssertEqual(gate(false, .moving, true), refuse); XCTAssertEqual(gate(false, .warningActive, true), refuse)
        XCTAssertEqual(gate(false, .moving, false), refuse)
        let off = CapabilityResolver.offReason
        XCTAssertEqual(gate(false, off, off: true, false), refuse); XCTAssertEqual(gate(false, off, off: true, true), refuse)
        XCTAssertEqual(gate(false, .noMotionReport, off: false, false), wait)
        XCTAssertEqual(gate(true, .none, off: false, false), open)
        let q = LockTapQueue(); q.request(confirmed: false, target: true, now: 0)
        XCTAssertEqual(q.step(now: 10, ready: true, confirmed: false, lockPending: false, gate: gate(false, off, off: true, false)), .send)
        q.refused()
        XCTAssertFalse(q.waiting)
        XCTAssertEqual(q.step(now: 1000, ready: true, confirmed: false, lockPending: false, gate: open), .none)
    }

    func testHardRefusalDropsTheTapNow() {
        var q = LockTapQueue(); q.request(confirmed: false, target: true, now: 0)
        XCTAssertEqual(q.reject("Stop before locking"), .revert); XCTAssertFalse(q.waiting)
        XCTAssertEqual(q.takeFailure(), "Stop before locking")
        XCTAssertEqual(q.step(now: 1000, ready: true, confirmed: false, lockPending: false, gate: open), .none)
        q = LockTapQueue(); q.request(confirmed: false, target: true, now: 0)
        _ = q.step(now: 0, ready: true, confirmed: false, lockPending: false, gate: open); q.sent()
        XCTAssertEqual(q.reject("x"), .none); XCTAssertTrue(q.waiting)
    }
}

final class HubRoutesTests: XCTestCase {
    func testEveryCatalogIdLeadsExactlyOneWay() {
        for entry in QuickAccessActions.catalog() {
            let page = HubRoutes.pageFor(entry.id), sheet = HubRoutes.sheetFor(entry.id)
            let action = HubRoutes.actions.contains(entry.id) || entry.id.hasPrefix(QuickAccessActions.featurePrefix)
            XCTAssertEqual((page != nil ? 1 : 0) + (sheet != nil ? 1 : 0) + (action ? 1 : 0), 1, entry.id)
            if let page { XCTAssertTrue(HubPages.all.contains(page) && page == HubPages.canonical(page), entry.id) }
        }
        for (id, _) in HubRoutes.pages { XCTAssertNotNil(QuickAccessActions.find(id), id) }
        for id in HubRoutes.sheets + HubRoutes.actions { XCTAssertNotNil(QuickAccessActions.find(id), id) }
        for id in QuickAccessActions.defaultIds { XCTAssertTrue(HubRoutes.pageFor(id) != nil || HubRoutes.sheetFor(id) != nil, id) }
        XCTAssertNil(HubRoutes.pageFor(nil)); XCTAssertNil(HubRoutes.pageFor("bogus")); XCTAssertNil(HubRoutes.pageFor("more:Security"))
        for id in [nil, "bogus", "section:Security", "section:Profile"] as [String?] { XCTAssertNil(HubRoutes.sheetFor(id)) }
    }

    func testPagesAndSheets() {
        let expected: [(String, String)] = [("controls", HubPages.search), ("stats", HubPages.data), ("rides", HubPages.ride),
                                            ("section:Security", HubPages.security), ("more:App", HubPages.settings),
                                            ("more:Scooters", HubPages.settingsScooters), ("more:Lab", HubPages.serviceExperimental),
                                            ("more:Data", HubPages.dataStorage), ("more:About", HubPages.settingsAbout)]
        for (id, page) in expected { XCTAssertEqual(HubRoutes.pageFor(id), page, id) }
        XCTAssertEqual(HubRoutes.pages.count, expected.count)
        let kept: [(String, String)] = [("lights", "Lights"), ("section:Ride", "Ride"), ("section:Battery", "Battery"),
                                        ("section:Line lights", "Line lights"), ("section:Star lights", "Star lights"),
                                        ("section:Dashboard & sound", "Dashboard & sound")]
        for (id, sheet) in kept { XCTAssertEqual(HubRoutes.sheetFor(id), sheet, id); XCTAssertNil(HubRoutes.pageFor(id), id) }
        XCTAssertEqual(HubRoutes.sheets.count, kept.count)
        for id in ["stats", "rides"] { XCTAssertTrue(HubPages.subjects.contains(HubRoutes.pageFor(id)!), id) }
    }

    func testFeatures() {
        var security = 0
        for f in ScooterCommands.catalog() {
            XCTAssertEqual(HubRoutes.forFeature(f, lab: true), HubPages.serviceExperimental, f.key)
            if f.sensitive || f.key == "proximity_key" {
                security += 1
                XCTAssertEqual(HubRoutes.forFeature(f, lab: false), HubPages.security, f.key)
                XCTAssertNotNil(QuickAccessActions.find(QuickAccessActions.featurePrefix + f.key), f.key)
            } else {
                XCTAssertNil(HubRoutes.forFeature(f, lab: false), f.key)
            }
        }
        XCTAssertGreaterThan(security, 0)
        XCTAssertEqual(HubRoutes.forFeature(ScooterCommands.feature("proximity_key"), lab: false), HubPages.security)
        XCTAssertNil(HubRoutes.forFeature(nil, lab: false))
    }
}

/// Port of tests/HubPagesTest.java's tree, legacy, subjects and hub parts (the rest tests Android's dock, More screen,
/// connection line and drawn icons, which the iPhone builds its own way).
final class HubPagesTests: XCTestCase {
    func testTree() {
        XCTAssertEqual(HubPages.all.first, HubPages.home)
        XCTAssertEqual(Set(HubPages.all).count, HubPages.all.count)
        XCTAssertNil(HubPages.parent(HubPages.home)); XCTAssertEqual(HubPages.depth(HubPages.home), 0)
        let id = try! NSRegularExpression(pattern: "^[a-z][a-z0-9]*(\\.[a-z][a-z0-9]*)*$")
        for page in HubPages.all {
            XCTAssertNotNil(id.firstMatch(in: page, range: NSRange(page.startIndex..., in: page)), page)
            XCTAssertTrue(HubPages.known(page) && HubPages.canonical(page) == page, page)
            var at: String? = page, steps = 0
            while let a = at, a != HubPages.home, steps <= HubPages.all.count { at = HubPages.parent(a); steps += 1 }
            XCTAssertEqual(at, HubPages.home, page)
            let path = HubPages.path(page)
            XCTAssertTrue(path.first == HubPages.home && path.last == page, page)
            XCTAssertTrue(HubPages.depth(page) == path.count - 1 && HubPages.depth(page) <= 2, page)
            for i in 1..<max(1, path.count) { XCTAssertEqual(HubPages.parent(path[i]), path[i - 1], page) }
            if page != HubPages.home { XCTAssertTrue(HubPages.known(HubPages.parent(page)), page) }
            if let dot = page.firstIndex(of: ".") { XCTAssertEqual(HubPages.parent(page), String(page[..<dot]), page) }
            XCTAssertTrue(HubPages.all.contains(HubPages.subjectOf(page)), page)
        }
        XCTAssertEqual(HubPages.subjectOf(HubPages.batteryModes), HubPages.battery)
        XCTAssertEqual(HubPages.subjectOf(HubPages.home), HubPages.home)
        XCTAssertFalse(HubPages.known(nil) || HubPages.known("") || HubPages.known("Stats"))
        XCTAssertEqual(HubPages.path("nowhere"), [HubPages.home]); XCTAssertEqual(HubPages.depth(nil), 0)
        XCTAssertNil(HubPages.parent("nowhere"))
    }

    func testLegacy() {
        XCTAssertEqual(HubPages.canonical("home"), HubPages.home)
        XCTAssertEqual(HubPages.canonical("stats"), HubPages.data)
        XCTAssertEqual(HubPages.canonical("rides"), HubPages.ride)
        XCTAssertEqual(HubPages.canonical("more"), HubPages.settings)
        XCTAssertEqual(HubPages.canonical("controls"), HubPages.controls)
        for id in [nil, "bogus", ""] as [String?] { XCTAssertEqual(HubPages.canonical(id), HubPages.home) }
        XCTAssertEqual(HubPages.canonical("scooter"), HubPages.home); XCTAssertFalse(HubPages.known(HubPages.scooter))
        for legacy in ["home", "stats", "controls", "rides", "more", "scooter"] { XCTAssertLessThanOrEqual(HubPages.depth(HubPages.canonical(legacy)), 1, legacy) }
    }

    func testSubjectsAndHub() {
        XCTAssertEqual(HubPages.subjects.count, 7)
        var icons = Set<String>()
        for subject in HubPages.subjects {
            XCTAssertEqual(HubPages.parent(subject), HubPages.home, subject)
            let icon = HubPages.icon(subject)
            XCTAssertTrue(!icon.isEmpty && icon != "home", subject)
            icons.insert(icon)
        }
        XCTAssertEqual(icons.count, HubPages.subjects.count)
        XCTAssertEqual(HubPages.icon(HubPages.settings), "gear"); XCTAssertEqual(HubPages.icon(HubPages.search), "search")
        XCTAssertEqual(HubPages.icon(HubPages.serviceMaintenance), HubPages.icon(HubPages.service))
        XCTAssertEqual([HubPages.battery, HubPages.controls, HubPages.lights, HubPages.service].map { HubPages.icon($0) }, ["bolt", "bars", "bulb", "wrench"])
        for page in HubPages.all where page != HubPages.home { XCTAssertEqual(HubPages.parent(HubPages.subjectOf(page)), HubPages.home, page) }
        for page in [HubPages.settings, HubPages.search] {
            XCTAssertEqual(HubPages.parent(page), HubPages.home); XCTAssertFalse(HubPages.subjects.contains(page))
        }
    }
}
