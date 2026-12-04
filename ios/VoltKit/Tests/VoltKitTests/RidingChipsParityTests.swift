// Replays ios/Parity/riding-chips-v1.json (tests/ParityExportRidingChips.java): RidingChipFit and RidingChipRows over
// random chip groups at every room where one more point changes the answer, the fixed tables of RidingChipFitTest, the
// helpers, and Focus's rules. Integers and booleans exactly; floats and doubles bit for bit.
import Foundation
import XCTest
@testable import VoltKit

final class RidingChipsParityTests: XCTestCase {
    private static var golden: [String: Any]?
    private func json() throws -> [String: Any] {
        if let golden = Self.golden { return golden }
        let loaded = try Parity.load("riding-chips-v1.json")
        Self.golden = loaded
        return loaded
    }
    private func d(_ v: Any?) -> Double? { v is NSNull ? nil : Parity.double(v) }
    private func f(_ v: Any?) -> Float { Float(Parity.double(v)!) }
    private func ints(_ v: Any?) -> [Int] { (v as! [NSNumber]).map(\.intValue) }
    private func bools(_ v: Any?) -> [Bool] { v as! [Bool] }
    private func strs(_ v: Any?) -> [String?] { (v as! [Any]).map { $0 as? String } }

    private func same(_ fit: RidingChipFit, _ w: Any?, _ what: String) {
        let e = w as! [Any]
        XCTAssertEqual(fit.count, (e[0] as! NSNumber).intValue, what); XCTAssertEqual(fit.rung, (e[1] as! NSNumber).intValue, what)
        XCTAssertEqual(fit.shown, bools(e[2]), what); XCTAssertEqual(fit.steps, ints(e[3]), what); XCTAssertEqual(fit.compact, bools(e[4]), what)
    }

