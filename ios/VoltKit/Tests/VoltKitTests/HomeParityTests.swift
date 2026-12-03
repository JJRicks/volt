// Replays Clean Home's golden cases (ios/Parity/home-v1.json, from tests/ParityExportHome.java): the page tree and
// routes, every HubSummaries decision with its English words, the Quick access catalogue and Clean's own actions with
// their defaults (tables and every model) and saved form, QuickActionLayout's and CleanHeaderFit's rules over grids,
// and LockTapQueue over scripted taps. Floats are compared as Java's Float.toString text, doubles by their bits.
import Foundation
import XCTest
@testable import VoltKit

final class HomeParityTests: XCTestCase {
    private func json() throws -> [String: Any] { try Parity.load("home-v1.json") }
    private func list(_ s: String, _ separator: String) -> [String] {
        s.isEmpty ? [] : s.components(separatedBy: separator)
    }
    private func b(_ v: Bool) -> String { v ? "true" : "false" }
    private func f(_ v: Float) -> String { JavaFloat.string(v) }
    private func n(_ v: Int?) -> String { v.map(String.init) ?? "null" }

    /// The exporter's width per character: capitals 9, spaces 3.5, lower case 7, the rest 7.5.
    private func width(_ text: String) -> Float {
        var w: Float = 0
        for c in text { w += c.isUppercase ? 9 : c == " " ? 3.5 : c.isLowercase ? 7 : 7.5 }
        return w
    }
    private func scaled(_ text: String, _ scale: Float) -> Float { width(text) * scale }

    func testPages() throws {
        let j = try json()
        XCTAssertEqual(j["all"] as? String, HubPages.all.joined(separator: " "))
        XCTAssertEqual(j["subjects"] as? String, HubPages.subjects.joined(separator: " "))
        let pages = try XCTUnwrap(j["pages"] as? [[String: Any]])
        XCTAssertEqual(pages.count, HubPages.all.count + 7)
        for p in pages {
            let id = p["id"] as? String
            let label = id ?? "nil"
            XCTAssertEqual(HubPages.known(id), p["known"] as? Bool, label)
            XCTAssertEqual(HubPages.canonical(id), p["canonical"] as? String, label)
            XCTAssertEqual(HubPages.parent(id), p["parent"] as? String, label)
            XCTAssertEqual(HubPages.path(id).joined(separator: " "), p["path"] as? String, label)
            XCTAssertEqual(HubPages.depth(id), p["depth"] as? Int, label)
            XCTAssertEqual(HubPages.subjectOf(id), p["subject"] as? String, label)
            XCTAssertEqual(HubPages.appPage(id), p["app"] as? Bool, label)
            XCTAssertEqual(HubPages.icon(id), p["icon"] as? String, label)
            XCTAssertEqual(HubPages.title(id), p["title"] as? String, label)
            XCTAssertEqual(HubPages.shortTitle(id), p["short"] as? String, label)
        }
    }

    func testRoutes() throws {
        let j = try json()
        for r in try XCTUnwrap(j["routes"] as? [[String: Any]]) {
            let id = r["id"] as! String
            XCTAssertEqual(HubRoutes.pageFor(id), r["page"] as? String, id)
            XCTAssertEqual(HubRoutes.sheetFor(id), r["sheet"] as? String, id)
        }
        let features = try XCTUnwrap(j["forFeature"] as? [[String: Any]])
        XCTAssertEqual(features.map { $0["key"] as! String }, ScooterCommands.catalog().map(\.key))
        for r in features {
            let key = r["key"] as! String
            let feature = ScooterCommands.feature(key)
            XCTAssertEqual(HubRoutes.forFeature(feature, lab: true), r["lab"] as? String, key)
            XCTAssertEqual(HubRoutes.forFeature(feature, lab: false), r["plain"] as? String, key)
        }
    }

