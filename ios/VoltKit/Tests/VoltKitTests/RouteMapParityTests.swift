// Replays ios/Parity/route-map-v1.json (tests/ParityExportRouteMap.java): RouteSpeedScale's source, top, per-point speeds
// and colours, labels and the power ramp's top; RoutePopupPlacement; SelectorWrap; MapStyle and
// JustBackBasemap.summary (AppleMaps.summary). Plain arithmetic only, so every
// value is compared bit for bit.
import Foundation
import XCTest
@testable import VoltKit

final class RouteMapParityTests: XCTestCase {
    private static var golden: [String: Any]?
    private func json() throws -> [String: Any] {
        if let golden = Self.golden { return golden }
        let loaded = try Parity.load("route-map-v1.json")
        Self.golden = loaded
        return loaded
    }
    private func d(_ v: Any?) -> Double { Parity.double(v)! }
    private func od(_ v: Any?) -> Double? { v is NSNull ? nil : Parity.double(v) }
    private func int(_ v: Any?) -> Int { (v as! NSNumber).intValue }
    private func u32(_ v: Any?) -> UInt32 { UInt32((v as! NSNumber).int64Value) }
    private func float(_ v: Any?) -> Float { Float(bitPattern: UInt32(truncatingIfNeeded: (v as! NSNumber).int64Value)) }
    private func bool(_ v: Any?) -> Bool { (v as! NSNumber).boolValue }
    private func same(_ a: Double, _ b: Double) -> Bool { a.bitPattern == b.bitPattern || a.isNaN && b.isNaN }
    private func same(_ a: Double?, _ b: Double?) -> Bool {
        switch (a, b) { case (nil, nil): return true; case let (x?, y?): return same(x, y); default: return false }
    }
    private func list(_ v: Any?) -> [Double?] { (v as! [Any]).map(od) }

    func testSpeedScaleMatchesJava() throws {
        let rides = try json()["speed"] as! [[String: Any]]
        var failures: [String] = [], checked = 0
        for r in rides {
            let name = r["name"] as! String
            let gps = list(r["gps"]), scooter = list(r["scooter"])
            let s = RouteSpeedScale.of(gps: gps, scooter: scooter)
            checked += 1
            if s.source != (r["source"] as? String) { failures.append("\(name): source \(String(describing: s.source))") }
            if !same(s.topKmh, d(r["top"])) { failures.append("\(name): top \(s.topKmh) vs \(d(r["top"]))") }
            if s.title != r["title"] as! String { failures.append("\(name): title \(s.title)") }
            let kmh = list(r["kmh"]), colors = (r["colors"] as! [Any]).map(u32)
            for (k, i) in (-1...gps.count).enumerated() {
                checked += 1
                if !same(s.kmh(i), kmh[k]) { failures.append("\(name): kmh(\(i)) \(String(describing: s.kmh(i)))") }
                if s.color(index: i) != colors[k] { failures.append("\(name): color(\(i)) \(String(s.color(index: i), radix: 16))") }
            }
            for sample in r["samples"] as! [[Any]] {
                let k = d(sample[0])
                checked += 1
                if !same(s.fraction(k), d(sample[1])) { failures.append("\(name): fraction(\(k)) \(s.fraction(k))") }
                if s.color(k) != u32(sample[2]) { failures.append("\(name): color(\(k)) \(String(s.color(k), radix: 16))") }
            }
        }
        XCTAssert(failures.isEmpty, "\(failures.count) of \(checked) differ:\n" + failures.prefix(30).joined(separator: "\n"))
        XCTAssertGreaterThan(rides.count, 50)
    }

    func testLabelsMatchJava() throws {
        let root = try json()
        for r in root["labels"] as! [[Any]] {
            let k = d(r[0])
            XCTAssertEqual(RouteSpeedScale.label(k, units: "mi"), r[1] as! String, "\(k) mi")
            XCTAssertEqual(RouteSpeedScale.label(k, units: "km"), r[2] as! String, "\(k) km")
            XCTAssertEqual(RouteSpeedScale.label(k, units: "dual"), r[3] as! String, "\(k) dual")
            XCTAssertEqual(RouteSpeedScale.label(k, units: "other"), r[4] as! String, "\(k) other")
        }
        for r in root["watts"] as! [[Any]] { XCTAssertEqual(RouteSpeedScale.wattsLabel(d(r[0])), r[1] as! String) }
        for r in root["sources"] as! [[Any]] { XCTAssertEqual(RouteSpeedScale.sourceLabel(r[0] as! String), r[1] as! String) }
    }

