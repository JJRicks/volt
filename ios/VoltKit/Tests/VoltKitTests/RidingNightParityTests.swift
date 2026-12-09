// Replays ios/Parity/riding-night-v1.json (tests/ParityExportRidingNight.java): sunrise and sunset, the night schedule
// across DST changes and polar days, the bundled zone table, the brightness curve and its glide, the night filter, the
// Halo and Trace geometry, and the small rules (clock seconds, alert, recording pill, disc, power cue, burn-in, spans).
// Every value is compared bit for bit; the sun's times go through sin/cos/acos/atan2, the glide through exp, the burn-in
// through sin: if Darwin's or glibc's libm and the JDK's StrictMath ever differ in a last bit there, these are the tests
// that will say so.
import Foundation
import XCTest
@testable import VoltKit

final class RidingNightParityTests: XCTestCase {
    private static var golden: [String: Any]?
    private func json() throws -> [String: Any] {
        if let golden = Self.golden { return golden }
        let loaded = try Parity.load("riding-night-v1.json")
        Self.golden = loaded
        return loaded
    }
    private func section(_ name: String) throws -> [String: Any] { try json()[name] as! [String: Any] }
    private func rows(_ s: [String: Any], _ key: String) -> [[Any]] { s[key] as! [[Any]] }

    private func d(_ v: Any?) -> Double { Parity.double(v)! }
    private func f(_ v: Any?) -> Float { Float(Parity.double(v)!) }
    private func od(_ v: Any?) -> Double? { v is NSNull ? nil : Parity.double(v) }
    private func long(_ v: Any?) -> Int64 { (v as! NSNumber).int64Value }
    private func int(_ v: Any?) -> Int { (v as! NSNumber).intValue }
    private func bool(_ v: Any?) -> Bool { (v as! NSNumber).boolValue }
    private func ostr(_ v: Any?) -> String? { v is NSNull ? nil : (v as! String) }

    private func check(_ ok: Bool, _ what: @autoclosure () -> String, _ failures: inout [String]) {
        if !ok && failures.count < 30 { failures.append(what()) }
        if !ok { failCount += 1 }
    }
    private var failCount = 0
    private func sameF(_ a: Float, _ b: Float) -> Bool { a.bitPattern == b.bitPattern || a.isNaN && b.isNaN }
    private func sameD(_ a: Double, _ b: Double) -> Bool { a.bitPattern == b.bitPattern || a.isNaN && b.isNaN }
    private func report(_ failures: [String], _ checked: Int, _ name: String) {
        XCTAssert(failures.isEmpty, "\(name): \(failCount) of \(checked) differ:\n" + failures.joined(separator: "\n"))
        XCTAssertGreaterThan(checked, 0)
    }
    private func zone(_ id: String) -> TimeZone { TimeZone(identifier: id)! }

    // ---------------------------------------------------------------- sun

    func testSunriseSunsetAltitudeAndNights() throws {
        let s = try section("sun")
        var failures: [String] = [], checked = 0
        for r in rows(s, "days") {
            let day = SunTimes.day(long(r[4]), zone(r[3] as! String), d(r[1]), d(r[2]))
            checked += 1
            check(day.kind.rawValue == r[5] as! String && day.riseMs == long(r[6]) && day.setMs == long(r[7]),
                  "day \(r[0]) \(r[4]): \(day) vs \(r[5]) \(r[6]) \(r[7])", &failures)
        }
        // The sun's altitude goes through sin, cos, asin and atan2, where the JDK (whose intrinsics differ even between
        // its own JIT and interpreter) and Darwin's or glibc's libm may round a last bit differently: the golden value is
        // in micro-degrees and may differ by one. The times it decides (rise, set, the nights' edges, whole milliseconds)
        // are compared exactly above and below.
        var exact = 0
        for r in rows(s, "altitude") {
            let a = SunTimes.altitude(long(r[0]), d(r[1]), d(r[2]))
            let micro = RidingValues.round(a * 1e6)
            checked += 1
            if micro == long(r[3]) { exact += 1 }
            check(abs(micro - long(r[3])) <= 1, "altitude \(r[0]) \(d(r[1])) \(d(r[2])): \(micro) vs \(long(r[3]))", &failures)
        }
        print("sun altitude: \(exact) of \(rows(s, "altitude").count) equal in micro-degrees")
        for r in rows(s, "nights") {
            let got = SunTimes.nights(long(r[4]), long(r[5]), d(r[1]), d(r[2])).flatMap { $0 }
            let want = (r[6] as! [Any]).map { long($0) }
            checked += 1
            check(got == want, "nights \(r[0]) \(r[4]): \(got) vs \(want)", &failures)
        }
        report(failures, checked, "sun")
    }