    func testSummaries() throws {
        let s = try XCTUnwrap(try json()["summaries"] as? [String: Any])
        var checked = 0
        for c in s["lights"] as! [[String: Any]] {
            let l = HubSummaries.lights(autoOffered: c["offered"] as! Bool, tailLight: c["tail"] as? Int, autoSensor: c["auto"] as? Int)
            XCTAssertEqual(l?.rawValue, c["result"] as? String, "\(c)")
            XCTAssertEqual(l.map { HubSummaryText.lights($0) }, c["words"] as? String, "\(c)")
            checked += 1
        }
        for c in s["battery"] as! [[String: Any]] {
            let bt = HubSummaries.battery(limitOffered: c["offered"] as! Bool, limit: c["limit"] as? Int, level: c["level"] as? Int,
                                          charging: c["charging"] as? Bool)
            if let bt {
                XCTAssertEqual("\(bt.percent) \(b(bt.limit)) \(b(bt.charging))", c["result"] as? String, "\(c)")
                XCTAssertEqual(HubSummaryText.battery(bt), c["words"] as? String, "\(c)")
            } else {
                XCTAssertTrue(c["result"] is NSNull, "\(c)")
            }
            checked += 1
        }
        for c in s["card"] as! [[String: Any]] {
            let state = HubSummaries.card(charging: c["charging"] as? Bool, levelLive: c["live"] as! Bool, limit: c["limit"] as? Int)
            XCTAssertEqual(state?.rawValue, c["result"] as? String, "\(c)")
            checked += 1
        }
        for c in s["health"] as! [[String: Any]] {
            XCTAssertEqual(HubSummaries.health(Parity.double(c["number"]), live: c["live"] as! Bool), c["result"] as? Int, "\(c)")
            checked += 1
        }
        for c in s["temperature"] as! [[String: Any]] {
            let r = HubSummaries.packTemperature(Parity.double(c["number"]), live: c["live"] as! Bool)
            XCTAssertEqual(r?.bitPattern, Parity.double(c["result"])?.bitPattern, "\(c)")
            checked += 1
        }
        for c in s["driveMode"] as! [[String: Any]] {
            let label = Telemetry.drivingModeLabel(productId: c["product"] as! Int, code: Parity.double(c["code"]))
            XCTAssertEqual(label, c["label"] as? String, "\(c)")
            XCTAssertEqual(HubSummaries.driveMode(label), c["mode"] as? String, "\(c)")
            checked += 1
        }
        for c in s["controls"] as! [[String: Any]] {
            XCTAssertEqual(HubSummaryText.controls(mode: c["mode"] as! String, cruiseOn: c["cruise"] as! Bool), c["words"] as? String)
            checked += 1
        }
        for c in s["security"] as! [[String: Any]] {
            let sec = HubSummaries.security(pin: c["pin"] as? Bool, proximity: c["proximity"] as? Bool)
            XCTAssertEqual(sec.map { HubSummaryText.security($0) }, c["words"] as? String, "\(c)")
            checked += 1
        }
        for c in s["service"] as! [[String: Any]] {
            XCTAssertEqual(HubSummaries.service(on: c["on"] as! Bool, due: c["due"] as! Int, soon: c["soon"] as! Int).rawValue, c["result"] as? String)
            checked += 1
        }
        for c in s["rescan"] as! [[String: Any]] {
            let r = HubSummaries.rescanRides(recording: c["recording"] as! Bool, ended: c["ended"] as! Bool, known: c["known"] as! Bool,
                                             sinceMs: Int64(c["since"] as! Int), everyMs: 30_000)
            XCTAssertEqual(r, c["result"] as? Bool, "\(c)")
            checked += 1
        }
        for c in s["takeFound"] as! [[String: Any]] {
            let r = HubSummaries.takeFoundRide(recording: c["recording"] as! Bool, ownEndMs: (c["own"] as? Int).map(Int64.init),
                                               foundEndMs: (c["found"] as? Int).map(Int64.init))
            XCTAssertEqual(r, c["result"] as? Bool, "\(c)")
            checked += 1
        }
        let w = s["words"] as! [String: String]
        XCTAssertEqual(HubSummaryText.serviceClear, w["clear"])
        XCTAssertEqual(HubSummaryText.data, w["data"])
        XCTAssertEqual(HubSummaryText.rideNone, w["rideNone"])
        XCTAssertEqual(HubSummaryText.rideRecording("12:34"), w["rideRecording"])
        XCTAssertEqual(HubSummaryText.rideLastToday("3.1 mi"), w["rideToday"])
        XCTAssertEqual(HubSummaryText.rideLastYesterday("3.1 mi"), w["rideYesterday"])
        XCTAssertEqual(HubSummaryText.rideLastOn("3.1 mi", "Nov 3"), w["rideOn"])
        XCTAssertGreaterThan(checked, 500)
    }