    func testFitsAndRowsAtEveryBoundary() throws {
        var rooms = 0
        for (index, c) in (try json()["fits"] as! [[String: Any]]).enumerated() {
            let marks: RidingChipFit.Marks = (c["marks"] as! [Any]).map { m in (m as? [Any]).map { $0.map { $0 as? String } } }
            let contents = strs(c["contents"]), canStep = bools(c["canStep"])
            let full = (c["full"] as! [[[NSNumber]]]).map { $0.map { $0.map(\.intValue) } }
            let compact = (c["compact"] as! [[[NSNumber]]]).map { $0.map { $0.map(\.intValue) } }
            let gap = c["gap"] as! Int
            let fw: RidingChipFit.Widths = { chip, rung, step in full[chip][rung][step + 1] }
            let kw: RidingChipFit.Widths = { chip, rung, step in compact[chip][rung][step + 1] }
            let sf: RidingChipFit.SizedWidths = { size, chip, rung, step in RidingFocus.round(Float(full[chip][rung][step + 1]) * RidingChipFit.SIZE_SCALE[size]) }
            let sk: RidingChipFit.SizedWidths = { size, chip, rung, step in RidingFocus.round(Float(compact[chip][rung][step + 1]) * RidingChipFit.SIZE_SCALE[size]) }
            for r in c["rooms"] as! [[String: Any]] {
                let room = (r["room"] as! NSNumber).intValue
                let at = "group \(index) room \(room)"
                let e = r["expect"] as! [String: Any]
                same(RidingChipFit.row(marks, contents, fw, gap, room), e["row"], "\(at) row")
                same(RidingChipFit.column(marks, contents, fw, room), e["column"], "\(at) column")
                same(RidingChipFit.column(marks, contents, fw, room, 2), e["column2"], "\(at) column2")
                same(RidingChipFit.stepping(marks, contents, full: fw, compact: kw, canStep: canStep, stacked: false, gap: gap, room: room), e["stepping"], "\(at) stepping")
                same(RidingChipFit.steadyStepping(marks, contents, full: fw, compact: kw, canStep: canStep, stacked: false, gap: gap, room: room), e["steady"], "\(at) steady")
                same(RidingChipFit.steadyStepping(marks, contents, full: fw, compact: kw, canStep: canStep, stacked: true, gap: gap, room: room), e["steadyStacked"], "\(at) steadyStacked")
                same(RidingChipFit.steppingColumn(marks, contents, full: fw, compact: kw, canStep: canStep, room: room, limit: 2), e["steppingColumn"], "\(at) steppingColumn")
                let sized = RidingChipFit.sized(marks, contents, full: sf, compact: sk, canStep: canStep, largest: RidingChipFit.largestSize(marks.count), gap: gap, room: room)
                let ws = e["sized"] as! [Any]
                XCTAssertEqual(sized.size, (ws[0] as! NSNumber).intValue, "\(at) sized")
                same(sized.fit, ws[1], "\(at) sized fit")
                for (m, w) in (e["split"] as! [[String: Any]]).enumerated() {
                    let rows = RidingChipRows.split(marks, contents, full: fw, compact: kw, canStep: canStep, gap: gap, room: room, most: m + 1)
                    let wr = w["rows"] as! [Any]
                    let what = "\(at) split \(m + 1)"
                    XCTAssertEqual(rows.row, ints(wr[0]), what); XCTAssertEqual(rows.step, ints(wr[1]), what); XCTAssertEqual(rows.compact, bools(wr[2]), what)
                    XCTAssertEqual(rows.rung, (wr[3] as! NSNumber).intValue, what); XCTAssertEqual(rows.rows, (wr[4] as! NSNumber).intValue, what)
                    let widths = ints(w["widths"]), showing = bools(w["showing"])
                    XCTAssertEqual(rows.lefts(widths, showing, gap: gap), ints(w["lefts"]), what)
                    XCTAssertEqual(rows.across(widths, showing, gap: gap), w["across"] as! Int, what)
                    XCTAssertEqual(rows.height(rowHeight: 30, gap: 6), w["height"] as! Int, what)
                    XCTAssertEqual(rows.fitting(widths, showing, gap: gap, room: (w["fitRoom"] as! NSNumber).intValue), bools(w["fitting"]), what)
                    let shown = rows.row.map { $0 >= 0 }
                    let narrowed = RidingChipRows.narrowed(marks, contents, shown, chip: 0, rung: rows.rung, step: Swift.max(-1, rows.step[0]),
                                                           compactNow: rows.compact[0], canStep: canStep[0],
                                                           widths: { rung, step, small in (small ? compact : full)[0][rung][step + 1] },
                                                           room: (w["narrowRoom"] as! NSNumber).intValue)
                    XCTAssertEqual(narrowed, ints(w["narrowed"]), what)
                    XCTAssertEqual(RidingChipPlace.onUnitLine(wide: true, unitBelow: true, hasUnit: true, room: room, oneRow: rows), w["onUnitLine"] as! Bool, what)
                }
                rooms += 1
            }
        }
        XCTAssertEqual(rooms, 1832)
    }

    func testFixedTablesEveryRoom() throws {
        for table in try json()["fixed"] as! [[String: Any]] {
            let widths = (table["widths"] as! [[NSNumber]]).map { $0.map(\.intValue) }
            for (room, e) in (table["rooms"] as! [[NSNumber]]).enumerated() {
                let row = RidingChipFit.choose(widths, gap: 8, room: room), stack = RidingChipFit.stack(widths, room: room)
                XCTAssertEqual([row.count, row.rung, stack.count, stack.rung], e.map(\.intValue), "room \(room)")
            }
        }
    }