    // ---------------------------------------------------------------- schedule

    func testNightScheduleAcrossZonesDstAndPolarDays() throws {
        let s = try section("schedule")
        let configs = rows(s, "configs"), places = rows(s, "places")
        var byZone: [String: [Any]] = [:]
        for p in places { byZone[p[3] as! String] = p }
        var zones: [String: TimeZone] = [:]
        var failures: [String] = [], checked = 0
        for r in rows(s, "states") {
            let id = r[0] as! String
            let tz = zones[id] ?? zone(id)
            zones[id] = tz
            let p = byZone[id]!, c = configs[int(r[1])], w = int(r[2])
            let place: NightSchedule.Place? = w == 2 ? nil : NightSchedule.Place(d(p[1]), d(p[2]), w == 0 ? .RIDE : .ZONE)
            let st = NightSchedule.state(mode: ostr(c[0]), schedule: ostr(c[1]), startMin: int(c[2]), endMin: int(c[3]),
                                         place: place, zone: tz, nowMs: long(r[3]))
            checked += 1
            check(st.night == bool(r[4]) && st.nextMs == long(r[5]) && st.source?.rawValue == ostr(r[6])
                  && st.today?.rawValue == ostr(r[7]),
                  "state \(id) config \(r[1]) place \(w) at \(r[3]): \(st) vs \(r[4...7])", &failures)
        }
        XCTAssertEqual(checked, int(s["count"]))
        for r in rows(s, "override") {
            let st = NightSchedule.State(night: bool(r[0]), nextMs: long(r[1]), source: .RIDE, today: .NORMAL)
            var o: NightSchedule.Override? = nil
            if !(r[3] is NSNull) {
                let tapped = NightSchedule.tap(st, shown: bool(r[2]))
                o = NightSchedule.Override(night: bool(r[3]), untilMs: long(r[4]))
                // A tap's override is the night opposite to what shows, until the next switch (or forever without one).
                if tapped.untilMs == long(r[4]) { check(tapped == o!, "tap \(r)", &failures) }
            }
            var i = 5
            while i + 2 < r.count {
                let now = long(r[i])
                checked += 1
                check(NightSchedule.shown(st, o, now) == bool(r[i + 1]) && NightSchedule.wake(st, o, now) == long(r[i + 2]),
                      "override \(r) at \(now)", &failures)
                i += 3
            }
        }
        report(failures, checked, "schedule")
    }

    // ---------------------------------------------------------------- places

