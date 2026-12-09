// SetupWays (2.0.8, #994): Android's two builds replayed from ios/Parity/setup-v1.json ("setupWays", SetupWays.java's
// own answers for every combination), and the iPhone's build held to SetupWaysTest.everyCombination's rules, which are
// the owner-key safety rules: a new key leads only after "No, this is my first time" AND "No, Volt only", never after a
// refusal, with the warning card above it. Every comparison is exact.
import XCTest
@testable import VoltKit

final class SetupWaysTests: XCTestCase {
    private func cases() throws -> [String: Any] {
        try Parity.load("setup-v1.json")["setupWays"] as! [String: Any]
    }

    private func describe(_ ways: [SetupWays.Way]) -> [[String: Any]] {
        ways.map { ["route": $0.route, "detail": $0.detail.rawValue, "available": $0.available] }
    }

    private func same(_ a: [[String: Any]], _ b: [[String: Any]]) -> Bool {
        NSArray(array: a).isEqual(to: b)
    }

    // MARK: Android's rules, case by case

    func testRankMatchesJavaForEveryCombination() throws {
        let rows = try cases()["rank"] as! [[String: Any]]
        XCTAssertEqual(rows.count, 2 * 4 * 5 * 16, "GITHUB and PLAY, every answer, tick, version and refusal")
        for row in rows {
            let build = SetupWays.Build(rawValue: row["build"] as! String)!
            let r = SetupWays.rank(build, have: row["have"] as? String, navee: row["navee"] as? String,
                                   computer: row["computer"] as! Bool, cable: row["cable"] as! Bool,
                                   android11: row["android11"] as! Bool, newKeyRefused: row["refused"] as! Bool)
            let label = "\(row)"
            XCTAssertTrue(same(describe(r.best), row["best"] as! [[String: Any]]), "best " + label)
            XCTAssertTrue(same(describe(r.other), row["other"] as! [[String: Any]]), "other " + label)
            XCTAssertEqual(r.removeFromNaveeFirst, row["warning"] as! Bool, label)
            XCTAssertEqual(r.first, row["first"] as! String, label)
        }
    }

    func testQuestionsAndWordsMatchJava() throws {
        let c = try cases()
        for row in c["questions"] as! [[String: Any]] {
            let have = row["have"] as? String, navee = row["navee"] as? String
            XCTAssertEqual(SetupWays.asksNavee(have), row["asksNavee"] as! Bool, "\(row)")
            XCTAssertEqual(SetupWays.asksKit(have, navee), row["asksKit"] as! Bool, "\(row)")
            XCTAssertEqual(SetupWays.asksKit(.GITHUB, have, navee), row["asksKit"] as! Bool, "\(row)")
            XCTAssertEqual(SetupWays.keepsNavee(have, navee), row["keepsNavee"] as! String, "\(row)")
        }
        let words = c["words"] as! [[String: Any]]
        XCTAssertGreaterThan(words.count, 15)
        for row in words {
            let w = row["word"] as? String
            XCTAssertEqual(SetupWays.way(w), row["way"] as! String, "\(row)")
            XCTAssertEqual(SetupWays.shown(w), row["shown"] as! String, "\(row)")
            if let w { XCTAssertEqual(SetupWays.tag(w), row["tag"] as! String, "\(row)") }
            XCTAssertEqual(ConnectionReport.routeGroup(w), row["group"] as! String, "\(row)")
        }
        for row in c["routeGroups"] as! [[String: Any]] {
            XCTAssertEqual(ConnectionReport.routeGroup(row["route"] as? String), row["group"] as! String, "\(row)")
        }
        // The iPhone's own route word: kept by the record and tagged, where Android (no QR code) says unknown.
        XCTAssertEqual(SetupWays.way(SetupWays.QR), "qr")
        XCTAssertEqual(SetupWays.tag(SetupWays.QR), "setup_way_qr")
    }