    /// #782 r1: a fit measured for a longer ladder never names a rung past the new last one (inferred regen's three names
    /// back to one; a Halo spot given a one-name reading).
    func testNameGroupShownStaysInsideTheLadder() {
        XCTAssertEqual(RidingNameGroup.shown(2, rungs: 1, icon: false, icons: false), 0, "3 names to 1: the one name")
        XCTAssertEqual(RidingNameGroup.shown(2, rungs: 2, icon: true, icons: false), 1, "the last rung, not past it")
        XCTAssertEqual(RidingNameGroup.shown(1, rungs: 3, icon: true, icons: false), 1, "in range: unchanged")
        XCTAssertEqual(RidingNameGroup.shown(-1, rungs: 2, icon: false, icons: false), 1, "no fit, no icon: the last rung")
        XCTAssertEqual(RidingNameGroup.shown(-1, rungs: 0, icon: false, icons: false), 0, "no names: never negative")
        XCTAssertEqual(RidingNameGroup.shown(2, rungs: 1, icon: true, icons: true), RidingNameGroup.ICON, "the group's icons")
        XCTAssertEqual(RidingNameGroup.shown(RidingNameGroup.UNMEASURED, rungs: 1, icon: true, icons: true), 0)
    }

    func testHelpers() throws {
        let h = try json()["helpers"] as! [String: Any]
        for s in h["spread"] as! [[Any]] {
            XCTAssertEqual(RidingChipFit.spread(ints(s[0]), gap: (s[1] as! NSNumber).intValue, room: (s[2] as! NSNumber).intValue), ints(s[3]))
        }
        for s in h["stackable"] as! [[NSNumber]] {
            XCTAssertEqual(RidingChipFit.stackable(chipHeight: s[0].intValue, gap: s[1].intValue, height: s[2].intValue), s[3].intValue)
        }
        for s in h["columnRoom"] as! [[Any]] {
            XCTAssertEqual(RidingChipFit.columnRoom(base: (s[0] as! NSNumber).intValue, size: (s[1] as! NSNumber).intValue, widest: ints(s[2])), (s[3] as! NSNumber).intValue)
        }
        let hold = RidingChipFit.Hold()
        for s in h["hold"] as! [[Any]] {
            XCTAssertEqual(hold.rung(base: (s[0] as! NSNumber).intValue, size: (s[1] as! NSNumber).intValue, fitRung: (s[2] as! NSNumber).intValue,
                                     widened: s[3] as! Bool), (s[4] as! NSNumber).intValue)
        }
        let measure: RidingChipFit.Measure = { text in
            var w: Float = 0
            for unit in text.utf16 {
                let scalar = Unicode.Scalar(unit)
                let digit = scalar?.properties.numericType == .decimal
                let letter: Bool = {
                    switch scalar?.properties.generalCategory {
                    case .uppercaseLetter?, .lowercaseLetter?, .titlecaseLetter?, .modifierLetter?, .otherLetter?: return true
                    default: return false
                    }
                }()
                w += digit ? 7.25 : letter ? 5.5 : 3
            }
            return w
        }
        let usual = [["±88 ft"], ["±88"], ["—"]], strict = [["±888 ft"], ["±888"], ["—"]]
        for (key, u) in [("reserveUsual", Optional(usual)), ("reserveStrict", nil)] {
            let reserve = RidingChipFit.Reserve()
            for s in h[key] as! [[Any]] {
                let drawn: [String?] = [s[0] as? String, s[1] as? String, s[2] as? String]
                XCTAssertEqual(reserve.see(drawn, u, strict, measure, digits: "0123456789", widestDigit: 8), s[3] as! Bool, key)
                XCTAssertEqual(reserve.pastUsual, s[4] as! Bool, key)
                XCTAssertEqual(reserve.kept, s[5] as! [String], key)
                XCTAssertEqual(reserve.widest(reserve.samples(u, strict), measure).map(\.bitPattern), (s[6] as! [Any]).map { f($0).bitPattern }, key)
            }
        }
        for s in h["widened"] as! [[Any]] {
            XCTAssertEqual(RidingChipFit.widened(s[0] as? String, s[1] as? String, (s[2] as! NSNumber).intValue), s[3] as? String)
        }
        for s in h["widestDigit"] as! [[Any]] {
            XCTAssertEqual(RidingChipFit.widestDigit((s[0] as? [Any])?.map { f($0) }), (s[1] as! NSNumber).intValue)
        }
        for s in h["emptyValue"] as! [[Any]] {
            XCTAssertEqual(RidingChipFit.emptyValue("—", prefix: s[0] as? String, suffix: s[1] as? String), s[2] as! String, "\(s)")
        }
        for s in h["drawn"] as! [[Any]] {
            XCTAssertEqual(RidingChipFit.drawn((s[0] as! NSNumber).intValue, s[1] as? String, s[2] as? String, s[3] as? String), s[4] as? String)
        }
        for s in h["form"] as! [[Any]] {
            XCTAssertEqual(RidingChipFit.form((s[0] as! NSNumber).intValue, s[1] as! Bool), (s[2] as! NSNumber).intValue)
            XCTAssertEqual(RidingChipFit.nameStep((s[0] as! NSNumber).intValue), (s[3] as! NSNumber).intValue)
        }
        for s in h["refitsCompact"] as! [[Any]] {
            XCTAssertEqual(RidingChipFit.refitsCompact(s[0] as! Bool, s[1] as? String, s[2] as? String), s[3] as! Bool)
        }
    }