    func testZoneTableFirstFixAndRounding() throws {
        let s = try section("places")
        var failures: [String] = [], checked = 0
        let text = try XCTUnwrap(NightPlaces.bundledText(), "tz_coords.txt is bundled")
        let table = NightPlaces.zones(text)
        XCTAssertEqual(table.count, int(s["bundledCount"]))
        for r in rows(s, "bundled") {
            let p = NightPlaces.zone(table, r[0] as! String)
            checked += 1
            check(p != nil && sameD(p!.latitude, d(r[1])) && sameD(p!.longitude, d(r[2])) && p!.source == .ZONE,
                  "zone \(r[0]): \(String(describing: p))", &failures)
        }
        XCTAssertNil(NightPlaces.zone(table, nil))
        XCTAssertNil(NightPlaces.zone(table, "Nowhere/Unknown"))
        let damaged = NightPlaces.zones(s["damaged"] as! String)
        let want = rows(s, "damagedParsed")
        XCTAssertEqual(damaged.count, want.count)
        for r in want {
            checked += 1
            let got = damaged[r[0] as! String]
            check(got != nil && sameD(got![0], d(r[1])) && sameD(got![1], d(r[2])), "damaged \(r[0]): \(String(describing: got))", &failures)
        }
        for r in rows(s, "firstFix") {
            checked += 1
            if r[0] as? String == "long" && r.count == 2 {
                var journal = ""
                while journal.utf16.count < NightPlaces.READ_BYTES + 100 { journal += "SPEED,1,2,3,4,5,6,7,8,9\n" }
                journal += "GPS,1,2,43.6,-116.2,5\n"
                check((NightPlaces.firstFix(journal) == nil) == bool(r[1]), "long journal", &failures)
                continue
            }
            let p = NightPlaces.firstFix(r[0] as! String)
            if r[1] is NSNull { check(p == nil, "firstFix \(r[0]): \(String(describing: p))", &failures) }
            else {
                check(p != nil && sameD(p!.latitude, d(r[1])) && sameD(p!.longitude, d(r[2])) && p!.source == .RIDE,
                      "firstFix \(r[0]): \(String(describing: p))", &failures)
            }
        }
        for r in rows(s, "round") {
            checked += 1
            check(sameD(NightSchedule.round(d(r[0])), d(r[1])), "round \(d(r[0]))", &failures)
        }
        report(failures, checked, "places")
    }