    func testQuickCatalogAndOwn() throws {
        let q = try XCTUnwrap(try json()["quick"] as? [String: Any])
        let catalog = q["catalog"] as! [[String: Any]]
        let entries = QuickAccessActions.catalog()
        XCTAssertEqual(entries.map(\.id), catalog.map { $0["id"] as! String })
        for (e, c) in zip(entries, catalog) {
            XCTAssertEqual(e.label, c["label"] as? String, e.id)
            XCTAssertEqual(e.shortLabel, c["short"] as? String, e.id)
            XCTAssertEqual(e.icon, c["icon"] as? String, e.id)
            XCTAssertEqual(e.group, c["group"] as? String, e.id)
            XCTAssertEqual(e.featureKey, c["feature"] as? String, e.id)
            XCTAssertEqual(e.directToggle, c["direct"] as? Bool, e.id)
        }
        for c in q["own"] as! [[String: Any]] {
            let e = try XCTUnwrap(HomeQuickActions.entry(c["id"] as? String))
            XCTAssertEqual(e.label, c["label"] as? String, e.id)
            XCTAssertEqual(e.shortLabel, c["short"] as? String, e.id)
            XCTAssertEqual(e.icon, c["icon"] as? String, e.id)
            XCTAssertEqual(e.group, c["group"] as? String, e.id)
        }
        let own = q["ownEntries"] as! [String]
        XCTAssertEqual(HomeQuickActions.ownEntries(chargeAlertsOffered: false).map(\.id).joined(separator: " "), own[0])
        XCTAssertEqual(HomeQuickActions.ownEntries(chargeAlertsOffered: true).map(\.id).joined(separator: " "), own[1])
        for c in q["known"] as! [[String: Any]] {
            guard let id = c["id"] as? String else { XCTAssertEqual(HomeQuickActions.known(nil), c["known"] as? Bool); continue }
            XCTAssertEqual(HomeQuickActions.known(id), c["known"] as? Bool, id)
            XCTAssertEqual(HomeQuickActions.startsRide(id, recording: false), c["starts"] as? Bool, id)
            XCTAssertEqual(HomeQuickActions.endsRide(id, recording: true), c["ends"] as? Bool, id)
        }
        XCTAssertEqual(HomeQuickActions.key("abc-1"), q["key"] as? String)
    }

    func testQuickDefaultsAndSavedForm() throws {
        let q = try XCTUnwrap(try json()["quick"] as? [String: Any])
        for c in q["defaults"] as! [[String: Any]] {
            let offered: Set<String>? = (c["offered"] as? String).map { Set(list($0, " ")) }
            let result = HomeQuickActions.defaults(chargeDoneOffered: c["done"] as! Bool, chargeAlertsOffered: c["alerts"] as! Bool,
                                                   controlOffered: offered.map { set in { set.contains($0) } })
            XCTAssertEqual(result.joined(separator: " "), c["result"] as? String, "\(c)")
        }
        let models = q["models"] as! [[String: Any]]
        XCTAssertGreaterThan(models.count, 30)
        for c in models {
            let pid = c["pid"] as! String
            let d = DeviceDescriptor.of(serial: nil, advertisedPid: pid, advertisedWallMs: pid.isEmpty ? 0 : 1)
            let doneBy = HomeQuickActions.controlOffered(d, "timed_charging") && HomeQuickActions.controlOffered(d, "charge_start")
            XCTAssertEqual(doneBy, c["doneBy"] as? Bool, pid)
            XCTAssertEqual(ChargeAlertPolicy.offered(d), c["alerts"] as? Bool, pid)
            XCTAssertEqual(HomeQuickActions.defaults(for: d).joined(separator: " "), c["result"] as? String, pid)
        }
        XCTAssertEqual(HomeQuickActions.defaults(for: nil).joined(separator: " "), q["noScooter"] as? String)
        for c in q["saved"] as! [[String: Any]] {
            let stored = c["stored"] as? String
            let defaults = (c["defaults"] as? String).map { list($0, " ") }
            XCTAssertEqual(HomeQuickActions.parse(stored)?.joined(separator: "|"), c["parsed"] as? String, "\(c)")
            XCTAssertEqual(HomeQuickActions.load(stored, defaults).joined(separator: " "), c["load"] as? String, "\(c)")
        }
        for c in q["encode"] as! [[String: Any]] {
            let ids = list(c["ids"] as! String, "|")
            XCTAssertEqual(HomeQuickActions.encode(ids), c["encoded"] as? String, "\(c)")
        }
    }

    private func ladder(_ s: String) -> [String?] { list(s, "|").map { $0 == "~" ? nil : $0 } }
    private func shown(_ l: [String?]) -> String { l.map { $0 ?? "~" }.joined(separator: "|") }
    private func shown(_ n: QuickActionLayout.Name) -> String { n.text.map { $0 + "@" + f(n.scale) } ?? "-" }
    private func state(_ s: QuickActionLayout.State) -> String {
        s.look.rawValue + (s.open ? " open" : "") + (s.dimmed ? ", dimmed" : "")
    }