    func testReportMatchesJava() throws {
        let rows = try cases()["report"] as! [[String: Any]]
        XCTAssertEqual(rows.count, 4 * 6 * 6)
        for row in rows {
            let m = SetupWays.report(way: row["way"] as? String, keepsNavee: row["keeps"] as? String, shown: row["shown"] as? String)
            let expected = row["report"] as! [String: Any]
            XCTAssertEqual(m.keys, Array(expected.keys).sorted { a, b in order(a) < order(b) }, "\(row)")
            for key in m.keys {
                switch m[key]! {
                case .bool(let b): XCTAssertEqual(b, expected[key] as? Bool, "\(row) \(key)")
                case .string(let s): XCTAssertEqual(s, expected[key] as? String, "\(row) \(key)")
                default: XCTFail("\(row) \(key)")
                }
            }
        }
    }

    private func order(_ key: String) -> Int { ["recorded", "way", "keeps_navee", "refusal_shown"].firstIndex(of: key) ?? 9 }

    // MARK: the iPhone's build, held to Android's rules

    private static let haves: [String?] = ["yes", "no", nil, "maybe"]
    private static let navees: [String?] = ["keep", "volt_only", "not_sure", nil, "Volt_only"]

    func testIPhoneEveryCombinationKeepsTheSafetyRules() {
        var combos = 0
        for have in Self.haves {
            for navee in Self.navees {
                for kit in 0..<4 {
                    for a11 in [true, false] {
                        for refused in [false, true] {
                            combos += 1
                            check(have, navee, computer: kit & 1 != 0, cable: kit & 2 != 0, a11: a11, refused: refused)
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combos, 4 * 5 * 4 * 2 * 2)
    }

    private func check(_ have: String?, _ navee: String?, computer: Bool, cable: Bool, a11: Bool, refused: Bool) {
        let r = SetupWays.rank(.IPHONE, have: have, navee: navee, computer: computer, cable: cable, android11: a11, newKeyRefused: refused)
        let at = "have=\(have ?? "nil") navee=\(navee ?? "nil") computer=\(computer) cable=\(cable) a11=\(a11) refused=\(refused): \(r)"
        let routes = r.routes
        XCTAssertEqual(Set(routes).count, routes.count, "no route listed twice: " + at)
        XCTAssertEqual(Set(routes), Set(SetupWays.offered(.IPHONE)), "every route the iPhone offers is listed: " + at)
        XCTAssertFalse(r.best.isEmpty, "there is always a best way: " + at)
        // Literal words on purpose (not SetupWays' constants): the rule as Android's review states it.
        let voltOnly = have == "no" && navee == "volt_only" && !refused
        XCTAssertEqual(r.best.contains { $0.route == "new_key" }, voltOnly, "a new key is among the best only after No, Volt only: " + at)
        XCTAssertEqual(r.first == "new_key", voltOnly, "a new key starts chosen only after No, Volt only: " + at)
        XCTAssertEqual(r.removeFromNaveeFirst, voltOnly, "the warning card shows only above a new key ranked first: " + at)
        if voltOnly { XCTAssertEqual(r.best.count, 1, "Volt only: the new key is the one best way: " + at) }
        XCTAssertTrue(r.best[0].available, at)
        XCTAssertFalse(routes.contains("shizuku") || routes.contains("webadb") || routes.contains("capture"),
                       "the iPhone offers no route that reads an Android phone: " + at)
        for w in r.best {
            XCTAssertNotEqual(w.detail, .ONLY_WITHOUT_NAVEE, at)
            XCTAssertNotEqual(w.detail, .NEEDS_ANDROID_11, at)
            XCTAssertNotEqual(w.detail, .NEEDS_COMPUTER_CABLE, "no iPhone route needs a computer or a cable: " + at)
        }
        for w in r.other where w.route == "new_key" && have != "yes" {
            XCTAssertEqual(w.detail, refused ? .USUAL : .ONLY_WITHOUT_NAVEE, at)
        }
        // Ticks never change the iPhone's ways (it doesn't ask for them), nor does the Android version.
        XCTAssertEqual(r, SetupWays.rank(.IPHONE, have: have, navee: navee, computer: false, cable: false, android11: true,
                                         newKeyRefused: refused), "ticks and versions change nothing: " + at)
        if !refused {
            XCTAssertEqual(r, SetupWays.rank(.IPHONE, have: have, navee: navee, computer: computer, cable: cable, android11: a11), at)
        }
        XCTAssertFalse(SetupWays.asksKit(.IPHONE, have, navee), "the iPhone never asks the checklist: " + at)
    }

    /// The owner's mockup for the iPhone (owner-pages/setup-redesign-2026-12-08.html, variant A), with the QR code from
    /// another phone dropped (PLAN.md): the account number for a rider who keeps the NAVEE app.
    func testIPhoneMockupRankings() {
        func line(_ r: SetupWays.Ranking) -> String {
            let w = { (ways: [SetupWays.Way]) in ways.map { $0.detail == .USUAL ? $0.route : "\($0.route)(\($0.detail.rawValue))" } }
            return "best \(w(r.best)) other \(w(r.other))" + (r.removeFromNaveeFirst ? " note" : "")
        }
        let keep = "best [\"account(ON_THIS_IPHONE)\"] other [\"new_key(ONLY_WITHOUT_NAVEE)\", \"restore\", \"qr\", \"backup\", \"identity\"]"
        for navee: String? in ["keep", "not_sure", nil, "Volt_only"] {
            XCTAssertEqual(line(SetupWays.rank(.IPHONE, have: "no", navee: navee, computer: false, cable: false, android11: true)), keep)
        }
        XCTAssertEqual(line(SetupWays.rank(.IPHONE, have: nil, navee: "volt_only", computer: true, cable: true, android11: true)), keep,
                       "Volt only without the first answer (Welcome's owner-file link, then Back) never ranks a new key first")
        XCTAssertEqual(line(SetupWays.rank(.IPHONE, have: "no", navee: "volt_only", computer: false, cable: false, android11: true)),
                       "best [\"new_key\"] other [\"account(KEEPS_NAVEE)\", \"restore\", \"qr\", \"backup\", \"identity\"] note")
        XCTAssertEqual(line(SetupWays.rank(.IPHONE, have: "no", navee: "volt_only", computer: false, cable: false, android11: true,
                                           newKeyRefused: true)),
                       "best [\"account(ON_THIS_IPHONE)\"] other [\"new_key\", \"restore\", \"qr\", \"backup\", \"identity\"]",
                       "after a refused made key the copy route leads; the new key keeps its usual line, no warning")
        for navee: String? in ["keep", "volt_only", nil] {
            XCTAssertEqual(line(SetupWays.rank(.IPHONE, have: "yes", navee: navee, computer: false, cable: true, android11: false)),
                           "best [\"restore\", \"qr\", \"backup\", \"identity\", \"account\"] other [\"new_key\"]")
        }
    }

    func testIPhoneQuestionsSummaryAndBack() {
        XCTAssertEqual(SetupWays.asked(.IPHONE, have: "yes", navee: nil), [.have])
        XCTAssertEqual(SetupWays.asked(.IPHONE, have: "no", navee: "keep"), [.have, .navee])
        XCTAssertEqual(SetupWays.asked(.IPHONE, have: "no", navee: "volt_only"), [.have, .navee])
        XCTAssertEqual(SetupWays.asked(.IPHONE, have: nil, navee: "volt_only"), [.have], "no first answer: Back goes to the first question")
        XCTAssertEqual(SetupWays.asked(.GITHUB, have: "no", navee: "keep"), [.have, .navee, .kit])
        XCTAssertEqual(SetupWays.asked(.GITHUB, have: "no", navee: "volt_only"), [.have, .navee])
        XCTAssertEqual(SetupWays.asked(.GITHUB, have: "no", navee: nil), [.have, .navee, .kit], "Android's waysBack: KIT")
        XCTAssertEqual(SetupWays.asked(.GITHUB, have: "maybe", navee: "keep"), [.have])
        XCTAssertNil(SetupWays.summary(.IPHONE, have: nil, navee: "keep", computer: true, cable: true))
        XCTAssertEqual(SetupWays.summary(.IPHONE, have: "yes", navee: "volt_only", computer: false, cable: false), .key)
        XCTAssertEqual(SetupWays.summary(.IPHONE, have: "no", navee: "volt_only", computer: false, cable: false), .voltOnly)
        XCTAssertEqual(SetupWays.summary(.IPHONE, have: "no", navee: "not_sure", computer: true, cable: true), .keep)
        XCTAssertEqual(SetupWays.summary(.GITHUB, have: "no", navee: "keep", computer: true, cable: true), .kit)
        XCTAssertEqual(SetupWays.summary(.GITHUB, have: "no", navee: "keep", computer: false, cable: false), .phone)
        XCTAssertEqual(SetupWays.summary(.GITHUB, have: "no", navee: nil, computer: true, cable: false), .keep)
    }

    // MARK: the connection report's setup section

    func testConnectionReportSetupSectionMatchesJava() throws {
        let d = try Parity.load("diagnostics-v1.json")
        let records = DiagnosticsParityTests.connections()
        let activity = d["activity"] as! [String]
        let rows = d["connection_report_setup"] as! [[String: Any]]
        XCTAssertEqual(rows.count, 5)
        for row in rows {
            let setup = (row["way"] as? String).map {
                SetupWays.report(way: $0, keepsNavee: row["keeps"] as? String, shown: row["shown"] as? String)
            }
            let json = ConnectionReport.json(appVersion: "2.0.8", iosVersion: "35", phone: "Pixel 8", modelId: "25462", transport: "ble",
                                             mtu: 185, records: records, activity: activity, keyRoute: row["keyRoute"] as? String, setup: setup)
            XCTAssertEqual(fromScooter(json), fromScooter(row["json"] as! String), "\(row)")
        }
        let none = ConnectionReport.json(appVersion: "2.0.8", iosVersion: "35", phone: "Pixel 8", modelId: "25462", transport: "ble",
                                         mtu: 185, records: records, activity: activity, keyRoute: nil, setup: nil)
        XCTAssertEqual(fromScooter(none), fromScooter(d["connection_report_no_setup"] as! String))
        XCTAssertFalse(none.contains("\"setup\""), "no route: no section, the report as before")
    }

    /// The phone block is the iPhone's own (iOS version for Android's API level); from the scooter on, Android's.
    private func fromScooter(_ s: String) -> Substring { s[s.range(of: "  \"scooter\"")!.lowerBound...] }

    /// The setup section as the report writes it, without its layout.
    private func setupSection(_ json: String) -> String {
        let data = json.data(using: .utf8)!
        let tree = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        guard let setup = tree["setup"] as? [String: Any] else { return "none" }
        return ["key_route", "route", "recorded", "way", "keeps_navee", "refusal_shown"].compactMap { k -> String? in
            if let s = setup[k] as? String { return k + "=" + s }
            if let b = setup[k] as? Bool { return k + "=" + (b ? "true" : "false") }
            return nil
        }
            .joined(separator: " ") + " (\(setup.count))"
    }

    func testReportSectionHoldsOnlyFixedWords() {
        // A damaged record and a hostile route word: only allow-listed words reach the report.
        let setup = SetupWays.report(way: "860012345678", keepsNavee: "<b>", shown: "886B33AF01C2")
        let json = ConnectionReport.json(appVersion: "2.0.8", iosVersion: "18.0", phone: "iPhone", modelId: nil, transport: "unknown",
                                         mtu: 23, records: [], activity: [], keyRoute: "86 00 12 34 56 78", setup: setup)
        XCTAssertEqual(setupSection(json), "key_route=unknown route=unknown recorded=true way=unknown keeps_navee=unknown refusal_shown=unknown (6)")
        for secret in ["8600", "886B", "<b>"] { XCTAssertFalse(json.contains(secret), secret) }
        let account = ConnectionReport.json(appVersion: "2.0.8", iosVersion: "18.0", phone: "iPhone", modelId: nil, transport: "unknown",
                                            mtu: 23, records: [], activity: [], keyRoute: KeyRoute.ACCOUNT_ID,
                                            setup: SetupWays.report(way: "account", keepsNavee: "not_asked", shown: "account_refused"))
        XCTAssertEqual(setupSection(account),
                       "key_route=account_id route=account recorded=true way=account keeps_navee=not_asked refusal_shown=account_refused (6)")
        let notRecorded = ConnectionReport.json(appVersion: "2.0.8", iosVersion: "18.0", phone: "iPhone", modelId: nil, transport: "unknown",
                                                mtu: 23, records: [], activity: [], keyRoute: KeyRoute.MADE, setup: nil)
        XCTAssertEqual(setupSection(notRecorded), "key_route=made route=made recorded=false (3)")
    }
}