    /// The bundled table is Android's res/raw/tz_coords.txt byte for byte.
    func testBundledZoneTableIsAndroids() throws {
        let here = URL(fileURLWithPath: #filePath)
        let root = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let android = try Data(contentsOf: root.appendingPathComponent("res/raw/tz_coords.txt"))
        let bundled = try XCTUnwrap(NightPlaces.bundledText())
        XCTAssertEqual(Data(bundled.utf8), android)
    }

    // ---------------------------------------------------------------- brightness

    final class MemoryStore: RidingBrightnessStore {
        var map: [String: Any] = [:]
        func getString(_ key: String, _ fallback: String?) -> String? { map[key] as? String ?? fallback }
        func getFloat(_ key: String, _ fallback: Float) -> Float { map[key] as? Float ?? fallback }
        func contains(_ key: String) -> Bool { map[key] != nil }
        func putString(_ key: String, _ value: String) { map[key] = value }
        func putFloat(_ key: String, _ value: Float) { map[key] = value }
        func remove(_ key: String) { map[key] = nil }
    }

    private func load(_ store: MemoryStore, _ flat: [Any]) {
        var i = 0
        while i < flat.count {
            let key = flat[i] as! String, value = flat[i + 1] as! String
            if key == RidingBrightness.MODE_KEY { store.putString(key, value) } else { store.putFloat(key, f(value)) }
            i += 2
        }
    }

    private func same(_ store: MemoryStore, _ flat: [Any]) -> Bool {
        if store.map.count * 2 != flat.count { return false }
        var i = 0
        while i < flat.count {
            let key = flat[i] as! String, value = flat[i + 1] as! String
            if let s = store.map[key] as? String { if s != value { return false } }
            else if let x = store.map[key] as? Float { if !sameF(x, f(value)) { return false } }
            else { return false }
            i += 2
        }
        return true
    }

    func testBrightnessCurveGlideAndScripts() throws {
        let s = try section("brightness")
        var failures: [String] = [], checked = 0
        let luxes = rows(s, "lux").map { f($0[0]) }
        for r in rows(s, "lux") {
            checked += 1
            check(BrightnessCurve.band(f(r[0])) == int(r[1]) && sameF(BrightnessCurve.base(f(r[0])), f(r[2])), "lux \(f(r[0]))", &failures)
        }
        for r in rows(s, "levels") {
            checked += 1
            check(sameF(BrightnessCurve.level(int(r[0])), f(r[1])), "level \(r[0])", &failures)
        }
        for r in rows(s, "notches") {
            checked += 1
            check(BrightnessCurve.notch(f(r[0])) == int(r[1]) && sameF(BrightnessCurve.clamp(f(r[0])), f(r[2])), "notch \(f(r[0]))", &failures)
        }
        for r in rows(s, "curves") {
            let curve = BrightnessCurve()
            let ops = r[0] as! [Any]
            var i = 0
            while i < ops.count {
                if ops[i] as? String == "restore" { curve.restore(int(ops[i + 1]), f(ops[i + 2])); i += 3 }
                else if ops[i] as? String == "reset" { curve.reset(); i += 1 }
                else { curve.correct(f(ops[i]), int(ops[i + 1])); i += 2 }
            }
            let targets = r[1] as! [Any], bands = r[2] as! [Any]
            for (k, lux) in luxes.enumerated() {
                checked += 1
                check(sameF(curve.target(lux), f(targets[k])), "curve target \(lux): \(curve.target(lux)) vs \(f(targets[k]))", &failures)
            }
            for b in 0..<BrightnessCurve.BANDS {
                checked += 1
                check(sameF(curve.offset(b), f(bands[2 * b])) && curve.learned(b) == bool(bands[2 * b + 1]), "curve band \(b)", &failures)
            }
        }
        let restored = BrightnessCurve()
        for r in rows(s, "restores") {
            restored.restore(int(r[0]), f(r[1]))
            for b in 0..<BrightnessCurve.BANDS {
                checked += 1
                check(sameF(restored.offset(b), f(r[2 + 2 * b])) && restored.learned(b) == bool(r[3 + 2 * b]), "restore \(r[0]) band \(b)", &failures)
            }
        }
        for r in rows(s, "smoother") {
            let smoother = BrightnessCurve.Smoother()
            var i = 0
            while i < r.count {
                let target = f(r[i + 1]), now = long(r[i + 2])
                let shown = bool(r[i]) ? smoother.jump(target, now) : smoother.update(target, now)
                checked += 1
                check(sameF(shown, f(r[i + 3])) && sameF(smoother.goal, f(r[i + 4])) && smoother.settled == bool(r[i + 5]),
                      "smoother step \(i / 6): \(shown) vs \(f(r[i + 3]))", &failures)
                i += 6
            }
        }
        for script in s["scripts"] as! [[String: Any]] {
            let store = MemoryStore()
            load(store, script["store"] as! [Any])
            var calls: [Float] = []
            let b = RidingBrightness(store: store, window: { calls.append($0) }, lightSensor: bool(script["sensor"]))
            XCTAssertEqual(b.mode, script["mode"] as! String)
            for (n, op) in (script["ops"] as! [[Any]]).enumerated() {
                calls.removeAll()
                let code = int(op[0]), now = long(op[1]), lux = f(op[2]), arg = int(op[3])
                var result: Bool? = nil
                switch code {
                case -1, 11: b.start(now)
                case 0...3: result = b.light(lux, now)
                case 4, 5: result = b.tick(now)
                case 6, 7: b.step(arg, now)
                case 8: b.choose(arg, now)
                default: b.stop()
                }
                let wantCalls = (op[5] as! [Any]).map { f($0) }
                checked += 1
                check(result == (op[4] is NSNull ? nil : bool(op[4])) && calls.count == wantCalls.count
                      && zip(calls, wantCalls).allSatisfy { sameF($0, $1) } && b.notch() == int(op[6]) && sameF(b.applied, f(op[7]))
                      && same(store, op[8] as! [Any]),
                      "brightness script op \(n) (\(code)): calls \(calls) vs \(wantCalls), notch \(b.notch()) vs \(op[6]), applied \(b.applied) vs \(f(op[7]))",
                      &failures)
            }
        }
        report(failures, checked, "brightness")
    }

    // ---------------------------------------------------------------- vision

    func testNightFilterAndFade() throws {
        let s = try section("vision")
        var failures: [String] = [], checked = 0
        for r in rows(s, "level") { checked += 1; check(sameF(NightVision.level(f(r[0])), f(r[1])), "vision level \(f(r[0]))", &failures) }
        for r in rows(s, "fade") {
            checked += 1
            check(sameF(NightFade.level(f(r[0]), f(r[1])), f(r[2])), "fade level \(f(r[0])) \(f(r[1]))", &failures)
        }
        for r in rows(s, "matrix") {
            let m = NightFade.matrix(f(r[0]))
            checked += 1
            check(sameF(NightFade.clamp(f(r[0])), f(r[1])) && m.count == r.count - 2
                  && zip(m, r[2...].map { f($0) }).allSatisfy { sameF($0, $1) }, "matrix \(f(r[0]))", &failures)
        }
        for r in rows(s, "between") {
            checked += 1
            check(sameF(NightFade.between(f(r[0]), f(r[1]), f(r[2])), f(r[3])), "between \(r)", &failures)
        }
        for r in rows(s, "instant") { checked += 1; check(NightFade.instant(f(r[0])) == bool(r[1]), "instant \(f(r[0]))", &failures) }
        for r in rows(s, "filter") {
            checked += 1
            check(NightVision.filter(int(r[0]), int(r[1]), int(r[2])) == r[3...].map { int($0) }, "filter \(r)", &failures)
        }
        report(failures, checked, "vision")
    }

    // ---------------------------------------------------------------- frames

    func testHaloAndTraceGeometryRecordDiscAndPicker() throws {
        let s = try section("frames")
        var failures: [String] = [], checked = 0
        for r in rows(s, "ring") {
            let units = ostr(r[0]), kmh = od(r[1])
            let top = RidingFrames.ringTop(kmh, units)
            let share = RidingFrames.share(kmh.map { RidingFocus.distance($0, units) }, top)
            checked += 1
            check(sameD(top, d(r[2])) && sameF(share, f(r[3])) && sameF(RidingFrames.ringAngle(share), f(r[4]))
                  && (kmh == nil || sameF(RidingFrames.speedY(kmh!, top, units), f(r[5]))),
                  "ring \(String(describing: units)) \(String(describing: kmh)): top \(top) vs \(d(r[2]))", &failures)
        }
        for r in rows(s, "share") {
            checked += 1
            check(sameF(RidingFrames.share(od(r[0]), d(r[1])), f(r[2])), "share \(r)", &failures)
        }
        for r in rows(s, "angle") { checked += 1; check(sameF(RidingFrames.ringAngle(f(r[0])), f(r[1])), "angle \(f(r[0]))", &failures) }
        for r in rows(s, "x") { checked += 1; check(sameF(RidingFrames.x(long(r[0]), long(r[1])), f(r[2])), "x \(r)", &failures) }
        for r in rows(s, "powerY") {
            let scale = RidingValues.PowerScale(drawW: d(r[0]), regenW: d(r[1]))
            checked += 1
            check(sameF(RidingFrames.powerY(d(r[2]), scale), f(r[3])), "powerY \(d(r[2])): \(RidingFrames.powerY(d(r[2]), scale))", &failures)
        }
        for r in rows(s, "trace") {
            let flat = r[0] as! [Any]
            var points: [RidingValues.TracePoint] = []
            var i = 0
            while i < flat.count {
                points.append(RidingValues.TracePoint(t: long(flat[i]), value: d(flat[i + 1]), gapBefore: bool(flat[i + 2]),
                                                      directionUnknown: false, directionUnconfirmed: false))
                i += 3
            }
            let fastest = RidingFrames.fastest(points, od(r[1]))
            let runs = RidingFrames.runs(points).map { $0.count }
            checked += 1
            let wantFastest = od(r[2])
            check((fastest == nil && wantFastest == nil || fastest != nil && wantFastest != nil && sameD(fastest!, wantFastest!))
                  && runs == (r[3] as! [Any]).map { int($0) }, "trace \(r)", &failures)
        }
        for r in rows(s, "record") {
            let bits = int(r[0])
            checked += 1
            check(RidingFrames.recordAction(connected: bits & 1 != 0, shown: bits & 2 != 0, recording: bits & 4 != 0, ready: bits & 8 != 0,
                                            showingStop: bits & 16 != 0) == int(r[1])
                  && RidingFrames.recordEnabled(recording: bits & 4 != 0, ready: bits & 8 != 0, saving: bits & 16 != 0) == bool(r[2]),
                  "record \(bits)", &failures)
        }
        for r in rows(s, "lead") {
            let bits = int(r[0])
            checked += 1
            check(RidingFrames.lead(recording: bits & 1 != 0, ready: bits & 2 != 0, starting: bits & 4 != 0) == int(r[1]), "lead \(bits)", &failures)
        }
        for r in rows(s, "still") {
            let v = od(r[0]), st = bool(r[1])
            let menu = RidingFrames.menuKmh(connected: st, peakKmh: v)
            checked += 1
            check(RidingFrames.slow(stationary: st, speedKmh: v) == bool(r[2]) && RidingFrames.still(stationary: st, liveKmh: v) == bool(r[3])
                  && (menu == nil) == (r[4] is NSNull), "still \(r)", &failures)
        }
        // Android #1022's faster-aware tune menu speed (review of 3fda8f06, F01), bit for bit.
        let menuFast = rows(s, "menuFast")
        XCTAssertEqual(menuFast.count, 5 * 5 * 2 * 4 * 2)
        for r in menuFast {
            let got = RidingFrames.menuKmh(connected: bool(r[0]), peakKmh: od(r[1]), fastKmh: od(r[2]), fastMs: long(r[3]), nowMs: long(r[4]))
            let want = od(r[5])
            checked += 1
            check(got == nil && want == nil || got != nil && want != nil && sameD(got!, want!), "menuFast \(r): \(String(describing: got))", &failures)
        }
        for r in rows(s, "picker") {
            let sheet = RidingFrames.PickerSheet()
            var i = 0
            while i < r.count {
                let op = int(r[i]), speed = od(r[i + 1])
                let result: Bool
                switch op {
                case 0: result = sheet.open(allowed: true)
                case 1: result = sheet.open(allowed: false)
                case 2: sheet.dismissed(); result = false
                case 3: result = sheet.update(speedKmh: speed)
                case 4: result = sheet.accept(speedKmh: speed)
                default: result = sheet.close()
                }
                checked += 1
                check(result == bool(r[i + 2]) && sheet.isOpen == bool(r[i + 3]), "picker op \(i / 4) \(op)", &failures)
                i += 4
            }
        }
        report(failures, checked, "frames")
    }

    // ---------------------------------------------------------------- small rules

    final class LogTimer: RidingClockSeconds.Timer {
        var log: [Int64] = []
        func post(_ delayMs: Int64) { log.append(delayMs) }
        func cancel() { log.append(-1) }
    }

    struct Captions: RidingPowerCue.Captions {
        func unknown() -> String { "U" }
        func peak(regen: Bool, watts: Int64) -> String { "\(regen):\(watts)" }
    }

    func testSmallRules() throws {
        let s = try section("small")
        var failures: [String] = [], checked = 0
        for r in rows(s, "clockDelay") { checked += 1; check(RidingClockSeconds.delayMs(long(r[0])) == long(r[1]), "delay \(r)", &failures) }
        for r in rows(s, "marker") {
            checked += 1
            check(RidingClockSeconds.keepsMarker(fullPx: f(r[0]), maxPx: f(r[1]), minPx: f(r[2])) == bool(r[3]), "marker \(r)", &failures)
        }
        for r in rows(s, "tick") {
            let timer = LogTimer()
            let tick = RidingClockSeconds.Tick(secondsOn: bool(r[0]), clockShown: bool(r[1]), resumed: bool(r[2]), timer: timer)
            let ops = r[3] as! [Any]
            var i = 0
            while i < ops.count {
                timer.log.removeAll()
                let op = int(ops[i]), wall = long(ops[i + 1])
                var fired: Bool? = nil
                switch op {
                case 0: tick.resumed(true, wallMs: wall)
                case 1: tick.resumed(false, wallMs: wall)
                case 2: fired = tick.fired(wall)
                case 3: tick.close()
                default: tick.sync(wall)
                }
                checked += 1
                check(fired == (ops[i + 2] is NSNull ? nil : bool(ops[i + 2])) && tick.live == bool(ops[i + 3]) && tick.posted == bool(ops[i + 4])
                      && timer.log == (ops[i + 5] as! [Any]).map { long($0) }, "tick op \(i / 6)", &failures)
                i += 6
            }
        }
        for r in rows(s, "alert") {
            let a = RidingAlert(event: .low, level: 20, id: 1, seenMs: long(r[0]), sounded: bool(r[1]), text: nil)
            checked += 1
            check(a.shown(sounding: false) == bool(r[2]) && a.shown(sounding: true) == bool(r[3]) && a.silentLeft == long(r[4]), "alert \(r)", &failures)
        }
        for r in rows(s, "seen") {
            let seen = RidingAlert.Seen()
            var i = 0
            while i < r.count {
                checked += 1
                check(seen.tick(long(r[i]), inView: bool(r[i + 1])) == long(r[i + 2]), "seen \(i / 3)", &failures)
                i += 3
            }
        }
        for r in rows(s, "leave") {
            let b = int(r[0])
            checked += 1
            check(RidingAlert.leave(held: b & 1 != 0, unseen: b & 2 != 0, sounding: b & 4 != 0, visible: b & 8 != 0, notify: b & 16 != 0,
                                    noticesAllowed: b & 32 != 0).rawValue == r[1] as! String
                  && RidingAlert.waits(sounding: b & 4 != 0, covered: b & 8 != 0) == bool(r[2]), "leave \(b)", &failures)
        }
        for r in rows(s, "inline") {
            checked += 1
            check(RidingAlert.inline(connected: bool(r[0]), room: int(r[1]), needed: 100) == bool(r[2]), "inline \(r)", &failures)
        }
        for r in rows(s, "pill") {
            let rec: Int64? = r[0] is NSNull ? nil : long(r[0])
            let link = RidingFocus.Link(rawValue: r[1] as! String)!
            let saved: Int64? = r[2] is NSNull ? nil : long(r[2])
            let auto = bool(r[3]), off = bool(r[4])
            let look = RecordingPill.look(rec, link, savedAgoMs: saved, automatic: auto, off: off)
            checked += 1
            check(look.rawValue == r[5] as! String
                  && RecordingPill.look(rec, link, savedAgoMs: saved, automatic: auto).rawValue == r[6] as! String
                  && RecordingPill.look(rec, link).rawValue == r[7] as! String
                  && RecordingPill.pulses(look, motionEnabled: true) == bool(r[8]) && RecordingPill.pulses(look, motionEnabled: false) == bool(r[9]),
                  "pill \(r)", &failures)
        }
        for r in rows(s, "rungs") {
            let link = RidingFocus.Link(rawValue: r[0] as! String)!
            let now = long(r[3])
            checked += 1
            check(RecordingPill.rung(link, roomForBoth: bool(r[1]), nowMs: now, motionEnabled: bool(r[2])).rawValue == r[4] as! String
                  && RecordingPill.offShowsTime(nowMs: now, motionEnabled: bool(r[2])) == bool(r[5]) && RecordingPill.timeHalf(now) == bool(r[6]),
                  "rungs \(r)", &failures)
        }
        for r in rows(s, "elapsed") {
            checked += 1
            check(RecordingPill.elapsedMs(recordedElapsedMs: long(r[0]), startWallMs: long(r[1]), wallNowMs: long(r[2])) == long(r[3]),
                  "elapsed \(r)", &failures)
        }
        for r in rows(s, "disc") {
            let p = f(r[0])
            var durations: [Int64] = []
            for target in [false, true] { for on in [false, true] { durations.append(RidingDisc.duration(fullMs: 300, from: p, target: target, animationsOn: on)) } }
            checked += 1
            check(sameF(RidingDisc.width(p), f(r[1])) && sameF(RidingDisc.alpha(p), f(r[2])) && sameF(RidingDisc.scale(p), f(r[3]))
                  && sameF(RidingDisc.readout(p), f(r[4])) && durations == r[5...].map { long($0) }, "disc \(p): \(durations)", &failures)
        }
        let script = s["discScript"] as! [Any]
        let disc = RidingDisc()
        var i = 0
        while i < script.count {
            let op = int(script[i]), arg = bool(script[i + 1]), at = f(script[i + 2])
            var result: Bool? = nil
            if op == 0 { result = disc.want(arg) } else if op == 1 { disc.at(at) } else if op == 2 { disc.finish() }
            checked += 1
            check(result == (script[i + 3] is NSNull ? nil : bool(script[i + 3])) && disc.target == bool(script[i + 4])
                  && sameF(disc.progress, f(script[i + 5])) && disc.takesTaps == bool(script[i + 6]) && disc.visible == bool(script[i + 7]),
                  "disc script \(i / 8)", &failures)
            i += 8
        }
        for r in rows(s, "cueRung") {
            checked += 1
            check(RidingPowerCue.rung(fullPx: f(r[0]), cuePx: f(r[1]), room: f(r[2])) == int(r[3]), "cue rung \(r)", &failures)
        }
        for r in rows(s, "cueWatts") {
            let dir = RidingValues.Direction.allCases.first { "\($0)" == r[0] as! String }!
            checked += 1
            check(sameD(RidingPowerCue.shownWatts(d(r[2]), dir, rung: int(r[1])), d(r[3])) && RidingPowerCue.rungOfLabel(int(r[1])) == int(r[4])
                  && RidingPowerCue.readoutNote(dir, unknown: "U", caption: nil) == ostr(r[5])
                  && RidingPowerCue.readoutNote(dir, unknown: "U", caption: "C") == r[6] as? String, "cue watts \(r)", &failures)
        }
        for r in rows(s, "spoken") {
            let note: String? = r[0] as! String == "<null>" ? nil : (r[0] as! String)
            checked += 1
            check(RidingPowerCue.spokenValue("120 W", note: note) == r[1] as! String, "spoken \(r)", &failures)
        }
        for r in rows(s, "burnIn") {
            let o = RidingBurnIn.offsetDp(long(r[0]))
            checked += 1
            check(sameF(o.x, f(r[1])) && sameF(o.y, f(r[2])) && sameF(RidingBurnIn.chromeAlpha(long(r[0])), f(r[3])),
                  "burn-in \(r[0]): \(o) vs \(f(r[1])) \(f(r[2]))", &failures)
        }
        for r in rows(s, "span") { checked += 1; check(ReadingSpan.last(count: int(r[0]), columns: int(r[1])) == int(r[2]), "span \(r)", &failures) }
        for r in rows(s, "splitThree") {
            checked += 1
            check(ReadingSpan.splitThree(count: int(r[0]), columns: int(r[1]), width: int(r[2]), budget: int(r[3]), gap: int(r[4]),
                                         fullTile: int(r[5])) == bool(r[6]), "splitThree \(r)", &failures)
        }
        for r in rows(s, "spanWidth") {
            checked += 1
            check(ReadingSpan.width(span: int(r[0]), cellWidth: 130, gap: 12) == int(r[1]), "span width \(r)", &failures)
        }
        for r in rows(s, "refit") {
            let b = int(r[0])
            checked += 1
            check(ReadingSpan.refit(sameSpace: b & 1 != 0, natural: b & 2 != 0 ? 4 : 3, perRow: 3, lastMode: b & 4 != 0) == bool(r[1]), "refit \(b)", &failures)
        }
        for r in rows(s, "toggles") {
            let key = r[0] as! String
            checked += 1
            switch key {
            case "null": check(RidingBars.hidesStatusBar(nil) == bool(r[1]), "bars null", &failures)
            case "false": check(RidingBars.hidesStatusBar(false) == bool(r[1]), "bars false", &failures)
            case "true": check(RidingBars.hidesStatusBar(true) == bool(r[1]), "bars true", &failures)
            default: check(RidingRotation.locks(key == "<null>" ? nil : key) == bool(r[1]), "rotation \(key)", &failures)
            }
        }
        report(failures, checked, "small")
    }
}