    func testLayout() throws {
        let l = try XCTUnwrap(try json()["layout"] as? [String: Any])
        for c in l["columns"] as! [[String: Any]] {
            let w = Float(c["width"] as! String)!, count = c["count"] as! Int
            let columns = QuickActionLayout.columns(w, count)
            let column = QuickActionLayout.column(w, columns)
            XCTAssertEqual(columns, c["columns"] as? Int, "\(c)")
            XCTAssertEqual(f(column), c["column"] as? String, "\(c)")
            XCTAssertEqual(QuickActionLayout.circle(column), c["circle"] as? Int, "\(c)")
            XCTAssertEqual(f(QuickActionLayout.room(column)), c["room"] as? String, "\(c)")
        }
        let words = l["oneWordFirst"] as! [[String: Any]]
        let ladders: [[String?]] = words.map { ladder($0["in"] as! String) }
        for (c, lad) in zip(words, ladders) {
            XCTAssertEqual(shown(QuickActionLayout.oneWordFirst(lad)), c["out"] as? String, "\(c)")
        }
        XCTAssertEqual(QuickActionLayout.firstNames(", ", ladders), l["firstNames"] as? String)
        for c in l["name"] as! [[String: Any]] {
            let room = Float(c["room"] as! String)!
            XCTAssertEqual(shown(QuickActionLayout.name(room, scaled, ladder(c["ladder"] as! String))), c["name"] as? String, "\(c)")
        }
        let rows: [[Int]] = [[0, 1, 2, 3], [0, 6, 5, 7], [4, 9, 10, 11], [5, 5, 5, 5]]
        for c in l["names"] as! [[String: Any]] {
            let room = Float(c["room"] as! String)!
            let row: [[String?]?] = rows[c["row"] as! Int].map { ladders[$0] }
            let names = QuickActionLayout.names(room, scaled, row).map { shown($0) }.joined(separator: " | ")
            XCTAssertEqual(names, c["names"] as? String, "\(c)")
        }
        var looks: [String] = []
        for v in [nil, 0, 1, 2] as [Int?] { for live in [false, true] { looks.append("lock \(n(v)) \(b(live)) " + state(QuickActionLayout.lock(v, live: live))) } }
        for level in [nil, 0, 80] as [Int?] { for low in [nil, 20] as [Int?] { looks.append("alerts \(n(level)) \(n(low)) " + state(QuickActionLayout.alerts(level: level, low: low))) } }
        for v in [nil, 0, 1, 2] as [Int?] {
            for off in [nil, 0] as [Int?] {
                for live in [false, true] { looks.append("setting \(n(v)) \(n(off)) \(b(live)) " + state(QuickActionLayout.setting(v, off: off, live: live))) }
            }
        }
        for armed in [false, true] { for live in [false, true] { looks.append("schedule \(b(armed)) \(b(live)) " + state(QuickActionLayout.schedule(armed: armed, live: live))) } }
        XCTAssertEqual(looks, l["looks"] as? [String])
    }

    func testHeader() throws {
        let h = try XCTUnwrap(try json()["header"] as? [String: Any])
        for c in h["names"] as! [[String: Any]] {
            let row = Float(c["row"] as! String)!
            let room = CleanHeaderFit.nameRoomDp(row)
            XCTAssertEqual(f(room), c["room"] as? String, "\(c)")
            let name = CleanHeaderFit.name(c["text"] as? String, room, width)
            XCTAssertEqual("\(name.lines) \(f(name.scale)) \(b(name.clipped))", c["name"] as? String, "\(c)")
        }
        var rooms: [String] = []
        for buttons in -1...3 {
            rooms.append("\(buttons) \(CleanHeaderFit.buttonsDp(buttons)) \(f(CleanHeaderFit.nameRoomDp(300, buttons: buttons))) \(f(CleanHeaderFit.nameRoomDp(50, buttons: buttons)))")
        }
        XCTAssertEqual(rooms, h["rooms"] as? [String])
        var heights: [String] = []
        for status in [-5, 0, 17.5, 20] as [Float] {
            for name in [30, 48, 61.5, 90] as [Float] {
                heights.append("\(f(status)) \(f(name)) \(f(CleanHeaderFit.statusTargetDp(status))) \(f(CleanHeaderFit.nameRowDp(name))) \(f(CleanHeaderFit.heightDp(status, name)))")
            }
        }
        XCTAssertEqual(heights, h["heights"] as? [String])
        XCTAssertEqual(f(CleanHeaderFit.minScale()), h["minScale"] as? String)
    }