    func testPowerTopMatchesJava() throws {
        let rides = try json()["power"] as! [[Any]]
        for r in rides {
            let watts = list(r[0])
            let top = RouteSpeedScale.powerTopWatts(watts: watts)
            XCTAssert(same(top, d(r[1])), "\(watts.count) points: \(top) vs \(d(r[1]))")
        }
        XCTAssertGreaterThan(rides.count, 30)
    }

    func testBlendMatchesJava() throws {
        for r in try json()["blend"] as! [[Any]] {
            let got = RouteSpeedScale.blend(u32(r[0]), u32(r[1]), d(r[2]))
            XCTAssertEqual(got, u32(r[3]), "blend \(String(u32(r[0]), radix: 16)) \(String(u32(r[1]), radix: 16)) \(d(r[2]))")
        }
    }

    func testPopupPlacementMatchesJava() throws {
        let rows = try json()["popup"] as! [[Any]]
        var failures: [String] = []
        for r in rows {
            let py = float(r[0]), h = float(r[1]), m = float(r[2]), o = float(r[3]), head = float(r[4]), margin = float(r[5])
            let top = RoutePopupPlacement.top(py, h, m, o, head, margin)
            if top.bitPattern != float(r[6]).bitPattern { failures.append("top(\(py), \(h), \(m)) \(top) vs \(float(r[6]))") }
            if RoutePopupPlacement.clearOfPoint(py, h, m, o, head, margin) != bool(r[7]) { failures.append("clear(\(py), \(h), \(m))") }
        }
        XCTAssert(failures.isEmpty, "\(failures.count) of \(rows.count) differ:\n" + failures.prefix(30).joined(separator: "\n"))
        XCTAssertGreaterThan(rows.count, 1000)
    }

    func testSelectorWrapMatchesJava() throws {
        for r in try json()["wrap"] as! [[Any]] {
            let count = int(r[0]), natural = int(r[1]), available = int(r[2]), word = int(r[3])
            XCTAssertEqual(SelectorWrap.oneRow(natural, available), bool(r[4]))
            let columns = SelectorWrap.columns(count, natural, available, word)
            XCTAssertEqual(columns, int(r[5]), "columns \(r)")
            XCTAssertEqual(SelectorWrap.balancedColumns(count, natural, available, word), int(r[6]), "balanced \(r)")
            XCTAssertEqual(SelectorWrap.rows(count, columns), int(r[7]), "rows \(r)")
        }
    }

    func testMapStyleMatchesJava() throws {
        let style = try json()["style"] as! [String: Any]
        let states = style["states"] as! [[Any]]
        for r in states {
            let stored = r[0] as? String, theme = bool(r[1])
            XCTAssertEqual(MapStyle.dark(stored, darkTheme: theme), bool(r[2]), "dark \(r)")
            XCTAssertEqual(MapStyle.picked(stored), bool(r[3]), "picked \(r)")
            XCTAssertEqual(MapStyle.flipped(stored, darkTheme: theme), r[4] as! String, "flipped \(r)")
        }
        XCTAssertEqual(states.count, 12)
        XCTAssertEqual([MapStyle.pick(false), MapStyle.pick(true)], style["pick"] as! [String])
        for r in style["shown"] as! [[Any]] { XCTAssertEqual(MapStyle.shown(rideMaps: bool(r[0]), card: bool(r[1])), bool(r[2])) }
        let beside = style["beside"] as! [[Any]]
        for r in beside {
            XCTAssertEqual(MapStyle.beside(width: int(r[0]), gap: int(r[1]), inset: int(r[2]), basemap: int(r[3]), style: int(r[4])), bool(r[5]), "beside \(r)")
        }
        XCTAssertEqual(beside.count, 300)
    }

    func testSummaryMatchesJava() throws {
        let rows = try json()["summary"] as! [[Any]]
        for r in rows {
            XCTAssertEqual(AppleMaps.summary(rideMaps: bool(r[0]), card: bool(r[1]), provider: "Apple Maps", off: "Off", home: "Last ride"), r[2] as! String)
        }
        XCTAssertEqual(rows.count, 4)
    }
}