    func testFocusRules() throws {
        let fo = try json()["focus"] as! [String: Any]
        for s in fo["gauge"] as! [[Any]] {
            let g = RidingFocus.Gauge(rawValue: s[0] as! String)!
            XCTAssertEqual(RidingFocus.gaugeFits(g, boxWidth: f(s[1]), boxHeight: f(s[2]), maxDp: f(s[3]), widthEm: f(s[4]), heightEm: f(s[5])), s[6] as! Bool, "\(s)")
        }
        for s in fo["gaugeFor"] as! [[Any]] {
            let g = RidingFocus.gaugeFor(s[0] as? String)
            XCTAssertEqual(g.rawValue, s[1] as! String); XCTAssertEqual(RidingFocus.belowDp(g).bitPattern, f(s[2]).bitPattern)
        }
        for s in fo["segments"] as! [[Any]] { XCTAssertEqual(RidingFocus.segments(d(s[0])!), (s[1] as! NSNumber).intValue) }
        for s in fo["tenths"] as! [[Any]] { XCTAssertEqual(RidingFocus.tenths(d(s[0])!), [(s[1] as! NSNumber).int64Value, (s[2] as! NSNumber).int64Value]) }
        for s in fo["clock"] as! [[NSNumber]] { XCTAssertEqual(RidingFocus.clock(s[0].int64Value), [s[1].int64Value, s[2].int64Value, s[3].int64Value]) }
        for s in fo["layout"] as! [[Any]] {
            let large = RidingFocus.largeText(f(s[2]))
            XCTAssertEqual(large, s[3] as! Bool)
            let side = RidingFocus.sideBySide(widthDp: (s[0] as! NSNumber).intValue, heightDp: (s[1] as! NSNumber).intValue, largeText: large)
            XCTAssertEqual(side, s[4] as! Bool)
            XCTAssertEqual(RidingFocus.labelCap(sideBySide: side, heightDp: (s[1] as! NSNumber).intValue).bitPattern, f(s[5]).bitPattern)
            XCTAssertEqual(RidingFocus.bottomRow(largeText: large), s[6...].map { $0 as! String })
        }
        for s in fo["rideLabel"] as! [[Any]] { XCTAssertEqual(RidingFocus.rideLabelFits(labelledWidthPx: f(s[0]), headerWidthPx: f(s[1])), s[2] as! Bool) }
        for s in fo["links"] as! [[Any]] {
            let link = RidingFocus.link(ready: s[0] as! Bool, reconnecting: s[1] as! Bool)
            XCTAssertEqual(link.rawValue, s[3] as! String); XCTAssertEqual(RidingFocus.showsOff(link, switchedOff: s[2] as! Bool), s[4] as! Bool)
        }
        var ranges = 0
        for s in fo["range"] as! [[Any]] {
            var live: RangeReadout.Value?
            if let l = s[1] as? [Any] {
                live = RangeReadout.Value(RangeReadout.State(rawValue: l[0] as! String)!, d(l[1]), nil, false, (l[2] as! NSNumber).intValue,
                                          l[3] as! Bool, l[4] as! Bool, l[5] as! Bool, l[6] as! Bool, l[7] as! Bool)
            }
            let r = RidingFocus.range(s[0] as? String, live, scooterKm: d(s[2]), scooterStale: s[3] as! Bool, learnedKm: d(s[4]), batteryPercent: d(s[5]),
                                      batteryStale: s[6] as! Bool, paceModel: s[7] as! Bool, units: s[8] as? String)
            let e = s[9] as! [Any]
            XCTAssertEqual(r.kind.rawValue, e[0] as! String, "\(s)")
            XCTAssertEqual(r.value?.bitPattern, d(e[1])?.bitPattern, "\(s)")
            XCTAssertEqual([r.decimals == (e[2] as! NSNumber).intValue, r.approx == e[3] as! Bool, r.amber == e[4] as! Bool, r.dim == e[5] as! Bool],
                           [true, true, true, true], "\(s)")
            ranges += 1
        }
        XCTAssertGreaterThan(ranges, 100)
        for s in fo["kinds"] as! [[Any]] {
            let content = s[0] as? String
            var got: [String] = []
            for kind in RidingFocus.kinds(content) { got += [kind.rawValue, RidingFocus.namedAs(content, kind)] }
            XCTAssertEqual(got, s[1...].map { $0 as! String })
        }
        for s in fo["nameGroup"] as! [[Any]] {
            let fits = ints(s[0]), icons = strs(s[1]), contents = strs(s[2])
            let group = RidingNameGroup.icons(fits, icons, contents)
            XCTAssertEqual(group, s[3] as! Bool, "\(s)")
            XCTAssertEqual(RidingNameGroup.alone(fits[0], icons[0]), s[4] as! Bool)
            XCTAssertEqual(RidingNameGroup.shown(fits[0], rungs: 3, icon: icons[0] != nil, icons: group), (s[5] as! NSNumber).intValue)
            XCTAssertEqual(RidingNameGroup.offered(icons[0], cueRungs: 2, fit: fits[0]), s[6] as? String)
        }
        for s in fo["unitLine"] as! [[Any]] {
            let n = { (i: Int) in (s[i] as! NSNumber).intValue }
            let p = RidingUnitLine.place(capPerPx: f(s[0]), unitCapPerPx: f(s[1]), unitWidthPerPx: f(s[2]), everydayWidthPerPx: f(s[3]), maxPx: f(s[4]),
                                         width: n(5), height: n(6), topPx: n(7), bottomPx: n(8), chipHeight: n(9), gap: n(10), clear: n(11))
            XCTAssertEqual([p.room, p.top], [n(12), n(13)], "\(s)")
            XCTAssertEqual(RidingUnitLine.largestPx(capPerPx: f(s[0]), unitCapPerPx: f(s[1]), maxPx: f(s[4]), height: Float(n(6)), bottomPx: Float(n(8))).bitPattern,
                           f(s[14]).bitPattern)
        }
        for s in fo["everyday"] as! [[Any]] { XCTAssertEqual(RidingUnitLine.everyday(s[0] as? String), s[1] as? String) }
        for s in fo["highlight"] as! [[Any]] {
            XCTAssertEqual(RidingHighlightSize.px(widestPerPx: f(s[0]), heightPerPx: f(s[1]), width: f(s[2]), height: f(s[3]), basePx: f(s[4]), bigPx: f(s[5])).bitPattern,
                           f(s[6]).bitPattern, "\(s)")
        }
        for s in fo["grows"] as! [[Any]] { XCTAssertEqual(RidingHighlightSize.grows(s[0] as? String), s[1] as! Bool) }
        for s in fo["wide"] as! [[Any]] { XCTAssertEqual(RidingChipPlace.wide((s[0] as! NSNumber).intValue), s[1] as! Bool) }
    }
}