    func testOverviewReadings() throws {
        let r = try XCTUnwrap(try json()["readings"] as? [String: Any])
        XCTAssertEqual(HomeReadings.catalog.map { $0 + " " + (HomeReadings.group($0) ?? "null") }, r["catalog"] as? [String])
        XCTAssertEqual(HomeReadings.key(0, "p1") + " " + HomeReadings.key(1, "p1"), r["key"] as? String)
        var checked = 0
        for c in r["resolve"] as! [[String: Any]] {
            XCTAssertEqual(HomeReadings.resolve(c["first"] as? String, c["second"] as? String).joined(separator: " "), c["result"] as? String, "\(c)")
            checked += 1
        }
        let stored = [HomeReadings.key(0, "p1"): "voltage_v", HomeReadings.key(1, "p1"): "odometer_km", HomeReadings.key(0, "p2"): "driving_mode"]
        for c in r["load"] as! [[String: Any]] {
            let profile = c["profile"] as? String
            XCTAssertEqual(HomeReadings.load({ stored[$0] }, profile).joined(separator: " "), c["result"] as? String, "\(c)")
            XCTAssertEqual(HomeReadings.load(nil, profile).joined(separator: " "), c["noStore"] as? String, "\(c)")
        }
        for c in r["choose"] as! [[String: Any]] {
            let current = (c["current"] as? String).map { list($0, " ") }
            let result = HomeReadings.choose(current, c["slot"] as! Int, c["pick"] as? String)
            XCTAssertEqual(result.joined(separator: " "), c["result"] as? String, "\(c)")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 300)
    }

    private func flag(_ s: String) -> Bool? { s == "-" ? nil : s == "1" }

    func testLockTaps() throws {
        let t = try XCTUnwrap(try json()["lockTaps"] as? [String: Any])
        var gates: [String] = []
        for reason in CapabilityResolver.Reason.allCases {
            for available in [false, true] { for off in [false, true] { for pending in [false, true] {
                let g = LockTapQueue.gate(availableOnceIdle: available, reasonOnceIdle: reason, switchedOff: off, otherWritePending: pending)
                gates.append("\(reason.rawValue) \(b(available)) \(b(off)) \(b(pending)) \(g.rawValue)")
            } } }
        }
        XCTAssertEqual(gates, t["gates"] as? [String])
        let scripts = try XCTUnwrap(t["scripts"] as? [[[String: Any]]])
        XCTAssertEqual(scripts.count, 7)
        for script in scripts {
            let q = LockTapQueue()
            for step in script {
                let op = step["op"] as! String
                let p = op.components(separatedBy: " ")
                let result: String
                switch p[0] {
                case "req": result = b(q.request(confirmed: flag(p[1]), target: p[2] == "1", now: Int64(p[3])!, stoppedOnly: p.count > 4 && p[4] == "1"))
                case "step":
                    result = q.step(now: Int64(p[1])!, ready: p[2] == "1", confirmed: flag(p[3]), lockPending: p[4] == "1",
                                    gate: LockTapQueue.Gate(rawValue: p[5])!).rawValue
                case "sent": q.sent(); result = "-"
                case "sending": q.sending(p[1] == "1"); result = "-"
                case "refused": q.refused(); result = "-"
                case "reject": result = q.reject(p[1].replacingOccurrences(of: "_", with: " ")).rawValue
                case "still": result = q.untilStill(now: Int64(p[1])!, still: p[2] == "1", p[3].replacingOccurrences(of: "_", with: " ")).rawValue
                case "closed": result = q.stoppedGateClosed(stopped: p[1] == "1", p[2].replacingOccurrences(of: "_", with: " ")).rawValue
                case "take":
                    let kind = q.failureKind
                    let text = q.takeFailure()
                    result = (kind?.rawValue ?? "-") + " " + (text ?? "-")
                default: XCTFail(op); return
                }
                XCTAssertEqual(result, step["result"] as? String, op)
                XCTAssertEqual(q.waiting, step["waiting"] as? Bool, op)
                XCTAssertEqual(q.requestedTarget, step["target"] as? Bool, op)
                XCTAssertEqual(Int(q.requestedAt), step["at"] as? Int, op)
                XCTAssertEqual(q.stoppedOnly, step["stoppedOnly"] as? Bool, op)
                XCTAssertEqual(q.shown(false), step["shown0"] as? Bool, op)
            }
        }
    }
}
